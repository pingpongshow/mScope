import SwiftUI
import AVFoundation
import CoreImage
import UniformTypeIdentifiers
#if os(iOS)
import UIKit
import Photos
#endif

enum ImportPurpose { case open, reference }

/// High-frequency readouts, kept separate so they don't re-render the whole UI.
final class LiveStats: ObservableObject {
    @Published var fps = 0.0
    @Published var focus = 0.0
    @Published var focusPeak = 0.0
    @Published var histogram: [[Float]] = []
    @Published var cursor = ""
}

private struct Persisted: Codable {
    var settings = ImageSettings()
    var overlay = OverlayOptions()
    var calibrations: [Calibration] = []
    var activeCalibration: UUID?
    var stillFormat = StillFormat.png
    var videoCodec = VideoCodec.hevc
    var burnOverlays = true
    var saveFolder: String?
    var lastCamera: String?
    var modeID = "general"
    var timelapseInterval = 2.0
    var timelapseAsVideo = true
}

final class AppState: ObservableObject {
    let processor = FrameProcessor()
    private(set) lazy var camera = CameraManager(processor: processor)
    let stats = LiveStats()
    weak var scopeView: ScopeMTKView?

    // Camera
    @Published var cameras: [CameraInfo] = []
    @Published var selectedCamera: String?
    @Published var formats: [FormatInfo] = []
    @Published var selectedFormat: Int?
    @Published var cameraActive = false
    @Published var permissionDenied = false
    @Published var cameraMessage: String?
    private var lastCamera: String?
    /// Name of the image file being viewed instead of a camera, if any.
    @Published var fileSourceName: String?
    private var fileTimer: Timer?

    // Image
    @Published var settings = ImageSettings() { didSet { if settings != oldValue { processor.update(settings: settings); save() } } }
    @Published var modeID = "general" { didSet { save() } }
    @Published var frozen = false { didSet { processor.setFrozen(frozen) } }
    @Published var hasFlatField = false
    @Published var imageSize = CGSize(width: 1280, height: 720)

    // View
    @Published var zoom: CGFloat = 1
    @Published var center = CGPoint(x: 640, y: 360)
    var viewSize = CGSize(width: 800, height: 600)
    @Published var focusPeaking = false { didSet { redraw() } }
    @Published var showHistogram = true
    @Published var showInspector = AppState.inspectorInitiallyShown
    @Published var alwaysOnTop = false {
        didSet {
            #if os(macOS)
            NSApp.windows.forEach { $0.level = alwaysOnTop ? .floating : .normal }
            #endif
        }
    }

    // File import (iPad uses the system document picker, presented by ContentView).
    @Published var showImporter = false
    var importPurpose = ImportPurpose.open

    #if os(iOS)
    @Published var saveToPhotos = UserDefaults.standard.bool(forKey: "saveToPhotos") {
        didSet { UserDefaults.standard.set(saveToPhotos, forKey: "saveToPhotos") }
    }
    static var inspectorInitiallyShown: Bool { UIScreen.main.bounds.width > UIScreen.main.bounds.height }
    #else
    static let inspectorInitiallyShown = true
    #endif

    // Overlays & measurement
    @Published var overlay = OverlayOptions() { didSet { save() } }
    @Published var tool = Tool.pan { didSet { draft = nil } }
    @Published var annotations: [Annotation] = []
    @Published var draft: Annotation?
    @Published var markerGroup = 0
    @Published var calibrations: [Calibration] = [] { didSet { save() } }
    @Published var activeCalibration: UUID? { didSet { save() } }
    @Published var pendingCalibrationPixels: Double?
    @Published var pendingTextPoint: CGPoint?

    // Compare
    @Published var compareMode = CompareMode.off { didSet { redraw() } }
    @Published var compareAmount = 0.5 { didSet { redraw() } }
    @Published var referenceImage: CIImage? { didSet { redraw() } }

    // Capture
    @Published var stillFormat = StillFormat.png { didSet { save() } }
    @Published var videoCodec = VideoCodec.hevc { didSet { save() } }
    @Published var burnOverlays = true { didSet { save() } }
    @Published var saveFolder: URL { didSet { save() } }
    @Published var isRecording = false
    @Published var isTimelapse = false
    @Published var recordingStart: Date?
    @Published var timelapseInterval = 2.0 { didSet { save() } }
    @Published var timelapseAsVideo = true { didSet { save() } }
    @Published var timelapseFrames = 0
    @Published var toast: String?
    @Published var lastSavedURL: URL?

