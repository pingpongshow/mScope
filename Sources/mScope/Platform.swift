import CoreGraphics
#if os(macOS)
import AppKit
typealias PlatformFont = NSFont
typealias PlatformColor = NSColor
#else
import UIKit
typealias PlatformFont = UIFont
typealias PlatformColor = UIColor
#endif

func platformColor(_ cg: CGColor) -> PlatformColor {
    #if os(macOS)
    return NSColor(cgColor: cg) ?? .yellow
    #else
    return UIColor(cgColor: cg)
    #endif
}

/// Layout constants that differ between pointer (macOS) and touch (iPad).
enum Metrics {
    #if os(macOS)
    static let toolW: CGFloat = 30, toolH: CGFloat = 28, stripW: CGFloat = 42, inspectorW: CGFloat = 300
    #else
    static let toolW: CGFloat = 44, toolH: CGFloat = 44, stripW: CGFloat = 56, inspectorW: CGFloat = 370
    #endif
}
