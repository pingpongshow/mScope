// mScope shared core: state, camera, render loop, tools and UI.
import { EFFECTS, MODES, TOOLS, ICONS, PALETTE, GROUP_NAMES, GROUP_COLORS, UNITS, defaultSettings, defaultOverlay, resetLook,
  MeasureScale, ViewGeometry, dist, pixelLength, pixelArea, angleDegrees, typeName, summary, formatNumber } from './models.js';
import { Pipeline } from './gl.js';
import { drawOverlay, composeStill, encodeTIFF } from './overlay.js';
import { Recorder } from './recorder.js';
import { host } from './platform.js';

const $ = (id) => document.getElementById(id);
const el = (tag, props = {}, ...kids) => {
  const e = document.createElement(tag);
  for (const [k, v] of Object.entries(props)) {
    if (k === 'class') e.className = v; else if (k.startsWith('on')) e.addEventListener(k.slice(2), v);
    else if (k === 'style') e.style.cssText = v; else if (v !== false && v != null) e[k] = v;
  }
  for (const k of kids.flat()) if (k != null && k !== false) e.append(k);
  return e;
};

// ---------------------------------------------------------------- state

const S = {
  settings: defaultSettings(), overlay: defaultOverlay(), modeID: 'general',
  source: null, fileName: null, cameras: [], cameraId: null, lastCamera: null, resolutions: [], res: null,
  message: null, permissionDenied: false, frozen: false,
  iw: 1280, ih: 720, zoom: 1, center: [640, 360],
  tool: 'pan', annotations: [], draft: null, markerGroup: 0, calibrations: [], activeCal: null,
  peaking: false, showHist: true, showInspector: true, alwaysOnTop: false, tab: 'image',
  compare: 'off', compareAmount: 0.5, hasRef: false,
  stillFormat: 'png', codec: 'h264', burn: true, lapseInterval: 2, lapseVideo: true,
  recording: false, lapse: false, recStart: 0, lapseFrames: 0, lastSaved: null, folder: '',
  fps: 0, focus: 0, focusPeak: 0,
};
const PERSIST = ['settings', 'overlay', 'modeID', 'calibrations', 'activeCal', 'stillFormat', 'codec', 'burn',
  'lapseInterval', 'lapseVideo', 'lastCamera', 'showHist'];

function load() {
  try {
    const p = JSON.parse(localStorage.getItem('mscope-state') || '{}');
    for (const k of PERSIST) if (p[k] !== undefined) S[k] = (k === 'settings') ? { ...defaultSettings(), ...p[k] } : (k === 'overlay') ? { ...defaultOverlay(), ...p[k] } : p[k];
  } catch { /* first run */ }
}
let saveTimer = 0;
function save() {
  clearTimeout(saveTimer);
  saveTimer = setTimeout(() => {
    try { localStorage.setItem('mscope-state', JSON.stringify(Object.fromEntries(PERSIST.map((k) => [k, S[k]])))); } catch { /* storage unavailable */ }
  }, 300);
}

// ---------------------------------------------------------------- engine

const glCanvas = $('gl'), ov = $('ov'), video = $('video'), viewer = $('viewer');
let pipe;
const rec = new Recorder();
let recBuf = null, lapseIndex = 0, lastLapse = -Infinity, lapseTimer = 0, lapseFolder = '';
let needProcess = true, needDisplay = true, videoFrameReady = false, fileBitmap = null, fileTimer = 0;
let frameNo = 0, fpsCount = 0, fpsT = performance.now(), stream = null;
let viewW = 800, viewH = 600, dpr = 1;

const touch = () => { needProcess = true; };
const redraw = () => { needDisplay = true; };
const active = () => S.source !== null && pipe && pipe.ready;

function geometry() { return new ViewGeometry(S.iw, S.ih, viewW, viewH, S.zoom, S.center[0], S.center[1]); }

function measureScale() {
  const c = S.calibrations.find((x) => x.id === S.activeCal);
  const dim = Math.max(S.iw, S.ih);
  if (!c || !(dim > 0)) return new MeasureScale();
  return new MeasureScale(c.micronsPerPixel * c.refDimension / dim, c.unit);
}

function scene() {
  return { iw: S.iw, ih: S.ih, options: S.overlay, annotations: S.annotations, draft: S.draft, scale: measureScale() };
}

function processFrame(isNew) {
  if (!pipe.ready) return;
  if (isNew) pipe.newFrame = true;
  pipe.process(S.settings, S.frozen);
  needProcess = false;
  if (pipe.outW !== S.iw || pipe.outH !== S.ih) {
    S.iw = pipe.outW; S.ih = pipe.outH; S.center = [S.iw / 2, S.ih / 2]; S.zoom = 1;
    updateStatus();
  }
  if (isNew) {
    feedRecorder();
    frameNo++; fpsCount++;
    const now = performance.now();
    if (now - fpsT >= 1000) { S.fps = fpsCount * 1000 / (now - fpsT); fpsCount = 0; fpsT = now; updateStatus(); }
    if (frameNo % 6 === 0) {
      const a = pipe.analyse();
      if (a) { S.focus = a.focus; S.focusPeak = Math.max(S.focusPeak * 0.997, a.focus); drawFocus(); if (S.showHist) drawHistogram(a.histogram); }
    }
  }
  redraw();
}

function feedRecorder() {
  if (!rec.active) return;
  if (pipe.outW !== rec.srcW || pipe.outH !== rec.srcH) return;      // size changed mid-recording: skip
  const now = performance.now();
  if (S.lapse) {
    if (now - lastLapse < S.lapseInterval * 1000) return;
    lastLapse = now;
  }
  if (!recBuf || recBuf.length !== pipe.outW * pipe.outH * 4) recBuf = new Uint8Array(pipe.outW * pipe.outH * 4);
  const f = pipe.readProcessed(recBuf);
  if (S.lapse) { if (rec.addFrame(f.data, lapseIndex * 1e6 / 30)) lapseIndex++; } else rec.addFrame(f.data, now * 1000);
  if (rec.error) { toast('Recording failed: ' + rec.error.message); stopRecording(); }
}

function loop() {
  requestAnimationFrame(loop);
  if (!pipe) return;
  if (S.source === 'camera' && !S.frozen && video.readyState >= 2 && video.videoWidth > 0) {
    const fresh = ('requestVideoFrameCallback' in video) ? videoFrameReady : true;
    if (fresh) { videoFrameReady = false; pipe.setSource(video, video.videoWidth, video.videoHeight); processFrame(true); }
  }
  if (needProcess && pipe.ready) processFrame(false);
  if (needDisplay) {
    needDisplay = false;
    const g = geometry();
    pipe.display({ blank: !active(), scale: g.scale * dpr, center: g.center, compare: S.compare, amount: S.compareAmount, peaking: S.peaking });
    const ctx = ov.getContext('2d');
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    ctx.clearRect(0, 0, viewW, viewH);
    if (active()) drawOverlay(ctx, scene(), viewW, viewH, (p) => g.imageToView(p), g.scale, 1);
    $('zoomLbl').textContent = Math.round(S.zoom * 100) + '%';
  }
}

