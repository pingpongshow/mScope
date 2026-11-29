import SwiftUI
import MetalKit
import CoreImage
import CoreImage.CIFilterBuiltins

/// Metal-backed live view. Draws the latest processed frame with zoom/pan and display-only
/// aids (focus peaking, reference comparison), and forwards mouse input to AppState.
final class ScopeMTKView: MTKView {
    #if os(iOS)
    private weak var doubleTap: UITapGestureRecognizer?
    private weak var twoFingerPan: UIPanGestureRecognizer?
    private weak var pinch: UIPinchGestureRecognizer?
    #endif
    weak var state: AppState?
    private let ciContext: CIContext
    private let queue: MTLCommandQueue
    private let lock = NSLock()
    private var latest: CIImage?
    #if os(macOS)
    private var trackingArea: NSTrackingArea?
    #endif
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
        #if os(macOS)
        layer?.isOpaque = true
        #else
        layer.isOpaque = true
        isMultipleTouchEnabled = true
        setupGestures()
        #endif
    }

    required init(coder: NSCoder) { fatalError() }

    /// Called from the capture queue.
    func setImage(_ image: CIImage?) {
        lock.lock(); latest = image; lock.unlock()
        DispatchQueue.main.async { self.requestRedraw() }
    }

    func requestRedraw() {
        #if os(macOS)
        needsDisplay = true
        #else
        setNeedsDisplay()
        #endif
    }

    override func draw(_ dirtyRect: CGRect) {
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

    #if os(macOS)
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
        requestRedraw()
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
    #else

    // MARK: Input (touch)

    override func layoutSubviews() {
        super.layoutSubviews()
        state?.viewSize = bounds.size
        setNeedsDisplay()
    }

    private func setupGestures() {
        let drag = UIPanGestureRecognizer(target: self, action: #selector(onDrag(_:)))
        drag.maximumNumberOfTouches = 1
        let two = UIPanGestureRecognizer(target: self, action: #selector(onTwoFingerPan(_:)))
        two.minimumNumberOfTouches = 2
        two.maximumNumberOfTouches = 2
        two.allowedScrollTypesMask = .all            // trackpad / mouse-wheel scrolling pans
        let pin = UIPinchGestureRecognizer(target: self, action: #selector(onPinch(_:)))
        let dbl = UITapGestureRecognizer(target: self, action: #selector(onDoubleTap(_:)))
        dbl.numberOfTapsRequired = 2
        let tap = UITapGestureRecognizer(target: self, action: #selector(onTap(_:)))
        tap.require(toFail: dbl)
        let hover = UIHoverGestureRecognizer(target: self, action: #selector(onHover(_:)))
        for g in [drag, two, pin, dbl, tap, hover] as [UIGestureRecognizer] {
            g.delegate = self
            addGestureRecognizer(g)
        }
        doubleTap = dbl; twoFingerPan = two; pinch = pin
    }

    private var touchDown: CGPoint?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        if event?.allTouches?.count == 1, let t = touches.first { touchDown = t.location(in: self) }
        super.touchesBegan(touches, with: event)
    }

    private static let dragTools: Set<Tool> = [.pan, .line, .rect, .circle, .calibrate]

    /// One finger: drives the active tool. Drag tools draw while dragging; click tools
    /// (angle, polygon, count, note) preview while dragging and place a point on release.
    @objc private func onDrag(_ g: UIPanGestureRecognizer) {
        guard let state else { return }
        let p = g.location(in: self)
        let drags = Self.dragTools.contains(state.tool)
        switch g.state {
        case .began:
            if drags {
                // The recogniser only begins after ~10 pt of travel; start from where the finger landed.
                state.mouseDown(touchDown ?? p, clicks: 1)
                state.mouseDragged(p)
            } else {
                state.mouseMoved(p)
            }
        case .changed:
            if drags { state.mouseDragged(p) } else { state.mouseMoved(p) }
        case .ended:
            if drags { state.mouseUp(p) } else { state.mouseDown(p, clicks: 1) }
        case .cancelled, .failed:
            if drags { state.cancelDraft() }
        default: break
        }
    }

    @objc private func onTwoFingerPan(_ g: UIPanGestureRecognizer) {
        guard let state, g.state == .changed else { return }
        let t = g.translation(in: self)
        state.panBy(dx: -t.x, dy: -t.y)
        g.setTranslation(.zero, in: self)
    }

    @objc private func onPinch(_ g: UIPinchGestureRecognizer) {
        guard let state, g.state == .changed else { return }
        state.zoom(by: g.scale, at: g.location(in: self))
        g.scale = 1
    }

    @objc private func onTap(_ g: UITapGestureRecognizer) {
        guard let state else { return }
        let p = g.location(in: self)
        if state.tool == .pan {
            state.mouseMoved(p)                       // show the pixel readout
        } else if !Self.dragTools.contains(state.tool) {
            state.mouseDown(p, clicks: 1)
        }
    }

    @objc private func onDoubleTap(_ g: UITapGestureRecognizer) {
        state?.mouseDown(g.location(in: self), clicks: 2)
    }

    @objc private func onHover(_ g: UIHoverGestureRecognizer) {
        guard let state else { return }
        switch g.state {
        case .began, .changed: state.mouseMoved(g.location(in: self))
        default: state.mouseExited()
        }
    }
    #endif
}

#if os(iOS)
extension ScopeMTKView: UIGestureRecognizerDelegate {
    override func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        if g === doubleTap { return state?.tool == .pan }
        return true
    }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        (g === twoFingerPan && other === pinch) || (g === pinch && other === twoFingerPan)
    }
}
#endif

#if os(macOS)
struct ScopeViewRepresentable: NSViewRepresentable {
    let state: AppState

    func makeNSView(context: Context) -> ScopeMTKView {
        let v = ScopeMTKView(state: state)
        state.scopeView = v
        return v
    }

    func updateNSView(_ nsView: ScopeMTKView, context: Context) {
        nsView.requestRedraw()
    }
}
#else
struct ScopeViewRepresentable: UIViewRepresentable {
    let state: AppState

    func makeUIView(context: Context) -> ScopeMTKView {
        let v = ScopeMTKView(state: state)
        state.scopeView = v
        return v
    }

    func updateUIView(_ uiView: ScopeMTKView, context: Context) {
        uiView.requestRedraw()
    }
}
#endif
