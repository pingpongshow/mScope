import AVFoundation
import CoreImage
import CoreImage.CIFilterBuiltins
import Metal
import QuartzCore

struct FrameStats {
    var fps: Double?
    var focus: Double?
    var histogram: [[Float]]?   // r, g, b — 256 bins each
}

/// Receives camera frames, runs the pipeline once per frame into an owned pixel buffer,
/// and feeds display, recording and analysis from that buffer.
final class FrameProcessor: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    let queue = DispatchQueue(label: "mscope.capture", qos: .userInteractive)
    let device: MTLDevice
    let context: CIContext
    private let pipeline = Pipeline()
    private let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
    private let linear = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!

    // Callbacks — invoked on the capture queue.
    var onFrame: ((CIImage, CGSize) -> Void)?
    var onStats: ((FrameStats) -> Void)?
    var onAutoWB: (([Double]) -> Void)?
    var onFlatField: ((Bool) -> Void)?
    var onRecordingError: ((String) -> Void)?

    // State shared with the main thread.
    private let lock = NSLock()
    private var _settings = ImageSettings()
    private var _frozen = false
    private var _flat: FlatField?
    private var _latest: CVPixelBuffer?
    private var _wantAutoWB = false
    private var _wantFlat = false
    private var _pendingRecording: (url: URL, codec: VideoCodec, interval: Double?)?

    // Capture-queue state.
    private var accA: CVPixelBuffer?, accB: CVPixelBuffer?
    private var accFlip = false, accValid = false
    private var frozenBuffer: CVPixelBuffer?
    private var pool: CVPixelBufferPool?
    private var poolSize: CGSize = .zero
    private let recorder = Recorder()
    private var timelapseInterval: Double?
    private var lastTimelapse = -Double.infinity
    private var frameIndex = 0
    private var fpsCount = 0
    private var fpsStart = CACurrentMediaTime()

    override init() {
        device = MTLCreateSystemDefaultDevice()!
        context = CIContext(mtlDevice: device, options: [.cacheIntermediates: false])
        super.init()
    }

    // MARK: Main-thread API

    func update(settings: ImageSettings) { lock.lock(); _settings = settings; lock.unlock() }
    func setFrozen(_ f: Bool) { lock.lock(); _frozen = f; lock.unlock() }
    func requestAutoWhiteBalance() { lock.lock(); _wantAutoWB = true; lock.unlock() }
    func requestFlatField() { lock.lock(); _wantFlat = true; lock.unlock() }
    func clearFlatField() { lock.lock(); _flat = nil; lock.unlock() }

    func startRecording(url: URL, codec: VideoCodec, timelapseInterval: Double?) {
        lock.lock(); _pendingRecording = (url, codec, timelapseInterval); lock.unlock()
    }

    func stopRecording(_ completion: @escaping (URL?, Int) -> Void) {
        lock.lock(); _pendingRecording = nil; lock.unlock()
        queue.async {
            self.timelapseInterval = nil
            self.recorder.finish(completion)
        }
    }

    /// The most recent processed frame.
    func currentImage() -> CGImage? {
        lock.lock(); let pb = _latest; lock.unlock()
        guard let pb else { return nil }
        let img = CIImage(cvPixelBuffer: pb, options: [.colorSpace: srgb])
        return context.createCGImage(img, from: img.extent, format: .RGBA8, colorSpace: srgb)
    }

    /// sRGB colour of a processed pixel (x, y from the top-left).
    func color(atX x: Int, y: Int) -> (UInt8, UInt8, UInt8)? {
        lock.lock(); let pb = _latest; lock.unlock()
        guard let pb else { return nil }
        let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb)
        guard x >= 0, y >= 0, x < w, y < h else { return nil }
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pb) else { return nil }
        let p = base.advanced(by: y * CVPixelBufferGetBytesPerRow(pb) + x * 4).assumingMemoryBound(to: UInt8.self)
        return (p[2], p[1], p[0])
    }

    // MARK: Capture

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let camera = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        process(camera, time: CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
    }

    /// Creates a BGRA buffer holding `image` (used for the still-image source).
    func pixelBuffer(from image: CIImage) -> CVPixelBuffer? {
        let e = image.extent
        guard !e.isInfinite, e.width >= 2, e.height >= 2,
              let pb = makeBuffer(CGSize(width: e.width.rounded(.down), height: e.height.rounded(.down)), format: kCVPixelFormatType_32BGRA) else { return nil }
        context.render(image.transformed(by: CGAffineTransform(translationX: -e.origin.x, y: -e.origin.y)), to: pb,
                       bounds: CGRect(x: 0, y: 0, width: CVPixelBufferGetWidth(pb), height: CVPixelBufferGetHeight(pb)), colorSpace: srgb)
        return pb
    }

    /// Runs one source frame through the pipeline. Call on `queue`.
    func process(_ camera: CVPixelBuffer, time: CMTime) {

        lock.lock()
        let settings = _settings, frozen = _frozen, flat = _flat
        let wantWB = _wantAutoWB, wantFlat = _wantFlat
        _wantAutoWB = false; _wantFlat = false
        let pending = _pendingRecording
        _pendingRecording = nil
        lock.unlock()

        // 1. Source frame: live (optionally averaged) or the held frozen frame.
        var raw: CIImage
        if frozen, let held = frozenBuffer {
            raw = CIImage(cvPixelBuffer: held, options: [.colorSpace: linear])
        } else {
            raw = averaged(CIImage(cvPixelBuffer: camera), frames: settings.frameAveraging)
            if frozen {
                if let copy = makeBuffer(raw.extent.size, format: kCVPixelFormatType_64RGBAHalf) {
                    context.render(raw, to: copy, bounds: raw.extent, colorSpace: linear)
                    frozenBuffer = copy
                    raw = CIImage(cvPixelBuffer: copy, options: [.colorSpace: linear])
                }
            } else {
                frozenBuffer = nil
            }
        }

        if wantWB { computeWhiteBalance(raw) }
        if wantFlat { captureFlatField(raw) }

        // 2. Pipeline → owned BGRA buffer.
        let processed = pipeline.apply(raw, settings: settings, flat: flat)
        let extent = processed.extent
        guard extent.width >= 2, extent.height >= 2, !extent.isInfinite, let out = nextOutputBuffer(extent.size) else { return }
        context.render(processed, to: out, bounds: extent, colorSpace: srgb)

        lock.lock(); _latest = out; lock.unlock()
        onFrame?(CIImage(cvPixelBuffer: out, options: [.colorSpace: srgb]), extent.size)

        // 3. Recording.
        if let pending {
            if recorder.isActive { recorder.finish { _, _ in } }
            do {
                try? FileManager.default.removeItem(at: pending.url)
                try recorder.start(url: pending.url, size: extent.size, codec: pending.codec, realTime: true)
                timelapseInterval = pending.interval
                lastTimelapse = -Double.infinity
            } catch {
                onRecordingError?(error.localizedDescription)
            }
        }
        if recorder.isActive {
            if let interval = timelapseInterval {
                let now = time.seconds
                if now - lastTimelapse >= interval {
                    lastTimelapse = now
                    recorder.append(out, at: CMTime(value: CMTimeValue(recorder.frameCount), timescale: 30))
                }
            } else {
                recorder.append(out, at: time)
            }
        }

        // 4. Analysis.
        frameIndex += 1
        fpsCount += 1
        var stats = FrameStats()
        var send = false
        let now = CACurrentMediaTime()
        if now - fpsStart >= 1 {
            stats.fps = Double(fpsCount) / (now - fpsStart)
            fpsCount = 0; fpsStart = now; send = true
        }
        if frameIndex % 5 == 0 {
            stats.focus = focusScore(out)
            stats.histogram = histogram(out)
            send = true
        }
        if send { onStats?(stats) }
    }

    // MARK: Helpers

    private func makeBuffer(_ size: CGSize, format: OSType) -> CVPixelBuffer? {
        var pb: CVPixelBuffer?
        let attrs: [String: Any] = [
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
            kCVPixelBufferMetalCompatibilityKey as String: true,
        ]
        CVPixelBufferCreate(nil, Int(size.width), Int(size.height), format, attrs as CFDictionary, &pb)
        return pb
    }

    private func nextOutputBuffer(_ size: CGSize) -> CVPixelBuffer? {
        if pool == nil || poolSize != size {
            let attrs: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: Int(size.width),
                kCVPixelBufferHeightKey as String: Int(size.height),
                kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
                kCVPixelBufferMetalCompatibilityKey as String: true,
            ]
            var p: CVPixelBufferPool?
            CVPixelBufferPoolCreate(nil, nil, attrs as CFDictionary, &p)
            pool = p; poolSize = size
        }
        guard let pool else { return nil }
        var pb: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pb)
        return pb
    }

    /// Exponential moving average over roughly `frames` frames, kept in half-float buffers.
    private func averaged(_ raw: CIImage, frames: Int) -> CIImage {
        guard frames > 1 else { accValid = false; return raw }
        let size = raw.extent.size
        if accA == nil || CGSize(width: CVPixelBufferGetWidth(accA!), height: CVPixelBufferGetHeight(accA!)) != size {
            accA = makeBuffer(size, format: kCVPixelFormatType_64RGBAHalf)
            accB = makeBuffer(size, format: kCVPixelFormatType_64RGBAHalf)
            accValid = false
        }
        guard let a = accA, let b = accB else { return raw }
        let dst = accFlip ? a : b, src = accFlip ? b : a
        var out = raw
        if accValid {
            let f = CIFilter.dissolveTransition()
            f.inputImage = CIImage(cvPixelBuffer: src, options: [.colorSpace: linear])
            f.targetImage = raw
            f.time = 1 / Float(frames)
            out = f.outputImage ?? raw
        }
        context.render(out, to: dst, bounds: raw.extent, colorSpace: linear)
        accValid = true
        accFlip.toggle()
        return CIImage(cvPixelBuffer: dst, options: [.colorSpace: linear])
    }

    private func areaAverage(_ img: CIImage, rect: CGRect) -> (Float, Float, Float) {
        let f = CIFilter.areaAverage()
        f.inputImage = img
        f.extent = rect
        guard let out = f.outputImage else { return (0, 0, 0) }
        var px = [Float](repeating: 0, count: 4)
        context.render(out, toBitmap: &px, rowBytes: 16, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                       format: .RGBAf, colorSpace: nil)
        return (px[0], px[1], px[2])
    }

    private func computeWhiteBalance(_ raw: CIImage) {
        let (r, g, b) = areaAverage(raw, rect: raw.extent)
        guard r > 0.001, g > 0.001, b > 0.001 else { return }
        let grey = Double(r + g + b) / 3
        let gains = [r, g, b].map { min(max(grey / Double($0), 0.4), 2.5) }
        onAutoWB?(gains)
    }

    private func captureFlatField(_ raw: CIImage) {
        let blur = CIFilter.gaussianBlur()
        blur.inputImage = raw.clampedToExtent()
        blur.radius = 3
        let soft = (blur.outputImage ?? raw).cropped(to: raw.extent)
        guard let cg = context.createCGImage(soft, from: raw.extent, format: .RGBAh, colorSpace: linear) else {
            onFlatField?(false); return
        }
        let (r, g, b) = areaAverage(raw, rect: raw.extent)
        guard min(r, g, b) > 0.02 else { onFlatField?(false); return }   // too dark to be a blank field
        let flat = FlatField(image: CIImage(cgImage: cg, options: [.colorSpace: linear]),
                             mean: (CGFloat(r), CGFloat(g), CGFloat(b)))
        lock.lock(); _flat = flat; lock.unlock()
        onFlatField?(true)
    }

    /// Mean edge energy in the central half of the frame; higher is sharper.
    private func focusScore(_ pb: CVPixelBuffer) -> Double {
        let img = CIImage(cvPixelBuffer: pb, options: [.colorSpace: NSNull()])
        let e = img.extent
        let roi = e.insetBy(dx: e.width / 4, dy: e.height / 4)
        let f = CIFilter.edges()
        f.inputImage = img
        f.intensity = 1
        guard let edges = f.outputImage else { return 0 }
        let (r, g, b) = areaAverage(edges, rect: roi)
        return Double(r + g + b) / 3 * 1000
    }

    private func histogram(_ pb: CVPixelBuffer) -> [[Float]]? {
        let img = CIImage(cvPixelBuffer: pb, options: [.colorSpace: NSNull()])
        let f = CIFilter.areaHistogram()
        f.inputImage = img
        f.extent = img.extent
        f.count = 256
        f.scale = 1
        guard let out = f.outputImage else { return nil }
        var px = [Float](repeating: 0, count: 256 * 4)
        context.render(out, toBitmap: &px, rowBytes: 256 * 16, bounds: CGRect(x: 0, y: 0, width: 256, height: 1),
                       format: .RGBAf, colorSpace: nil)
        var r = [Float](repeating: 0, count: 256), g = r, b = r
        for i in 0..<256 { r[i] = px[i * 4]; g[i] = px[i * 4 + 1]; b[i] = px[i * 4 + 2] }
        return [r, g, b]
    }
}
