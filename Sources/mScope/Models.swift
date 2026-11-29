import Foundation
import CoreGraphics

// MARK: - Image settings

enum Effect: String, Codable, CaseIterable, Identifiable {
    case none, grayscale, invert, edges, emboss, threshold, heat, red, green, blue
    var id: String { rawValue }
    var label: String {
        switch self {
        case .none: return "None"
        case .grayscale: return "Grayscale"
        case .invert: return "Invert (negative)"
        case .edges: return "Edge detect"
        case .emboss: return "Emboss / relief"
        case .threshold: return "Threshold (B/W)"
        case .heat: return "False colour (heat)"
        case .red: return "Red channel"
        case .green: return "Green channel"
        case .blue: return "Blue channel"
        }
    }
}

/// Everything that changes the pixels of the processed image.
struct ImageSettings: Codable, Equatable {
    // Geometry
    var flipH = false
    var flipV = false
    var rotation = 0            // quarter turns clockwise, 0...3
    var straighten = 0.0        // degrees, -45...45

    // Tone & colour
    var exposure = 0.0          // EV, -3...3
    var brightness = 0.0        // -0.5...0.5
    var contrast = 1.0          // 0.25...3
    var gamma = 1.0             // 0.2...3
    var saturation = 1.0        // 0...3
    var vibrance = 0.0          // -1...1
    var hue = 0.0               // degrees
    var temperature = 0.0       // -100...100 (warm +)
    var tint = 0.0              // -100...100
    var highlights = 1.0        // 0...1 (lower tames glare)
    var shadows = 0.0           // -1...1 (higher lifts shadows)
    var wbGains: [Double] = [1, 1, 1]

    // Detail
    var sharpen = 0.0           // 0...3
    var clarity = 0.0           // 0...2 (local contrast)
    var noiseReduction = 0.0    // 0...1
    var frameAveraging = 1      // 1...16 frames

    // Effect
    var effect = Effect.none
    var threshold = 0.5

    var useFlatField = false

    /// Resets tone/detail/effect while keeping geometry, white balance and flat field.
    mutating func resetLook() {
        let keep = self
        self = ImageSettings()
        flipH = keep.flipH; flipV = keep.flipV
        rotation = keep.rotation; straighten = keep.straighten
        wbGains = keep.wbGains; useFlatField = keep.useFlatField
    }
}

struct ScopeMode: Identifiable {
    let id: String
    let name: String
    let icon: String
    let blurb: String
    let apply: (inout ImageSettings) -> Void

