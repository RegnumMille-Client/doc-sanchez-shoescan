import UIKit

struct NormalizedImage: Sendable {
    var jpegData: Data
    var pixelWidth: Int
    var pixelHeight: Int
    var byteCount: Int { jpegData.count }
    /// Upright, resized image (scale 1) for on-device analysis and display.
    var image: UIImage
}

/// Standardizes every captured photo before it is checked/uploaded:
/// fixes EXIF orientation to `.up`, resizes so the longest side is <= maxDimension,
/// and encodes a baseline JPEG at a fixed quality.
enum ImageNormalizer {
    static let defaultMaxDimension: CGFloat = 1600
    static let defaultJPEGQuality: CGFloat = 0.85

    static func normalize(_ image: UIImage,
                          maxDimension: CGFloat = defaultMaxDimension,
                          jpegQuality: CGFloat = defaultJPEGQuality) -> NormalizedImage? {
        let pixelSize = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        guard pixelSize.width > 0, pixelSize.height > 0 else { return nil }
        let longest = max(pixelSize.width, pixelSize.height)
        let factor = min(1, maxDimension / longest)
        let target = CGSize(width: max(1, (pixelSize.width * factor).rounded()),
                            height: max(1, (pixelSize.height * factor).rounded()))

        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: target, format: format)
        // UIImage.draw respects imageOrientation, so the output is always upright.
        let upright = renderer.image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(origin: .zero, size: target))
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        guard let jpeg = upright.jpegData(compressionQuality: jpegQuality) else { return nil }
        return NormalizedImage(jpegData: jpeg,
                               pixelWidth: Int(target.width),
                               pixelHeight: Int(target.height),
                               image: upright)
    }

    static func normalize(data: Data,
                          maxDimension: CGFloat = defaultMaxDimension,
                          jpegQuality: CGFloat = defaultJPEGQuality) -> NormalizedImage? {
        guard let image = UIImage(data: data) else { return nil }
        return normalize(image, maxDimension: maxDimension, jpegQuality: jpegQuality)
    }

    /// Small square-ish thumbnail JPEG for history rows.
    static func thumbnailJPEG(_ data: Data, maxDimension: CGFloat = 320) -> Data? {
        normalize(data: data, maxDimension: maxDimension, jpegQuality: 0.75)?.jpegData
    }
}
