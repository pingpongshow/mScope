#if os(macOS)
import AppKit
#else
import UIKit
#endif
import CoreGraphics

/// Everything needed to draw overlays and annotations, for both the live view and exported stills.
struct OverlayScene {
    var imageSize: CGSize
    var options: OverlayOptions
    var annotations: [Annotation]
    var draft: Annotation?
    var scale: MeasureScale
}

enum OverlayRenderer {
    /// - Parameters:
    ///   - cg: a y-down context (origin top-left).
    ///   - toCanvas: maps image pixels to canvas coordinates.
    ///   - pxScale: canvas units per image pixel.
    ///   - ui: multiplier for line widths and fonts (1 on screen, larger for big exports).
    static func draw(_ scene: OverlayScene, in cg: CGContext, canvasSize: CGSize,
                     toCanvas: (CGPoint) -> CGPoint, pxScale: CGFloat, ui: CGFloat) {
        #if os(macOS)
        let prev = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: true)
        defer { NSGraphicsContext.current = prev }
        #else
        UIGraphicsPushContext(cg)
        defer { UIGraphicsPopContext() }
        #endif

        let o = scene.options
        let color = o.cgColor
        let lw = CGFloat(o.lineWidth) * ui
        let w = scene.imageSize.width, h = scene.imageSize.height
        guard w > 0, h > 0 else { return }
        let c = CGPoint(x: w / 2, y: h / 2)

        cg.setLineCap(.round)
        cg.setLineJoin(.round)
        cg.setShadow(offset: .zero, blur: 2 * ui, color: CGColor(gray: 0, alpha: 0.9))

        // Guides (defined in image space so they zoom with the specimen).
        cg.setStrokeColor(color.copy(alpha: 0.75) ?? color)
        cg.setLineWidth(max(lw * 0.7, 0.5))
        if o.grid {
            let n = max(o.gridDivisions, 2)
            let step = w / CGFloat(n)
            var x = step
            while x < w - 0.5 { line(cg, toCanvas(CGPoint(x: x, y: 0)), toCanvas(CGPoint(x: x, y: h))); x += step }
            var y = h / 2 - floor(h / 2 / step) * step
            if y < 0.5 { y += step }
            while y < h - 0.5 { line(cg, toCanvas(CGPoint(x: 0, y: y)), toCanvas(CGPoint(x: w, y: y))); y += step }
        }
        if o.circles {
            let n = max(o.circleCount, 1)
            let maxR = min(w, h) / 2
            for i in 1...n {
                let r = maxR * CGFloat(i) / CGFloat(n) * pxScale
                let p = toCanvas(c)
                cg.strokeEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
            }
        }
        if o.crosshair {
            cg.setLineWidth(lw)
            line(cg, toCanvas(CGPoint(x: 0, y: c.y)), toCanvas(CGPoint(x: w, y: c.y)))
            line(cg, toCanvas(CGPoint(x: c.x, y: 0)), toCanvas(CGPoint(x: c.x, y: h)))
            // Tick marks every 1/20 of the width.
            let step = w / 20, tick = 4 * ui
            let pc = toCanvas(c)
            var i = 1
            while CGFloat(i) * step < w / 2 {
                let d = CGFloat(i) * step * pxScale
                let t = i % 5 == 0 ? tick * 2 : tick
                for sx in [-1.0, 1.0] {
                    line(cg, CGPoint(x: pc.x + sx * d, y: pc.y - t), CGPoint(x: pc.x + sx * d, y: pc.y + t))
                    if d < h / 2 * pxScale {
                        line(cg, CGPoint(x: pc.x - t, y: pc.y + sx * d), CGPoint(x: pc.x + t, y: pc.y + sx * d))
                    }
                }
                i += 1
            }
        }

        // Annotations.
        var counters = [Int: Int]()
        for a in scene.annotations {
            drawAnnotation(a, scene: scene, cg: cg, toCanvas: toCanvas, pxScale: pxScale, ui: ui,
                           color: color, lw: lw, counters: &counters, isDraft: false)
        }
        if let d = scene.draft {
            drawAnnotation(d, scene: scene, cg: cg, toCanvas: toCanvas, pxScale: pxScale, ui: ui,
                           color: color, lw: lw, counters: &counters, isDraft: true)
        }

