// Video writer: WebCodecs encoder + MP4 muxer, fed with processed RGBA frames.
// Explicit timestamps make real-time recording and time-lapse the same code path.
import { Muxer, StreamTarget } from '../vendor/mp4-muxer.mjs';

const CANDIDATES = {
  h264: [['avc', 'avc1.640033'], ['avc', 'avc1.640028'], ['avc', 'avc1.4d0028'], ['avc', 'avc1.42001f'], ['avc', 'avc1.42E01E']],
  vp9: [['vp9', 'vp09.00.40.08'], ['vp9', 'vp09.00.10.08']],
};

export async function pickCodec(width, height, prefer = 'h264') {
  if (typeof VideoEncoder === 'undefined') return null;
  const order = prefer === 'vp9' ? [...CANDIDATES.vp9, ...CANDIDATES.h264] : [...CANDIDATES.h264, ...CANDIDATES.vp9];
  for (const [mux, codec] of order) {
    try {
      const cfg = { codec, width, height, bitrate: 4_000_000, framerate: 30 };
      const r = await VideoEncoder.isConfigSupported(cfg);
      if (r.supported) return { mux, codec };
    } catch { /* try the next one */ }
  }
  return null;
}

export class Recorder {
  constructor() { this.active = false; this.frames = 0; }

  /** sink: { write(position, Uint8Array), close() → Promise<label> } */
  async start({ width, height, sink, prefer }) {
    const w = width & ~1, h = height & ~1;
    const pick = await pickCodec(w, h, prefer);
    if (!pick) throw new Error('This system has no usable video encoder');
    this.w = w; this.h = h; this.srcW = width; this.srcH = height;
    this.sink = sink; this.frames = 0; this.error = null; this.t0 = null;
    this.codec = pick.codec;
    this.muxer = new Muxer({
      target: new StreamTarget({ onData: (data, position) => sink.write(position, data), chunked: true, chunkSize: 1 << 21 }),
      video: { codec: pick.mux, width: w, height: h },
      fastStart: false, firstTimestampBehavior: 'offset',
    });
    this.encoder = new VideoEncoder({
      output: (chunk, meta) => this.muxer.addVideoChunk(chunk, meta),
      error: (e) => { this.error = e; },
    });
    this.encoder.configure({
      codec: pick.codec, width: w, height: h, framerate: 30, latencyMode: 'realtime',
      bitrate: Math.max(w * h * 8, 2_000_000),
    });
    this.active = true;
    this.lastKey = -Infinity;
  }

  /** rgba: top-down RGBA bytes of the full source size. timestampUs must increase. */
  addFrame(rgba, timestampUs) {
    if (!this.active || this.error) return false;
    if (this.encoder.encodeQueueSize > 6) return false;       // encoder is behind: drop this frame
    if (this.t0 == null) this.t0 = timestampUs;
    const ts = Math.round(timestampUs - this.t0);
    const frame = new VideoFrame(rgba, {
      format: 'RGBA', codedWidth: this.srcW, codedHeight: this.srcH, timestamp: ts,
      visibleRect: { x: 0, y: 0, width: this.w, height: this.h },
    });
    const key = ts - this.lastKey >= 2_000_000;
    if (key) this.lastKey = ts;
    this.encoder.encode(frame, { keyFrame: key });
    frame.close();
    this.frames++;
    return true;
  }

  async finish() {
    if (!this.active) return null;
    this.active = false;
    try {
      await this.encoder.flush();
      this.encoder.close();
      this.muxer.finalize();
    } catch (e) { this.error = this.error || e; }
    const label = await this.sink.close(this.frames === 0 || !!this.error);
    if (this.error) throw this.error;
    return { label, frames: this.frames, codec: this.codec };
  }
}
