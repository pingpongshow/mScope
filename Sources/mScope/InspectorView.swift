import SwiftUI

enum InspectorTab: String, CaseIterable, Identifiable {
    case image = "Image", overlay = "Overlay", measure = "Measure", capture = "Capture", compare = "Compare"
    var id: String { rawValue }
}

struct InspectorView: View {
    @EnvironmentObject var state: AppState
    @State private var tab = InspectorTab.image

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $tab) {
                ForEach(InspectorTab.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().controlSize(.small).padding(8)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    switch tab {
                    case .image: ImageTab()
                    case .overlay: OverlayTab()
                    case .measure: MeasureTab()
                    case .capture: CaptureTab()
                    case .compare: CompareTab()
                    }
                }
                .padding(12)
            }
        }
        .background(.background)
    }
}

// MARK: - Building blocks

struct PanelSection<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title.uppercased()).font(.caption2.bold()).foregroundStyle(.secondary)
            content
        }
    }
}

struct SliderRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var neutral: Double = 0
    var format = "%.2f"

    var body: some View {
        VStack(spacing: 1) {
            HStack {
                Text(title).font(.callout)
                Spacer()
                Text(String(format: format, value)).font(.caption).monospacedDigit()
                    .foregroundStyle(value == neutral ? .secondary : .primary)
                Button { value = neutral } label: { Image(systemName: "arrow.counterclockwise").font(.caption2) }
                    .buttonStyle(.plain).opacity(value == neutral ? 0.2 : 0.8).help("Reset")
            }
            Slider(value: $value, in: range).controlSize(.small)
        }
    }
}

// MARK: - Image

struct ImageTab: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        if let mode = ScopeMode.all.first(where: { $0.id == state.modeID }) {
            HStack(alignment: .top) {
                Image(systemName: mode.icon).foregroundStyle(.tint)
                VStack(alignment: .leading) {
                    Text(mode.name).font(.callout.bold())
                    Text(mode.blurb).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button("Reset") { state.resetLook() }.controlSize(.small).help("Reset all adjustments and the effect")
            }
        }

        PanelSection(title: "Effect") {
            Picker("", selection: $state.settings.effect) {
                ForEach(Effect.allCases) { Text($0.label).tag($0) }
            }.labelsHidden()
            if state.settings.effect == .threshold {
                SliderRow(title: "Threshold", value: $state.settings.threshold, range: 0.02...0.98, neutral: 0.5)
            }
        }

        PanelSection(title: "Light") {
            SliderRow(title: "Exposure", value: $state.settings.exposure, range: -3...3)
            SliderRow(title: "Brightness", value: $state.settings.brightness, range: -0.5...0.5)
            SliderRow(title: "Contrast", value: $state.settings.contrast, range: 0.25...3, neutral: 1)
            SliderRow(title: "Gamma", value: $state.settings.gamma, range: 0.2...3, neutral: 1)
            SliderRow(title: "Glare (highlights)", value: $state.settings.highlights, range: 0...1, neutral: 1)
            SliderRow(title: "Shadows", value: $state.settings.shadows, range: -1...1)
        }

        PanelSection(title: "Colour") {
            HStack {
                Button("Auto white balance") { state.autoWhiteBalance() }
                    .help("Point at something white or grey, then click. Corrects the tint of the LED ring.")
                Button("Reset") { state.resetWhiteBalance() }
            }.controlSize(.small)
            SliderRow(title: "Temperature", value: $state.settings.temperature, range: -100...100, format: "%.0f")
            SliderRow(title: "Tint", value: $state.settings.tint, range: -100...100, format: "%.0f")
            SliderRow(title: "Saturation", value: $state.settings.saturation, range: 0...3, neutral: 1)
            SliderRow(title: "Vibrance", value: $state.settings.vibrance, range: -1...1)
            SliderRow(title: "Hue", value: $state.settings.hue, range: -180...180, format: "%.0f°")
        }

