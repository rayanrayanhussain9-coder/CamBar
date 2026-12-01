import Foundation
import CoreImage
import CoreImage.CIFilterBuiltins

final class FilterEngine {
    private let grainImage: CIImage?

    init() {
        let noise = CIFilter.randomGenerator().outputImage?
            .cropped(to: CGRect(x: 0, y: 0, width: 512, height: 512))
            .applyingFilter("CIColorMonochrome", parameters: [
                "inputColor": CIColor(red: 0.7, green: 0.7, blue: 0.7),
                "inputIntensity": 1.0
            ])
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 0.08, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0.08, y: 0, z: 0, w: 0),
                "inputBVector": CIVector(x: 0.08, y: 0, z: 0, w: 0),
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
                "inputBiasVector": CIVector(x: 0.46, y: 0.46, z: 0.46, w: 0)
            ])
        self.grainImage = noise?.clampedToExtent()
    }

    func apply(to image: CIImage,
               colorFilter: ColorFilter,
               qualityMode: QualityMode,
               face: TrackedFace?) -> CIImage {
        var out = image
        let extent = out.extent

        switch qualityMode {
        case .raw:
            break

        case .normal:
            let nr = CIFilter.noiseReduction()
            nr.inputImage = out.clampedToExtent()
            nr.noiseLevel = 0.008
            nr.sharpness = 0.45
            if let cleaned = nr.outputImage { out = cleaned.cropped(to: extent) }

            let gentle = CIFilter.unsharpMask()
            gentle.inputImage = out.clampedToExtent()
            gentle.radius = 1.3
            gentle.intensity = 0.20
            if let softCrisp = gentle.outputImage { out = softCrisp.cropped(to: extent) }

        case .uhd4k:
            let nr = CIFilter.noiseReduction()
            nr.inputImage = out.clampedToExtent()
            nr.noiseLevel = 0.015
            nr.sharpness = 0.50
            if let cleaned = nr.outputImage { out = cleaned.cropped(to: extent) }

            let hs = CIFilter.highlightShadowAdjust()
            hs.inputImage = out
            hs.shadowAmount = 0.16
            hs.highlightAmount = 0.94
            if let balanced = hs.outputImage { out = balanced.cropped(to: extent) }

            let microPop = CIFilter.unsharpMask()
            microPop.inputImage = out.clampedToExtent()
            microPop.radius = 1.8
            microPop.intensity = 0.18
            if let popped = microPop.outputImage { out = popped.cropped(to: extent) }

            let fineDetail = CIFilter.unsharpMask()
            fineDetail.inputImage = out.clampedToExtent()
            fineDetail.radius = 0.85
            fineDetail.intensity = 0.34
            if let crisp = fineDetail.outputImage { out = crisp.cropped(to: extent) }

            let vib = CIFilter.vibrance()
            vib.inputImage = out
            vib.amount = 0.08
            if let rich = vib.outputImage { out = rich.cropped(to: extent) }
        }

        switch colorFilter {
        case .none:
            break

        case .softGlam:
            out = applySoftGlam(to: out, face: face, extent: extent)

        case .paris:
            out = applyParis(to: out, face: face, extent: extent)

        case .tokyo:
            let exp = CIFilter.exposureAdjust()
            exp.inputImage = out
            exp.ev = 0.10
            if let e = exp.outputImage { out = e }

            let temp = CIFilter.temperatureAndTint()
            temp.inputImage = out
            temp.neutral = CIVector(x: 6500, y: 0)
            temp.targetNeutral = CIVector(x: 7200, y: -4)
            if let t = temp.outputImage { out = t }

            let ctrl = CIFilter.colorControls()
            ctrl.inputImage = out
            ctrl.contrast = 1.08
            ctrl.saturation = 1.05
            if let c = ctrl.outputImage { out = c }

            let vib = CIFilter.vibrance()
            vib.inputImage = out
            vib.amount = 0.22
            if let v = vib.outputImage { out = v.cropped(to: extent) }

        case .retro90s:
            let transfer = CIFilter.photoEffectTransfer()
            transfer.inputImage = out
            if let t = transfer.outputImage { out = t }

            let tc = CIFilter.toneCurve()
            tc.inputImage = out
            tc.point0 = CGPoint(x: 0.0, y: 0.04)
            tc.point1 = CGPoint(x: 0.25, y: 0.26)
            tc.point2 = CGPoint(x: 0.50, y: 0.52)
            tc.point3 = CGPoint(x: 0.75, y: 0.78)
            tc.point4 = CGPoint(x: 1.0, y: 0.97)
            if let curved = tc.outputImage { out = curved }

            let sepia = CIFilter.sepiaTone()
            sepia.inputImage = out
            sepia.intensity = 0.14
            if let s = sepia.outputImage { out = s }

            let vig = CIFilter.vignetteEffect()
            vig.inputImage = out
            vig.center = CGPoint(x: extent.midX, y: extent.midY)
            vig.radius = Float(max(extent.width, extent.height) * 0.45)
            vig.falloff = 0.65
            vig.intensity = 0.24
            if let v = vig.outputImage { out = v }

            if let grain = grainImage {
                out = grain.cropped(to: extent).applyingFilter("CISoftLightBlendMode", parameters: [
                    kCIInputBackgroundImageKey: out
                ])
            }
            out = out.cropped(to: extent)

        case .bw:
            let noir = CIFilter.photoEffectNoir()
            noir.inputImage = out
            if let n = noir.outputImage { out = n }

            let ctrl = CIFilter.colorControls()
            ctrl.inputImage = out
            ctrl.contrast = 1.05
            ctrl.brightness = 0.03
            if let c = ctrl.outputImage { out = c.cropped(to: extent) }
        }

        return out.cropped(to: extent)
    }

    private func faceMask(for face: TrackedFace?, extent: CGRect, innerFactor: CGFloat, outerFactor: CGFloat) -> CIImage? {
        let centerNorm = face.map { CGPoint(x: $0.boundingBox.midX, y: $0.boundingBox.midY) }
            ?? CGPoint(x: 0.5, y: 0.54)
        let faceHNorm = face?.boundingBox.height ?? 0.36
        let center = CGPoint(x: centerNorm.x * extent.width, y: centerNorm.y * extent.height)
        let r0 = CGFloat(max(extent.height * faceHNorm * innerFactor, 75))
        let r1 = CGFloat(max(extent.height * faceHNorm * outerFactor, 210))

        let grad = CIFilter.radialGradient()
        grad.center = center
        grad.radius0 = Float(r0)
        grad.radius1 = Float(r1)
        grad.color0 = CIColor.white
        grad.color1 = CIColor.black
        return grad.outputImage?.cropped(to: extent)
    }

    private func applySoftGlam(to base: CIImage, face: TrackedFace?, extent: CGRect) -> CIImage {
        let smooth = base.clampedToExtent()
            .applyingFilter("CINoiseReduction", parameters: ["inputNoiseLevel": 0.04, "inputSharpness": 0.15])
            .applyingFilter("CIGaussianBlur", parameters: ["inputRadius": 2.0])
            .cropped(to: extent)

        let halfSmooth = smooth.applyingFilter("CIColorMatrix", parameters: [
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0.40)
        ]).composited(over: base).cropped(to: extent)

        let exp = CIFilter.exposureAdjust()
        exp.inputImage = halfSmooth
        exp.ev = 0.12
        var faceLit = (exp.outputImage ?? halfSmooth).cropped(to: extent)

        let temp = CIFilter.temperatureAndTint()
        temp.inputImage = faceLit
        temp.neutral = CIVector(x: 6500, y: 0)
        temp.targetNeutral = CIVector(x: 5900, y: 8)
        faceLit = (temp.outputImage ?? faceLit).cropped(to: extent)

        var working = base
        if let mask = faceMask(for: face, extent: extent, innerFactor: 0.50, outerFactor: 1.45) {
            let blend = CIFilter.blendWithMask()
            blend.inputImage = faceLit
            blend.backgroundImage = base
            blend.maskImage = mask
            working = (blend.outputImage ?? faceLit).cropped(to: extent)
        } else {
            working = faceLit
        }

        let vib = CIFilter.vibrance()
        vib.inputImage = working
        vib.amount = 0.20
        return (vib.outputImage ?? working).cropped(to: extent)
    }

    private func applyParis(to base: CIImage, face: TrackedFace?, extent: CGRect) -> CIImage {
        var out = base

        let tc = CIFilter.toneCurve()
        tc.inputImage = out
        tc.point0 = CGPoint(x: 0.0, y: 0.03)
        tc.point1 = CGPoint(x: 0.25, y: 0.28)
        tc.point2 = CGPoint(x: 0.50, y: 0.55)
        tc.point3 = CGPoint(x: 0.75, y: 0.80)
        tc.point4 = CGPoint(x: 1.0, y: 0.99)
        if let c = tc.outputImage { out = c }

        let temp = CIFilter.temperatureAndTint()
        temp.inputImage = out
        temp.neutral = CIVector(x: 6500, y: 0)
        temp.targetNeutral = CIVector(x: 5550, y: 12)
        if let t = temp.outputImage { out = t }

        let bloom = CIFilter.bloom()
        bloom.inputImage = out.clampedToExtent()
        bloom.intensity = 0.22
        bloom.radius = Float(max(extent.width, extent.height) * 0.011)
        if let b = bloom.outputImage { out = b.cropped(to: extent) }

        let vib = CIFilter.vibrance()
        vib.inputImage = out
        vib.amount = 0.22
        if let v = vib.outputImage { out = v.cropped(to: extent) }

        if let mask = faceMask(for: face, extent: extent, innerFactor: 0.55, outerFactor: 1.6) {
            let faceLift = out.applyingFilter("CIExposureAdjust", parameters: ["inputEV": 0.08]).cropped(to: extent)
            let blend = CIFilter.blendWithMask()
            blend.inputImage = faceLift
            blend.backgroundImage = out
            blend.maskImage = mask
            if let res = blend.outputImage { out = res.cropped(to: extent) }
        }

        return out.cropped(to: extent)
    }
}
