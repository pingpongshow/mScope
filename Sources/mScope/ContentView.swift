import SwiftUI

struct ContentView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        layout
        .onAppear { state.startup() }
        #if os(iOS)
        .fileImporter(isPresented: $state.showImporter, allowedContentTypes: [.image]) { state.handleImport($0) }
        #endif
        .sheet(isPresented: Binding(get: { state.pendingCalibrationPixels != nil },
                                    set: { if !$0 { state.pendingCalibrationPixels = nil } })) {
            CalibrationSheet()
        }
        .sheet(isPresented: Binding(get: { state.pendingTextPoint != nil },
                                    set: { if !$0 { state.pendingTextPoint = nil } })) {
            TextNoteSheet()
        }
    }
}

extension ContentView {
    #if os(macOS)
    private var layout: some View {
        VStack(spacing: 0) {
            TopBar()
            Divider()
            HStack(spacing: 0) {
                ToolStrip()
                Divider()
                ViewerArea()
                if state.showInspector {
                    Divider()
                    InspectorView().frame(width: Metrics.inspectorW)
                }
            }
            Divider()
            StatusBar(stats: state.stats)
        }
        .frame(minWidth: 980, minHeight: 620)
    }
    #else
    /// Wide (landscape) puts the inspector beside the image; narrow (portrait, Split View) puts it underneath.
    private var layout: some View {
        GeometryReader { geo in
            let wide = geo.size.width >= 900
            VStack(spacing: 0) {
                TopBar()
                Divider()
                HStack(spacing: 0) {
                    ToolStrip()
                    Divider()
                    ViewerArea()
                    if state.showInspector && wide {
                        Divider()
                        InspectorView().frame(width: Metrics.inspectorW)
                    }
                }
                if state.showInspector && !wide {
                    Divider()
                    InspectorView().frame(height: min(400, geo.size.height * 0.42))
                }
                Divider()
                StatusBar(stats: state.stats)
            }
        }
    }
    #endif
}

// MARK: - Top bar