        if o.scaleBar, scene.scale.isCalibrated {
            drawScaleBar(scene: scene, cg: cg, canvasSize: canvasSize, pxScale: pxScale, ui: ui)
        }
    }

    private static func line(_ cg: CGContext, _ a: CGPoint, _ b: CGPoint) {
        cg.move(to: a); cg.addLine(to: b); cg.strokePath()
    }

    private static func handle(_ cg: CGContext, _ p: CGPoint, _ r: CGFloat) {
        cg.fillEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
    }

    private static func drawAnnotation(_ a: Annotation, scene: OverlayScene, cg: CGContext,
                                       toCanvas: (CGPoint) -> CGPoint, pxScale: CGFloat, ui: CGFloat,
                                       color: CGColor, lw: CGFloat, counters: inout [Int: Int], isDraft: Bool) {
        let pts = a.points.map(toCanvas)
        guard !pts.isEmpty else { return }
        cg.setStrokeColor(color)
        cg.setFillColor(color)
        cg.setLineWidth(lw)
        cg.setLineDash(phase: 0, lengths: isDraft ? [5 * ui, 4 * ui] : [])
        defer { cg.setLineDash(phase: 0, lengths: []) }
        let hr = 2.5 * ui
        let labels = scene.options.showLabels
        var label: String? = labels ? a.summary(scene.scale) : nil
        var labelAt = pts[0]

        switch a.kind {
        case .line:
            guard pts.count >= 2 else { return }
            line(cg, pts[0], pts[1])
            // End caps perpendicular to the line.
            let dx = pts[1].x - pts[0].x, dy = pts[1].y - pts[0].y
            let len = max(hypot(dx, dy), 0.001)
            let nx = -dy / len * 5 * ui, ny = dx / len * 5 * ui
            for p in pts.prefix(2) { line(cg, CGPoint(x: p.x - nx, y: p.y - ny), CGPoint(x: p.x + nx, y: p.y + ny)) }
            labelAt = CGPoint(x: (pts[0].x + pts[1].x) / 2, y: (pts[0].y + pts[1].y) / 2)
        case .angle:
            guard pts.count >= 2 else { return }
            line(cg, pts[0], pts[1])
            if pts.count >= 3 {
                line(cg, pts[1], pts[2])
                let a1 = atan2(pts[0].y - pts[1].y, pts[0].x - pts[1].x)
                let a2 = atan2(pts[2].y - pts[1].y, pts[2].x - pts[1].x)
                var delta = a2 - a1
                while delta > .pi { delta -= 2 * .pi }
                while delta < -.pi { delta += 2 * .pi }
                cg.addArc(center: pts[1], radius: 18 * ui, startAngle: a1, endAngle: a1 + delta, clockwise: delta < 0)
                cg.strokePath()
            } else {
                label = nil
            }
            pts.forEach { handle(cg, $0, hr) }
            labelAt = pts[1]
        case .circle:
            guard pts.count >= 2 else { return }
            let r = hypot(pts[1].x - pts[0].x, pts[1].y - pts[0].y)
            cg.strokeEllipse(in: CGRect(x: pts[0].x - r, y: pts[0].y - r, width: 2 * r, height: 2 * r))
            handle(cg, pts[0], hr)
            labelAt = CGPoint(x: pts[0].x, y: pts[0].y - r)
        case .rect:
            guard pts.count >= 2 else { return }
            let r = CGRect(x: min(pts[0].x, pts[1].x), y: min(pts[0].y, pts[1].y),
                           width: abs(pts[0].x - pts[1].x), height: abs(pts[0].y - pts[1].y))
            cg.stroke(r)
            labelAt = CGPoint(x: r.midX, y: r.minY)
        case .polygon:
            guard pts.count >= 2 else { return }
            cg.move(to: pts[0])
            pts.dropFirst().forEach { cg.addLine(to: $0) }
            if !isDraft { cg.closePath() }
            cg.strokePath()
            pts.forEach { handle(cg, $0, hr) }
            if isDraft { label = nil }
            let sx = pts.reduce(0) { $0 + $1.x }, sy = pts.reduce(0) { $0 + $1.y }
            labelAt = CGPoint(x: sx / CGFloat(pts.count), y: sy / CGFloat(pts.count))
        case .marker:
            let n = (counters[a.group] ?? 0) + 1
            counters[a.group] = n
            let gc = Annotation.groupColors[a.group % Annotation.groupColors.count]
            let col = CGColor(srgbRed: gc.0, green: gc.1, blue: gc.2, alpha: 1)
            cg.setStrokeColor(col)
            cg.setFillColor(col)
            let r = 5 * ui
            cg.strokeEllipse(in: CGRect(x: pts[0].x - r, y: pts[0].y - r, width: r * 2, height: r * 2))
            handle(cg, pts[0], 1.5 * ui)
            if labels { text("\(n)", at: CGPoint(x: pts[0].x + r + 2 * ui, y: pts[0].y - r - 6 * ui), cg: cg, ui: ui, color: col, boxed: false) }
            return
        case .text:
            text(a.text, at: pts[0], cg: cg, ui: ui, color: color, boxed: true)
            return
        }

        if let label, !label.isEmpty {
            text(label, at: CGPoint(x: labelAt.x + 6 * ui, y: labelAt.y - 20 * ui), cg: cg, ui: ui, color: color, boxed: true)
        }
    }

    private static func text(_ s: String, at p: CGPoint, cg: CGContext, ui: CGFloat, color: CGColor, boxed: Bool) {
        let font = PlatformFont.monospacedDigitSystemFont(ofSize: 12 * ui, weight: .semibold)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: platformColor(color)]
        let str = NSAttributedString(string: s, attributes: attrs)
        let size = str.size()
        cg.saveGState()
        if boxed {
            cg.setShadow(offset: .zero, blur: 0, color: nil)
            let box = CGRect(x: p.x - 4 * ui, y: p.y - 2 * ui, width: size.width + 8 * ui, height: size.height + 4 * ui)
            cg.setFillColor(CGColor(gray: 0, alpha: 0.6))
            cg.addPath(CGPath(roundedRect: box, cornerWidth: 4 * ui, cornerHeight: 4 * ui, transform: nil))
            cg.fillPath()
        }
        str.draw(at: p)
        cg.restoreGState()
    }

    /// A "nice" (1/2/5 × 10ⁿ) length close to `target`.
    static func niceLength(_ target: Double) -> Double {
        guard target > 0 else { return 1 }
        let p = pow(10, floor(log10(target)))
        let f = target / p
        return (f >= 5 ? 5 : f >= 2 ? 2 : 1) * p
    }

    private static func drawScaleBar(scene: OverlayScene, cg: CGContext, canvasSize: CGSize, pxScale: CGFloat, ui: CGFloat) {
        guard let mpp = scene.scale.micronsPerPixel, mpp > 0, pxScale > 0 else { return }
        let unitMicrons = scene.scale.unit.isMetric ? 1.0 : 25.4            // work in µm or mil
        let unitsPerCanvasPx = mpp / Double(pxScale) / unitMicrons
        let nice = niceLength(Double(canvasSize.width) * 0.18 * unitsPerCanvasPx)
        let barLen = CGFloat(nice / unitsPerCanvasPx)
        let label: String
        if scene.scale.unit.isMetric {
            label = nice >= 1000 ? "\(trim(nice / 1000)) mm" : "\(trim(nice)) µm"
        } else {
            label = nice >= 1000 ? "\(trim(nice / 1000)) in" : "\(trim(nice)) mil"
        }
        let margin = 16 * ui, barH = 5 * ui
        let x1 = canvasSize.width - margin, x0 = x1 - barLen
        let y = canvasSize.height - margin - barH

        cg.saveGState()
        cg.setShadow(offset: .zero, blur: 0, color: nil)
        let font = PlatformFont.monospacedDigitSystemFont(ofSize: 12 * ui, weight: .bold)
        let str = NSAttributedString(string: label, attributes: [.font: font, .foregroundColor: PlatformColor.white])
        let ts = str.size()
        let bg = CGRect(x: min(x0, x1 - ts.width) - 8 * ui, y: y - ts.height - 8 * ui,
                        width: max(barLen, ts.width) + 16 * ui, height: ts.height + barH + 16 * ui)
        cg.setFillColor(CGColor(gray: 0, alpha: 0.55))
        cg.addPath(CGPath(roundedRect: bg, cornerWidth: 5 * ui, cornerHeight: 5 * ui, transform: nil))
        cg.fillPath()
        cg.setFillColor(CGColor(gray: 1, alpha: 1))
        cg.fill(CGRect(x: x0, y: y, width: barLen, height: barH))
        str.draw(at: CGPoint(x: x0 + (barLen - ts.width) / 2, y: y - ts.height - 3 * ui))
        cg.restoreGState()
    }

    private static func trim(_ v: Double) -> String {
        v == v.rounded() ? String(format: "%.0f", v) : String(format: "%g", v)
    }

    /// Returns `image` with the scene's overlays drawn on top.
    static func burn(_ scene: OverlayScene, into image: CGImage) -> CGImage {
        let w = image.width, h = image.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return image }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1, y: -1)
        draw(scene, in: ctx, canvasSize: CGSize(width: w, height: h), toCanvas: { $0 }, pxScale: 1,
             ui: max(1, CGFloat(max(w, h)) / 1100))
        return ctx.makeImage() ?? image
    }
}