function onVideoFrame() { videoFrameReady = true; if (stream) video.requestVideoFrameCallback(onVideoFrame); }

// ---------------------------------------------------------------- sources

function stopStream() {
  if (stream) { stream.getTracks().forEach((t) => { t.onended = null; t.stop(); }); stream = null; }
  video.srcObject = null;
}
function stopFile() { clearInterval(fileTimer); fileTimer = 0; fileBitmap = null; S.fileName = null; }

const PREFER = /usb|uvc|micro|scope|general|capture|external/i;
const AVOID = /facetime|integrated|built-?in|front|back|ir |infrared/i;

async function refreshCameras() {
  if (!navigator.mediaDevices?.enumerateDevices) return;
  const list = (await navigator.mediaDevices.enumerateDevices()).filter((d) => d.kind === 'videoinput');
  S.cameras = list.map((d, i) => ({ id: d.deviceId, name: d.label || `Camera ${i + 1}` }));
  renderTop();
}

function preferredCamera() {
  return S.cameras.find((c) => c.id === S.lastCamera) || S.cameras.find((c) => PREFER.test(c.name) && !AVOID.test(c.name))
    || S.cameras.find((c) => !AVOID.test(c.name)) || S.cameras[0] || null;
}

async function startup() {
  if (!navigator.mediaDevices?.getUserMedia) { S.message = 'This device does not expose cameras to the app'; renderAll(); return; }
  S.message = 'Looking for cameras…'; renderAll();
  try {
    await refreshCameras();
    if (S.cameras.length && !S.cameras[0].id) {
      // Labels and ids stay hidden until permission is granted once.
      const tmp = await navigator.mediaDevices.getUserMedia({ video: true });
      tmp.getTracks().forEach((t) => t.stop());
      await refreshCameras();
    }
    const cam = preferredCamera();
    if (cam) await selectCamera(cam.id); else { S.message = null; renderAll(); }
  } catch (e) {
    S.permissionDenied = e && (e.name === 'NotAllowedError' || e.name === 'SecurityError');
    S.message = S.permissionDenied ? 'Camera access is turned off' : `Camera error: ${e.message || e.name}`;
    renderAll();
  }
}

const STD_RES = [[3840, 2160], [2592, 1944], [2560, 1440], [1920, 1080], [1600, 1200], [1280, 960], [1280, 720], [800, 600], [640, 480]];

/** null releases the camera. */
async function selectCamera(id, res = null) {
  stopFile();
  if (rec.active || lapseTimer) await stopRecording();
  stopStream();
  S.frozen = false;
  if (!id) { S.source = null; S.cameraId = null; S.resolutions = []; S.message = 'Camera released'; renderAll(); redraw(); return; }
  S.cameraId = id; S.message = 'Connecting…'; renderAll();
  try {
    const want = res || [4096, 2160];
    stream = await navigator.mediaDevices.getUserMedia({ audio: false,
      video: { deviceId: { exact: id }, width: { ideal: want[0] }, height: { ideal: want[1] }, frameRate: { ideal: 30 } } });
    const track = stream.getVideoTracks()[0];
    track.onended = () => { if (S.cameraId === id) { selectCamera(null).then(() => { S.message = 'Camera disconnected'; renderAll(); }); } };
    video.srcObject = stream;
    await video.play();
    if ('requestVideoFrameCallback' in video) video.requestVideoFrameCallback(onVideoFrame);
    const caps = track.getCapabilities ? track.getCapabilities() : {};
    const st = track.getSettings();
    const maxW = caps.width?.max || st.width || 0, maxH = caps.height?.max || st.height || 0;
    S.resolutions = STD_RES.filter(([w, h]) => w <= maxW && h <= maxH);
    if (st.width && !S.resolutions.some(([w, h]) => w === st.width && h === st.height)) S.resolutions.unshift([st.width, st.height]);
    S.res = [st.width, st.height];
    S.source = 'camera'; S.message = null; S.lastCamera = id; S.focusPeak = 0;
    save();
    if (!S.cameras.some((c) => c.id === id && c.name && !/^Camera \d+$/.test(c.name))) await refreshCameras();
  } catch (e) {
    stopStream();
    S.source = null; S.cameraId = null;
    S.message = e.name === 'NotReadableError' ? 'Camera is busy in another app' : e.name === 'NotAllowedError' ? 'Camera access is turned off' : `Camera error: ${e.message || e.name}`;
    S.permissionDenied = e.name === 'NotAllowedError';
  }
  renderAll(); redraw();
}

/** Views a still image through the same pipeline and tools as the live camera. */
async function openBitmap(bitmap, name) {
  await selectCamera(null);
  S.annotations = []; S.draft = null;
  fileBitmap = bitmap; S.fileName = name; S.source = 'file'; S.message = null;
  pipe.setSource(bitmap, bitmap.width, bitmap.height);
  fileTimer = setInterval(() => { if (!S.frozen) processFrame(true); }, 66);
  processFrame(true);
  renderAll();
}

async function openBlob(blob, name) {
  try {
    let bmp = await createImageBitmap(blob);
    const max = Math.min(pipe.gl.getParameter(pipe.gl.MAX_TEXTURE_SIZE), 8192);
    if (bmp.width > max || bmp.height > max) {
      const k = max / Math.max(bmp.width, bmp.height);
      bmp = await createImageBitmap(bmp, { resizeWidth: Math.round(bmp.width * k), resizeHeight: Math.round(bmp.height * k), resizeQuality: 'high' });
    }
    await openBitmap(bmp, name);
  } catch { toast('Could not open image'); }
}

function testPattern() {
  const c = document.createElement('canvas'); c.width = 1280; c.height = 720;
  const x = c.getContext('2d');
  ['#f00', '#0f0', '#ff0', '#00f', '#f0f', '#0ff'].forEach((col, i) => { x.fillStyle = col; x.fillRect(i * 1280 / 6, 0, 1280 / 6 + 1, 720); });
  const g = x.createLinearGradient(0, 0, 1280, 0); g.addColorStop(0, '#000'); g.addColorStop(1, '#fff');
  x.fillStyle = g; x.fillRect(0, 600, 1280, 120);
  for (let j = 0; j < 12; j++) for (let i = 0; i < 20; i++) { x.fillStyle = (i + j) % 2 ? '#222' : '#ddd'; x.fillRect(800 + i * 16, 440 + j * 12, 16, 12); }
  x.fillStyle = '#fff'; x.font = 'bold 40px sans-serif'; x.fillText('mScope test', 40, 60);
  x.strokeStyle = '#fff'; x.lineWidth = 3; x.beginPath(); x.arc(300, 300, 120, 0, 7); x.stroke();
  return c;
}

// ---------------------------------------------------------------- actions

