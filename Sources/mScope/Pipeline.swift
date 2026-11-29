import CoreImage
import CoreImage.CIFilterBuiltins
import CoreGraphics

struct FlatField {
    let image: CIImage
    let mean: (CGFloat, CGFloat, CGFloat)
}

/// Builds the Core Image filter chain for a frame. Pure: no state besides cached lookup images.
final class Pipeline {
    private lazy var heatGradient: CIImage = Self.makeHeatGradient()

    func apply(_ input: CIImage, settings s: ImageSettings, flat: FlatField?) -> CIImage {
        let extent = input.extent
        var img = input

        // Flat-field (illumination) correction: image / flat * mean(flat)
        if s.useFlatField, let flat, flat.image.extent.size == extent.size {
            let f = CIFilter.divideBlendMode()
            f.inputImage = flat.image
            f.backgroundImage = img
            if let out = f.outputImage {
                let m = CIFilter.colorMatrix()
                m.inputImage = out
                m.rVector = CIVector(x: flat.mean.0, y: 0, z: 0, w: 0)
                m.gVector = CIVector(x: 0, y: flat.mean.1, z: 0, w: 0)
                m.bVector = CIVector(x: 0, y: 0, z: flat.mean.2, w: 0)
                m.aVector = CIVector(x: 0, y: 0, z: 0, w: 0)
                m.biasVector = CIVector(x: 0, y: 0, z: 0, w: 1)
                img = (m.outputImage ?? out).cropped(to: extent)
            }
        }

        if s.noiseReduction > 0.001 {
            let f = CIFilter.noiseReduction()
            f.inputImage = img.clampedToExtent()
            f.noiseLevel = Float(s.noiseReduction * 0.08)
            f.sharpness = 0.4
            img = (f.outputImage ?? img).cropped(to: extent)
        }

        if s.wbGains != [1, 1, 1], s.wbGains.count == 3 {
            let m = CIFilter.colorMatrix()
            m.inputImage = img
            m.rVector = CIVector(x: s.wbGains[0], y: 0, z: 0, w: 0)
            m.gVector = CIVector(x: 0, y: s.wbGains[1], z: 0, w: 0)
            m.bVector = CIVector(x: 0, y: 0, z: s.wbGains[2], w: 0)
            img = m.outputImage ?? img
        }

        if s.temperature != 0 || s.tint != 0 {
            let f = CIFilter.temperatureAndTint()
            f.inputImage = img
            f.neutral = CIVector(x: 6500, y: 0)
            f.targetNeutral = CIVector(x: 6500 - s.temperature * 30, y: s.tint)
            img = f.outputImage ?? img
        }

        if s.exposure != 0 {
            let f = CIFilter.exposureAdjust()
            f.inputImage = img
            f.ev = Float(s.exposure)
            img = f.outputImage ?? img
        }

        if s.highlights != 1 || s.shadows != 0 {
            let f = CIFilter.highlightShadowAdjust()
            f.inputImage = img.clampedToExtent()
            f.highlightAmount = Float(s.highlights)
            f.shadowAmount = Float(s.shadows)
            img = (f.outputImage ?? img).cropped(to: extent)
        }

        if s.brightness != 0 || s.contrast != 1 || s.saturation != 1 {
            let f = CIFilter.colorControls()
            f.inputImage = img
            f.brightness = Float(s.brightness)
            f.contrast = Float(s.contrast)
            f.saturation = Float(s.saturation)
            img = f.outputImage ?? img
        }

        if s.gamma != 1 {
            let f = CIFilter.gammaAdjust()
            f.inputImage = img
            f.power = Float(s.gamma)
            img = f.outputImage ?? img
        }

        if s.vibrance != 0 {
            let f = CIFilter.vibrance()
            f.inputImage = img
            f.amount = Float(s.vibrance)
            img = f.outputImage ?? img
        }

        if s.hue != 0 {
            let f = CIFilter.hueAdjust()
            f.inputImage = img
            f.angle = Float(s.hue * .pi / 180)
            img = f.outputImage ?? img
        }

        if s.clarity > 0.001 {
            let f = CIFilter.unsharpMask()
            f.inputImage = img.clampedToExtent()
            f.radius = Float(max(extent.width, extent.height) / 50)
            f.intensity = Float(s.clarity * 0.6)
            img = (f.outputImage ?? img).cropped(to: extent)
        }

        if s.sharpen > 0.001 {
            let f = CIFilter.unsharpMask()
            f.inputImage = img.clampedToExtent()
            f.radius = 1.8
            f.intensity = Float(s.sharpen)
            img = (f.outputImage ?? img).cropped(to: extent)
        }

        img = applyEffect(img, s: s, extent: extent)
        img = applyGeometry(img, s: s)
        return img
    }

    // MARK: Effects

    private func gray(_ img: CIImage) -> CIImage {
        let f = CIFilter.colorControls()
        f.inputImage = img
        f.saturation = 0
        f.contrast = 1
        f.brightness = 0
        return f.outputImage ?? img
    }