    static let all: [ScopeMode] = [
        ScopeMode(id: "general", name: "General", icon: "circle.dashed",
                  blurb: "Neutral image, no processing.") { _ in },
        ScopeMode(id: "electronics", name: "Electronics / PCB", icon: "cpu",
                  blurb: "Crisp traces and markings, tamed solder glare.") { s in
            s.sharpen = 1.0; s.clarity = 0.6; s.contrast = 1.1; s.highlights = 0.55; s.shadows = 0.25
        },
        ScopeMode(id: "solder", name: "Solder joint inspection", icon: "flame",
                  blurb: "Strong glare control and local contrast for joints.") { s in
            s.highlights = 0.3; s.shadows = 0.4; s.clarity = 1.0; s.sharpen = 0.6; s.saturation = 0.8
        },
        ScopeMode(id: "bio", name: "Biological (brightfield)", icon: "leaf",
                  blurb: "Stain colours boosted, gentle noise reduction.") { s in
            s.vibrance = 0.5; s.contrast = 1.15; s.gamma = 0.9; s.noiseReduction = 0.25; s.frameAveraging = 2
        },
        ScopeMode(id: "bio-contrast", name: "Biological (low contrast)", icon: "allergens",
                  blurb: "Pulls out faint, unstained detail.") { s in
            s.contrast = 1.6; s.clarity = 1.2; s.saturation = 0.6; s.frameAveraging = 4
        },
        ScopeMode(id: "coins", name: "Coins & medals", icon: "centsign.circle",
                  blurb: "Surface detail and lustre without blown highlights.") { s in
            s.highlights = 0.5; s.clarity = 0.9; s.sharpen = 0.8; s.contrast = 1.1; s.shadows = 0.15
        },
        ScopeMode(id: "relief", name: "Relief (mint marks, die wear)", icon: "square.stack.3d.up",
                  blurb: "Embossed monochrome view that exaggerates surface height.") { s in
            s.effect = .emboss; s.contrast = 1.2
        },
        ScopeMode(id: "gems", name: "Minerals & gems", icon: "diamond",
                  blurb: "Rich colour with controlled sparkle.") { s in
            s.vibrance = 0.6; s.saturation = 1.15; s.highlights = 0.6; s.sharpen = 0.5
        },
        ScopeMode(id: "print", name: "Documents, print & stamps", icon: "doc.text.magnifyingglass",
                  blurb: "High contrast for ink, paper fibres and halftone dots.") { s in
            s.contrast = 1.4; s.sharpen = 1.2; s.saturation = 0.9
        },
        ScopeMode(id: "textile", name: "Fibres & textiles", icon: "line.3.crossed.swirl.circle",
                  blurb: "Fine thread and weave detail.") { s in
            s.clarity = 1.0; s.sharpen = 1.0; s.shadows = 0.3
        },
        ScopeMode(id: "lowlight", name: "Low light", icon: "moon",
                  blurb: "Brightens and averages frames to cut noise (hold still).") { s in
            s.exposure = 1.0; s.shadows = 0.4; s.noiseReduction = 0.5; s.frameAveraging = 8
        },
    ]
}

// MARK: - Overlays

struct OverlayOptions: Codable, Equatable {
    var crosshair = false
    var grid = false
    var gridDivisions = 8
    var circles = false
    var circleCount = 4
    var scaleBar = true
    var showLabels = true
    var colorIndex = 0
    var lineWidth = 1.5

    static let palette: [(name: String, rgb: (CGFloat, CGFloat, CGFloat))] = [
        ("Yellow", (1.0, 0.9, 0.1)), ("Green", (0.2, 1.0, 0.3)), ("Cyan", (0.2, 0.9, 1.0)),
        ("Magenta", (1.0, 0.3, 0.9)), ("Red", (1.0, 0.25, 0.2)), ("White", (1, 1, 1)), ("Black", (0, 0, 0)),
    ]
    var cgColor: CGColor {
        let c = Self.palette[min(max(colorIndex, 0), Self.palette.count - 1)].rgb
        return CGColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: 1)
    }
}

// MARK: - Calibration & units

enum LengthUnit: String, Codable, CaseIterable, Identifiable {
    case um = "µm", mm = "mm", mil = "mil", inch = "in"
    var id: String { rawValue }
    var microns: Double {
        switch self {
        case .um: return 1
        case .mm: return 1000
        case .mil: return 25.4
        case .inch: return 25400
        }
    }
    var isMetric: Bool { self == .um || self == .mm }
}

struct Calibration: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var micronsPerPixel: Double
    /// Longest image side (pixels) when the calibration was made, so it survives a resolution change.
    var refDimension: Double
    var unit: LengthUnit
}

func formatNumber(_ x: Double) -> String {
    let a = abs(x)
    if a >= 1000 { return String(format: "%.0f", x) }
    if a >= 100 { return String(format: "%.1f", x) }
    if a >= 10 { return String(format: "%.2f", x) }
    return String(format: "%.3f", x)
}

/// Converts pixel measurements into display strings for the active calibration.
struct MeasureScale {
    var micronsPerPixel: Double?
    var unit: LengthUnit = .mm

    var isCalibrated: Bool { micronsPerPixel != nil }

    func lengthValue(_ px: Double) -> (Double, String) {
        guard let mpp = micronsPerPixel else { return (px, "px") }
        let um = px * mpp
        if unit.isMetric {
            return um < 1000 ? (um, "µm") : (um / 1000, "mm")
        }
        let mil = um / 25.4
        return mil < 1000 ? (mil, "mil") : (mil / 1000, "in")
    }

