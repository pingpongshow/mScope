// Settings, subject modes, units, measurement maths and view geometry.
// Mirrors Sources/mScope/Models.swift so every platform behaves the same.

export const EFFECTS = [
  ['none', 'None'], ['grayscale', 'Grayscale'], ['invert', 'Invert (negative)'], ['edges', 'Edge detect'],
  ['emboss', 'Emboss / relief'], ['threshold', 'Threshold (B/W)'], ['heat', 'False colour (heat)'],
  ['red', 'Red channel'], ['green', 'Green channel'], ['blue', 'Blue channel'],
];

export function defaultSettings() {
  return {
    flipH: false, flipV: false, rotation: 0, straighten: 0,
    exposure: 0, brightness: 0, contrast: 1, gamma: 1, saturation: 1, vibrance: 0, hue: 0,
    temperature: 0, tint: 0, highlights: 1, shadows: 0, wbGains: [1, 1, 1],
    sharpen: 0, clarity: 0, noiseReduction: 0, frameAveraging: 1,
    effect: 'none', threshold: 0.5, useFlatField: false,
  };
}

/** Resets tone/detail/effect, keeping geometry, white balance and flat field. */
export function resetLook(s) {
  const d = defaultSettings();
  for (const k of ['flipH', 'flipV', 'rotation', 'straighten', 'wbGains', 'useFlatField']) d[k] = s[k];
  return d;
}

export const MODES = [
  { id: 'general', name: 'General', blurb: 'Neutral image, no processing.', set: {} },
  { id: 'electronics', name: 'Electronics / PCB', blurb: 'Crisp traces and markings, tamed solder glare.',
    set: { sharpen: 1.0, clarity: 0.6, contrast: 1.1, highlights: 0.55, shadows: 0.25 } },
  { id: 'solder', name: 'Solder joint inspection', blurb: 'Strong glare control and local contrast for joints.',
    set: { highlights: 0.3, shadows: 0.4, clarity: 1.0, sharpen: 0.6, saturation: 0.8 } },
  { id: 'bio', name: 'Biological (brightfield)', blurb: 'Stain colours boosted, gentle noise reduction.',
    set: { vibrance: 0.5, contrast: 1.15, gamma: 0.9, noiseReduction: 0.25, frameAveraging: 2 } },
  { id: 'bio-contrast', name: 'Biological (low contrast)', blurb: 'Pulls out faint, unstained detail.',
    set: { contrast: 1.6, clarity: 1.2, saturation: 0.6, frameAveraging: 4 } },
  { id: 'coins', name: 'Coins & medals', blurb: 'Surface detail and lustre without blown highlights.',
    set: { highlights: 0.5, clarity: 0.9, sharpen: 0.8, contrast: 1.1, shadows: 0.15 } },
  { id: 'relief', name: 'Relief (mint marks, die wear)', blurb: 'Embossed monochrome view that exaggerates surface height.',
    set: { effect: 'emboss', contrast: 1.2 } },
  { id: 'gems', name: 'Minerals & gems', blurb: 'Rich colour with controlled sparkle.',
    set: { vibrance: 0.6, saturation: 1.15, highlights: 0.6, sharpen: 0.5 } },
  { id: 'print', name: 'Documents, print & stamps', blurb: 'High contrast for ink, paper fibres and halftone dots.',
    set: { contrast: 1.4, sharpen: 1.2, saturation: 0.9 } },
  { id: 'textile', name: 'Fibres & textiles', blurb: 'Fine thread and weave detail.',
    set: { clarity: 1.0, sharpen: 1.0, shadows: 0.3 } },
  { id: 'lowlight', name: 'Low light', blurb: 'Brightens and averages frames to cut noise (hold still).',
    set: { exposure: 1.0, shadows: 0.4, noiseReduction: 0.5, frameAveraging: 8 } },
];

export function defaultOverlay() {
  return { crosshair: false, grid: false, gridDivisions: 8, circles: false, circleCount: 4,
    scaleBar: true, showLabels: true, colorIndex: 0, lineWidth: 1.5 };
}

export const PALETTE = [
  ['Yellow', '#ffe61a'], ['Green', '#33ff4d'], ['Cyan', '#33e6ff'], ['Magenta', '#ff4de6'],
  ['Red', '#ff4033'], ['White', '#ffffff'], ['Black', '#000000'],
];

export const GROUP_NAMES = ['A', 'B', 'C', 'D'];
export const GROUP_COLORS = ['#ff4d40', '#40bfff', '#4dff66', '#ffcc33'];