struct TopBar: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        #if os(macOS)
        bar
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(.bar)
        #else
        ScrollView(.horizontal, showsIndicators: false) {
            bar.buttonStyle(.bordered)
                .padding(.horizontal, 10).padding(.vertical, 7)
        }
        .background(.bar)
        #endif
    }

    private var bar: some View {
        HStack(spacing: 10) {
            #if os(iOS)
            Button { state.openImage() } label: { Image(systemName: "photo.on.rectangle") }
                .help("Open an image from Files")
            #endif
            Picker("", selection: Binding(get: { state.selectedCamera ?? "" },
                                          set: { state.selectCamera($0.isEmpty ? nil : $0) })) {
                Text(state.fileSourceName.map { "Image: \($0)" } ?? "No camera (released)").tag("")
                ForEach(state.cameras) { c in Text(c.name).tag(c.id) }
            }
            .labelsHidden().lineLimit(1).frame(width: 190)
            .help("Camera / microscope. Choose “No camera” to release the device for other apps.")

            if state.formats.count > 1 {
                Picker("", selection: Binding(get: { state.selectedFormat ?? -1 },
                                              set: { state.selectCamera(state.selectedCamera, format: $0) })) {
                    ForEach(state.formats) { f in Text(f.label).tag(f.id) }
                }
                .labelsHidden().frame(width: 170).help("Resolution")
            }

            Menu {
                ForEach(ScopeMode.all) { m in
                    Button { state.applyMode(m) } label: { Label(m.name, systemImage: m.icon) }
                }
            } label: {
                let m = ScopeMode.all.first { $0.id == state.modeID } ?? ScopeMode.all[0]
                Label(m.name, systemImage: m.icon)
            }
            .frame(width: 210)
            .help("Subject mode — a starting look for the kind of specimen you're viewing")

            Divider().frame(height: 20)

            Group {
                toggle("arrow.left.and.right.righttriangle.left.righttriangle.right", $state.settings.flipH, "Flip horizontally (⇧⌘H)")
                toggle("arrow.up.and.down.righttriangle.up.righttriangle.down", $state.settings.flipV, "Flip vertically (⇧⌘V)")
                button("rotate.left", "Rotate 90° left (⌘[)") { state.rotate(by: -1) }
                button("rotate.right", "Rotate 90° right (⌘])") { state.rotate(by: 1) }
            }

            Divider().frame(height: 20)

            Group {
                button("minus.magnifyingglass", "Zoom out (⌘−)") { state.zoom(by: 1 / 1.5) }
                Text("\(Int((state.zoom * 100).rounded()))%").monospacedDigit().frame(width: 48)
                button("plus.magnifyingglass", "Zoom in (⌘+)") { state.zoom(by: 1.5) }
                button("arrow.up.left.and.arrow.down.right", "Fit to window (⌘0)") { state.zoomToFit() }
            }

            Spacer(minLength: 8)

            Toggle(isOn: $state.frozen) { Label("Freeze", systemImage: state.frozen ? "pause.circle.fill" : "pause.circle") }
                .toggleStyle(.button).help("Freeze the live image (⌘F). Adjustments still apply to the frozen frame.")

            Button { state.captureStill() } label: { Label("Still", systemImage: "camera.fill") }
                .help("Save a still image (⌘S)")

            Button { state.toggleRecording() } label: {
                Label(state.isRecording ? "Stop" : "Record", systemImage: state.isRecording ? "stop.circle.fill" : "record.circle")
                    .foregroundStyle(state.isRecording ? Color.red : Color.primary)
            }
            .disabled(state.isTimelapse)
            .help("Record video (⌘R)")

            Button { state.toggleTimelapse() } label: {
                Label(state.isTimelapse ? "Stop" : "Lapse", systemImage: state.isTimelapse ? "stop.circle.fill" : "timelapse")
                    .foregroundStyle(state.isTimelapse ? Color.red : Color.primary)
            }
            .disabled(state.isRecording)
            .help("Time-lapse — interval and output are set in the Capture tab")

            Toggle(isOn: $state.showInspector) { Image(systemName: "sidebar.right") }
                .toggleStyle(.button).help("Show or hide the inspector")
        }
    }

    private func toggle(_ icon: String, _ binding: Binding<Bool>, _ help: String) -> some View {
        Toggle(isOn: binding) { Image(systemName: icon) }.toggleStyle(.button).help(help)
    }

    private func button(_ icon: String, _ help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon) }.help(help)
    }
}

// MARK: - Tool strip

struct ToolStrip: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        VStack(spacing: 4) {
            ForEach(Tool.allCases) { t in
                Button { state.tool = t } label: {
                    Image(systemName: t.icon).font(.system(size: Metrics.toolW / 2)).frame(width: Metrics.toolW, height: Metrics.toolH)
                        .background(state.tool == t ? Color.accentColor.opacity(0.3) : .clear, in: RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).help(t.help)
                if t == .pan || t == .text { Divider().frame(width: 24) }
            }
            Spacer()
            Button { state.undoAnnotation() } label: { Image(systemName: "arrow.uturn.backward").frame(width: Metrics.toolW, height: Metrics.toolH - 2) }
                .buttonStyle(.plain).help("Undo last measurement (⌘Z)").disabled(state.annotations.isEmpty && state.draft == nil)
            Button { state.annotations.removeAll(); state.draft = nil } label: { Image(systemName: "trash").frame(width: Metrics.toolW, height: Metrics.toolH - 2) }
                .buttonStyle(.plain).help("Clear all measurements").disabled(state.annotations.isEmpty)
        }
        .padding(.vertical, 8).frame(width: Metrics.stripW)
        .background(.bar)
    }
}

// MARK: - Viewer

struct ViewerArea: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        ZStack {
            ScopeViewRepresentable(state: state)

            Canvas { ctx, size in
                let geo = ViewGeometry(imageSize: state.imageSize, viewSize: size, zoom: state.zoom, requestedCenter: state.center)
                let scene = state.scene
                ctx.withCGContext { cg in
                    OverlayRenderer.draw(scene, in: cg, canvasSize: size, toCanvas: geo.imageToView, pxScale: geo.scale, ui: 1)
                }
            }
            .opacity(state.cameraActive || state.frozen ? 1 : 0)
            .allowsHitTesting(false)

            if !state.cameraActive && !state.frozen { placeholder }