let toastTimer = 0;
function toast(msg) {
  const t = $('toast');
  t.textContent = msg; t.hidden = false;
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => { t.hidden = true; }, 3500);
  host.log('toast: ' + msg);
}

function setSetting(k, v) { S.settings[k] = v; touch(); save(); }
function applyMode(id) {
  const m = MODES.find((x) => x.id === id) || MODES[0];
  S.settings = { ...resetLook(S.settings), ...m.set }; S.modeID = m.id;
  touch(); save(); renderAll();
}
function doResetLook() { S.settings = resetLook(S.settings); S.modeID = 'general'; touch(); save(); renderAll(); }
function rotate(by) { setSetting('rotation', ((S.settings.rotation + by) % 4 + 4) % 4); }
function setFrozen(f) { S.frozen = f; touch(); renderAll(); }

function autoWhiteBalance() {
  const g = pipe.whiteBalanceGains();
  if (!g) { toast('Too dark to white balance'); return; }
  setSetting('wbGains', g); toast('White balance set');
}
function resetWhiteBalance() { S.settings.wbGains = [1, 1, 1]; S.settings.temperature = 0; S.settings.tint = 0; touch(); save(); renderPanel(); }
function captureFlat() {
  if (pipe.captureFlatField()) { S.settings.useFlatField = true; toast('Flat field captured'); } else toast('Flat field failed — view an empty, evenly lit field first');
  touch(); save(); renderPanel();
}
function clearFlat() { pipe.clearFlatField(); S.settings.useFlatField = false; touch(); save(); renderPanel(); }

function zoomBy(factor, at) {
  const vp = at || [viewW / 2, viewH / 2];
  const before = geometry().viewToImage(vp);
  S.zoom = Math.min(Math.max(S.zoom * factor, 1), 40);
  const g = geometry(), after = g.viewToImage(vp), c = g.center;
  S.center = [c[0] + before[0] - after[0], c[1] + before[1] - after[1]];
  S.center = geometry().center;
  redraw();
}
function zoomFit() { S.zoom = 1; S.center = [S.iw / 2, S.ih / 2]; redraw(); }
function panBy(dx, dy) { const g = geometry(), c = g.center; S.center = [c[0] + dx / g.scale, c[1] + dy / g.scale]; S.center = geometry().center; redraw(); }

const stamp = () => { const d = new Date(), p = (n) => String(n).padStart(2, '0');
  return `${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())}_${p(d.getHours())}-${p(d.getMinutes())}-${p(d.getSeconds())}`; };

function stillCanvas() {
  if (!active()) return null;
  if (needProcess) processFrame(false);
  const f = pipe.readProcessed();
  return f ? composeStill(f, scene(), S.burn) : null;
}

async function stillBlob(canvas) {
  if (S.stillFormat === 'tiff') {
    const sc = measureScale();
    return encodeTIFF(canvas, 'Captured with mScope' + (sc.calibrated ? `; 1 px = ${sc.mpp.toPrecision(5)} µm` : ''));
  }
  const type = S.stillFormat === 'jpeg' ? 'image/jpeg' : 'image/png';
  return new Promise((res) => canvas.toBlob(res, type, 0.93));
}
const stillExt = () => (S.stillFormat === 'jpeg' ? 'jpg' : S.stillFormat === 'tiff' ? 'tif' : 'png');

async function saveStill(name, subfolder = '') {
  const cv = stillCanvas();
  if (!cv) { toast('No image to capture'); return null; }
  try {
    const fileName = name || `mScope_${stamp()}.${stillExt()}`;
    const label = await host.saveBlob(fileName, await stillBlob(cv), subfolder);
    S.lastSaved = label;
    if (!name) toast(`Saved ${fileName}`);
    return label;
  } catch (e) { toast('Could not save image: ' + e.message); return null; }
}

async function copyStill() {
  const cv = stillCanvas();
  if (!cv) { toast('No image to copy'); return; }
  try {
    const blob = await new Promise((r) => cv.toBlob(r, 'image/png'));
    await navigator.clipboard.write([new ClipboardItem({ 'image/png': blob })]);
    toast('Copied to clipboard');
  } catch { toast('Clipboard is not available here'); }
}

async function startRecording(lapse) {
  if (!active()) { toast('No camera'); return; }
  if (rec.active || lapseTimer) return;
  const st = stamp();
  if (lapse && !S.lapseVideo) {
    lapseFolder = `Timelapse_${st}`; S.lapseFrames = 0; S.lapse = true; S.recStart = Date.now();
    const tick = async () => { S.lapseFrames++; await saveStill(`frame_${String(S.lapseFrames).padStart(5, '0')}.${stillExt()}`, lapseFolder); };
    lapseTimer = setInterval(tick, Math.max(S.lapseInterval, 0.2) * 1000);
    tick(); renderAll();
    return;
  }
  try {
    if (needProcess) processFrame(false);
    const name = `${lapse ? 'mScope_timelapse_' : 'mScope_'}${st}.mp4`;
    const sink = await host.open(name, 'video/mp4');
    await rec.start({ width: pipe.outW, height: pipe.outH, sink, prefer: S.codec });
    rec.fileName = name;
    lapseIndex = 0; lastLapse = -Infinity;
    S.recording = !lapse; S.lapse = lapse; S.recStart = Date.now();
  } catch (e) { toast('Recording failed: ' + e.message); }
  renderAll();
}

async function stopRecording() {
  S.recStart = 0;
  if (lapseTimer) {
    clearInterval(lapseTimer); lapseTimer = 0; S.lapse = false;
    toast(`Time-lapse: ${S.lapseFrames} frames saved`);
    renderAll();
    return;
  }
  S.recording = false; S.lapse = false;
  renderAll();
  try {
    const r = await rec.finish();
    if (r && r.frames > 0) { S.lastSaved = r.label; toast(`Saved ${rec.fileName} (${r.frames} frames)`); }
    else toast('Recording was empty — nothing saved');
  } catch (e) { toast('Recording failed: ' + (e.message || e)); }
}
const toggleRecording = () => ((rec.active || lapseTimer) ? stopRecording() : startRecording(false));
const toggleLapse = () => ((rec.active || lapseTimer) ? stopRecording() : startRecording(true));

