// WebGL2 image pipeline: source → frame averaging → tone → detail → effect + geometry → display.
// All textures are stored "y-down": texture row 0 is the top row of the image, so readPixels
// returns rows top-to-bottom and UV (0,0) is the image's top-left corner.

const VS = `#version 300 es
in vec2 aPos; out vec2 vUV;
void main(){ vUV = aPos*0.5+0.5; gl_Position = vec4(aPos,0.0,1.0); }`;

const HEAD = `#version 300 es
precision highp float; in vec2 vUV; out vec4 o;
const vec3 W = vec3(0.2126,0.7152,0.0722);
`;

const FS_COPY = HEAD + `uniform sampler2D uSrc; void main(){ o = vec4(texture(uSrc,vUV).rgb,1.0); }`;

const FS_ACCUM = HEAD + `uniform sampler2D uPrev, uSrc; uniform float uA;
void main(){ o = vec4(mix(texture(uPrev,vUV).rgb, texture(uSrc,vUV).rgb, uA),1.0); }`;

const FS_TONE = HEAD + `
uniform sampler2D uSrc, uFlat; uniform bool uUseFlat; uniform vec3 uFlatMean, uGain;
uniform float uHighlights,uShadows,uBrightness,uContrast,uSaturation,uGamma,uVibrance,uHue;
void main(){
  vec3 c = pow(max(texture(uSrc,vUV).rgb,0.0), vec3(2.2));            // to linear light
  if(uUseFlat){ vec3 f = pow(max(texture(uFlat,vUV).rgb, vec3(0.03)), vec3(2.2)); c = c / f * uFlatMean; }
  c = pow(max(c*uGain,0.0), vec3(1.0/2.2));                            // white balance + exposure, back to display
  float L = dot(c,W);
  c *= 1.0 - 0.55*(1.0-uHighlights)*smoothstep(0.35,1.0,L);
  float sh = uShadows*pow(1.0-clamp(L,0.0,1.0),3.0);
  c += c*sh*1.5 + sh*0.08;
  c = (c + uBrightness - 0.5)*uContrast + 0.5;
  L = dot(c,W); c = mix(vec3(L), c, uSaturation);
  c = pow(max(c,0.0), vec3(uGamma));
  if(uVibrance != 0.0){
    float sat = max(c.r,max(c.g,c.b)) - min(c.r,min(c.g,c.b));
    L = dot(c,W); c = mix(vec3(L), c, 1.0 + uVibrance*(1.0-sat));
  }
  if(uHue != 0.0){
    vec3 k = vec3(0.57735); float cs = cos(uHue), sn = sin(uHue);
    c = c*cs + cross(k,c)*sn + k*dot(k,c)*(1.0-cs);
  }
  o = vec4(clamp(c,0.0,1.0),1.0);
}`;

const FS_BLUR = HEAD + `uniform sampler2D uSrc; uniform vec2 uDir;
void main(){
  vec3 c = texture(uSrc,vUV).rgb*0.1964825;
  c += (texture(uSrc,vUV+uDir*1.4117647).rgb + texture(uSrc,vUV-uDir*1.4117647).rgb)*0.2969069;
  c += (texture(uSrc,vUV+uDir*3.2941176).rgb + texture(uSrc,vUV-uDir*3.2941176).rgb)*0.0944703;
  c += (texture(uSrc,vUV+uDir*5.1764706).rgb + texture(uSrc,vUV-uDir*5.1764706).rgb)*0.0103813;
  o = vec4(c,1.0);
}`;

const FS_DETAIL = HEAD + `uniform sampler2D uSrc, uBlur; uniform vec2 uTexel; uniform float uSharpen,uClarity,uNR;
void main(){
  vec3 c0 = texture(uSrc,vUV).rgb, c = c0;
  if(uNR > 0.0){                                   // edge-preserving (bilateral) smoothing
    float sr = 0.015 + uNR*0.12; vec3 acc = vec3(0.0); float wsum = 0.0;
    for(int y=-2;y<=2;y++) for(int x=-2;x<=2;x++){
      vec3 s = texture(uSrc,vUV+vec2(x,y)*uTexel).rgb; vec3 d = s-c0;
      float w = exp(-float(x*x+y*y)/4.5 - dot(d,d)/(2.0*sr*sr));
      acc += s*w; wsum += w;
    }
    c = acc/wsum;
  }
  if(uSharpen > 0.0){
    vec2 t = uTexel*1.3; vec3 b = c0*4.0;
    b += (texture(uSrc,vUV+vec2(t.x,0)).rgb+texture(uSrc,vUV-vec2(t.x,0)).rgb+texture(uSrc,vUV+vec2(0,t.y)).rgb+texture(uSrc,vUV-vec2(0,t.y)).rgb)*2.0;
    b += texture(uSrc,vUV+t).rgb+texture(uSrc,vUV-t).rgb+texture(uSrc,vUV+vec2(t.x,-t.y)).rgb+texture(uSrc,vUV+vec2(-t.x,t.y)).rgb;
    c += (c0 - b/16.0)*uSharpen*1.6;
  }
  if(uClarity > 0.0) c += (c - texture(uBlur,vUV).rgb)*uClarity*0.6;
  o = vec4(clamp(c,0.0,1.0),1.0);
}`;

