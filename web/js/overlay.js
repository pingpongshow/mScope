// Guides, measurements and scale bar, drawn with Canvas 2D for both the live view and exported stills.
import { PALETTE, GROUP_COLORS, summary, niceLength } from './models.js';

/**
 * scene: { iw, ih, options, annotations, draft, scale }
 * toCanvas: maps image pixels to canvas coordinates; pxScale: canvas units per image pixel;
 * ui: multiplier for line widths and fonts.
 */
export function drawOverlay(ctx, scene, cw, ch, toCanvas, pxScale, ui) {
  const o = scene.options, w = scene.iw, h = scene.ih;
  if (!(w > 0 && h > 0)) return;
  const color = PALETTE[Math.min(Math.max(o.colorIndex, 0), PALETTE.length - 1)][1];
  const lw = o.lineWidth * ui;
  const c = [w / 2, h / 2];
  ctx.save();
  ctx.lineCap = 'round'; ctx.lineJoin = 'round';
  ctx.shadowColor = 'rgba(0,0,0,0.9)'; ctx.shadowBlur = 2 * ui;
  const line = (a, b) => { ctx.beginPath(); ctx.moveTo(a[0], a[1]); ctx.lineTo(b[0], b[1]); ctx.stroke(); };

  ctx.strokeStyle = color; ctx.globalAlpha = 0.75; ctx.lineWidth = Math.max(lw * 0.7, 0.5);
  if (o.grid) {
    const step = w / Math.max(o.gridDivisions, 2);
    for (let x = step; x < w - 0.5; x += step) line(toCanvas([x, 0]), toCanvas([x, h]));
    let y = h / 2 - Math.floor(h / 2 / step) * step;
    if (y < 0.5) y += step;
    for (; y < h - 0.5; y += step) line(toCanvas([0, y]), toCanvas([w, y]));
  }
  if (o.circles) {
    const n = Math.max(o.circleCount, 1), maxR = Math.min(w, h) / 2, p = toCanvas(c);
    for (let i = 1; i <= n; i++) { ctx.beginPath(); ctx.arc(p[0], p[1], maxR * i / n * pxScale, 0, Math.PI * 2); ctx.stroke(); }
  }
  if (o.crosshair) {
    ctx.lineWidth = lw;
    line(toCanvas([0, c[1]]), toCanvas([w, c[1]]));
    line(toCanvas([c[0], 0]), toCanvas([c[0], h]));
    const step = w / 20, tick = 4 * ui, pc = toCanvas(c);
    for (let i = 1; i * step < w / 2; i++) {
      const d = i * step * pxScale, t = i % 5 === 0 ? tick * 2 : tick;
      for (const sx of [-1, 1]) {
        line([pc[0] + sx * d, pc[1] - t], [pc[0] + sx * d, pc[1] + t]);
        if (d < h / 2 * pxScale) line([pc[0] - t, pc[1] + sx * d], [pc[0] + t, pc[1] + sx * d]);
      }
    }
  }
  ctx.globalAlpha = 1;

  const counters = {};
  for (const a of scene.annotations) drawAnnotation(ctx, a, scene, toCanvas, ui, color, lw, counters, false);
  if (scene.draft) drawAnnotation(ctx, scene.draft, scene, toCanvas, ui, color, lw, counters, true);
  if (o.scaleBar && scene.scale.calibrated) drawScaleBar(ctx, scene, cw, ch, pxScale, ui);
  ctx.restore();
}

function text(ctx, s, x, y, ui, color, boxed) {
  ctx.save();
  ctx.font = `600 ${12 * ui}px -apple-system, "Segoe UI", Roboto, sans-serif`;
  ctx.textBaseline = 'top';
  const m = ctx.measureText(s), th = 14 * ui;
  if (boxed) {
    ctx.shadowColor = 'transparent';
    ctx.fillStyle = 'rgba(0,0,0,0.6)';
    ctx.beginPath(); ctx.roundRect(x - 4 * ui, y - 2 * ui, m.width + 8 * ui, th + 4 * ui, 4 * ui); ctx.fill();
  }
  ctx.fillStyle = color;
  ctx.fillText(s, x, y);
  ctx.restore();
}

