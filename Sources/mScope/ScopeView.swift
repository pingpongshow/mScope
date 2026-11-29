import SwiftUI
import MetalKit
import CoreImage
import CoreImage.CIFilterBuiltins

/// Metal-backed live view. Draws the latest processed frame with zoom/pan and display-only
/// aids (focus peaking, reference comparison), and forwards mouse input to AppState.
final class ScopeMTKView: MTKView {
    weak var state: AppState?
    private let ciContext: CIContext
    private let queue: MTLCommandQueue
    private let lock = NSLock()
    private var latest: CIImage?
    private var trackingArea: NSTrackingArea?
    private let srgb = CGColorSpace(name: CGColorSpace.sRGB)!

    init(state: AppState) {
        self.state = state
        let dev = state.processor.device
        ciContext = state.processor.context
        queue = dev.makeCommandQueue()!
        super.init(frame: .zero, device: dev)
        framebufferOnly = false
        colorPixelFormat = .bgra8Unorm
        isPaused = true
        enableSetNeedsDisplay = true
        clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        layer?.isOpaque = true
    }

    required init(coder: NSCoder) { fatalError() }

    /// Called from the capture queue.
    func setImage(_ image: CIImage?) {
        lock.lock(); latest = image; lock.unlock()
        DispatchQueue.main.async { self.needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let state, let drawable = currentDrawable, let buffer = queue.makeCommandBuffer() else { return }
        lock.lock(); let frame = latest; lock.unlock()

        let size = drawableSize
        let bounds = CGRect(origin: .zero, size: size)
        var out = CIImage(color: .black).cropped(to: bounds)

        if var img = frame, state.cameraActive || state.frozen {
            let e = img.extent
            img = applyCompare(img, state: state)
            if state.focusPeaking { img = applyPeaking(img) }

            let geo = ViewGeometry(imageSize: e.size, viewSize: size, zoom: state.zoom, requestedCenter: state.center)
            let s = geo.scale
            let origin = geo.imageToView(.zero)           // top-left of image in y-down drawable pixels
            if s > 2.5 { img = img.samplingNearest() }     // show true pixels when zoomed far in
            let t = CGAffineTransform(translationX: origin.x, y: size.height - origin.y - e.height * s).scaledBy(x: s, y: s)
            out = img.transformed(by: t).cropped(to: bounds).composited(over: out)
        }

        let dest = CIRenderDestination(width: Int(size.width), height: Int(size.height),
                                       pixelFormat: colorPixelFormat, commandBuffer: buffer) { drawable.texture }
        dest.colorSpace = srgb
        _ = try? ciContext.startTask(toRender: out, from: bounds, to: dest, at: .zero)
        buffer.present(drawable)
        buffer.commit()
    }

    private func applyPeaking(_ img: CIImage) -> CIImage {
        let e = img.extent
        let edges = CIFilter.edges()
        edges.inputImage = img.clampedToExtent()
        edges.intensity = 10
        let m = CIFilter.colorMatrix()
        m.inputImage = edges.outputImage?.cropped(to: e)
        // Sum the channels, subtract a floor so only strong edges light up, and paint them red.
        m.rVector = CIVector(x: 2, y: 2, z: 2, w: 0)
        m.gVector = CIVector(x: 0, y: 0, z: 0, w: 0)
        m.bVector = CIVector(x: 0.6, y: 0.6, z: 0.6, w: 0)
        m.aVector = CIVector(x: 0, y: 0, z: 0, w: 0)
        m.biasVector = CIVector(x: -0.35, y: 0, z: -0.1, w: 1)
        let clamp = CIFilter.colorClamp()
        clamp.inputImage = m.outputImage
        let add = CIFilter.additionCompositing()
        add.inputImage = clamp.outputImage
        add.backgroundImage = img
        return add.outputImage?.cropped(to: e) ?? img
    }

    private func applyCompare(_ img: CIImage, state: AppState) -> CIImage {
        guard state.compareMode != .off, let reference = state.referenceImage else { return img }
        let e = img.extent, r = reference.extent
        guard r.width > 0, r.height > 0 else { return img }
        let ref = reference.transformed(by: CGAffineTransform(scaleX: e.width / r.width, y: e.height / r.height)).cropped(to: e)
        let amount = CGFloat(state.compareAmount)
        switch state.compareMode {
        case .off:
            return img
        case .blend:
            let f = CIFilter.dissolveTransition()
            f.inputImage = img
            f.targetImage = ref
            f.time = Float(amount)
            return f.outputImage?.cropped(to: e) ?? img
        case .split:
            let x = e.width * amount
            let left = ref.cropped(to: CGRect(x: 0, y: 0, width: x, height: e.height))
            let line = CIImage(color: .white).cropped(to: CGRect(x: x - 1, y: 0, width: 2, height: e.height))
            return line.composited(over: left.composited(over: img))
        case .difference:
            let f = CIFilter.differenceBlendMode()
            f.inputImage = ref
            f.backgroundImage = img
            let gain = CIFilter.exposureAdjust()
            gain.inputImage = f.outputImage
            gain.ev = Float(amount * 4)
            let m = CIFilter.colorMatrix()
            m.inputImage = gain.outputImage
            m.aVector = CIVector(x: 0, y: 0, z: 0, w: 0)
            m.biasVector = CIVector(x: 0, y: 0, z: 0, w: 1)
            return m.outputImage?.cropped(to: e) ?? img
        }
    }

    // MARK: Input

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let t = NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                               owner: self, userInfo: nil)
        addTrackingArea(t)
        trackingArea = t
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        state?.viewSize = newSize
        needsDisplay = true
    }

    private func point(_ e: NSEvent) -> CGPoint {
        let p = convert(e.locationInWindow, from: nil)
        return CGPoint(x: p.x, y: bounds.height - p.y)
    }

    override func mouseDown(with e: NSEvent) {
        window?.makeFirstResponder(self)
        state?.mouseDown(point(e), clicks: e.clickCount)
    }
    override func mouseDragged(with e: NSEvent) { state?.mouseDragged(point(e)) }
    override func mouseUp(with e: NSEvent) { state?.mouseUp(point(e)) }
    override func mouseMoved(with e: NSEvent) { state?.mouseMoved(point(e)) }
    override func mouseExited(with e: NSEvent) { state?.mouseExited() }

    override func rightMouseDown(with e: NSEvent) { state?.panBegan(point(e)) }
    override func rightMouseDragged(with e: NSEvent) { state?.panMoved(point(e)) }
    override func otherMouseDown(with e: NSEvent) { state?.panBegan(point(e)) }
    override func otherMouseDragged(with e: NSEvent) { state?.panMoved(point(e)) }

    override func scrollWheel(with e: NSEvent) {
        guard let state else { return }
        if e.hasPreciseScrollingDeltas && !e.modifierFlags.contains(.command) && state.zoom > 1.001 {
            // Trackpad two-finger scroll pans when zoomed in.
            state.panBy(dx: -e.scrollingDeltaX, dy: -e.scrollingDeltaY)
        } else {
            let d = e.hasPreciseScrollingDeltas ? e.scrollingDeltaY * 0.01 : e.scrollingDeltaY * 0.1
            state.zoom(by: exp(d), at: point(e))
        }
    }

    override func magnify(with e: NSEvent) {
        state?.zoom(by: 1 + e.magnification, at: point(e))
    }

    override func keyDown(with e: NSEvent) {
        guard let state else { super.keyDown(with: e); return }
        switch e.keyCode {
        case 53: state.cancelDraft()                       // esc
        case 36, 76: state.finishPolygon()                 // return / enter
        case 51, 117: state.undoAnnotation()               // delete
        default: super.keyDown(with: e)
        }
    }
}

struct ScopeViewRepresentable: NSViewRepresentable {
    let state: AppState

    func makeNSView(context: Context) -> ScopeMTKView {
        let v = ScopeMTKView(state: state)
        state.scopeView = v
        return v
    }

    func updateNSView(_ nsView: ScopeMTKView, context: Context) {
        nsView.needsDisplay = true
    }
}