        PanelSection(title: "Detail") {
            SliderRow(title: "Sharpen", value: $state.settings.sharpen, range: 0...3)
            SliderRow(title: "Clarity (local contrast)", value: $state.settings.clarity, range: 0...2)
            SliderRow(title: "Noise reduction", value: $state.settings.noiseReduction, range: 0...1)
            Stepper(value: $state.settings.frameAveraging, in: 1...16) {
                HStack {
                    Text("Frame averaging").font(.callout)
                    Spacer()
                    Text(state.settings.frameAveraging == 1 ? "Off" : "\(state.settings.frameAveraging) frames")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .help("Averages successive frames to remove sensor noise. Best with a still subject on a stand.")
        }

        PanelSection(title: "Geometry") {
            SliderRow(title: "Straighten", value: $state.settings.straighten, range: -45...45, format: "%.1f°")
        }

        PanelSection(title: "Flat-field correction") {
            Text("Evens out uneven lighting and hides dust on the lens. View an empty, evenly lit background, slightly out of focus, then capture.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button(state.hasFlatField ? "Recapture" : "Capture flat field") { state.captureFlatField() }
                if state.hasFlatField { Button("Clear") { state.clearFlatField() } }
            }.controlSize(.small)
            if state.hasFlatField { Toggle("Apply correction", isOn: $state.settings.useFlatField) }
        }
    }
}

// MARK: - Overlay

struct OverlayTab: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        PanelSection(title: "Viewing aids") {
            Toggle("Focus peaking", isOn: $state.focusPeaking)
                .help("Highlights the sharpest edges in red so you can see what is in focus")
            Toggle("Histogram", isOn: $state.showHistogram)
            #if os(macOS)
            Toggle("Keep window on top", isOn: $state.alwaysOnTop)
                .help("Handy when soldering or working alongside a datasheet")
            #endif
        }

        PanelSection(title: "Guides") {
            Toggle("Crosshair with ticks", isOn: $state.overlay.crosshair)
            Toggle("Grid", isOn: $state.overlay.grid)
            if state.overlay.grid {
                Stepper("Columns: \(state.overlay.gridDivisions)", value: $state.overlay.gridDivisions, in: 2...40)
            }
            Toggle("Concentric circles", isOn: $state.overlay.circles)
                .help("For centring coins, lenses, vias and other round subjects")
            if state.overlay.circles {
                Stepper("Rings: \(state.overlay.circleCount)", value: $state.overlay.circleCount, in: 1...12)
            }
            Toggle("Scale bar", isOn: $state.overlay.scaleBar)
            if state.overlay.scaleBar && !state.measureScale.isCalibrated {
                Text("The scale bar appears once you calibrate (Measure tab).").font(.caption).foregroundStyle(.secondary)
            }
        }

        PanelSection(title: "Appearance") {
            Toggle("Show measurement labels", isOn: $state.overlay.showLabels)
            Picker("Colour", selection: $state.overlay.colorIndex) {
                ForEach(OverlayOptions.palette.indices, id: \.self) { Text(OverlayOptions.palette[$0].name).tag($0) }
            }
            SliderRow(title: "Line width", value: $state.overlay.lineWidth, range: 0.5...5, neutral: 1.5, format: "%.1f")
        }
    }
}

// MARK: - Measure

struct MeasureTab: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        PanelSection(title: "Calibration") {
            Picker("", selection: $state.activeCalibration) {
                Text("None (pixels)").tag(UUID?.none)
                ForEach(state.calibrations) { c in Text(c.name).tag(UUID?.some(c.id)) }
            }.labelsHidden()
            if let id = state.activeCalibration, let i = state.calibrations.firstIndex(where: { $0.id == id }) {
                HStack {
                    Picker("Units", selection: $state.calibrations[i].unit) {
                        ForEach(LengthUnit.allCases) { Text($0.rawValue).tag($0) }
                    }.frame(width: 130)
                    Spacer()
                    Button(role: .destructive) { state.deleteCalibration(id) } label: { Image(systemName: "trash") }
                        .help("Delete this calibration profile")
                }
            }
            Button { state.tool = .calibrate } label: { Label("New calibration…", systemImage: "scope") }
                .help("Then drag a line along a known length, such as the marks on a ruler")
            if state.tool == .calibrate {
                Text("Drag a line across a known distance in the image.").font(.caption).foregroundStyle(.tint)
            }
        }

        PanelSection(title: "Counting") {
            Picker("Count group", selection: $state.markerGroup) {
                ForEach(Annotation.groupNames.indices, id: \.self) { Text(Annotation.groupNames[$0]).tag($0) }
            }.pickerStyle(.segmented)
            let counts = state.markerCounts
            HStack(spacing: 10) {
                ForEach(counts.indices, id: \.self) { i in
                    let c = Annotation.groupColors[i]
                    HStack(spacing: 3) {
                        Circle().fill(Color(red: c.0, green: c.1, blue: c.2)).frame(width: 8, height: 8)
                        Text("\(Annotation.groupNames[i]): \(counts[i])").monospacedDigit()
                    }
                }
            }.font(.callout)
            Text("Pick the count tool, then click each cell, part or defect.").font(.caption).foregroundStyle(.secondary)
        }

        PanelSection(title: "Measurements (\(state.annotations.filter { $0.kind != .marker }.count))") {
            let scale = state.measureScale
            let items = state.annotations.filter { $0.kind != .marker }
            if items.isEmpty {
                Text("Choose a tool on the left and draw on the image.").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(items) { a in
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(a.typeName).font(.caption).foregroundStyle(.secondary)
                        Text(a.summary(scale)).font(.callout).monospacedDigit().textSelection(.enabled)
                    }
                    Spacer()
                    Button { state.annotations.removeAll { $0.id == a.id } } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundStyle(.secondary)
                }
            }
            HStack {
                Button("Export CSV…") { state.exportCSV() }.disabled(state.annotations.isEmpty)
                Button("Clear all") { state.annotations.removeAll() }.disabled(state.annotations.isEmpty)
            }.controlSize(.small)
        }
    }
}