const FS_FINAL = HEAD + `uniform sampler2D uSrc; uniform vec2 uOutTexel; uniform int uEffect, uRot;
uniform bool uFlipH, uFlipV; uniform float uThreshold, uAngle, uAspect, uK;
vec3 S(vec2 uv){
  vec2 p = uv;
  if(uRot==1) p = vec2(uv.y, 1.0-uv.x); else if(uRot==2) p = 1.0-uv; else if(uRot==3) p = vec2(1.0-uv.y, uv.x);
  if(uFlipV) p.y = 1.0-p.y;
  if(uFlipH) p.x = 1.0-p.x;
  if(uAngle != 0.0){
    vec2 d = (p-0.5)*vec2(uAspect,1.0); float cs = cos(uAngle), sn = sin(uAngle);
    d = vec2(d.x*cs + d.y*sn, -d.x*sn + d.y*cs)/uK;
    p = d/vec2(uAspect,1.0)+0.5;
  }
  return texture(uSrc, clamp(p,0.0,1.0)).rgb;
}
float Y(vec2 uv){ return dot(S(uv),W); }
vec3 heat(float t){
  vec3 c0=vec3(0.0,0.0,0.15),c1=vec3(0.1,0.1,0.9),c2=vec3(0.0,0.85,0.9),c3=vec3(0.1,0.9,0.1),c4=vec3(1.0,0.95,0.0),c5=vec3(1.0,0.2,0.0),c6=vec3(1.0);
  t = clamp(t,0.0,1.0)*6.0;
  if(t<1.0) return mix(c0,c1,t); if(t<2.0) return mix(c1,c2,t-1.0); if(t<3.0) return mix(c2,c3,t-2.0);
  if(t<4.0) return mix(c3,c4,t-3.0); if(t<5.0) return mix(c4,c5,t-4.0); return mix(c5,c6,t-5.0);
}
void main(){
  vec3 c = S(vUV); vec2 t = uOutTexel;
  if(uEffect==1) c = vec3(dot(c,W));
  else if(uEffect==2) c = 1.0-c;
  else if(uEffect==3 || uEffect==4){
    float a=Y(vUV+vec2(-t.x,-t.y)), b=Y(vUV+vec2(0.0,-t.y)), cc=Y(vUV+vec2(t.x,-t.y));
    float d=Y(vUV+vec2(-t.x,0.0)), e=dot(c,W), f=Y(vUV+vec2(t.x,0.0));
    float g=Y(vUV+vec2(-t.x,t.y)), h=Y(vUV+vec2(0.0,t.y)), i=Y(vUV+vec2(t.x,t.y));
    if(uEffect==3){ float gx=(cc+2.0*f+i)-(a+2.0*d+g), gy=(g+2.0*h+i)-(a+2.0*b+cc); c = vec3(clamp(length(vec2(gx,gy))*2.5,0.0,1.0)); }
    else c = vec3(clamp(e + (-2.0*a - b - d + f + h + 2.0*i),0.0,1.0));
  }
  else if(uEffect==5) c = vec3(step(uThreshold, dot(c,W)));
  else if(uEffect==6) c = heat(dot(c,W));
  else if(uEffect==7) c = vec3(c.r);
  else if(uEffect==8) c = vec3(c.g);
  else if(uEffect==9) c = vec3(c.b);
  o = vec4(c,1.0);
}`;