    private func opaque(_ img: CIImage) -> CIImage {
        let m = CIFilter.colorMatrix()
        m.inputImage = img
        m.aVector = CIVector(x: 0, y: 0, z: 0, w: 0)
        m.biasVector = CIVector(x: 0, y: 0, z: 0, w: 1)
        return m.outputImage ?? img
    }

    private func channel(_ img: CIImage, _ v: CIVector) -> CIImage {
        let m = CIFilter.colorMatrix()
        m.inputImage = img
        m.rVector = v; m.gVector = v; m.bVector = v
        return m.outputImage ?? img
    }

    private func applyEffect(_ img: CIImage, s: ImageSettings, extent: CGRect) -> CIImage {
        switch s.effect {
        case .none:
            return img
        case .grayscale:
            return gray(img)
        case .invert:
            let f = CIFilter.colorInvert()
            f.inputImage = img
            return f.outputImage ?? img
        case .edges:
            let f = CIFilter.edges()
            f.inputImage = gray(img).clampedToExtent()
            f.intensity = 6
            return opaque((f.outputImage ?? img).cropped(to: extent)).cropped(to: extent)
        case .emboss:
            let f = CIFilter.convolution3X3()
            f.inputImage = gray(img).clampedToExtent()
            // Weights sum to 1 so flat areas keep their tone (and alpha stays 1); slopes are lit from one side.
            f.weights = CIVector(values: [-2, -1, 0, -1, 1, 1, 0, 1, 2], count: 9)
            f.bias = 0
            return opaque((f.outputImage ?? img).cropped(to: extent)).cropped(to: extent)
        case .threshold:
            let f = CIFilter.colorThreshold()
            f.inputImage = gray(img)
            f.threshold = Float(s.threshold)
            return f.outputImage ?? img
        case .heat:
            let f = CIFilter.colorMap()
            f.inputImage = gray(img)
            f.gradientImage = heatGradient
            return (f.outputImage ?? img).cropped(to: extent)
        case .red:
            return channel(img, CIVector(x: 1, y: 0, z: 0, w: 0))
        case .green:
            return channel(img, CIVector(x: 0, y: 1, z: 0, w: 0))
        case .blue:
            return channel(img, CIVector(x: 0, y: 0, z: 1, w: 0))
        }
    }

    // MARK: Geometry

    private func normalized(_ img: CIImage) -> CIImage {
        let e = img.extent
        if e.origin == .zero { return img }
        return img.transformed(by: CGAffineTransform(translationX: -e.origin.x, y: -e.origin.y))
    }

    private func applyGeometry(_ input: CIImage, s: ImageSettings) -> CIImage {
        var img = input
        if s.straighten != 0 {
            let e = img.extent
            let a = CGFloat(-s.straighten * .pi / 180)
            let ratio = max(e.width / e.height, e.height / e.width)
            let k = cos(abs(a)) + ratio * sin(abs(a))      // scale so no empty corners appear
            var t = CGAffineTransform(translationX: e.midX, y: e.midY)
            t = t.rotated(by: a).scaledBy(x: k, y: k).translatedBy(x: -e.midX, y: -e.midY)
            img = img.transformed(by: t).cropped(to: e)
        }
        if s.flipH {
            img = normalized(img.transformed(by: CGAffineTransform(scaleX: -1, y: 1)))
        }
        if s.flipV {
            img = normalized(img.transformed(by: CGAffineTransform(scaleX: 1, y: -1)))
        }
        let turns = ((s.rotation % 4) + 4) % 4
        if turns != 0 {
            // CI's y axis points up, so a negative angle is clockwise on screen.
            img = normalized(img.transformed(by: CGAffineTransform(rotationAngle: -CGFloat(turns) * .pi / 2)))
            let e = img.extent
            img = img.cropped(to: CGRect(x: 0, y: 0, width: e.width.rounded(), height: e.height.rounded()))
        }
        return img
    }

    // MARK: Lookup

    private static func makeHeatGradient() -> CIImage {
        let w = 256
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(data: nil, width: w, height: 1, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let colors = [
            CGColor(srgbRed: 0, green: 0, blue: 0.15, alpha: 1), CGColor(srgbRed: 0.1, green: 0.1, blue: 0.9, alpha: 1),
            CGColor(srgbRed: 0, green: 0.85, blue: 0.9, alpha: 1), CGColor(srgbRed: 0.1, green: 0.9, blue: 0.1, alpha: 1),
            CGColor(srgbRed: 1, green: 0.95, blue: 0, alpha: 1), CGColor(srgbRed: 1, green: 0.2, blue: 0, alpha: 1),
            CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1),
        ] as CFArray
        let g = CGGradient(colorsSpace: cs, colors: colors, locations: nil)!
        ctx.drawLinearGradient(g, start: .zero, end: CGPoint(x: w, y: 0), options: [])
        return CIImage(cgImage: ctx.makeImage()!)
    }
}