// MARK: - Capture

struct CaptureTab: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        PanelSection(title: "Save to") {
            #if os(macOS)
            Text(state.saveFolder.path).font(.caption).lineLimit(2).truncationMode(.middle).textSelection(.enabled)
            HStack {
                Button("Choose…") { state.chooseSaveFolder() }
                Button("Open folder") { state.openSaveFolder() }
            }.controlSize(.small)
            #else
            Text("Files app › On My iPad › mScope").font(.caption)
            HStack {
                Button("Open in Files") { state.openSaveFolder() }
                if let url = state.lastSavedURL {
                    ShareLink(item: url) { Label("Share last", systemImage: "square.and.arrow.up") }
                }
            }
            Toggle("Also add to Photos", isOn: $state.saveToPhotos)
                .help("Stills and videos are copied into your Photos library as well")
            #endif
        }

        PanelSection(title: "Stills") {
            Picker("Format", selection: $state.stillFormat) {
                ForEach(StillFormat.allCases) { Text($0.label).tag($0) }
            }.pickerStyle(.segmented)
            Toggle("Include overlays and measurements", isOn: $state.burnOverlays)
                .help("Draws the scale bar, guides and measurements into saved stills")
            HStack {
                Button { state.captureStill() } label: { Label("Save still", systemImage: "camera") }
                Button { state.copyStill() } label: { Label("Copy", systemImage: "doc.on.doc") }
            }
        }

        PanelSection(title: "Video") {
            Picker("Codec", selection: $state.videoCodec) {
                ForEach(VideoCodec.allCases) { Text($0.label).tag($0) }
            }.disabled(state.isRecording || state.isTimelapse)
            Button { state.toggleRecording() } label: {
                Label(state.isRecording ? "Stop recording" : "Start recording", systemImage: state.isRecording ? "stop.circle" : "record.circle")
            }.disabled(state.isTimelapse)
            Text("Video is recorded with the filters, flips and rotation you see. Guides and measurements are not drawn into video.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }

        PanelSection(title: "Time-lapse") {
            SliderRow(title: "Interval (seconds)", value: $state.timelapseInterval, range: 0.5...120, neutral: 2, format: "%.1f")
                .disabled(state.isTimelapse)
            Picker("Output", selection: $state.timelapseAsVideo) {
                Text("Video").tag(true)
                Text("Image sequence").tag(false)
            }.pickerStyle(.segmented).disabled(state.isTimelapse)
            Button { state.toggleTimelapse() } label: {
                Label(state.isTimelapse ? "Stop time-lapse" : "Start time-lapse", systemImage: state.isTimelapse ? "stop.circle" : "timelapse")
            }.disabled(state.isRecording)
            Text("For crystal growth, drying, germination, corrosion and other slow changes. Video plays back at 30 fps.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Compare

struct CompareTab: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        PanelSection(title: "Reference image") {
            Text("Compare the live view with a stored image: a known-good board, the other side of a coin, or the same specimen earlier.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Use current frame") { state.useCurrentAsReference() }
                Button("Load image…") { state.loadReference() }
            }.controlSize(.small)
            if state.referenceImage != nil {
                Button("Remove reference") { state.referenceImage = nil; state.compareMode = .off }.controlSize(.small)
            }
        }

        if state.referenceImage != nil {
            PanelSection(title: "Mode") {
                Picker("", selection: $state.compareMode) {
                    ForEach(CompareMode.allCases) { Text($0.label).tag($0) }
                }.pickerStyle(.segmented).labelsHidden()
                switch state.compareMode {
                case .off: EmptyView()
                case .blend: SliderRow(title: "Reference opacity", value: $state.compareAmount, range: 0...1, neutral: 0.5)
                case .split: SliderRow(title: "Split position", value: $state.compareAmount, range: 0...1, neutral: 0.5)
                case .difference: SliderRow(title: "Difference gain", value: $state.compareAmount, range: 0...1, neutral: 0.5)
                }
                Text("Difference shows black where the two images match and lights up anything that changed or is missing. Comparison is a viewing aid and is not saved into stills or video.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