    func length(_ px: Double) -> String {
        let (v, u) = lengthValue(px)
        return "\(formatNumber(v)) \(u)"
    }

    func areaValue(_ px2: Double) -> (Double, String) {
        guard let mpp = micronsPerPixel else { return (px2, "px²") }
        let um2 = px2 * mpp * mpp
        if unit.isMetric {
            return um2 < 1e5 ? (um2, "µm²") : (um2 / 1e6, "mm²")
        }
        let mil2 = um2 / (25.4 * 25.4)
        return mil2 < 1e5 ? (mil2, "mil²") : (mil2 / 1e6, "in²")
    }

    func area(_ px2: Double) -> String {
        let (v, u) = areaValue(px2)
        return "\(formatNumber(v)) \(u)"
    }
}

// MARK: - Annotations

enum AnnotationKind: String, Codable {
    case line, angle, circle, rect, polygon, marker, text
}

struct Annotation: Identifiable, Codable, Equatable {
    var id = UUID()
    var kind: AnnotationKind
    /// Image-pixel coordinates, origin top-left.
    var points: [CGPoint]
    var text = ""
    var group = 0

    static func dist(_ a: CGPoint, _ b: CGPoint) -> Double {
        Double(hypot(a.x - b.x, a.y - b.y))
    }

    var pixelLength: Double {
        switch kind {
        case .line: return points.count >= 2 ? Self.dist(points[0], points[1]) : 0
        case .circle: return points.count >= 2 ? 2 * Self.dist(points[0], points[1]) : 0   // diameter
        case .rect:
            guard points.count >= 2 else { return 0 }
            return 2 * Double(abs(points[0].x - points[1].x) + abs(points[0].y - points[1].y))
        case .polygon:
            guard points.count >= 2 else { return 0 }
            var s = 0.0
            for i in points.indices { s += Self.dist(points[i], points[(i + 1) % points.count]) }
            return s
        default: return 0
        }
    }

    var pixelArea: Double {
        switch kind {
        case .circle:
            guard points.count >= 2 else { return 0 }
            let r = Self.dist(points[0], points[1])
            return Double.pi * r * r
        case .rect:
            guard points.count >= 2 else { return 0 }
            return Double(abs(points[0].x - points[1].x) * abs(points[0].y - points[1].y))
        case .polygon:
            guard points.count >= 3 else { return 0 }
            var s = 0.0
            for i in points.indices {
                let a = points[i], b = points[(i + 1) % points.count]
                s += Double(a.x * b.y - b.x * a.y)
            }
            return abs(s) / 2
        default: return 0
        }
    }

    var angleDegrees: Double {
        guard kind == .angle, points.count >= 3 else { return 0 }
        let a = points[0], v = points[1], b = points[2]
        let a1 = atan2(Double(a.y - v.y), Double(a.x - v.x))
        let a2 = atan2(Double(b.y - v.y), Double(b.x - v.x))
        var d = abs(a1 - a2) * 180 / .pi
        if d > 180 { d = 360 - d }
        return d
    }

    var typeName: String {
        switch kind {
        case .line: return "Distance"
        case .angle: return "Angle"
        case .circle: return "Circle"
        case .rect: return "Rectangle"
        case .polygon: return "Polygon"
        case .marker: return "Count \(Self.groupNames[group % Self.groupNames.count])"
        case .text: return "Note"
        }
    }

    func summary(_ scale: MeasureScale) -> String {
        switch kind {
        case .line: return scale.length(pixelLength)
        case .angle: return String(format: "%.1f°", angleDegrees)
        case .circle: return "⌀ \(scale.length(pixelLength))  A \(scale.area(pixelArea))"
        case .rect:
            guard points.count >= 2 else { return "" }
            let w = Double(abs(points[0].x - points[1].x)), h = Double(abs(points[0].y - points[1].y))
            return "\(scale.length(w)) × \(scale.length(h))  A \(scale.area(pixelArea))"
        case .polygon: return "A \(scale.area(pixelArea))  P \(scale.length(pixelLength))"
        case .marker: return ""
        case .text: return text
        }
    }