function exportCSV() {
  const sc = measureScale();
  const rows = ['#,Type,Length,Length unit,Area,Area unit,Angle (deg),Text,Points (px)'];
  S.annotations.forEach((a, i) => {
    let len = '', lu = '', area = '', au = '', ang = '';
    if (['line', 'circle', 'rect', 'polygon'].includes(a.kind)) { const [v, u] = sc.lengthValue(pixelLength(a)); len = v.toFixed(4); lu = u; }
    if (['circle', 'rect', 'polygon'].includes(a.kind)) { const [v, u] = sc.areaValue(pixelArea(a)); area = v.toFixed(4); au = u; }
    if (a.kind === 'angle') ang = angleDegrees(a).toFixed(2);
    const type = a.kind === 'circle' ? 'Circle (diameter)' : a.kind === 'rect' ? 'Rectangle (perimeter)' : a.kind === 'polygon' ? 'Polygon (perimeter)' : typeName(a);
    const pts = a.points.map((p) => `${p[0].toFixed(1)};${p[1].toFixed(1)}`).join(' ');
    rows.push(`${i + 1},${type},${len},${lu},${area},${au},${ang},"${(a.text || '').replace(/"/g, '""')}",${pts}`);
  });
  const name = `mScope_measurements_${stamp()}.csv`;
  host.saveBlob(name, new Blob([rows.join('\n')], { type: 'text/csv' })).then((l) => { S.lastSaved = l; toast(`Exported ${name}`); }).catch(() => toast('Export failed'));
}

// ---------------------------------------------------------------- tools & pointer input

const uid = () => Math.random().toString(36).slice(2);
const clampImg = (p) => [Math.min(Math.max(p[0], 0), S.iw), Math.min(Math.max(p[1], 0), S.ih)];
let panStart = null, pendingCalPx = 0, pendingTextPt = null;

function setTool(t) { S.tool = t; S.draft = null; renderTools(); renderPanel(); updateStatus(); redraw(); }
function commit(a) { S.annotations.push(a); S.draft = null; renderPanel(); redraw(); }
function undo() { if (S.draft) S.draft = null; else S.annotations.pop(); renderPanel(); renderPoly(); redraw(); }
function cancelDraft() { S.draft = null; renderPoly(); redraw(); }
function finishPolygon(fromDouble) {
  const d = S.draft;
  if (!d || d.kind !== 'polygon') return;
  d.points.pop();
  const tol = fromDouble ? 4 / geometry().scale : 0.5;
  if (d.points.length >= 2 && dist(d.points[d.points.length - 1], d.points[d.points.length - 2]) < tol) d.points.pop();
  S.draft = null;
  if (d.points.length >= 3) commit(d);
  renderPoly(); redraw();
}

function toolDown(vp) {
  const p = clampImg(geometry().viewToImage(vp));
  const mk = (kind, points, extra = {}) => ({ id: uid(), kind, points, text: '', group: 0, ...extra });
  switch (S.tool) {
    case 'pan': panStart = { vp, c: geometry().center }; break;
    case 'line': case 'calibrate': S.draft = mk('line', [p, p]); break;
    case 'rect': S.draft = mk('rect', [p, p]); break;
    case 'circle': S.draft = mk('circle', [p, p]); break;
    case 'angle':
      if (S.draft && S.draft.kind === 'angle') {
        const d = S.draft; d.points[d.points.length - 1] = p;
        if (d.points.length === 3) commit(d); else d.points.push(p);
      } else S.draft = mk('angle', [p, p]);
      break;
    case 'polygon':
      if (S.draft && S.draft.kind === 'polygon') { const d = S.draft; d.points[d.points.length - 1] = p; d.points.push(p); }
      else S.draft = mk('polygon', [p, p]);
      renderPoly();
      break;
    case 'marker': commit(mk('marker', [p], { group: S.markerGroup })); break;
    case 'text': pendingTextPt = p; $('textVal').value = ''; $('textDlg').showModal(); break;
  }
  redraw();
}
function toolMove(vp, dragging) {
  const p = clampImg(geometry().viewToImage(vp));
  if (S.tool === 'pan') { if (dragging && panStart) panTo(vp); return; }
  const d = S.draft;
  if (!d) return;
  if (['line', 'rect', 'circle'].includes(d.kind)) { if (dragging) d.points[1] = p; } else d.points[d.points.length - 1] = p;
  redraw();
}
function toolUp() {
  panStart = null;
  const d = S.draft;
  if (!d || !['line', 'rect', 'circle'].includes(d.kind)) return;
  S.draft = null;
  if (dist(d.points[0], d.points[1]) > 2) {
    if (S.tool === 'calibrate') {
      pendingCalPx = pixelLength(d);
      $('calMsg').textContent = `The line you drew is ${pendingCalPx.toFixed(1)} pixels long. Enter the real length it covers.`;
      $('calLen').value = ''; $('calName').value = '';
      $('calDlg').showModal();
    } else commit(d);
  }
  redraw();
}
function panTo(vp) {
  const s = geometry().scale;
  S.center = [panStart.c[0] - (vp[0] - panStart.vp[0]) / s, panStart.c[1] - (vp[1] - panStart.vp[1]) / s];
  S.center = geometry().center;
  redraw();
}

const pointers = new Map();
let pinch = null, altPan = false;
const local = (e) => { const r = ov.getBoundingClientRect(); return [e.clientX - r.left, e.clientY - r.top]; };

ov.addEventListener('pointerdown', (e) => {
  if (!active()) return;
  ov.setPointerCapture(e.pointerId);
  const vp = local(e);
  pointers.set(e.pointerId, vp);
  if (pointers.size === 2) {
    // Second finger: switch to pinch-zoom / two-finger pan and drop any half-started drag shape.
    if (S.draft && ['line', 'rect', 'circle'].includes(S.draft.kind)) S.draft = null;
    panStart = null;
    const [a, b] = [...pointers.values()];
    pinch = { d: Math.hypot(a[0] - b[0], a[1] - b[1]), mid: [(a[0] + b[0]) / 2, (a[1] + b[1]) / 2] };
    return;
  }
  if (pointers.size > 2) return;
  if (e.button === 1 || e.button === 2) { altPan = true; panStart = { vp, c: geometry().center }; return; }
  toolDown(vp);
});
ov.addEventListener('pointermove', (e) => {
  const vp = local(e);
  if (pointers.has(e.pointerId)) pointers.set(e.pointerId, vp);
  if (pinch && pointers.size >= 2) {
    const [a, b] = [...pointers.values()];
    const d = Math.hypot(a[0] - b[0], a[1] - b[1]), mid = [(a[0] + b[0]) / 2, (a[1] + b[1]) / 2];
    if (pinch.d > 0) zoomBy(d / pinch.d, mid);
    panBy(pinch.mid[0] - mid[0], pinch.mid[1] - mid[1]);
    pinch = { d, mid };
    return;
  }
  if (altPan && panStart) { panTo(vp); return; }
  if (!active()) return;
  toolMove(vp, pointers.has(e.pointerId));
  if (e.pointerType === 'mouse') showCursor(vp);
});
const pointerEnd = (e) => {
  const had = pointers.delete(e.pointerId);
  if (pinch) { if (pointers.size < 2) pinch = null; return; }
  if (altPan) { altPan = false; panStart = null; return; }
  if (had) toolUp();
};
ov.addEventListener('pointerup', pointerEnd);
ov.addEventListener('pointercancel', pointerEnd);
ov.addEventListener('pointerleave', () => { $('stCursor').textContent = ''; });
ov.addEventListener('contextmenu', (e) => e.preventDefault());
ov.addEventListener('dblclick', (e) => {
  if (S.tool === 'polygon') finishPolygon(true);
  else if (S.tool === 'pan') { if (S.zoom > 1.01) zoomFit(); else zoomBy(3, local(e)); }
});
ov.addEventListener('wheel', (e) => {
  e.preventDefault();
  if (!active()) return;
  if (e.shiftKey) { panBy(e.deltaY || e.deltaX, 0); return; }
  const unit = e.deltaMode === 1 ? 0.05 : 0.0025;
  zoomBy(Math.exp(-e.deltaY * unit * (e.ctrlKey ? 4 : 1)), local(e));
}, { passive: false });