function drawAnnotation(ctx, a, scene, toCanvas, ui, color, lw, counters, isDraft) {
  const pts = a.points.map(toCanvas);
  if (!pts.length) return;
  ctx.strokeStyle = color; ctx.fillStyle = color; ctx.lineWidth = lw;
  ctx.setLineDash(isDraft ? [5 * ui, 4 * ui] : []);
  const hr = 2.5 * ui, labels = scene.options.showLabels;
  const dot = (p, r) => { ctx.beginPath(); ctx.arc(p[0], p[1], r, 0, Math.PI * 2); ctx.fill(); };
  const seg = (p, q) => { ctx.beginPath(); ctx.moveTo(p[0], p[1]); ctx.lineTo(q[0], q[1]); ctx.stroke(); };
  let label = labels ? summary(a, scene.scale) : null;
  let at = pts[0];

  switch (a.kind) {
    case 'line': {
      if (pts.length < 2) break;
      seg(pts[0], pts[1]);
      const dx = pts[1][0] - pts[0][0], dy = pts[1][1] - pts[0][1], len = Math.max(Math.hypot(dx, dy), 0.001);
      const nx = -dy / len * 5 * ui, ny = dx / len * 5 * ui;
      for (const p of pts.slice(0, 2)) seg([p[0] - nx, p[1] - ny], [p[0] + nx, p[1] + ny]);
      at = [(pts[0][0] + pts[1][0]) / 2, (pts[0][1] + pts[1][1]) / 2];
      break;
    }
    case 'angle': {
      if (pts.length < 2) break;
      seg(pts[0], pts[1]);
      if (pts.length >= 3) {
        seg(pts[1], pts[2]);
        const a1 = Math.atan2(pts[0][1] - pts[1][1], pts[0][0] - pts[1][0]);
        const a2 = Math.atan2(pts[2][1] - pts[1][1], pts[2][0] - pts[1][0]);
        let d = a2 - a1;
        while (d > Math.PI) d -= 2 * Math.PI;
        while (d < -Math.PI) d += 2 * Math.PI;
        ctx.beginPath(); ctx.arc(pts[1][0], pts[1][1], 18 * ui, a1, a1 + d, d < 0); ctx.stroke();
      } else label = null;
      pts.forEach((p) => dot(p, hr));
      at = pts[1];
      break;
    }
    case 'circle': {
      if (pts.length < 2) break;
      const r = Math.hypot(pts[1][0] - pts[0][0], pts[1][1] - pts[0][1]);
      ctx.beginPath(); ctx.arc(pts[0][0], pts[0][1], r, 0, Math.PI * 2); ctx.stroke();
      dot(pts[0], hr);
      at = [pts[0][0], pts[0][1] - r];
      break;
    }
    case 'rect': {
      if (pts.length < 2) break;
      const x = Math.min(pts[0][0], pts[1][0]), y = Math.min(pts[0][1], pts[1][1]);
      const rw = Math.abs(pts[0][0] - pts[1][0]), rh = Math.abs(pts[0][1] - pts[1][1]);
      ctx.strokeRect(x, y, rw, rh);
      at = [x + rw / 2, y];
      break;
    }
    case 'polygon': {
      if (pts.length < 2) break;
      ctx.beginPath(); ctx.moveTo(pts[0][0], pts[0][1]);
      pts.slice(1).forEach((p) => ctx.lineTo(p[0], p[1]));
      if (!isDraft) ctx.closePath();
      ctx.stroke();
      pts.forEach((p) => dot(p, hr));
      if (isDraft) label = null;
      at = [pts.reduce((s, p) => s + p[0], 0) / pts.length, pts.reduce((s, p) => s + p[1], 0) / pts.length];
      break;
    }
    case 'marker': {
      const n = (counters[a.group] || 0) + 1;
      counters[a.group] = n;
      const col = GROUP_COLORS[a.group % GROUP_COLORS.length], r = 5 * ui;
      ctx.strokeStyle = col; ctx.fillStyle = col;
      ctx.beginPath(); ctx.arc(pts[0][0], pts[0][1], r, 0, Math.PI * 2); ctx.stroke();
      dot(pts[0], 1.5 * ui);
      if (labels) text(ctx, String(n), pts[0][0] + r + 2 * ui, pts[0][1] - r - 6 * ui, ui, col, false);
      ctx.setLineDash([]);
      return;
    }
    case 'text':
      text(ctx, a.text, pts[0][0], pts[0][1], ui, color, true);
      ctx.setLineDash([]);
      return;
  }
  ctx.setLineDash([]);
  if (label) text(ctx, label, at[0] + 6 * ui, at[1] - 20 * ui, ui, color, true);
}