    static let groupNames = ["A", "B", "C", "D"]
    static let groupColors: [(CGFloat, CGFloat, CGFloat)] = [
        (1.0, 0.3, 0.25), (0.25, 0.75, 1.0), (0.3, 1.0, 0.4), (1.0, 0.8, 0.2),
    ]
}

enum Tool: String, CaseIterable, Identifiable {
    case pan, line, angle, circle, rect, polygon, marker, text, calibrate
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .pan: return "hand.raised"
        case .line: return "ruler"
        case .angle: return "angle"
        case .circle: return "circle"
        case .rect: return "rectangle"
        case .polygon: return "pentagon"
        case .marker: return "smallcircle.filled.circle"
        case .text: return "textformat"
        case .calibrate: return "scope"
        }
    }
    var help: String {
        switch self {
        case .pan: return "Pan (drag) — scroll or pinch to zoom"
        case .line: return "Measure distance — drag from point to point"
        case .angle: return "Measure angle — mark three points (the second is the vertex)"
        case .circle: return "Measure circle — drag from centre to edge"
        case .rect: return "Measure rectangle — drag corner to corner"
        case .polygon:
            #if os(iOS)
            return "Measure area — tap each corner, then Finish shape"
            #else
            return "Measure area — click points, double-click to close"
            #endif
        case .marker: return "Count — click to drop numbered markers"
        case .text: return "Add a text note"
        case .calibrate: return "Calibrate — drag along a known length (ruler or stage micrometer)"
        }
    }
}

enum CompareMode: String, CaseIterable, Identifiable {
    case off, blend, split, difference
    var id: String { rawValue }
    var label: String {
        switch self {
        case .off: return "Off"
        case .blend: return "Blend"
        case .split: return "Split"
        case .difference: return "Difference"
        }
    }
}

enum StillFormat: String, Codable, CaseIterable, Identifiable {
    case png, jpeg, tiff
    var id: String { rawValue }
    var label: String { rawValue.uppercased() }
    var ext: String { self == .jpeg ? "jpg" : rawValue }
}

enum VideoCodec: String, Codable, CaseIterable, Identifiable {
    case hevc, h264
    var id: String { rawValue }
    var label: String { self == .hevc ? "HEVC (smaller)" : "H.264 (compatible)" }
}

// MARK: - View geometry

/// Maps between image pixels (origin top-left) and view coordinates (origin top-left).
struct ViewGeometry {
    var imageSize: CGSize
    var viewSize: CGSize
    var zoom: CGFloat
    var requestedCenter: CGPoint

    var fitScale: CGFloat {
        guard imageSize.width > 0, imageSize.height > 0 else { return 1 }
        return min(viewSize.width / imageSize.width, viewSize.height / imageSize.height)
    }
    var scale: CGFloat { max(fitScale * zoom, 0.0001) }

    var center: CGPoint {
        func clamp(_ c: CGFloat, _ image: CGFloat, _ view: CGFloat) -> CGFloat {
            let half = view / 2 / scale
            if image <= half * 2 { return image / 2 }
            return min(max(c, half), image - half)
        }
        return CGPoint(x: clamp(requestedCenter.x, imageSize.width, viewSize.width),
                       y: clamp(requestedCenter.y, imageSize.height, viewSize.height))
    }

    func imageToView(_ p: CGPoint) -> CGPoint {
        let c = center
        return CGPoint(x: (p.x - c.x) * scale + viewSize.width / 2,
                       y: (p.y - c.y) * scale + viewSize.height / 2)
    }

    func viewToImage(_ p: CGPoint) -> CGPoint {
        let c = center
        return CGPoint(x: (p.x - viewSize.width / 2) / scale + c.x,
                       y: (p.y - viewSize.height / 2) / scale + c.y)
    }
}