function showCursor(vp) {
  const p = geometry().viewToImage(vp), x = Math.floor(p[0]), y = Math.floor(p[1]);
  const px = pipe.pixelAt(x, y);
  const hex = (n) => n.toString(16).toUpperCase().padStart(2, '0');
  $('stCursor').textContent = px ? `x ${x}  y ${y}   R ${px[0]}  G ${px[1]}  B ${px[2]}   #${hex(px[0])}${hex(px[1])}${hex(px[2])}` : '';
}

window.addEventListener('keydown', (e) => {
  if (e.target.matches('input, select, textarea') || document.querySelector('dialog[open]')) return;
  const mod = e.ctrlKey || e.metaKey, k = e.key.toLowerCase();
  const run = (fn) => { e.preventDefault(); fn(); };
  if (!mod) {
    if (k === 'escape') run(cancelDraft);
    else if (k === 'enter') run(() => finishPolygon(false));
    else if (k === 'delete' || k === 'backspace') run(undo);
    return;
  }
  if (e.shiftKey) {
    if (k === 'h') run(() => { setSetting('flipH', !S.settings.flipH); renderTop(); });
    else if (k === 'v') run(() => { setSetting('flipV', !S.settings.flipV); renderTop(); });
    else if (k === 'p') run(() => { S.peaking = !S.peaking; redraw(); renderPanel(); });
    else if (k === 'b') run(autoWhiteBalance);
    else if (k === 'c') run(copyStill);
    else if (k === 't') run(toggleLapse);
    return;
  }
  if (k === 's') run(() => saveStill());
  else if (k === 'r') run(toggleRecording);
  else if (k === 'f') run(() => setFrozen(!S.frozen));
  else if (k === 'z') run(undo);
  else if (k === 'o') run(() => $('fileInput').click());
  else if (k === 'e') run(exportCSV);
  else if (k === '0') run(zoomFit);
  else if (k === '=' || k === '+') run(() => zoomBy(1.5));
  else if (k === '-') run(() => zoomBy(1 / 1.5));
  else if (k === '[') run(() => rotate(-1));
  else if (k === ']') run(() => rotate(1));
});

// ---------------------------------------------------------------- UI

function renderTop() {
  const cs = $('cameraSel');
  cs.replaceChildren(el('option', { value: '', textContent: S.fileName ? `Image: ${S.fileName}` : 'No camera (released)' }),
    ...S.cameras.map((c) => el('option', { value: c.id, textContent: c.name })));
  cs.value = S.source === 'camera' ? (S.cameraId || '') : '';
  const rs = $('resSel');
  rs.hidden = !(S.source === 'camera' && S.resolutions.length > 1);
  rs.replaceChildren(...S.resolutions.map(([w, h]) => el('option', { value: `${w}x${h}`, textContent: `${w} × ${h}` })));
  if (S.res) rs.value = `${S.res[0]}x${S.res[1]}`;
  const ms = $('modeSel');
  ms.replaceChildren(...MODES.map((m) => el('option', { value: m.id, textContent: m.name })));
  ms.value = S.modeID;
  $('flipH').classList.toggle('on', S.settings.flipH);
  $('flipV').classList.toggle('on', S.settings.flipV);
  $('freeze').classList.toggle('on', S.frozen);
  $('record').textContent = S.recording ? 'Stop' : 'Record'; $('record').classList.toggle('rec', S.recording); $('record').disabled = S.lapse;
  $('lapse').textContent = S.lapse ? 'Stop' : 'Lapse'; $('lapse').classList.toggle('rec', S.lapse); $('lapse').disabled = S.recording;
  $('inspToggle').classList.toggle('on', S.showInspector);
  $('inspector').classList.toggle('hidden', !S.showInspector);
}

function svgIcon(name) {
  const NS = 'http://www.w3.org/2000/svg';
  const svg = document.createElementNS(NS, 'svg'), path = document.createElementNS(NS, 'path');
  svg.setAttribute('viewBox', '0 0 24 24'); svg.setAttribute('class', 'ic');
  path.setAttribute('d', ICONS[name]);
  svg.append(path);
  return svg;
}
for (const id of ['flipH', 'flipV', 'rotL', 'rotR']) $(id).replaceChildren(svgIcon(id));
$('inspToggle').replaceChildren(svgIcon('panel'));

function renderTools() {
  const nav = $('tools');
  const kids = [];
  for (const [id, icon, help] of TOOLS) {
    kids.push(el('button', { title: help, class: S.tool === id ? 'on' : '', onclick: () => setTool(id) }, svgIcon(icon)));
    if (id === 'pan' || id === 'text') kids.push(el('hr'));
  }
  kids.push(el('div', { class: 'gap' }),
    el('button', { title: 'Undo last measurement', onclick: undo }, svgIcon('undo')),
    el('button', { title: 'Clear all measurements', onclick: () => { S.annotations = []; S.draft = null; renderPanel(); redraw(); } }, svgIcon('trash')));
  nav.replaceChildren(...kids);
  ov.classList.toggle('pan', S.tool === 'pan');
}

function renderPoly() { $('polyBar').hidden = !(S.draft && S.draft.kind === 'polygon'); }

function renderBadges() {
  const kids = [];
  if (S.frozen) kids.push(el('span', { class: 'badge blue', textContent: 'FROZEN' }));
  if (S.recording || S.lapse) kids.push(el('span', { class: 'badge red', id: 'recBadge', textContent: S.lapse ? 'TIME-LAPSE' : 'REC' }));
  if (S.compare !== 'off' && S.hasRef) kids.push(el('span', { class: 'badge purple', textContent: 'COMPARE: ' + S.compare.toUpperCase() }));
  $('badges').replaceChildren(...kids);
  $('hist').style.display = (S.showHist && active()) ? '' : 'none';
}
setInterval(() => {
  const b = $('recBadge');
  if (!b || !S.recStart) return;
  const t = Math.floor((Date.now() - S.recStart) / 1000), p = (n) => String(n).padStart(2, '0');
  b.textContent = `${S.lapse ? 'TIME-LAPSE' : 'REC'} ${p(Math.floor(t / 3600))}:${p(Math.floor(t / 60) % 60)}:${p(t % 60)}`;
}, 500);