const FS_DISPLAY = HEAD + `uniform sampler2D uImg, uRef; uniform vec2 uView, uImgSize, uCenter; uniform float uScale, uAmount;
uniform int uCompare; uniform bool uPeaking;
float Y(vec2 uv){ return dot(texture(uImg,uv).rgb,W); }
void main(){
  vec2 v = vec2(gl_FragCoord.x, uView.y-gl_FragCoord.y);
  vec2 ip = (v-uView*0.5)/uScale + uCenter; vec2 uv = ip/uImgSize;
  if(uv.x<0.0||uv.y<0.0||uv.x>1.0||uv.y>1.0){ o = vec4(0.0,0.0,0.0,1.0); return; }
  vec3 c = texture(uImg,uv).rgb;
  if(uCompare>0){
    vec3 r = texture(uRef,uv).rgb;
    if(uCompare==1) c = mix(c,r,uAmount);
    else if(uCompare==2){ if(uv.x<uAmount) c = r; if(abs(ip.x-uAmount*uImgSize.x)*uScale < 1.0) c = vec3(1.0); }
    else c = clamp(abs(c-r)*exp2(uAmount*4.0),0.0,1.0);
  }
  if(uPeaking){
    vec2 t = 1.0/uImgSize;
    float gx = Y(uv+vec2(t.x,0.0))-Y(uv-vec2(t.x,0.0)), gy = Y(uv+vec2(0.0,t.y))-Y(uv-vec2(0.0,t.y));
    float e = clamp(length(vec2(gx,gy))*6.0-0.35,0.0,1.0);
    c = clamp(c + vec3(e, 0.0, e*0.3),0.0,1.0);
  }
  o = vec4(c,1.0);
}`;

const FS_FOCUS = HEAD + `uniform sampler2D uSrc; uniform vec2 uTexel, uWin;
float Y(vec2 uv){ return dot(texture(uSrc,uv).rgb,W); }
void main(){
  vec2 uv = 0.5 + (vUV-0.5)*uWin;
  float l = abs(4.0*Y(uv)-Y(uv+vec2(uTexel.x,0.0))-Y(uv-vec2(uTexel.x,0.0))-Y(uv+vec2(0.0,uTexel.y))-Y(uv-vec2(0.0,uTexel.y)));
  o = vec4(vec3(clamp(l*2.0,0.0,1.0)),1.0);
}`;

const EFFECT_INDEX = { none: 0, grayscale: 1, invert: 2, edges: 3, emboss: 4, threshold: 5, heat: 6, red: 7, green: 8, blue: 9 };

