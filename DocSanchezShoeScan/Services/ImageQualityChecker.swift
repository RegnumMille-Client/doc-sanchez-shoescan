import UIKit
import Vision
import Accelerate
import CoreImage

/// On-device capture quality checks:
///  - Sharpness: variance of the Laplacian on a downscaled grayscale image (Accelerate / vImage convolution).
///  - Lighting: mean luminance + fraction of crushed shadows / blown highlights (luminance histogram).
///  - Framing: Vision attention-based saliency — is there a clear, well-sized, centered subject (the shoe)?
struct ImageQualityChecker: Sendable {
    struct Thresholds: Sendable {
        var analysisWidth = 512
        var sharpnessFail = 40.0
        var sharpnessWarn = 140.0
        var darkFail = 0.16
        var darkWarn = 0.27
        var brightWarn = 0.93
        var salientMinCoverage = 0.06
        var salientMaxCoverage = 0.96
        var salientCenterTolerance = 0.30
    }

    var thresholds = Thresholds()

    func evaluate(_ image: UIImage) -> ImageQualityReport {
        guard let gray = GrayscaleBuffer(image: image, targetWidth: thresholds.analysisWidth) else {
            let bad = QualityMetric(name: "Image", status: .fail, score: 0, detail: "Could not read image")
            return ImageQualityReport(sharpness: bad, lighting: bad, framing: bad,
                                      laplacianVariance: 0, meanLuminance: 0, salientCoverage: 0)
        }
        let variance = gray.laplacianVariance()
        let lum = gray.luminanceStats()
        let saliency = Self.saliency(of: image)

        return ImageQualityReport(
            sharpness: sharpnessMetric(variance),
            lighting: lightingMetric(lum),
            framing: framingMetric(saliency),
            laplacianVariance: variance,
            meanLuminance: lum.mean,
            salientCoverage: saliency?.coverage ?? 0
        )
    }

    // MARK: Sharpness

    private func sharpnessMetric(_ variance: Double) -> QualityMetric {
        let status: QualityStatus
        let detail: String
        if variance < thresholds.sharpnessFail {
            status = .fail; detail = "Blurry — hold steady and tap to focus"
        } else if variance < thresholds.sharpnessWarn {
            status = .warn; detail = "Slightly soft — consider retaking"
        } else {
            status = .pass; detail = "Sharp details detected"
        }
        let score = min(1, variance / (thresholds.sharpnessWarn * 3))
        return QualityMetric(name: "Sharpness", status: status, score: score, detail: detail)
    }

    // MARK: Lighting

    struct LuminanceStats {
        var mean: Double
        var shadowFraction: Double
        var highlightFraction: Double
    }

    private func lightingMetric(_ s: LuminanceStats) -> QualityMetric {
        let status: QualityStatus
        let detail: String
        if s.mean < thresholds.darkFail || s.shadowFraction > 0.70 {
            status = .fail; detail = "Too dark — move to better light or use flash"
        } else if s.mean < thresholds.darkWarn || s.shadowFraction > 0.50 {
            status = .warn; detail = "Low light — more light will show wear detail"
        } else if s.mean > thresholds.brightWarn || s.highlightFraction > 0.45 {
            status = .warn; detail = "Overexposed — avoid direct glare"
        } else {
            status = .pass; detail = "Well lit"
        }
        return QualityMetric(name: "Lighting", status: status, score: min(1, s.mean / 0.6), detail: detail)
    }

    // MARK: Framing (Vision saliency)

    struct SaliencyInfo {
        /// Fraction of the frame covered by salient objects (union of bounding boxes).
        var coverage: Double
        /// Distance of salient centroid from image center, normalized (0 = centered).
        var centerOffset: Double
        var objectCount: Int
    }

    static func saliency(of image: UIImage) -> SaliencyInfo? {
        guard let cg = image.cgImage else { return nil }
        let handler = VNImageRequestHandler(cgImage: cg, orientation: .up, options: [:])
        // Primary: attention-based saliency (what draws the eye). Fallback: objectness-based saliency
        // (available on more OS/hardware combinations, e.g. some simulators).
        let requests: [VNImageBasedRequest] = [VNGenerateAttentionBasedSaliencyImageRequest(),
                                               VNGenerateObjectnessBasedSaliencyImageRequest()]
        for request in requests {
            for (stage, devices) in (try? request.supportedComputeStageDevices) ?? [:] {
                if let cpu = devices.first(where: { if case .cpu = $0 { return true } else { return false } }) { try? request.setComputeDevice(cpu, for: stage) }
            }
            do { try handler.perform([request]) } catch { continue }
            guard let obs = request.results?.first as? VNSaliencyImageObservation else { continue }
            let objects = obs.salientObjects ?? []
            if objects.isEmpty {
                // Try the next request type before concluding there's no subject.
                if request !== requests.last { continue }
                return SaliencyInfo(coverage: 0, centerOffset: 1, objectCount: 0)
            }
            var union = CGRect.null
            for o in objects { union = union.union(o.boundingBox) }
            let coverage = Double(union.width * union.height)
            let dx = Double(union.midX - 0.5)
            let dy = Double(union.midY - 0.5)
            return SaliencyInfo(coverage: coverage, centerOffset: (dx * dx + dy * dy).squareRoot(), objectCount: objects.count)
        }
        return nil
    }

