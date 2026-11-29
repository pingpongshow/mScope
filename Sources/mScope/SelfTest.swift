import SwiftUI
import ImageIO
import UniformTypeIdentifiers

/// Developer check: `mScope --open image.png --selftest outDir` runs the pipeline, overlay,
/// still and video paths against a file and writes the results to outDir, then quits.
extension AppState {
    func runSelfTestIfRequested() {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--selftest"), i + 1 < args.count else { return }
        let dir = URL(fileURLWithPath: args[i + 1], isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        saveFolder = dir
        var log = [String]()

        var steps: [(String, () -> Void)] = []
        func shot(_ name: String) {
            if let cg = self.processor.currentImage() {
                let img = self.burnOverlays ? OverlayRenderer.burn(self.scene, into: cg) : cg
                if let d = CGImageDestinationCreateWithURL(dir.appendingPathComponent(name + ".png") as CFURL,
                                                           UTType.png.identifier as CFString, 1, nil) {
                    CGImageDestinationAddImage(d, img, nil)
                    CGImageDestinationFinalize(d)
                }
                log.append("\(name): \(cg.width)x\(cg.height)")
            } else {
                log.append("\(name): NO IMAGE")
            }
        }

        steps.append(("plain", {}))
        steps.append(("measure", {
            self.pendingCalibrationPixels = 400
            self.addCalibration(name: "test", length: 10, unit: .mm)
            self.overlay.crosshair = true; self.overlay.circles = true
            self.annotations = [
                Annotation(kind: .line, points: [CGPoint(x: 100, y: 100), CGPoint(x: 500, y: 100)]),
                Annotation(kind: .circle, points: [CGPoint(x: 900, y: 250), CGPoint(x: 1000, y: 250)]),
                Annotation(kind: .rect, points: [CGPoint(x: 150, y: 400), CGPoint(x: 450, y: 600)]),
                Annotation(kind: .angle, points: [CGPoint(x: 700, y: 600), CGPoint(x: 600, y: 500), CGPoint(x: 750, y: 450)]),
                Annotation(kind: .polygon, points: [CGPoint(x: 900, y: 450), CGPoint(x: 1100, y: 480), CGPoint(x: 1050, y: 650), CGPoint(x: 880, y: 600)]),
                Annotation(kind: .marker, points: [CGPoint(x: 300, y: 250)], group: 0),
                Annotation(kind: .marker, points: [CGPoint(x: 340, y: 270)], group: 0),
                Annotation(kind: .marker, points: [CGPoint(x: 380, y: 250)], group: 1),
                Annotation(kind: .text, points: [CGPoint(x: 560, y: 220)], text: "Note here"),
            ]
        }))
        for m in ScopeMode.all.dropFirst() { steps.append(("mode_" + m.id, { self.applyMode(m) })) }
        for e in Effect.allCases.dropFirst() {
            steps.append(("effect_" + e.rawValue, { self.resetLook(); self.settings.effect = e }))
        }
        steps.append(("flipH_rot90", { self.resetLook(); self.settings.flipH = true; self.settings.rotation = 1; self.annotations = [] }))
        steps.append(("flipV_straighten", { self.settings.flipH = false; self.settings.rotation = 0; self.settings.flipV = true; self.settings.straighten = 10 }))
        steps.append(("avg_nr_wb", { self.settings.flipV = false; self.settings.straighten = 0; self.settings.frameAveraging = 8
            self.settings.noiseReduction = 0.5; self.settings.temperature = 40; self.autoWhiteBalance() }))
        steps.append(("flatfield", { self.resetLook(); self.settings.frameAveraging = 1; self.captureFlatField() }))
        steps.append(("frozen", { self.clearFlatField(); self.frozen = true; self.settings.effect = .invert }))

        func run(_ k: Int) {
            guard k < steps.count else { finish(); return }
            steps[k].1()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { shot(String(format: "%02d_", k) + steps[k].0); run(k + 1) }
        }
        func finish() {
            self.frozen = false; self.resetLook()
            self.toggleRecording()
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                self.toggleRecording()
                self.timelapseInterval = 0.5
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                    self.toggleTimelapse()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                        self.toggleTimelapse()
                        self.zoom(by: 4); self.focusPeaking = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                            log.append("toast: \(self.toast ?? "-")  last: \(self.lastSavedURL?.lastPathComponent ?? "-")")
                            log.append(String(format: "fps %.1f focus %.2f hist %d cursor-ok", self.stats.fps, self.stats.focus, self.stats.histogram.count))
                            #if os(macOS)
                            if let v = NSApp.windows.first?.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
                                v.cacheDisplay(in: v.bounds, to: rep)
                                try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("ui.png"))
                            }
                            #endif
                            try? log.joined(separator: "\n").write(to: dir.appendingPathComponent("log.txt"), atomically: true, encoding: .utf8)
                            exit(0)
                        }
                    }
                }
            }
        }
        // Wait for the first frames (the camera may be waiting on the permission prompt).
        var waited = 0.0
        func waitForFrames() {
            if self.cameraActive, self.processor.currentImage() != nil, self.stats.fps > 0 {
                log.append("source: \(self.fileSourceName ?? self.cameras.first { $0.id == self.selectedCamera }?.name ?? "?")")
                run(0)
            } else if waited > 120 || self.permissionDenied {
                log.append("NO FRAMES: denied=\(self.permissionDenied) message=\(self.cameraMessage ?? "-") cameras=\(self.cameras.map(\.name))")
                try? log.joined(separator: "\n").write(to: dir.appendingPathComponent("log.txt"), atomically: true, encoding: .utf8)
                exit(1)
            } else {
                waited += 0.5
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { waitForFrames() }
            }
        }
        waitForFrames()
    }
}