    private var timelapseTimer: Timer?
    private var timelapseFolder: URL?
    private var toastToken = 0
    private var loading = true
    private var panStartView = CGPoint.zero
    private var panStartCenter = CGPoint.zero
    private var captureQueueSize = CGSize.zero

    // MARK: Lifecycle

    init() {
        #if os(macOS)
        let pictures = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
        saveFolder = pictures.appendingPathComponent("mScope", isDirectory: true)
        #else
        // The app's Documents folder, visible in Files under "On My iPad › mScope".
        saveFolder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        #endif

        if let data = UserDefaults.standard.data(forKey: "state"),
           let p = try? JSONDecoder().decode(Persisted.self, from: data) {
            settings = p.settings
            overlay = p.overlay
            calibrations = p.calibrations
            activeCalibration = p.activeCalibration
            stillFormat = p.stillFormat
            videoCodec = p.videoCodec
            burnOverlays = p.burnOverlays
            #if os(macOS)
            if let f = p.saveFolder { saveFolder = URL(fileURLWithPath: f, isDirectory: true) }
            #endif
            lastCamera = p.lastCamera
            modeID = p.modeID
            timelapseInterval = p.timelapseInterval
            timelapseAsVideo = p.timelapseAsVideo
        }
        loading = false
        processor.update(settings: settings)

        processor.onFrame = { [weak self] image, size in
            guard let self else { return }
            self.scopeView?.setImage(image)
            if size != self.captureQueueSize {
                self.captureQueueSize = size
                DispatchQueue.main.async {
                    self.imageSize = size
                    self.center = CGPoint(x: size.width / 2, y: size.height / 2)
                    self.zoom = 1
                }
            }
        }
        processor.onStats = { [weak self] s in
            DispatchQueue.main.async {
                guard let st = self?.stats else { return }
                if let f = s.fps { st.fps = f }
                if let f = s.focus {
                    st.focus = f
                    st.focusPeak = max(st.focusPeak * 0.997, f)
                }
                if let h = s.histogram, self?.showHistogram == true { st.histogram = h }
            }
        }
        processor.onAutoWB = { [weak self] gains in
            DispatchQueue.main.async { self?.settings.wbGains = gains; self?.showToast("White balance set") }
        }
        processor.onFlatField = { [weak self] ok in
            DispatchQueue.main.async {
                guard let self else { return }
                if ok {
                    self.hasFlatField = true
                    self.settings.useFlatField = true
                    self.showToast("Flat field captured")
                } else {
                    self.showToast("Flat field failed — view an empty, evenly lit field first")
                }
            }
        }
        processor.onRecordingError = { [weak self] msg in
            DispatchQueue.main.async {
                self?.isRecording = false; self?.isTimelapse = false; self?.recordingStart = nil
                self?.showToast("Recording failed: \(msg)")
            }
        }

        let nc = NotificationCenter.default
        nc.addObserver(forName: AVCaptureDevice.wasConnectedNotification, object: nil, queue: .main) { [weak self] _ in
            self?.devicesChanged()
        }
        nc.addObserver(forName: AVCaptureDevice.wasDisconnectedNotification, object: nil, queue: .main) { [weak self] _ in
            self?.devicesChanged()
        }
    }

    private func save() {
        guard !loading else { return }
        let p = Persisted(settings: settings, overlay: overlay, calibrations: calibrations,
                          activeCalibration: activeCalibration, stillFormat: stillFormat, videoCodec: videoCodec,
                          burnOverlays: burnOverlays, saveFolder: saveFolder.path, lastCamera: lastCamera,
                          modeID: modeID, timelapseInterval: timelapseInterval, timelapseAsVideo: timelapseAsVideo)
        if let data = try? JSONEncoder().encode(p) { UserDefaults.standard.set(data, forKey: "state") }
    }

    func redraw() { scopeView?.requestRedraw() }