            VStack {
                HStack(alignment: .top, spacing: 8) {
                    if state.frozen { badge("FROZEN", .blue) }
                    if state.isRecording || state.isTimelapse { RecordingBadge() }
                    if state.compareMode != .off && state.referenceImage != nil { badge("COMPARE: \(state.compareMode.label.uppercased())", .purple) }
                    Spacer()
                    if state.showHistogram && state.cameraActive { HistogramView(stats: state.stats) }
                }
                Spacer()
                #if os(iOS)
                if let d = state.draft, d.kind == .polygon || d.kind == .angle {
                    HStack(spacing: 12) {
                        if d.kind == .polygon {
                            Button("Finish shape") { state.finishPolygon(closing: true) }.buttonStyle(.borderedProminent)
                        }
                        Button("Cancel") { state.cancelDraft() }.buttonStyle(.bordered)
                    }
                    .padding(8).background(.ultraThinMaterial, in: Capsule())
                }
                #endif
                if let toast = state.toast {
                    Text(toast).font(.callout).padding(.horizontal, 12).padding(.vertical, 7)
                        .background(.black.opacity(0.75), in: Capsule()).foregroundStyle(.white)
                        .onTapGesture { state.revealLastSaved() }
                        .help("Click to show the last saved file in Finder")
                        .padding(.bottom, 48)
                }
            }
            .padding(10)
        }
        .background(Color.black)
        .animation(.easeOut(duration: 0.2), value: state.toast)
    }

    private func badge(_ text: String, _ color: Color) -> some View {
        Text(text).font(.caption.bold()).padding(.horizontal, 8).padding(.vertical, 4)
            .background(color.opacity(0.85), in: Capsule()).foregroundStyle(.white)
    }

    private var placeholder: some View {
        VStack(spacing: 12) {
            Image(systemName: state.permissionDenied ? "lock.slash" : "video.slash").font(.system(size: 44)).foregroundStyle(.secondary)
            if state.permissionDenied {
                Text("Camera access is turned off").font(.title3)
                Text("Allow mScope in System Settings → Privacy & Security → Camera, then reopen the app.")
                    .foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 360)
                Button("Open Privacy Settings") {
                    #if os(macOS)
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera")!)
                    #else
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    #endif
                }
            } else {
                Text(state.cameraMessage ?? (state.cameras.isEmpty ? "No camera found" : "No camera selected")).font(.title3)
                Text("Plug in a USB microscope or camera, or pick one from the menu at the top left.")
                    .foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 360)
                if let cam = state.cameras.first(where: \.isExternal) ?? state.cameras.first {
                    Button("Connect \(cam.name)") { state.selectCamera(cam.id) }
                }
            }
        }
        .foregroundStyle(.white)
    }
}

struct RecordingBadge: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { t in
            let elapsed = Int(t.date.timeIntervalSince(state.recordingStart ?? t.date))
            HStack(spacing: 5) {
                Circle().fill(.white).frame(width: 7, height: 7).opacity(elapsed % 2 == 0 ? 1 : 0.35)
                Text(String(format: "%@ %02d:%02d:%02d", state.isTimelapse ? "TIME-LAPSE" : "REC",
                            elapsed / 3600, elapsed / 60 % 60, elapsed % 60)).monospacedDigit()
            }
            .font(.caption.bold()).padding(.horizontal, 8).padding(.vertical, 4)
            .background(Color.red.opacity(0.9), in: Capsule()).foregroundStyle(.white)
        }
    }
}

struct HistogramView: View {
    @ObservedObject var stats: LiveStats

    var body: some View {
        Canvas { ctx, size in
            guard stats.histogram.count == 3 else { return }
            let peak = max(stats.histogram.flatMap { $0[2..<254] }.max() ?? 0.01, 0.0001)
            let colors: [Color] = [.red, .green, .blue]
            for (i, ch) in stats.histogram.enumerated() {
                var path = Path()
                path.move(to: CGPoint(x: 0, y: size.height))
                for (x, v) in ch.enumerated() {
                    let h = min(CGFloat(v / peak), 1) * size.height
                    path.addLine(to: CGPoint(x: CGFloat(x) / 255 * size.width, y: size.height - h))
                }
                path.addLine(to: CGPoint(x: size.width, y: size.height))
                path.closeSubpath()
                ctx.blendMode = .plusLighter
                ctx.fill(path, with: .color(colors[i].opacity(0.75)))
            }
        }
        .frame(width: 180, height: 70)
        .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(.white.opacity(0.25)))
        .allowsHitTesting(false)
    }
}

