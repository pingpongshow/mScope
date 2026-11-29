// mScope desktop shell (Linux and Windows): hosts the shared web core in Electron.
const { app, BrowserWindow, ipcMain, dialog, shell, protocol, net, session, Menu } = require('electron');
const path = require('path');
const fs = require('fs');
const { pathToFileURL } = require('url');

const argv = process.argv.slice(1);
const argValue = (flag) => { const i = argv.indexOf(flag); return i >= 0 && argv[i + 1] && !argv[i + 1].startsWith('--') ? argv[i + 1] : null; };
const selftestDir = argValue('--selftest');
const openPath = argValue('--open');
// Packaged builds carry a copy of ../web (see the predist scripts); in development it is used in place.
const WEB = app.isPackaged ? path.join(__dirname, 'web') : path.join(__dirname, '..', 'web');

if (selftestDir) {
  // Headless-friendly: software GL is fine for the checks, and containers have no sandbox helper.
  app.commandLine.appendSwitch('ignore-gpu-blocklist');
  if (process.platform === 'linux') { app.commandLine.appendSwitch('no-sandbox'); app.commandLine.appendSwitch('enable-unsafe-swiftshader'); }
}

protocol.registerSchemesAsPrivileged([{ scheme: 'app', privileges: { standard: true, secure: true, supportFetchAPI: true, stream: true } }]);

const configFile = () => path.join(app.getPath('userData'), 'config.json');
function readConfig() { try { return JSON.parse(fs.readFileSync(configFile(), 'utf8')); } catch { return {}; } }
function writeConfig(c) { try { fs.mkdirSync(path.dirname(configFile()), { recursive: true }); fs.writeFileSync(configFile(), JSON.stringify(c)); } catch { /* not fatal */ } }

let win = null;
let saveFolder = '';
const files = new Map();
let nextId = 1;

function safeName(name) { return String(name).replace(/[\\/:*?"<>|\x00-\x1f]/g, '_').slice(0, 200) || 'file'; }

function createWindow() {
  win = new BrowserWindow({
    width: 1280, height: 800, minWidth: 720, minHeight: 480, backgroundColor: '#1e1f22', title: 'mScope',
    icon: path.join(__dirname, 'icon.png'), 
    webPreferences: { preload: path.join(__dirname, 'preload.js'), contextIsolation: true, nodeIntegration: false, sandbox: false, backgroundThrottling: false },
  });
  win.loadURL('app://mscope/index.html');
  win.on('closed', () => { win = null; });
  win.webContents.setWindowOpenHandler(() => ({ action: 'deny' }));
  win.webContents.on('will-navigate', (e) => e.preventDefault());
}

app.whenReady().then(() => {
  saveFolder = selftestDir ? path.resolve(selftestDir) : (readConfig().saveFolder || path.join(app.getPath('pictures'), 'mScope'));

  protocol.handle('app', (request) => {
    const url = new URL(request.url);
    const file = path.normalize(path.join(WEB, decodeURIComponent(url.pathname)));
    if (!file.startsWith(WEB + path.sep)) return new Response('Forbidden', { status: 403 });
    return net.fetch(pathToFileURL(file).toString());
  });

  // Only this app's own page may use the camera; nothing else is granted.
  const allow = (wc, permission) => permission === 'media' && !!wc && wc.getURL().startsWith('app://mscope/');
  session.defaultSession.setPermissionRequestHandler((wc, permission, cb) => cb(allow(wc, permission) || (permission === 'clipboard-sanitized-write')));
  session.defaultSession.setPermissionCheckHandler((wc, permission) => allow(wc, permission) || permission === 'clipboard-sanitized-write');

  Menu.setApplicationMenu(Menu.buildFromTemplate([
    { label: 'File', submenu: [
      { label: 'Open Save Folder', click: () => { fs.mkdirSync(saveFolder, { recursive: true }); shell.openPath(saveFolder); } },
      { type: 'separator' }, { role: 'quit' }] },
    { label: 'View', submenu: [{ role: 'togglefullscreen' }, { role: 'toggleDevTools' }] },
  ]));
  createWindow();
});

app.on('window-all-closed', () => app.quit());

ipcMain.on('args', (e) => {
  const args = {};
  if (selftestDir) { args.selftest = true; if (argv.includes('--camera')) args.camera = true; }
  else if (openPath === 'pattern') args.open = 'pattern';
  else if (openPath) {
    try { args.openData = fs.readFileSync(openPath); args.openName = path.basename(openPath); } catch { /* ignore unreadable file */ }
  }
  e.returnValue = args;
});

ipcMain.handle('openFile', (e, name, subfolder) => {
  const dir = subfolder ? path.join(saveFolder, safeName(subfolder)) : saveFolder;
  fs.mkdirSync(dir, { recursive: true });
  const base = safeName(name), ext = path.extname(base), stem = base.slice(0, base.length - ext.length);
  let file = path.join(dir, base);
  for (let n = 2; fs.existsSync(file); n++) file = path.join(dir, `${stem}_${n}${ext}`);
  const id = nextId++;
  files.set(id, { fd: fs.openSync(file, 'w'), file });
  return id;
});
ipcMain.handle('writeAt', (e, id, pos, data) => {
  const f = files.get(id);
  if (!f) return false;
  const buf = Buffer.from(data.buffer, data.byteOffset, data.byteLength);
  fs.writeSync(f.fd, buf, 0, buf.length, pos);
  return true;
});
ipcMain.handle('closeFile', (e, id, discard) => {
  const f = files.get(id);
  if (!f) return null;
  files.delete(id);
  fs.closeSync(f.fd);
  if (discard) { try { fs.unlinkSync(f.file); } catch { /* already gone */ } return null; }
  return f.file;
});
ipcMain.handle('getFolder', () => saveFolder);
ipcMain.handle('chooseFolder', async () => {
  const r = await dialog.showOpenDialog(win, { properties: ['openDirectory', 'createDirectory'], defaultPath: saveFolder });
  if (r.canceled || !r.filePaths[0]) return null;
  saveFolder = r.filePaths[0];
  writeConfig({ ...readConfig(), saveFolder });
  return saveFolder;
});
ipcMain.handle('openFolder', () => { fs.mkdirSync(saveFolder, { recursive: true }); return shell.openPath(saveFolder); });
ipcMain.handle('reveal', (e, p) => { if (typeof p === 'string' && p.startsWith(saveFolder) && fs.existsSync(p)) shell.showItemInFolder(p); });
ipcMain.handle('setAlwaysOnTop', (e, on) => { if (win) win.setAlwaysOnTop(!!on); });
ipcMain.handle('capturePage', async (e, name) => {
  if (!win || !selftestDir) return null;
  const img = await win.webContents.capturePage();
  const file = path.join(saveFolder, safeName(name));
  fs.writeFileSync(file, img.toPNG());
  return file;
});
ipcMain.on('quit', (e, code) => { if (selftestDir) app.exit(code || 0); else app.quit(); });
ipcMain.on('log', (e, msg) => { if (selftestDir) console.log(String(msg)); });