function renderPlaceholder() {
  const ph = $('placeholder');
  ph.hidden = active();
  if (ph.hidden) return;
  const btn = $('phBtn');
  btn.hidden = true;
  if (S.permissionDenied) {
    $('phTitle').textContent = 'Camera access is turned off';
    $('phText').textContent = 'Allow camera access for mScope in your system settings, then reopen the app.';
  } else {
    $('phTitle').textContent = S.message || (S.cameras.length ? 'No camera selected' : 'No camera found');
    $('phText').textContent = 'Plug in a USB microscope or camera, or pick one from the menu at the top left. You can also open an image file.';
    const cam = preferredCamera();
    if (cam && S.message !== 'Connecting…' && S.message !== 'Looking for cameras…') { btn.hidden = false; btn.textContent = `Connect ${cam.name}`; btn.onclick = () => selectCamera(cam.id); }
  }
}

function updateStatus() {
  $('stSize').textContent = `${S.iw} × ${S.ih}`;
  $('stFps').textContent = S.source === 'file' ? 'image file' : S.source === 'camera' ? `${Math.round(S.fps)} fps` : '—';
  const sc = measureScale(), cal = $('stCal');
  cal.textContent = sc.calibrated ? `1 px = ${formatNumber(sc.mpp)} µm` : 'Uncalibrated';
  cal.className = sc.calibrated ? '' : 'warn';
  $('stTool').textContent = TOOLS.find((t) => t[0] === S.tool)[2];
}

function drawFocus() {
  const frac = Math.min(S.focus / Math.max(S.focusPeak, 0.001), 1), bar = $('focusBar').firstElementChild;
  bar.style.width = (frac * 100).toFixed(1) + '%';
  bar.style.background = frac > 0.92 ? '#34c759' : frac > 0.7 ? '#ffd60a' : '#ff9f0a';
}

function drawHistogram(h) {
  const c = $('hist'), x = c.getContext('2d'), w = c.width, ht = c.height;
  x.clearRect(0, 0, w, ht);
  let peak = 0.0001;
  for (const ch of h) for (let i = 2; i < 254; i++) peak = Math.max(peak, ch[i]);
  x.globalCompositeOperation = 'lighter';
  ['rgba(255,60,60,0.75)', 'rgba(60,255,60,0.75)', 'rgba(80,80,255,0.75)'].forEach((col, k) => {
    x.fillStyle = col; x.beginPath(); x.moveTo(0, ht);
    for (let i = 0; i < 256; i++) x.lineTo(i / 255 * w, ht - Math.min(h[k][i] / peak, 1) * ht);
    x.lineTo(w, ht); x.closePath(); x.fill();
  });
  x.globalCompositeOperation = 'source-over';
}

// Inspector building blocks
const sec = (title, ...kids) => el('div', { class: 'sec' }, el('h4', { textContent: title }), ...kids);
const note = (t) => el('p', { class: 'note', textContent: t });
const btn = (label, onclick, props = {}) => el('button', { textContent: label, onclick, ...props });
function check(label, get, set, title) {
  const i = el('input', { type: 'checkbox', checked: get(), onchange: () => set(i.checked) });
  return el('label', { class: 'chk', title }, i, label);
}
function select(options, get, set, props = {}) {
  const s = el('select', { ...props, onchange: () => set(s.value) }, options.map(([v, t]) => el('option', { value: String(v), textContent: t })));
  s.value = String(get());
  return s;
}
function seg(options, get, set) {
  return el('div', { class: 'seg' }, options.map(([v, t]) => el('button', { textContent: t, class: get() === v ? 'on' : '', onclick: () => { set(v); renderPanel(); } })));
}
function slider(label, get, set, min, max, neutral = 0, digits = 2, suffix = '') {
  const fmt = (v) => v.toFixed(digits) + suffix;
  const val = el('span', { class: 'val' }), rst = el('button', { class: 'rst', textContent: '↺', title: 'Reset' });
  const input = el('input', { type: 'range', min, max, step: (max - min) / 400, value: get() });
  const sync = () => { const v = get(); val.textContent = fmt(v); val.classList.toggle('set', v !== neutral); rst.classList.toggle('set', v !== neutral); };
  input.addEventListener('input', () => { let v = parseFloat(input.value); if (Math.abs(v - neutral) < (max - min) / 150) v = neutral; set(v); sync(); });
  rst.addEventListener('click', () => { set(neutral); input.value = neutral; sync(); });
  sync();
  return el('div', { class: 'slider' }, el('div', { class: 'head' }, el('span', { textContent: label }), val, rst), input);
}
const sSlider = (label, key, min, max, neutral = 0, digits = 2, suffix = '') => slider(label, () => S.settings[key], (v) => setSetting(key, v), min, max, neutral, digits, suffix);
function stepper(label, get, set, min, max) {
  return el('div', { class: 'row sb' }, el('span', { textContent: label }), el('span', { class: 'row' },
    btn('−', () => { set(Math.max(min, get() - 1)); renderPanel(); }), btn('+', () => { set(Math.min(max, get() + 1)); renderPanel(); })));
}
const oSet = (k) => (v) => { S.overlay[k] = v; save(); redraw(); renderPanel(); };

const TABS = { image: 'Image', overlay: 'Overlay', measure: 'Measure', capture: 'Capture', compare: 'Compare' };