export class Pipeline {
  constructor(canvas) {
    this.canvas = canvas;
    const gl = canvas.getContext('webgl2', { alpha: false, antialias: false, depth: false, preserveDrawingBuffer: true });
    if (!gl) throw new Error('WebGL2 is not available on this device');
    this.gl = gl;
    this.float = !!gl.getExtension('EXT_color_buffer_float') || !!gl.getExtension('EXT_color_buffer_half_float');
    gl.pixelStorei(gl.UNPACK_FLIP_Y_WEBGL, false);
    gl.pixelStorei(gl.UNPACK_ALIGNMENT, 1);
    gl.pixelStorei(gl.PACK_ALIGNMENT, 1);
    const buf = gl.createBuffer();
    gl.bindBuffer(gl.ARRAY_BUFFER, buf);
    gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([-1, -1, 3, -1, -1, 3]), gl.STATIC_DRAW);
    this.vao = gl.createVertexArray();
    gl.bindVertexArray(this.vao);
    gl.enableVertexAttribArray(0);
    gl.vertexAttribPointer(0, 2, gl.FLOAT, false, 0, 0);
    this.prog = {};
    for (const [name, fs] of Object.entries({ copy: FS_COPY, accum: FS_ACCUM, tone: FS_TONE, blur: FS_BLUR,
      detail: FS_DETAIL, final: FS_FINAL, display: FS_DISPLAY, focus: FS_FOCUS })) this.prog[name] = this._program(fs);
    this.targets = {};
    this.srcTex = this._texture();
    this.refTex = null;
    this.srcW = 0; this.srcH = 0; this.outW = 0; this.outH = 0;
    this.accValid = false; this.accFlip = false;
    this.hasFlat = false; this.flatMean = [1, 1, 1];
  }

  _program(fsSrc) {
    const gl = this.gl;
    const mk = (type, src) => {
      const s = gl.createShader(type);
      gl.shaderSource(s, src); gl.compileShader(s);
      if (!gl.getShaderParameter(s, gl.COMPILE_STATUS)) throw new Error('Shader: ' + gl.getShaderInfoLog(s));
      return s;
    };
    const p = gl.createProgram();
    gl.attachShader(p, mk(gl.VERTEX_SHADER, VS)); gl.attachShader(p, mk(gl.FRAGMENT_SHADER, fsSrc));
    gl.bindAttribLocation(p, 0, 'aPos');
    gl.linkProgram(p);
    if (!gl.getProgramParameter(p, gl.LINK_STATUS)) throw new Error('Link: ' + gl.getProgramInfoLog(p));
    const u = {};
    const n = gl.getProgramParameter(p, gl.ACTIVE_UNIFORMS);
    for (let i = 0; i < n; i++) { const info = gl.getActiveUniform(p, i); u[info.name] = gl.getUniformLocation(p, info.name); }
    return { p, u };
  }

  _texture(filter) {
    const gl = this.gl, t = gl.createTexture();
    gl.bindTexture(gl.TEXTURE_2D, t);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, filter || gl.LINEAR);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, filter || gl.LINEAR);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
    return t;
  }

  _target(name, w, h, float = false) {
    const gl = this.gl;
    let t = this.targets[name];
    if (t && t.w === w && t.h === h) return t;
    if (t) { gl.deleteTexture(t.tex); gl.deleteFramebuffer(t.fbo); }
    const tex = this._texture();
    if (float && this.float) gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA16F, w, h, 0, gl.RGBA, gl.HALF_FLOAT, null);
    else gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA8, w, h, 0, gl.RGBA, gl.UNSIGNED_BYTE, null);
    const fbo = gl.createFramebuffer();
    gl.bindFramebuffer(gl.FRAMEBUFFER, fbo);
    gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, tex, 0);
    t = this.targets[name] = { tex, fbo, w, h, fresh: true };
    return t;
  }

  _pass(prog, target, textures, uniforms) {
    const gl = this.gl, { p, u } = this.prog[prog];
    gl.bindFramebuffer(gl.FRAMEBUFFER, target ? target.fbo : null);
    gl.viewport(0, 0, target ? target.w : this.canvas.width, target ? target.h : this.canvas.height);
    gl.useProgram(p);
    let unit = 0;
    for (const [name, tex] of Object.entries(textures)) {
      gl.activeTexture(gl.TEXTURE0 + unit); gl.bindTexture(gl.TEXTURE_2D, tex);
      if (u[name]) gl.uniform1i(u[name], unit);
      unit++;
    }
    for (const [name, v] of Object.entries(uniforms || {})) {
      const loc = u[name];
      if (!loc) continue;
      if (typeof v === 'boolean') gl.uniform1i(loc, v ? 1 : 0);
      else if (typeof v === 'number') gl.uniform1f(loc, v);
      else if (v.int !== undefined) gl.uniform1i(loc, v.int);
      else if (v.length === 2) gl.uniform2f(loc, v[0], v[1]);
      else if (v.length === 3) gl.uniform3f(loc, v[0], v[1], v[2]);
    }
    gl.bindVertexArray(this.vao);
    gl.drawArrays(gl.TRIANGLES, 0, 3);
  }

  /** Uploads a new source frame (video element, image, canvas or ImageBitmap). */
  setSource(el, w, h) {
    const gl = this.gl;
    if (w !== this.srcW || h !== this.srcH) { this.accValid = false; this.srcW = w; this.srcH = h; }
    gl.bindTexture(gl.TEXTURE_2D, this.srcTex);
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, el);
    this.newFrame = true;
  }

  get ready() { return this.srcW > 0 && this.srcH > 0; }

  _current(s, frozen) {
    // Returns the texture holding the (optionally averaged) source frame.
    const n = Math.max(1, s.frameAveraging | 0);
    if (n <= 1) { this.accValid = false; return this.srcTex; }
    const a = this._target('accA', this.srcW, this.srcH, true), b = this._target('accB', this.srcW, this.srcH, true);
    if (a.fresh || b.fresh) { this.accValid = false; a.fresh = b.fresh = false; }
    if (this.newFrame && !frozen) {
      const dst = this.accFlip ? a : b, prev = this.accFlip ? b : a;
      if (this.accValid) this._pass('accum', dst, { uPrev: prev.tex, uSrc: this.srcTex }, { uA: 1 / n });
      else this._pass('copy', dst, { uSrc: this.srcTex });
      this.accValid = true; this.accFlip = !this.accFlip;
    }
    if (!this.accValid) return this.srcTex;
    return (this.accFlip ? b : a).tex;      // the one written most recently
  }

  /** Runs the pipeline. Result is in the 'out' target (this.outW × this.outH). */
  process(s, frozen = false) {
    if (!this.ready) return;
    const gl = this.gl, w = this.srcW, h = this.srcH;
    const cur = this._current(s, frozen);
    this.curTex = cur;
    this.newFrame = false;

    const t = s.temperature / 100, ti = s.tint / 100, ev = Math.pow(2, s.exposure);
    const gain = [s.wbGains[0] * (1 + 0.35 * t) * ev, s.wbGains[1] * (1 - 0.25 * ti) * ev, s.wbGains[2] * (1 - 0.35 * t) * ev];
    const useFlat = !!(s.useFlatField && this.hasFlat && this.targets.flat && this.targets.flat.w === w && this.targets.flat.h === h);
    const tone = this._target('tone', w, h);
    this._pass('tone', tone, { uSrc: cur, uFlat: useFlat ? this.targets.flat.tex : cur }, {
      uUseFlat: useFlat, uFlatMean: this.flatMean, uGain: gain, uHighlights: s.highlights, uShadows: s.shadows,
      uBrightness: s.brightness, uContrast: s.contrast, uSaturation: s.saturation, uGamma: s.gamma,
      uVibrance: s.vibrance, uHue: s.hue * Math.PI / 180,
    });

    let detailTex = tone.tex;
    if (s.sharpen > 0.001 || s.clarity > 0.001 || s.noiseReduction > 0.001) {
      let blurTex = tone.tex;
      if (s.clarity > 0.001) {
        const dw = Math.max(2, w >> 2), dh = Math.max(2, h >> 2);
        const d1 = this._target('d1', dw, dh), d2 = this._target('d2', dw, dh);
        this._pass('copy', d1, { uSrc: tone.tex });
        const k = Math.max(w, h) / 1280;          // keeps the radius proportional to the image
        this._pass('blur', d2, { uSrc: d1.tex }, { uDir: [k / dw, 0] });
        this._pass('blur', d1, { uSrc: d2.tex }, { uDir: [0, k / dh] });
        blurTex = d1.tex;
      }
      const det = this._target('detail', w, h);
      this._pass('detail', det, { uSrc: tone.tex, uBlur: blurTex },
        { uTexel: [1 / w, 1 / h], uSharpen: s.sharpen, uClarity: s.clarity, uNR: s.noiseReduction });
      detailTex = det.tex;
    }

    const rot = ((s.rotation % 4) + 4) % 4;
    const ow = rot % 2 ? h : w, oh = rot % 2 ? w : h;
    this.outW = ow; this.outH = oh;
    const out = this._target('out', ow, oh);
    const ang = s.straighten * Math.PI / 180;
    const ratio = Math.max(w / h, h / w);
    this._pass('final', out, { uSrc: detailTex }, {
      uOutTexel: [1 / ow, 1 / oh], uEffect: { int: EFFECT_INDEX[s.effect] || 0 }, uRot: { int: rot },
      uFlipH: s.flipH, uFlipV: s.flipV, uThreshold: s.threshold, uAngle: ang, uAspect: w / h,
      uK: Math.cos(Math.abs(ang)) + ratio * Math.sin(Math.abs(ang)),
    });
  }

  /** Draws the processed frame to the canvas with zoom/pan and viewing aids. */
  display(view) {
    const gl = this.gl, out = this.targets.out;
    if (!out || !this.ready || view.blank) {
      gl.bindFramebuffer(gl.FRAMEBUFFER, null);
      gl.viewport(0, 0, this.canvas.width, this.canvas.height);
      gl.clearColor(0, 0, 0, 1); gl.clear(gl.COLOR_BUFFER_BIT);
      return;
    }
    gl.bindTexture(gl.TEXTURE_2D, out.tex);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, view.scale > 2.5 ? gl.NEAREST : gl.LINEAR);
    const cmp = this.refTex ? ({ off: 0, blend: 1, split: 2, difference: 3 }[view.compare] || 0) : 0;
    this._pass('display', null, { uImg: out.tex, uRef: this.refTex || out.tex }, {
      uView: [this.canvas.width, this.canvas.height], uImgSize: [out.w, out.h], uCenter: view.center,
      uScale: view.scale, uAmount: view.amount, uCompare: { int: cmp }, uPeaking: !!view.peaking,
    });
    gl.bindTexture(gl.TEXTURE_2D, out.tex);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR);
  }

  /** Processed frame as top-down RGBA bytes. */
  readProcessed(into) {
    const gl = this.gl, out = this.targets.out;
    if (!out) return null;
    const data = into && into.length === out.w * out.h * 4 ? into : new Uint8Array(out.w * out.h * 4);
    gl.bindFramebuffer(gl.FRAMEBUFFER, out.fbo);
    gl.readPixels(0, 0, out.w, out.h, gl.RGBA, gl.UNSIGNED_BYTE, data);
    return { data, width: out.w, height: out.h };
  }

  pixelAt(x, y) {
    const gl = this.gl, out = this.targets.out;
    if (!out || x < 0 || y < 0 || x >= out.w || y >= out.h) return null;
    const px = new Uint8Array(4);
    gl.bindFramebuffer(gl.FRAMEBUFFER, out.fbo);
    gl.readPixels(x, y, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, px);
    return px;
  }

  _small(tex, name = 'small') {
    const gl = this.gl, sw = 160, sh = 90;
    const t = this._target(name, sw, sh);
    this._pass('copy', t, { uSrc: tex });
    const data = new Uint8Array(sw * sh * 4);
    gl.readPixels(0, 0, sw, sh, gl.RGBA, gl.UNSIGNED_BYTE, data);
    return data;
  }

  /** { histogram: [r,g,b] (256 fractions each), focus } for the processed frame. */
  analyse() {
    const out = this.targets.out;
    if (!out) return null;
    const d = this._small(out.tex);
    const r = new Float32Array(256), g = new Float32Array(256), b = new Float32Array(256);
    const n = d.length / 4;
    for (let i = 0; i < d.length; i += 4) { r[d[i]] += 1 / n; g[d[i + 1]] += 1 / n; b[d[i + 2]] += 1 / n; }
    const gl = this.gl, fs = 128;
    const ft = this._target('focus', fs, fs);
    const win = Math.min(512, out.w / 2, out.h / 2);
    this._pass('focus', ft, { uSrc: out.tex }, { uTexel: [1 / out.w, 1 / out.h], uWin: [win / out.w, win / out.h] });
    const fd = new Uint8Array(fs * fs * 4);
    gl.readPixels(0, 0, fs, fs, gl.RGBA, gl.UNSIGNED_BYTE, fd);
    let sum = 0;
    for (let i = 0; i < fd.length; i += 4) sum += fd[i];
    return { histogram: [r, g, b], focus: sum / (fs * fs) / 255 * 1000 };
  }

  _linearMean(tex) {
    const d = this._small(tex, 'small2');
    const m = [0, 0, 0], n = d.length / 4;
    for (let i = 0; i < d.length; i += 4) for (let c = 0; c < 3; c++) m[c] += Math.pow(d[i + c] / 255, 2.2) / n;
    return m;
  }

  /** Grey-world white balance gains from the current source frame, or null if too dark. */
  whiteBalanceGains() {
    if (!this.curTex) return null;
    const m = this._linearMean(this.curTex);
    if (Math.min(...m) < 0.001) return null;
    const grey = (m[0] + m[1] + m[2]) / 3;
    return m.map((v) => Math.min(Math.max(grey / v, 0.4), 2.5));
  }

  captureFlatField() {
    if (!this.curTex) return false;
    const m = this._linearMean(this.curTex);
    if (Math.min(...m) < 0.0005) return false;      // too dark to be a blank field
    const dw = Math.max(2, this.srcW >> 1), dh = Math.max(2, this.srcH >> 1);
    const f1 = this._target('flatTmp', dw, dh), flat = this._target('flat', this.srcW, this.srcH);
    this._pass('copy', f1, { uSrc: this.curTex });      // slight softening via down/up-sampling
    this._pass('copy', flat, { uSrc: f1.tex });
    this.flatMean = m; this.hasFlat = true;
    return true;
  }

  clearFlatField() { this.hasFlat = false; }

  setReference(source) {
    const gl = this.gl;
    if (!source) { if (this.refTex) gl.deleteTexture(this.refTex); this.refTex = null; return; }
    if (!this.refTex) this.refTex = this._texture();
    gl.bindTexture(gl.TEXTURE_2D, this.refTex);
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, source);
  }

  useCurrentAsReference() {
    const p = this.readProcessed();
    if (!p) return false;
    const gl = this.gl;
    if (!this.refTex) this.refTex = this._texture();
    gl.bindTexture(gl.TEXTURE_2D, this.refTex);
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, p.width, p.height, 0, gl.RGBA, gl.UNSIGNED_BYTE, p.data);
    return true;
  }
}
