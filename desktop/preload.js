// Bridge between the shared web core and the Electron main process.
const { contextBridge, ipcRenderer } = require('electron');

contextBridge.exposeInMainWorld('mscopeHost', {
  args: ipcRenderer.sendSync('args'),
  openFile: (name, subfolder) => ipcRenderer.invoke('openFile', name, subfolder),
  writeAt: (id, pos, data) => ipcRenderer.invoke('writeAt', id, pos, data),
  closeFile: (id, discard) => ipcRenderer.invoke('closeFile', id, discard),
  getFolder: () => ipcRenderer.invoke('getFolder'),
  chooseFolder: () => ipcRenderer.invoke('chooseFolder'),
  openFolder: () => ipcRenderer.invoke('openFolder'),
  reveal: (p) => ipcRenderer.invoke('reveal', p),
  setAlwaysOnTop: (on) => ipcRenderer.invoke('setAlwaysOnTop', on),
  capturePage: (name) => ipcRenderer.invoke('capturePage', name),
  quit: (code) => ipcRenderer.send('quit', code),
  log: (msg) => ipcRenderer.send('log', msg),
});
