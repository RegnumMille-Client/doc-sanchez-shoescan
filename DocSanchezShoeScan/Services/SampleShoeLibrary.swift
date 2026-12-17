import UIKit

enum SampleQuality: String, CaseIterable, Identifiable {
    case good
    case blurry
    case dark

    var id: String { rawValue }
    var title: String {
        switch self {
        case .good: return "Good sample"
        case .blurry: return "Blurry sample"
        case .dark: return "Dark sample"
        }
    }
}

/// Bundled programmatic sample shoe photos used to exercise the flow in the simulator (no camera).
enum SampleShoeLibrary {
    static func resourceName(angle: ShoeAngle, side: ShoeSide, quality: SampleQuality) -> String {
        switch quality {
        case .blurry: return "sample-top-blurry"
        case .dark: return "sample-back-dark"
        case .good:
            switch angle {
            case .top: return side == .left ? "sample-top-left" : "sample-top"
            case .bottom: return "sample-bottom"
            case .back: return "sample-back"
            }
        }
    }

    static func image(angle: ShoeAngle, side: ShoeSide, quality: SampleQuality = .good) -> UIImage? {
        let name = resourceName(angle: angle, side: side, quality: quality)
        if let url = Bundle.main.url(forResource: name, withExtension: "png", subdirectory: "Samples")
            ?? Bundle.main.url(forResource: name, withExtension: "png") {
            return UIImage(contentsOfFile: url.path)
        }
        return UIImage(named: name)
    }

    /// Which degraded samples make sense per angle.
    static func availableQualities(for angle: ShoeAngle) -> [SampleQuality] {
        switch angle {
        case .top: return [.good, .blurry]
        case .bottom: return [.good]
        case .back: return [.good, .dark]
        }
    }
}