export const UNITS = { 'µm': 1, 'mm': 1000, 'mil': 25.4, 'in': 25400 };
const isMetric = (u) => u === 'µm' || u === 'mm';

export function formatNumber(x) {
  const a = Math.abs(x);
  if (a >= 1000) return x.toFixed(0);
  if (a >= 100) return x.toFixed(1);
  if (a >= 10) return x.toFixed(2);
  return x.toFixed(3);
}

/** Converts pixel measurements into display values for the active calibration. */
export class MeasureScale {
  constructor(micronsPerPixel = null, unit = 'mm') { this.mpp = micronsPerPixel; this.unit = unit; }
  get calibrated() { return this.mpp != null; }
  lengthValue(px) {
    if (this.mpp == null) return [px, 'px'];
    const um = px * this.mpp;
    if (isMetric(this.unit)) return um < 1000 ? [um, 'µm'] : [um / 1000, 'mm'];
    const mil = um / 25.4;
    return mil < 1000 ? [mil, 'mil'] : [mil / 1000, 'in'];
  }
  length(px) { const [v, u] = this.lengthValue(px); return `${formatNumber(v)} ${u}`; }
  areaValue(px2) {
    if (this.mpp == null) return [px2, 'px²'];
    const um2 = px2 * this.mpp * this.mpp;
    if (isMetric(this.unit)) return um2 < 1e5 ? [um2, 'µm²'] : [um2 / 1e6, 'mm²'];
    const mil2 = um2 / (25.4 * 25.4);
    return mil2 < 1e5 ? [mil2, 'mil²'] : [mil2 / 1e6, 'in²'];
  }
  area(px2) { const [v, u] = this.areaValue(px2); return `${formatNumber(v)} ${u}`; }
  get metric() { return isMetric(this.unit); }
}

// Annotations: { id, kind: line|angle|circle|rect|polygon|marker|text, points: [[x,y]...], text, group }
export const dist = (a, b) => Math.hypot(a[0] - b[0], a[1] - b[1]);

export function pixelLength(a) {
  const p = a.points;
  switch (a.kind) {
    case 'line': return p.length >= 2 ? dist(p[0], p[1]) : 0;
    case 'circle': return p.length >= 2 ? 2 * dist(p[0], p[1]) : 0;
    case 'rect': return p.length >= 2 ? 2 * (Math.abs(p[0][0] - p[1][0]) + Math.abs(p[0][1] - p[1][1])) : 0;
    case 'polygon': {
      if (p.length < 2) return 0;
      let s = 0;
      for (let i = 0; i < p.length; i++) s += dist(p[i], p[(i + 1) % p.length]);
      return s;
    }
    default: return 0;
  }
}

export function pixelArea(a) {
  const p = a.points;
  switch (a.kind) {
    case 'circle': { if (p.length < 2) return 0; const r = dist(p[0], p[1]); return Math.PI * r * r; }
    case 'rect': return p.length >= 2 ? Math.abs(p[0][0] - p[1][0]) * Math.abs(p[0][1] - p[1][1]) : 0;
    case 'polygon': {
      if (p.length < 3) return 0;
      let s = 0;
      for (let i = 0; i < p.length; i++) { const a1 = p[i], b = p[(i + 1) % p.length]; s += a1[0] * b[1] - b[0] * a1[1]; }
      return Math.abs(s) / 2;
    }
    default: return 0;
  }
}

export function angleDegrees(a) {
  const p = a.points;
  if (a.kind !== 'angle' || p.length < 3) return 0;
  const a1 = Math.atan2(p[0][1] - p[1][1], p[0][0] - p[1][0]);
  const a2 = Math.atan2(p[2][1] - p[1][1], p[2][0] - p[1][0]);
  let d = Math.abs(a1 - a2) * 180 / Math.PI;
  if (d > 180) d = 360 - d;
  return d;
}

export function typeName(a) {
  return { line: 'Distance', angle: 'Angle', circle: 'Circle', rect: 'Rectangle', polygon: 'Polygon',
    marker: `Count ${GROUP_NAMES[a.group % 4]}`, text: 'Note' }[a.kind];
}

export function summary(a, scale) {
  const p = a.points;
  switch (a.kind) {
    case 'line': return scale.length(pixelLength(a));
    case 'angle': return `${angleDegrees(a).toFixed(1)}°`;
    case 'circle': return `⌀ ${scale.length(pixelLength(a))}  A ${scale.area(pixelArea(a))}`;
    case 'rect': {
      if (p.length < 2) return '';
      return `${scale.length(Math.abs(p[0][0] - p[1][0]))} × ${scale.length(Math.abs(p[0][1] - p[1][1]))}  A ${scale.area(pixelArea(a))}`;
    }
    case 'polygon': return `A ${scale.area(pixelArea(a))}  P ${scale.length(pixelLength(a))}`;
    case 'text': return a.text || '';
    default: return '';
  }
}