    private func framingMetric(_ s: SaliencyInfo?) -> QualityMetric {
        guard let s else {
            return QualityMetric(name: "Framing", status: .warn, score: 0.5, detail: "Framing check unavailable")
        }
        if s.objectCount == 0 || s.coverage < thresholds.salientMinCoverage {
            return QualityMetric(name: "Framing", status: .warn, score: s.coverage,
                                 detail: "Shoe looks small or unclear — fill the outline")
        }
        if s.centerOffset > thresholds.salientCenterTolerance {
            return QualityMetric(name: "Framing", status: .warn, score: max(0, 1 - s.centerOffset),
                                 detail: "Shoe is off-center — center it in the outline")
        }
        return QualityMetric(name: "Framing", status: .pass, score: min(1, s.coverage * 1.5),
                             detail: "Shoe is centered and fills the frame")
    }
}

/// 8-bit grayscale planar buffer produced with Core Image, analyzed with Accelerate.
final class GrayscaleBuffer {
    let width: Int
    let height: Int
    var pixels: [UInt8]

    init?(image: UIImage, targetWidth: Int) {
        guard let cg = image.cgImage else { return nil }
        let srcW = cg.width, srcH = cg.height
        guard srcW > 0, srcH > 0 else { return nil }
        let w = min(targetWidth, srcW)
        let h = max(1, Int((Double(srcH) * Double(w) / Double(srcW)).rounded()))
        width = w
        height = h
        pixels = [UInt8](repeating: 0, count: w * h)

        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                  space: CGColorSpaceCreateDeviceGray(),
                                  bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        ctx.interpolationQuality = .medium
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let data = ctx.data else { return nil }
        let ptr = data.bindMemory(to: UInt8.self, capacity: w * h)
        for i in 0..<(w * h) { pixels[i] = ptr[i] }
    }

    /// Variance of the 3x3 Laplacian response. Low variance => few edges => blur.
    func laplacianVariance() -> Double {
        guard width > 2, height > 2 else { return 0 }
        var src = pixels.map { Float($0) }
        var dst = [Float](repeating: 0, count: src.count)
        let kernel: [Float] = [0, 1, 0,
                               1, -4, 1,
                               0, 1, 0]
        src.withUnsafeMutableBufferPointer { s in
            dst.withUnsafeMutableBufferPointer { d in
                var srcBuf = vImage_Buffer(data: s.baseAddress, height: vImagePixelCount(height),
                                           width: vImagePixelCount(width), rowBytes: width * MemoryLayout<Float>.size)
                var dstBuf = vImage_Buffer(data: d.baseAddress, height: vImagePixelCount(height),
                                           width: vImagePixelCount(width), rowBytes: width * MemoryLayout<Float>.size)
                vImageConvolve_PlanarF(&srcBuf, &dstBuf, nil, 0, 0, kernel, 3, 3, 0, vImage_Flags(kvImageEdgeExtend))
            }
        }
        // Ignore a 1px border.
        var values = [Float]()
        values.reserveCapacity((width - 2) * (height - 2))
        for y in 1..<(height - 1) {
            for x in 1..<(width - 1) {
                values.append(dst[y * width + x])
            }
        }
        var mean: Float = 0
        var std: Float = 0
        vDSP_normalize(values, 1, nil, 1, &mean, &std, vDSP_Length(values.count))
        return Double(std * std)
    }

    func luminanceStats() -> ImageQualityChecker.LuminanceStats {
        var histogram = [Int](repeating: 0, count: 256)
        var sum = 0
        for p in pixels {
            histogram[Int(p)] += 1
            sum += Int(p)
        }
        let n = max(1, pixels.count)
        let shadows = histogram[0..<25].reduce(0, +)
        let highlights = histogram[240..<256].reduce(0, +)
        return .init(mean: Double(sum) / Double(n) / 255.0,
                     shadowFraction: Double(shadows) / Double(n),
                     highlightFraction: Double(highlights) / Double(n))
    }
}
