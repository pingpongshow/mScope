import AVFoundation
import CoreVideo

/// Writes processed frames to a QuickTime movie. Use from a single queue.
final class Recorder {
    private var writer: AVAssetWriter?
    private var input: AVAssetWriterInput?
    private var adaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var sessionStarted = false
    private(set) var size: CGSize = .zero
    private(set) var url: URL?
    private(set) var frameCount = 0

    var isActive: Bool { writer != nil }

    func start(url: URL, size: CGSize, codec: VideoCodec, realTime: Bool) throws {
        let w = try AVAssetWriter(outputURL: url, fileType: .mov)
        let width = Int(size.width) & ~1, height = Int(size.height) & ~1
        let settings: [String: Any] = [
            AVVideoCodecKey: codec == .hevc ? AVVideoCodecType.hevc : AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: max(width * height * 10, 2_000_000)],
        ]
        let i = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        i.expectsMediaDataInRealTime = realTime
        let a = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: i, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
        ])
        guard w.canAdd(i) else { throw NSError(domain: "mScope", code: 1, userInfo: [NSLocalizedDescriptionKey: "Cannot add video input"]) }
        w.add(i)
        guard w.startWriting() else { throw w.error ?? NSError(domain: "mScope", code: 2) }
        writer = w; input = i; adaptor = a
        self.size = size; self.url = url
        sessionStarted = false; frameCount = 0
    }

    func append(_ buffer: CVPixelBuffer, at time: CMTime) {
        guard let writer, let input, let adaptor, writer.status == .writing else { return }
        guard CVPixelBufferGetWidth(buffer) == Int(size.width), CVPixelBufferGetHeight(buffer) == Int(size.height) else { return }
        if !sessionStarted {
            writer.startSession(atSourceTime: time)
            sessionStarted = true
        }
        if input.isReadyForMoreMediaData, adaptor.append(buffer, withPresentationTime: time) {
            frameCount += 1
        }
    }

    func finish(_ completion: @escaping (URL?, Int) -> Void) {
        guard let writer, let input else { completion(nil, 0); return }
        let url = self.url, frames = frameCount
        self.writer = nil; self.input = nil; self.adaptor = nil
        guard sessionStarted, writer.status == .writing else {
            writer.cancelWriting()
            if let url { try? FileManager.default.removeItem(at: url) }
            completion(nil, 0)
            return
        }
        input.markAsFinished()
        writer.finishWriting {
            completion(writer.status == .completed ? url : nil, frames)
        }
    }
}