// MARK: - Status bar

struct StatusBar: View {
    @EnvironmentObject var state: AppState
    @ObservedObject var stats: LiveStats

    var body: some View {
        #if os(macOS)
        row
        #else
        ScrollView(.horizontal, showsIndicators: false) { row }.background(.bar)
        #endif
    }

    private var row: some View {
        HStack(spacing: 14) {
            Text(verbatim: "\(Int(state.imageSize.width)) × \(Int(state.imageSize.height))")
            Text(state.fileSourceName != nil ? "image file" : state.cameraActive ? String(format: "%.0f fps", stats.fps) : "—")
            Divider().frame(height: 12)
            HStack(spacing: 6) {
                Text("Focus")
                FocusMeter(value: stats.focus, peak: stats.focusPeak)
                    .frame(width: 130, height: 8)
                    .onTapGesture { stats.focusPeak = stats.focus }
                    .help("Sharpness of the centre of the image. Turn the focus wheel until the bar reaches the peak marker. Click to reset the peak.")
            }
            Divider().frame(height: 12)
            let scale = state.measureScale
            if let mpp = scale.micronsPerPixel {
                Text("1 px = \(formatNumber(mpp)) µm").help("Active calibration")
            } else {
                Text("Uncalibrated").foregroundStyle(.orange).help("Use the calibrate tool to measure in real units")
            }
            Spacer()
            Text(stats.cursor)
            Text(state.tool.help).foregroundStyle(.secondary).lineLimit(1)
        }
        .font(.caption).monospacedDigit()
        .padding(.horizontal, 10).padding(.vertical, 4)
        .background(.bar)
    }
}

struct FocusMeter: View {
    let value: Double
    let peak: Double

    var body: some View {
        GeometryReader { g in
            let top = max(peak, 0.001)
            let frac = min(value / top, 1)
            ZStack(alignment: .leading) {
                Capsule().fill(.gray.opacity(0.3))
                Capsule().fill(frac > 0.92 ? Color.green : frac > 0.7 ? Color.yellow : Color.orange)
                    .frame(width: g.size.width * frac)
            }
        }
    }
}

// MARK: - Sheets

struct CalibrationSheet: View {
    @EnvironmentObject var state: AppState
    @State private var length = ""
    @State private var unit = LengthUnit.mm
    @State private var name = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Calibrate").font(.headline)
            Text(String(format: "The line you drew is %.1f pixels long. Enter the real length it covers.", state.pendingCalibrationPixels ?? 0))
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                TextField("Length", text: $length).frame(width: 110)
                    #if os(iOS)
                    .keyboardType(.decimalPad).textFieldStyle(.roundedBorder)
                    #endif
                Picker("", selection: $unit) { ForEach(LengthUnit.allCases) { Text($0.rawValue).tag($0) } }
                    .labelsHidden().frame(width: 80)
            }
            TextField("Profile name (e.g. “Max zoom” or “50×”)", text: $name)
            Text("Calibration only holds at the magnification and working distance used here — save one profile per zoom setting.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel") { state.pendingCalibrationPixels = nil }.keyboardShortcut(.cancelAction)
                Button("Save") { state.addCalibration(name: name, length: value ?? 0, unit: unit) }
                    .keyboardShortcut(.defaultAction).disabled((value ?? 0) <= 0)
            }
        }
        .padding(18).frame(width: 380)
    }

    private var value: Double? { Double(length.replacingOccurrences(of: ",", with: ".")) }
}

struct TextNoteSheet: View {
    @EnvironmentObject var state: AppState
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Add note").font(.headline)
            TextField("Label (e.g. “R12 cracked joint”)", text: $text).frame(width: 320)
            HStack {
                Spacer()
                Button("Cancel") { state.pendingTextPoint = nil }.keyboardShortcut(.cancelAction)
                Button("Add") { state.addText(text) }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
    }
}