export const TOOLS = [
  ['pan', 'pan', 'Pan (drag) — scroll or pinch to zoom'],
  ['line', 'line', 'Measure distance — drag from point to point'],
  ['angle', 'angle', 'Measure angle — click three points (the second is the vertex)'],
  ['circle', 'circle', 'Measure circle — drag from centre to edge'],
  ['rect', 'rect', 'Measure rectangle — drag corner to corner'],
  ['polygon', 'polygon', 'Measure area — click points, double-click (or Finish) to close'],
  ['marker', 'marker', 'Count — click to drop numbered markers'],
  ['text', 'text', 'Add a text note'],
  ['calibrate', 'calibrate', 'Calibrate — drag along a known length (ruler or stage micrometer)'],
];

/** Maps between image pixels (origin top-left) and view coordinates (origin top-left). */
export class ViewGeometry {
  constructor(iw, ih, vw, vh, zoom, cx, cy) { Object.assign(this, { iw, ih, vw, vh, zoom, rcx: cx, rcy: cy }); }
  get fitScale() { return (this.iw > 0 && this.ih > 0) ? Math.min(this.vw / this.iw, this.vh / this.ih) : 1; }
  get scale() { return Math.max(this.fitScale * this.zoom, 0.0001); }
  get center() {
    const s = this.scale;
    const clamp = (c, image, view) => {
      const half = view / 2 / s;
      if (image <= half * 2) return image / 2;
      return Math.min(Math.max(c, half), image - half);
    };
    return [clamp(this.rcx, this.iw, this.vw), clamp(this.rcy, this.ih, this.vh)];
  }
  imageToView(p) { const c = this.center, s = this.scale; return [(p[0] - c[0]) * s + this.vw / 2, (p[1] - c[1]) * s + this.vh / 2]; }
  viewToImage(p) { const c = this.center, s = this.scale; return [(p[0] - this.vw / 2) / s + c[0], (p[1] - this.vh / 2) / s + c[1]]; }
}

export function niceLength(target) {
  if (!(target > 0)) return 1;
  const p = Math.pow(10, Math.floor(Math.log10(target)));
  const f = target / p;
  return (f >= 5 ? 5 : f >= 2 ? 2 : 1) * p;
}

// Icons are inline SVG paths (24×24, stroked) so they render identically without any icon or emoji font.
export const ICONS = {
  pan: 'M12 3v18M3 12h18M12 3l-3 3M12 3l3 3M12 21l-3-3M12 21l3-3M3 12l3-3M3 12l3 3M21 12l-3-3M21 12l-3 3',
  line: 'M4 17L17 4l3 3L7 20zM8 13l2 2M11 10l2 2M14 7l2 2',
  angle: 'M20 19H4L15 5M10.5 19a7 7 0 0 0-2-5',
  circle: 'M12 4a8 8 0 1 0 0 16a8 8 0 1 0 0-16',
  rect: 'M4 7h16v10H4z',
  polygon: 'M12 3l9 7-3.5 10h-11L3 10z',
  marker: 'M12 4a8 8 0 1 0 0 16a8 8 0 1 0 0-16M12 10.5a1.5 1.5 0 1 0 0 3a1.5 1.5 0 1 0 0-3',
  text: 'M5 7V4h14v3M12 4v16M9 20h6',
  calibrate: 'M12 2v6M12 16v6M2 12h6M16 12h6M12 7a5 5 0 1 0 0 10a5 5 0 1 0 0-10',
  undo: 'M8 5L3 10l5 5M3 10h11a5.5 5.5 0 0 1 0 11h-3',
  trash: 'M4 7h16M9 7V4h6v3M6 7l1 13h10l1-13M10 11v6M14 11v6',
  flipH: 'M12 3v18M9 7l-6 5 6 5zM15 7l6 5-6 5z',
  flipV: 'M3 12h18M7 9l5-6 5 6zM7 15l5 6 5-6z',
  rotL: 'M4 5v5h5M4.5 10a8 8 0 1 1 1 6',
  rotR: 'M20 5v5h-5M19.5 10a8 8 0 1 0-1 6',
  panel: 'M3 5h18v14H3zM15 5v14',
};
