import AVFoundation

struct CameraInfo: Identifiable, Hashable {
    let id: String
    let name: String
    let isExternal: Bool
}

struct FormatInfo: Identifiable, Hashable {
    let id: Int          // index into device.formats
    let width: Int
    let height: Int
    let fps: Double
    var label: String { "\(width) × \(height)  @ \(Int(fps.rounded())) fps" }
}

/// Owns the AVCaptureSession. Works with any UVC camera/microscope macOS recognises.
final class CameraManager {
    private let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "mscope.session")
    private let output = AVCaptureVideoDataOutput()
    private var input: AVCaptureDeviceInput?

    init(processor: FrameProcessor) {
        #if os(macOS)
        output.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferMetalCompatibilityKey as String: true,
        ]
        #else
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        #endif
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(processor, queue: processor.queue)
    }

    private static func discover() -> [AVCaptureDevice] {
        #if os(macOS)
        let types: [AVCaptureDevice.DeviceType] = [.external, .builtInWideAngleCamera, .continuityCamera]
        #else
        // .external needs iPadOS 17+ and a USB-C iPad; the built-in cameras are listed too.
        let types: [AVCaptureDevice.DeviceType] = [.external, .builtInWideAngleCamera]
        #endif
        return AVCaptureDevice.DiscoverySession(deviceTypes: types, mediaType: .video, position: .unspecified).devices
    }

    static func cameras() -> [CameraInfo] {
        discover().map { CameraInfo(id: $0.uniqueID, name: $0.localizedName, isExternal: $0.deviceType == .external) }
            .sorted { ($0.isExternal ? 0 : 1, $0.name) < ($1.isExternal ? 0 : 1, $1.name) }
    }

    /// One entry per resolution (highest frame rate wins), largest first.
    static func formats(for id: String) -> [FormatInfo] {
        guard let device = discover().first(where: { $0.uniqueID == id }) else { return [] }
        var best: [String: FormatInfo] = [:]
        for (i, f) in device.formats.enumerated() {
            let d = CMVideoFormatDescriptionGetDimensions(f.formatDescription)
            let fps = f.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0
            let key = "\(d.width)x\(d.height)"
            if let b = best[key], b.fps >= fps { continue }
            best[key] = FormatInfo(id: i, width: Int(d.width), height: Int(d.height), fps: fps)
        }
        return best.values.sorted { ($0.width * $0.height, $0.fps) > ($1.width * $1.height, $1.fps) }
    }

    /// Starts (or switches to) a camera. `formatIndex` nil picks the largest resolution.
    func start(cameraID: String, formatIndex: Int?, completion: @escaping (String?) -> Void) {
        sessionQueue.async { [self] in
            guard let device = Self.discover().first(where: { $0.uniqueID == cameraID }) else {
                DispatchQueue.main.async { completion("Camera not found") }
                return
            }
            session.beginConfiguration()
            #if os(iOS)
            session.sessionPreset = .inputPriority      // let activeFormat decide the resolution
            if session.isMultitaskingCameraAccessSupported { session.isMultitaskingCameraAccessEnabled = true }
            #endif
            if let input { session.removeInput(input); self.input = nil }
            do {
                let newInput = try AVCaptureDeviceInput(device: device)
                guard session.canAddInput(newInput) else { throw NSError(domain: "mScope", code: 3, userInfo: [NSLocalizedDescriptionKey: "Camera is busy or unavailable"]) }
                session.addInput(newInput)
                input = newInput
                if !session.outputs.contains(output), session.canAddOutput(output) { session.addOutput(output) }
            } catch {
                session.commitConfiguration()
                DispatchQueue.main.async { completion(error.localizedDescription) }
                return
            }
            session.commitConfiguration()

            let index = formatIndex ?? Self.formats(for: cameraID).first?.id
            // On macOS the format only sticks if the device stays locked until the session is running.
            if let index, index < device.formats.count, (try? device.lockForConfiguration()) != nil {
                let format = device.formats[index]
                device.activeFormat = format
                if let range = format.videoSupportedFrameRateRanges.max(by: { $0.maxFrameRate < $1.maxFrameRate }) {
                    device.activeVideoMinFrameDuration = range.minFrameDuration
                    device.activeVideoMaxFrameDuration = range.minFrameDuration
                }
                if !session.isRunning { session.startRunning() }
                device.unlockForConfiguration()
            } else if !session.isRunning {
                session.startRunning()
            }
            DispatchQueue.main.async { completion(nil) }
        }
    }

    /// Releases the camera so other apps can use it.
    func stop() {
        sessionQueue.async { [self] in
            if session.isRunning { session.stopRunning() }
            session.beginConfiguration()
            if let input { session.removeInput(input); self.input = nil }
            session.commitConfiguration()
        }
    }
}