function drawScaleBar(ctx, scene, cw, ch, pxScale, ui) {
  const mpp = scene.scale.mpp;
  if (!(mpp > 0 && pxScale > 0)) return;
  const metric = scene.scale.metric;
  const unitsPerCanvasPx = mpp / pxScale / (metric ? 1 : 25.4);       // µm or mil per canvas pixel
  const nice = niceLength(cw * 0.18 * unitsPerCanvasPx);
  const barLen = nice / unitsPerCanvasPx;
  const trim = (v) => (v === Math.round(v) ? v.toFixed(0) : String(+v.toPrecision(6)));
  const label = metric ? (nice >= 1000 ? `${trim(nice / 1000)} mm` : `${trim(nice)} µm`)
    : (nice >= 1000 ? `${trim(nice / 1000)} in` : `${trim(nice)} mil`);
  const margin = 16 * ui, barH = 5 * ui, x1 = cw - margin, x0 = x1 - barLen, y = ch - margin - barH;
  ctx.save();
  ctx.shadowColor = 'transparent';
  ctx.font = `700 ${12 * ui}px -apple-system, "Segoe UI", Roboto, sans-serif`;
  ctx.textBaseline = 'top';
  const tw = ctx.measureText(label).width, th = 14 * ui;
  ctx.fillStyle = 'rgba(0,0,0,0.55)';
  ctx.beginPath();
  ctx.roundRect(Math.min(x0, x1 - tw) - 8 * ui, y - th - 8 * ui, Math.max(barLen, tw) + 16 * ui, th + barH + 16 * ui, 5 * ui);
  ctx.fill();
  ctx.fillStyle = '#fff';
  ctx.fillRect(x0, y, barLen, barH);
  ctx.fillText(label, x0 + (barLen - tw) / 2, y - th - 3 * ui);
  ctx.restore();
}

/** Returns a canvas holding the RGBA frame with (optionally) the scene's overlays burned in. */
export function composeStill(frame, scene, burn) {
  const cv = document.createElement('canvas');
  cv.width = frame.width; cv.height = frame.height;
  const ctx = cv.getContext('2d');
  const image = new ImageData(new Uint8ClampedArray(frame.data.buffer, frame.data.byteOffset, frame.data.length), frame.width, frame.height);
  ctx.putImageData(image, 0, 0);
  if (burn) {
    // Overlays are drawn on their own layer and composited: on Android WebView, shadowed vector
    // drawing straight onto the pixel canvas discards the image outside the first shape's bounds.
    const layer = document.createElement('canvas');
    layer.width = cv.width; layer.height = cv.height;
    drawOverlay(layer.getContext('2d'), scene, cv.width, cv.height, (p) => p, 1, Math.max(1, Math.max(cv.width, cv.height) / 1100));
    ctx.drawImage(layer, 0, 0);
  }
  return cv;
}

/** Minimal uncompressed RGB TIFF encoder. */
export function encodeTIFF(canvas, description) {
  const w = canvas.width, h = canvas.height;
  const rgba = canvas.getContext('2d').getImageData(0, 0, w, h).data;
  const desc = new TextEncoder().encode((description || 'mScope') + '\0');
  const sw = new TextEncoder().encode('mScope\0');
  const nTags = 12, ifdSize = 2 + nTags * 12 + 4;
  const bitsOff = 8 + ifdSize, descOff = bitsOff + 6, swOff = descOff + desc.length + (desc.length & 1);
  const dataOff = swOff + sw.length + (sw.length & 1);
  const buf = new ArrayBuffer(dataOff + w * h * 3), dv = new DataView(buf), u8 = new Uint8Array(buf);
  dv.setUint16(0, 0x4949, false); dv.setUint16(2, 42, true); dv.setUint32(4, 8, true);
  let p = 8;
  dv.setUint16(p, nTags, true); p += 2;
  const tag = (id, type, count, value) => { dv.setUint16(p, id, true); dv.setUint16(p + 2, type, true); dv.setUint32(p + 4, count, true);
    if (type === 3 && count === 1) dv.setUint16(p + 8, value, true); else dv.setUint32(p + 8, value, true); p += 12; };
  tag(256, 4, 1, w); tag(257, 4, 1, h); tag(258, 3, 3, bitsOff); tag(259, 3, 1, 1); tag(262, 3, 1, 2);
  tag(270, 2, desc.length, descOff); tag(273, 4, 1, dataOff); tag(277, 3, 1, 3); tag(278, 4, 1, h);
  tag(279, 4, 1, w * h * 3); tag(284, 3, 1, 1); tag(305, 2, sw.length, swOff);
  dv.setUint32(p, 0, true);
  dv.setUint16(bitsOff, 8, true); dv.setUint16(bitsOff + 2, 8, true); dv.setUint16(bitsOff + 4, 8, true);
  u8.set(desc, descOff); u8.set(sw, swOff);
  for (let i = 0, j = dataOff; i < rgba.length; i += 4) { u8[j++] = rgba[i]; u8[j++] = rgba[i + 1]; u8[j++] = rgba[i + 2]; }
  return new Blob([buf], { type: 'image/tiff' });
}