function renderPanel() {
  $('tabs').replaceChildren(...Object.entries(TABS).map(([id, t]) => el('button', { textContent: t, class: S.tab === id ? 'on' : '', onclick: () => { S.tab = id; renderPanel(); } })));
  const s = S.settings, p = [];
  if (S.tab === 'image') {
    const m = MODES.find((x) => x.id === S.modeID) || MODES[0];
    p.push(el('div', { class: 'row sb' }, el('div', {}, el('b', { textContent: m.name }), note(m.blurb)), btn('Reset', doResetLook, { title: 'Reset all adjustments and the effect' })));
    p.push(sec('Effect', select(EFFECTS, () => s.effect, (v) => { setSetting('effect', v); renderPanel(); }),
      s.effect === 'threshold' && sSlider('Threshold', 'threshold', 0.02, 0.98, 0.5)));
    p.push(sec('Light', sSlider('Exposure', 'exposure', -3, 3), sSlider('Brightness', 'brightness', -0.5, 0.5),
      sSlider('Contrast', 'contrast', 0.25, 3, 1), sSlider('Gamma', 'gamma', 0.2, 3, 1),
      sSlider('Glare (highlights)', 'highlights', 0, 1, 1), sSlider('Shadows', 'shadows', -1, 1)));
    p.push(sec('Colour', el('div', { class: 'row' }, btn('Auto white balance', autoWhiteBalance, { title: 'Point at something white or grey, then click. Corrects the tint of the LED ring.' }), btn('Reset', resetWhiteBalance)),
      sSlider('Temperature', 'temperature', -100, 100, 0, 0), sSlider('Tint', 'tint', -100, 100, 0, 0),
      sSlider('Saturation', 'saturation', 0, 3, 1), sSlider('Vibrance', 'vibrance', -1, 1), sSlider('Hue', 'hue', -180, 180, 0, 0, '°')));
    p.push(sec('Detail', sSlider('Sharpen', 'sharpen', 0, 3), sSlider('Clarity (local contrast)', 'clarity', 0, 2), sSlider('Noise reduction', 'noiseReduction', 0, 1),
      stepper(`Frame averaging: ${s.frameAveraging === 1 ? 'Off' : s.frameAveraging + ' frames'}`, () => s.frameAveraging, (v) => setSetting('frameAveraging', v), 1, 16)));
    p.push(sec('Geometry', sSlider('Straighten', 'straighten', -45, 45, 0, 1, '°')));
    p.push(sec('Flat-field correction', note('Evens out uneven lighting and hides dust on the lens. View an empty, evenly lit background, slightly out of focus, then capture.'),
      el('div', { class: 'row' }, btn(pipe.hasFlat ? 'Recapture' : 'Capture flat field', captureFlat), pipe.hasFlat && btn('Clear', clearFlat)),
      pipe.hasFlat && check('Apply correction', () => s.useFlatField, (v) => setSetting('useFlatField', v))));
  } else if (S.tab === 'overlay') {
    const o = S.overlay;
    p.push(sec('Viewing aids',
      check('Focus peaking', () => S.peaking, (v) => { S.peaking = v; redraw(); }, 'Highlights the sharpest edges in red so you can see what is in focus'),
      check('Histogram', () => S.showHist, (v) => { S.showHist = v; save(); renderBadges(); }),
      host.canAlwaysOnTop && check('Keep window on top', () => S.alwaysOnTop, (v) => { S.alwaysOnTop = v; host.setAlwaysOnTop(v); }, 'Handy when soldering or working alongside a datasheet')));
    p.push(sec('Guides', check('Crosshair with ticks', () => o.crosshair, oSet('crosshair')), check('Grid', () => o.grid, oSet('grid')),
      o.grid && stepper(`Columns: ${o.gridDivisions}`, () => o.gridDivisions, oSet('gridDivisions'), 2, 40),
      check('Concentric circles', () => o.circles, oSet('circles'), 'For centring coins, lenses, vias and other round subjects'),
      o.circles && stepper(`Rings: ${o.circleCount}`, () => o.circleCount, oSet('circleCount'), 1, 12),
      check('Scale bar', () => o.scaleBar, oSet('scaleBar')),
      o.scaleBar && !measureScale().calibrated && note('The scale bar appears once you calibrate (Measure tab).')));
    p.push(sec('Appearance', check('Show measurement labels', () => o.showLabels, oSet('showLabels')),
      el('div', { class: 'row sb' }, 'Colour', select(PALETTE.map((c, i) => [i, c[0]]), () => o.colorIndex, (v) => oSet('colorIndex')(parseInt(v, 10)))),
      slider('Line width', () => o.lineWidth, (v) => { o.lineWidth = v; save(); redraw(); }, 0.5, 5, 1.5, 1)));
  } else if (S.tab === 'measure') {
    const sc = measureScale(), cal = S.calibrations.find((c) => c.id === S.activeCal);
    p.push(sec('Calibration',
      select([['', 'None (pixels)'], ...S.calibrations.map((c) => [c.id, c.name])], () => S.activeCal || '', (v) => { S.activeCal = v || null; save(); renderPanel(); updateStatus(); redraw(); }),
      cal && el('div', { class: 'row sb' }, el('span', { class: 'row' }, 'Units', select(Object.keys(UNITS).map((u) => [u, u]), () => cal.unit, (v) => { cal.unit = v; save(); renderPanel(); redraw(); })),
        btn('Delete', () => { S.calibrations = S.calibrations.filter((c) => c.id !== cal.id); S.activeCal = null; save(); renderPanel(); updateStatus(); redraw(); }, { title: 'Delete this calibration profile' })),
      btn('New calibration…', () => setTool('calibrate'), { title: 'Then drag a line along a known length, such as the marks on a ruler' }),
      S.tool === 'calibrate' && note('Drag a line across a known distance in the image.')));
    const counts = [0, 0, 0, 0];
    for (const a of S.annotations) if (a.kind === 'marker') counts[a.group % 4]++;
    p.push(sec('Counting', seg(GROUP_NAMES.map((n, i) => [i, n]), () => S.markerGroup, (v) => { S.markerGroup = v; }),
      el('div', { class: 'row' }, counts.map((n, i) => el('span', {}, el('span', { class: 'dot', style: `background:${GROUP_COLORS[i]}` }), `${GROUP_NAMES[i]}: ${n}`))),
      note('Pick the count tool, then click each cell, part or defect.')));
    const items = S.annotations.filter((a) => a.kind !== 'marker');
    p.push(sec(`Measurements (${items.length})`,
      !items.length && note('Choose a tool on the left and draw on the image.'),
      items.map((a) => el('div', { class: 'meas' }, el('div', {}, el('small', { textContent: typeName(a) }), summary(a, sc)),
        btn('✕', () => { S.annotations = S.annotations.filter((x) => x.id !== a.id); renderPanel(); redraw(); }))),
      el('div', { class: 'row' }, btn('Export CSV…', exportCSV, { disabled: !S.annotations.length }),
        btn('Clear all', () => { S.annotations = []; renderPanel(); redraw(); }, { disabled: !S.annotations.length }))));
  } else if (S.tab === 'capture') {
    const busy = S.recording || S.lapse;
    p.push(sec('Save to', el('div', { class: 'path', textContent: S.folder }),
      el('div', { class: 'row' }, host.canChooseFolder && btn('Choose…', async () => { const f = await host.chooseFolder(); if (f) { S.folder = f; renderPanel(); } }),
        host.kind !== 'browser' && btn('Open folder', () => host.openFolder()))));
    p.push(sec('Stills', seg([['png', 'PNG'], ['jpeg', 'JPEG'], ['tiff', 'TIFF']], () => S.stillFormat, (v) => { S.stillFormat = v; save(); }),
      check('Include overlays and measurements', () => S.burn, (v) => { S.burn = v; save(); }, 'Draws the scale bar, guides and measurements into saved stills'),
      el('div', { class: 'row' }, btn('Save still', () => saveStill()), btn('Copy', copyStill))));
    p.push(sec('Video', el('div', { class: 'row sb' }, 'Codec', select([['h264', 'H.264 (compatible)'], ['vp9', 'VP9']], () => S.codec, (v) => { S.codec = v; save(); }, { disabled: busy })),
      btn(S.recording ? 'Stop recording' : 'Start recording', toggleRecording, { disabled: S.lapse }),
      note('Video is recorded as MP4 with the filters, flips and rotation you see. If the chosen codec has no encoder on this system the other one is used. Guides and measurements are not drawn into video.')));
    p.push(sec('Time-lapse', slider('Interval (seconds)', () => S.lapseInterval, (v) => { S.lapseInterval = v; save(); }, 0.5, 120, 2, 1),
      seg([[true, 'Video'], [false, 'Image sequence']], () => S.lapseVideo, (v) => { if (!busy) { S.lapseVideo = v; save(); } }),
      btn(S.lapse ? 'Stop time-lapse' : 'Start time-lapse', toggleLapse, { disabled: S.recording }),
      note('For crystal growth, drying, germination, corrosion and other slow changes. Video plays back at 30 fps.')));
  } else {
    p.push(sec('Reference image', note('Compare the live view with a stored image: a known-good board, the other side of a coin, or the same specimen earlier.'),
      el('div', { class: 'row' }, btn('Use current frame', () => { if (pipe.useCurrentAsReference()) { S.hasRef = true; if (S.compare === 'off') S.compare = 'blend'; toast('Reference frame stored'); renderAll(); redraw(); } else toast('No image'); }),
        btn('Load image…', () => $('refInput').click())),
      S.hasRef && btn('Remove reference', () => { pipe.setReference(null); S.hasRef = false; S.compare = 'off'; renderAll(); redraw(); })));
    if (S.hasRef) {
      const lbl = { blend: 'Reference opacity', split: 'Split position', difference: 'Difference gain' }[S.compare];
      p.push(sec('Mode', seg([['off', 'Off'], ['blend', 'Blend'], ['split', 'Split'], ['difference', 'Difference']], () => S.compare, (v) => { S.compare = v; renderBadges(); redraw(); }),
        lbl && slider(lbl, () => S.compareAmount, (v) => { S.compareAmount = v; redraw(); }, 0, 1, 0.5),
        note('Difference shows black where the two images match and lights up anything that changed or is missing. Comparison is a viewing aid and is not saved into stills or video.')));
    }
  }
  const panel = $('panel'), top = panel.scrollTop;
  panel.replaceChildren(...p.filter(Boolean));
  panel.scrollTop = top;
}