    func showToast(_ message: String) {
        toast = message
        toastToken += 1
        let token = toastToken
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) { [weak self] in
            if self?.toastToken == token { self?.toast = nil }
        }
    }

    // MARK: Camera

    func startup() {
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--open"), i + 1 < args.count {
            cameras = CameraManager.cameras()
            openImage(URL(fileURLWithPath: args[i + 1]))
            runSelfTestIfRequested()
            return
        }
        runSelfTestIfRequested()
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            connectDefaultCamera()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { ok in
                DispatchQueue.main.async {
                    if ok { self.connectDefaultCamera() } else { self.permissionDenied = true }
                }
            }
        default:
            permissionDenied = true
        }
    }

    private func connectDefaultCamera() {
        cameras = CameraManager.cameras()
        let pick = cameras.first(where: { $0.id == lastCamera }) ?? cameras.first(where: \.isExternal) ?? cameras.first
        selectCamera(pick?.id)
    }

    private func devicesChanged() {
        guard !permissionDenied else { return }
        cameras = CameraManager.cameras()
        if let sel = selectedCamera, !cameras.contains(where: { $0.id == sel }) {
            if isRecording || isTimelapse { stopRecording() }
            selectedCamera = nil
            cameraActive = false
            formats = []
            camera.stop()
            cameraMessage = "Camera disconnected"
            redraw()
        } else if selectedCamera == nil, fileSourceName == nil, cameraMessage == "Camera disconnected" || cameraMessage == nil,
                  let ext = cameras.first(where: { $0.id == lastCamera }) ?? cameras.first(where: \.isExternal) {
            selectCamera(ext.id)
        }
    }

    func refreshCameras() { cameras = CameraManager.cameras() }

    private func stopFileSource() {
        fileTimer?.invalidate()
        fileTimer = nil
        fileSourceName = nil
    }

    /// Views a saved image through the same pipeline and tools as the live camera.
    func openImage(_ url: URL? = nil) {
        var target = url
        if target == nil {
            #if os(macOS)
            let panel = NSOpenPanel()
            panel.allowedContentTypes = [.image]
            panel.directoryURL = saveFolder
            guard panel.runModal() == .OK else { return }
            target = panel.url
            #else
            importPurpose = .open
            showImporter = true
            return
            #endif
        }
        guard let target, let img = loadImage(target),
              let pb = processor.pixelBuffer(from: img) else { showToast("Could not open image"); return }
        selectCamera(nil)
        annotations.removeAll()
        fileSourceName = target.lastPathComponent
        cameraActive = true
        cameraMessage = nil
        let p = processor
        let t = Timer(timeInterval: 1.0 / 15, repeats: true) { _ in
            p.queue.async { p.process(pb, time: CMClockGetTime(CMClockGetHostTimeClock())) }
        }
        RunLoop.main.add(t, forMode: .common)
        fileTimer = t
    }

    /// nil releases the camera.
    func selectCamera(_ id: String?, format: Int? = nil) {
        stopFileSource()
        guard let id else {
            if isRecording || isTimelapse { stopRecording() }
            selectedCamera = nil
            cameraActive = false
            formats = []
            camera.stop()
            cameraMessage = "Camera released"
            redraw()
            return
        }
        frozen = false
        selectedCamera = id
        formats = CameraManager.formats(for: id)
        selectedFormat = format ?? formats.first?.id
        cameraMessage = "Connecting…"
        camera.start(cameraID: id, formatIndex: selectedFormat) { [weak self] error in
            guard let self else { return }
            if let error {
                self.cameraActive = false
                self.cameraMessage = error
            } else {
                self.cameraActive = true
                self.cameraMessage = nil
                self.lastCamera = id
                self.stats.focusPeak = 0
                self.save()
            }
        }
    }

    // MARK: Image controls

    func applyMode(_ mode: ScopeMode) {
        var s = settings
        s.resetLook()
        mode.apply(&s)
        settings = s
        modeID = mode.id
    }

    func resetLook() {
        var s = settings
        s.resetLook()
        settings = s
        modeID = "general"
    }

    func rotate(by turns: Int) {
        settings.rotation = ((settings.rotation + turns) % 4 + 4) % 4
    }

    func autoWhiteBalance() { processor.requestAutoWhiteBalance() }
    func resetWhiteBalance() { settings.wbGains = [1, 1, 1]; settings.temperature = 0; settings.tint = 0 }
    func captureFlatField() { processor.requestFlatField() }
    func clearFlatField() { processor.clearFlatField(); hasFlatField = false; settings.useFlatField = false }

    // MARK: Geometry / navigation

    var geometry: ViewGeometry {
        ViewGeometry(imageSize: imageSize, viewSize: viewSize, zoom: zoom, requestedCenter: center)
    }

    func zoom(by factor: CGFloat, at viewPoint: CGPoint? = nil) {
        let vp = viewPoint ?? CGPoint(x: viewSize.width / 2, y: viewSize.height / 2)
        let before = geometry.viewToImage(vp)
        zoom = min(max(zoom * factor, 1), 40)
        let after = geometry.viewToImage(vp)
        center = ViewGeometry(imageSize: imageSize, viewSize: viewSize, zoom: zoom,
                              requestedCenter: CGPoint(x: geometry.center.x + before.x - after.x,
                                                       y: geometry.center.y + before.y - after.y)).center
        redraw()
    }

    func zoomToFit() {
        zoom = 1
        center = CGPoint(x: imageSize.width / 2, y: imageSize.height / 2)
        redraw()
    }

    func zoomActualPixels() {
        #if os(macOS)
        let backing = NSScreen.main?.backingScaleFactor ?? 2
        #else
        let backing = scopeView?.contentScaleFactor ?? 2
        #endif
        zoom = max(1, (1 / backing) / geometry.fitScale)
        redraw()
    }

    func panBy(dx: CGFloat, dy: CGFloat) {
        let g = geometry
        center = ViewGeometry(imageSize: imageSize, viewSize: viewSize, zoom: zoom,
                              requestedCenter: CGPoint(x: g.center.x + dx / g.scale, y: g.center.y + dy / g.scale)).center
        redraw()
    }

    func panBegan(_ vp: CGPoint) {
        panStartView = vp
        panStartCenter = geometry.center
    }

    func panMoved(_ vp: CGPoint) {
        let s = geometry.scale
        center = ViewGeometry(imageSize: imageSize, viewSize: viewSize, zoom: zoom,
                              requestedCenter: CGPoint(x: panStartCenter.x - (vp.x - panStartView.x) / s,
                                                       y: panStartCenter.y - (vp.y - panStartView.y) / s)).center
        redraw()
    }

    // MARK: Mouse / tools

    private func clampToImage(_ p: CGPoint) -> CGPoint {
        CGPoint(x: min(max(p.x, 0), imageSize.width), y: min(max(p.y, 0), imageSize.height))
    }

    func mouseDown(_ vp: CGPoint, clicks: Int) {
        let p = clampToImage(geometry.viewToImage(vp))
        switch tool {
        case .pan:
            if clicks == 2 { zoom > 1.01 ? zoomToFit() : zoom(by: 3, at: vp) } else { panBegan(vp) }
        case .line, .calibrate:
            draft = Annotation(kind: .line, points: [p, p])
        case .rect:
            draft = Annotation(kind: .rect, points: [p, p])
        case .circle:
            draft = Annotation(kind: .circle, points: [p, p])
        case .angle:
            if var d = draft, d.kind == .angle {
                d.points[d.points.count - 1] = p
                if d.points.count == 3 { annotations.append(d); draft = nil } else { d.points.append(p); draft = d }
            } else {
                draft = Annotation(kind: .angle, points: [p, p])
            }
        case .polygon:
            if clicks >= 2 {
                finishPolygon()
            } else if var d = draft, d.kind == .polygon {
                d.points[d.points.count - 1] = p
                d.points.append(p)
                draft = d
            } else {
                draft = Annotation(kind: .polygon, points: [p, p])
            }
        case .marker:
            annotations.append(Annotation(kind: .marker, points: [p], group: markerGroup))
        case .text:
            pendingTextPoint = p
        }
    }

    func mouseDragged(_ vp: CGPoint) {
        let p = clampToImage(geometry.viewToImage(vp))
        switch tool {
        case .pan: panMoved(vp)
        case .line, .calibrate, .rect, .circle:
            if var d = draft, d.points.count == 2 { d.points[1] = p; draft = d }
        case .angle, .polygon:
            if var d = draft { d.points[d.points.count - 1] = p; draft = d }
        default: break
        }
    }

    func mouseUp(_ vp: CGPoint) {
        switch tool {
        case .line, .calibrate, .rect, .circle:
            guard let d = draft else { return }
            draft = nil
            guard Annotation.dist(d.points[0], d.points[1]) > 2 else { return }
            if tool == .calibrate {
                pendingCalibrationPixels = d.pixelLength
            } else {
                annotations.append(d)
            }
        default: break
        }
    }

    func mouseMoved(_ vp: CGPoint) {
        let p = geometry.viewToImage(vp)
        if var d = draft, d.kind == .angle || d.kind == .polygon {
            d.points[d.points.count - 1] = clampToImage(p)
            draft = d
        }
        let x = Int(p.x), y = Int(p.y)
        if let (r, g, b) = processor.color(atX: x, y: y) {
            stats.cursor = String(format: "x %d  y %d   R %d  G %d  B %d   #%02X%02X%02X", x, y, r, g, b, r, g, b)
        } else {
            stats.cursor = ""
        }
    }

    func mouseExited() { stats.cursor = "" }

    /// `closing` is used by the on-screen Finish button, where the trailing preview point
    /// duplicates the last placed point.
    func finishPolygon(closing: Bool = false) {
        guard var d = draft, d.kind == .polygon else { return }
        _ = closing
        d.points.removeLast()
        if d.points.count >= 2, let last = d.points.last, Annotation.dist(last, d.points[d.points.count - 2]) < 0.5 {
            d.points.removeLast()
        }
        draft = nil
        if d.points.count >= 3 { annotations.append(d) }
    }

    func cancelDraft() { draft = nil }

    func undoAnnotation() {
        if draft != nil { draft = nil } else if !annotations.isEmpty { annotations.removeLast() }
    }

    func addText(_ text: String) {
        defer { pendingTextPoint = nil }
        guard let p = pendingTextPoint, !text.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        annotations.append(Annotation(kind: .text, points: [p], text: text))
    }

    // MARK: Calibration

    var measureScale: MeasureScale {
        guard let id = activeCalibration, let c = calibrations.first(where: { $0.id == id }) else { return MeasureScale() }
        let dim = Double(max(imageSize.width, imageSize.height))
        guard dim > 0 else { return MeasureScale() }
        return MeasureScale(micronsPerPixel: c.micronsPerPixel * c.refDimension / dim, unit: c.unit)
    }

    func addCalibration(name: String, length: Double, unit: LengthUnit) {
        defer { pendingCalibrationPixels = nil }
        guard let px = pendingCalibrationPixels, px > 0, length > 0 else { return }
        let n = name.trimmingCharacters(in: .whitespaces)
        let c = Calibration(name: n.isEmpty ? "Calibration \(calibrations.count + 1)" : n,
                            micronsPerPixel: length * unit.microns / px,
                            refDimension: Double(max(imageSize.width, imageSize.height)), unit: unit)
        calibrations.append(c)
        activeCalibration = c.id
        tool = .line
        showToast("Calibrated: 1 px = \(formatNumber(c.micronsPerPixel)) µm")
    }

    func deleteCalibration(_ id: UUID) {
        calibrations.removeAll { $0.id == id }
        if activeCalibration == id { activeCalibration = nil }
    }

    var scene: OverlayScene {
        OverlayScene(imageSize: imageSize, options: overlay, annotations: annotations, draft: draft, scale: measureScale)
    }

    var markerCounts: [Int] {
        var c = [Int](repeating: 0, count: Annotation.groupNames.count)
        for a in annotations where a.kind == .marker { c[a.group % c.count] += 1 }
        return c
    }

    // MARK: Stills

    private func timestamp() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        return f.string(from: Date())
    }

    private func ensureFolder(_ url: URL) -> Bool {
        do { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true); return true }
        catch { showToast("Cannot create \(url.path)"); return false }
    }

    private func uniqueURL(in folder: URL, base: String, ext: String) -> URL {
        var url = folder.appendingPathComponent("\(base).\(ext)")
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent("\(base)_\(n).\(ext)")
            n += 1
        }
        return url
    }

    private func renderedStill() -> CGImage? {
        guard var cg = processor.currentImage() else { return nil }
        if burnOverlays { cg = OverlayRenderer.burn(scene, into: cg) }
        return cg
    }

    private func write(_ image: CGImage, to url: URL) -> Bool {
        let type: UTType = stillFormat == .png ? .png : stillFormat == .jpeg ? .jpeg : .tiff
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else { return false }
        var description = "Captured with mScope"
        let scale = measureScale
        if let mpp = scale.micronsPerPixel { description += String(format: "; 1 px = %.5g µm", mpp) }
        let props: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: 0.93,
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFSoftware: "mScope",
                                             kCGImagePropertyTIFFImageDescription: description],
        ]
        CGImageDestinationAddImage(dest, image, props as CFDictionary)
        return CGImageDestinationFinalize(dest)
    }

    func captureStill() {
        guard let cg = renderedStill() else { showToast("No image to capture"); return }
        guard ensureFolder(saveFolder) else { return }
        let url = uniqueURL(in: saveFolder, base: "mScope_\(timestamp())", ext: stillFormat.ext)
        if write(cg, to: url) {
            lastSavedURL = url
            showToast("Saved \(url.lastPathComponent)")
            #if os(iOS)
            if saveToPhotos { addToPhotos(url, video: false) }
            #endif
        } else {
            showToast("Could not save image")
        }
    }

    func copyStill() {
        guard let cg = renderedStill() else { showToast("No image to copy"); return }
        #if os(macOS)
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects([NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))])
        #else
        UIPasteboard.general.image = UIImage(cgImage: cg)
        #endif
        showToast("Copied to clipboard")
    }

    #if os(macOS)
    func chooseSaveFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = saveFolder
        if panel.runModal() == .OK, let url = panel.url { saveFolder = url }
    }

    func openSaveFolder() {
        guard ensureFolder(saveFolder) else { return }
        NSWorkspace.shared.open(saveFolder)
    }

    func revealLastSaved() {
        if let url = lastSavedURL { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    }
    #else
    /// Opens the Files app at the app's Documents folder.
    func openSaveFolder() {
        guard ensureFolder(saveFolder), let url = URL(string: "shareddocuments://" + saveFolder.path) else { return }
        UIApplication.shared.open(url)
    }

    func revealLastSaved() { openSaveFolder() }

    func addToPhotos(_ url: URL, video: Bool) {
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                DispatchQueue.main.async { self.showToast("Photos access is off — saved to Files only") }
                return
            }
            PHPhotoLibrary.shared().performChanges({
                if video {
                    PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
                } else {
                    PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: url)
                }
            }) { ok, _ in
                if !ok { DispatchQueue.main.async { self.showToast("Could not add to Photos — saved to Files only") } }
            }
        }
    }
    #endif

    private func loadImage(_ url: URL) -> CIImage? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else { return nil }
        return CIImage(data: data, options: [.applyOrientationProperty: true])
    }

    /// Result of the iPad document picker.
    func handleImport(_ result: Result<URL, Error>) {
        guard case .success(let url) = result else { return }
        switch importPurpose {
        case .open: openImage(url)
        case .reference: setReference(from: url)
        }
    }

    private func setReference(from url: URL) {
        guard let img = loadImage(url) else { showToast("Could not open image"); return }
        referenceImage = img
        if compareMode == .off { compareMode = .blend }
    }

    // MARK: Video & time-lapse

    func toggleRecording() {
        if isRecording || isTimelapse { stopRecording() } else { startRecording(timelapse: false) }
    }

    func toggleTimelapse() {
        if isRecording || isTimelapse { stopRecording() } else { startRecording(timelapse: true) }
    }

    private func startRecording(timelapse: Bool) {
        guard cameraActive else { showToast("No camera"); return }
        guard ensureFolder(saveFolder) else { return }
        let stamp = timestamp()
        if timelapse && !timelapseAsVideo {
            let folder = saveFolder.appendingPathComponent("Timelapse_\(stamp)", isDirectory: true)
            guard ensureFolder(folder) else { return }
            timelapseFolder = folder
            timelapseFrames = 0
            isTimelapse = true
            recordingStart = Date()
            let t = Timer(timeInterval: max(timelapseInterval, 0.2), repeats: true) { [weak self] _ in self?.timelapseTick() }
            RunLoop.main.add(t, forMode: .common)
            timelapseTimer = t
            timelapseTick()
            return
        }
        let url = uniqueURL(in: saveFolder, base: (timelapse ? "mScope_timelapse_" : "mScope_") + stamp, ext: "mov")
        processor.startRecording(url: url, codec: videoCodec, timelapseInterval: timelapse ? max(timelapseInterval, 0.1) : nil)
        isRecording = !timelapse
        isTimelapse = timelapse
        recordingStart = Date()
    }

    private func timelapseTick() {
        guard let folder = timelapseFolder, let cg = renderedStill() else { return }
        timelapseFrames += 1
        let url = folder.appendingPathComponent(String(format: "frame_%05d.%@", timelapseFrames, stillFormat.ext))
        _ = write(cg, to: url)
    }

    func stopRecording() {
        recordingStart = nil
        if let t = timelapseTimer {
            t.invalidate()
            timelapseTimer = nil
            isTimelapse = false
            lastSavedURL = timelapseFolder
            showToast("Time-lapse: \(timelapseFrames) frames saved")
            timelapseFolder = nil
            return
        }
        isRecording = false
        isTimelapse = false
        processor.stopRecording { [weak self] url, frames in
            DispatchQueue.main.async {
                if let url {
                    self?.lastSavedURL = url
                    self?.showToast("Saved \(url.lastPathComponent) (\(frames) frames)")
                    #if os(iOS)
                    if self?.saveToPhotos == true { self?.addToPhotos(url, video: true) }
                    #endif
                } else {
                    self?.showToast("Recording was empty — nothing saved")
                }
            }
        }
    }

    // MARK: Compare

    func loadReference() {
        #if os(macOS)
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.directoryURL = saveFolder
        if panel.runModal() == .OK, let url = panel.url { setReference(from: url) }
        #else
        importPurpose = .reference
        showImporter = true
        #endif
    }

    func useCurrentAsReference() {
        guard let cg = processor.currentImage() else { showToast("No image"); return }
        referenceImage = CIImage(cgImage: cg)
        if compareMode == .off { compareMode = .blend }
        showToast("Reference frame stored")
    }

    // MARK: Export

    func exportCSV() {
        let scale = measureScale
        var rows = ["#,Type,Length,Length unit,Area,Area unit,Angle (deg),Text,Points (px)"]
        for (i, a) in annotations.enumerated() {
            var length = "", lu = "", area = "", au = "", angle = ""
            if [.line, .circle, .rect, .polygon].contains(a.kind) {
                let (v, u) = scale.lengthValue(a.pixelLength); length = String(format: "%.4f", v); lu = u
            }
            if [.circle, .rect, .polygon].contains(a.kind) {
                let (v, u) = scale.areaValue(a.pixelArea); area = String(format: "%.4f", v); au = u
            }
            if a.kind == .angle { angle = String(format: "%.2f", a.angleDegrees) }
            let type = a.kind == .circle ? "Circle (diameter)" : a.kind == .rect ? "Rectangle (perimeter)"
                : a.kind == .polygon ? "Polygon (perimeter)" : a.typeName
            let pts = a.points.map { String(format: "%.1f;%.1f", $0.x, $0.y) }.joined(separator: " ")
            let text = "\"" + a.text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
            rows.append("\(i + 1),\(type),\(length),\(lu),\(area),\(au),\(angle),\(text),\(pts)")
        }
        let name = "mScope_measurements_\(timestamp()).csv"
        #if os(macOS)
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = name
        panel.directoryURL = saveFolder
        guard panel.runModal() == .OK, let url = panel.url else { return }
        #else
        guard ensureFolder(saveFolder) else { return }
        let url = saveFolder.appendingPathComponent(name)
        #endif
        do {
            try rows.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
            lastSavedURL = url
            showToast("Exported \(url.lastPathComponent)")
        } catch {
            showToast("Export failed")
        }
    }
}