function renderAll() { renderTop(); renderTools(); renderPanel(); renderBadges(); renderPlaceholder(); renderPoly(); updateStatus(); }

// Static controls
$('cameraSel').onchange = (e) => selectCamera(e.target.value || null);
$('resSel').onchange = (e) => selectCamera(S.cameraId, e.target.value.split('x').map(Number));
$('modeSel').onchange = (e) => applyMode(e.target.value);
$('flipH').onclick = () => { setSetting('flipH', !S.settings.flipH); renderTop(); };
$('flipV').onclick = () => { setSetting('flipV', !S.settings.flipV); renderTop(); };
$('rotL').onclick = () => rotate(-1);
$('rotR').onclick = () => rotate(1);
$('zoomIn').onclick = () => zoomBy(1.5);
$('zoomOut').onclick = () => zoomBy(1 / 1.5);
$('zoomFit').onclick = zoomFit;
$('freeze').onclick = () => setFrozen(!S.frozen);
$('still').onclick = () => saveStill();
$('record').onclick = toggleRecording;
$('lapse').onclick = toggleLapse;
$('openImg').onclick = () => $('fileInput').click();
$('inspToggle').onclick = () => { S.showInspector = !S.showInspector; renderTop(); };
$('polyFinish').onclick = () => finishPolygon(false);
$('polyCancel').onclick = cancelDraft;
$('toast').onclick = () => host.reveal(S.lastSaved);
$('focusBar').onclick = () => { S.focusPeak = S.focus; drawFocus(); };
$('fileInput').onchange = (e) => { const f = e.target.files[0]; e.target.value = ''; if (f) openBlob(f, f.name); };
$('refInput').onchange = async (e) => {
  const f = e.target.files[0]; e.target.value = '';
  if (!f) return;
  try { pipe.setReference(await createImageBitmap(f)); S.hasRef = true; if (S.compare === 'off') S.compare = 'blend'; renderAll(); redraw(); } catch { toast('Could not open image'); }
};
$('calDlg').addEventListener('close', () => {
  if ($('calDlg').returnValue !== 'ok') return;
  const length = parseFloat($('calLen').value.replace(',', '.')), unit = $('calUnit').value;
  if (!(length > 0) || !(pendingCalPx > 0)) { toast('Enter a length greater than zero'); return; }
  addCalibration($('calName').value, length, unit, pendingCalPx);
});
$('textDlg').addEventListener('close', () => {
  const t = $('textVal').value.trim();
  if ($('textDlg').returnValue === 'ok' && t && pendingTextPt) commit({ id: uid(), kind: 'text', points: [pendingTextPt], text: t, group: 0 });
  pendingTextPt = null;
});

function addCalibration(name, length, unit, px) {
  const c = { id: uid(), name: name.trim() || `Calibration ${S.calibrations.length + 1}`,
    micronsPerPixel: length * UNITS[unit] / px, refDimension: Math.max(S.iw, S.ih), unit };
  S.calibrations.push(c); S.activeCal = c.id;
  save(); setTool('line');
  toast(`Calibrated: 1 px = ${formatNumber(c.micronsPerPixel)} µm`);
}

new ResizeObserver(() => {
  const r = viewer.getBoundingClientRect();
  viewW = Math.max(1, r.width); viewH = Math.max(1, r.height); dpr = window.devicePixelRatio || 1;
  for (const c of [glCanvas, ov]) { c.width = Math.round(viewW * dpr); c.height = Math.round(viewH * dpr); }
  redraw();
}).observe(viewer);

navigator.mediaDevices?.addEventListener?.('devicechange', async () => {
  await refreshCameras();
  if (S.source === null && !S.fileName && (S.message === 'Camera disconnected' || S.message === null)) {
    const cam = preferredCamera();
    if (cam && cam.id) selectCamera(cam.id);
  }
});

// ---------------------------------------------------------------- boot

async function boot() {
  load();
  try { pipe = new Pipeline(glCanvas); } catch (e) {
    S.message = e.message; $('placeholder').hidden = false; $('phTitle').textContent = e.message; $('phText').textContent = '';
    return;
  }
  S.folder = await host.folderLabel();
  if (window.matchMedia('(max-width: 760px)').matches) S.showInspector = false;
  renderAll();
  requestAnimationFrame(loop);

  const api = { S, pipe, host, rec, MODES, EFFECTS, openBitmap, testPattern, applyMode, doResetLook, setSetting, setFrozen, addCalibration,
    captureFlat, clearFlat, autoWhiteBalance, saveStill, toggleRecording, toggleLapse, zoomBy, renderAll, redraw, touch,
    setTool, toolDown, toolMove, toolUp, geometry, selectCamera, startup };
  window.mscope = api;
  const a = host.args || {};
  if (a.selftest) { (await import('./selftest.js')).run(api); return; }
  if (a.openData) { await openBlob(new Blob([a.openData]), a.openName || 'image'); return; }
  if (a.open === 'pattern') { await openBitmap(await createImageBitmap(testPattern()), 'test pattern'); return; }
  startup();
}
boot();
