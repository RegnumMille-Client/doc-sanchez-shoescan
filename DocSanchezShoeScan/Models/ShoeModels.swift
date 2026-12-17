import Foundation

// MARK: - Capture angles

/// The three required angles for one shoe scan, in capture order.
enum ShoeAngle: String, Codable, CaseIterable, Identifiable, Sendable, Hashable {
    case top
    case bottom
    case back

    var id: String { rawValue }

    var stepNumber: Int { (Self.allCases.firstIndex(of: self) ?? 0) + 1 }

    var title: String {
        switch self {
        case .top: return "Top"
        case .bottom: return "Bottom (Outsole)"
        case .back: return "Back (Heel)"
        }
    }

    var shortTitle: String {
        switch self {
        case .top: return "Top"
        case .bottom: return "Bottom"
        case .back: return "Back"
        }
    }

    /// Actionable capture guidance shown over the viewfinder.
    var guidance: String {
        switch self {
        case .top:
            return "Hold the phone flat above the shoe, toe pointing away from you. Fit the whole shoe inside the outline."
        case .bottom:
            return "Flip the shoe sole-up on a flat surface. Hold the phone flat above it and frame the full outsole."
        case .back:
            return "Stand the shoe upright, heel facing you. Hold the phone vertically at heel height, straight on."
        }
    }

    /// Target phone pose for the CoreMotion level indicator.
    var targetPose: TargetPose {
        switch self {
        case .top, .bottom: return .flatOverhead
        case .back: return .uprightEyeLevel
        }
    }

    var next: ShoeAngle? {
        let all = Self.allCases
        guard let i = all.firstIndex(of: self), i + 1 < all.count else { return nil }
        return all[i + 1]
    }
}

enum TargetPose: String, Sendable {
    case flatOverhead
    case uprightEyeLevel

    var instruction: String {
        switch self {
        case .flatOverhead: return "Hold flat, parallel to the floor"
        case .uprightEyeLevel: return "Hold upright, facing the heel"
        }
    }
}

enum ShoeSide: String, Codable, CaseIterable, Identifiable, Sendable, Hashable {
    case left
    case right

    var id: String { rawValue }
    var title: String { self == .left ? "Left Shoe" : "Right Shoe" }
    var shortTitle: String { self == .left ? "Left" : "Right" }
    var symbol: String { self == .left ? "l.circle.fill" : "r.circle.fill" }
}

// MARK: - Captured image

/// A normalized photo (orientation fixed, resized, JPEG) ready for upload/analysis.
struct CapturedShoeImage: Codable, Sendable, Equatable {
    var angle: ShoeAngle
    var jpegData: Data
    var pixelWidth: Int
    var pixelHeight: Int
    var byteCount: Int
    var source: CaptureSource
    var quality: ImageQualityReport?

    var dimensionSummary: String { "\(pixelWidth)×\(pixelHeight) · \(byteCount / 1024) KB JPEG" }
}

enum CaptureSource: String, Codable, Sendable {
    case camera
    case photoLibrary
    case sample

    var label: String {
        switch self {
        case .camera: return "Camera"
        case .photoLibrary: return "Photo Library"
        case .sample: return "Sample"
        }
    }
}

// MARK: - Quality

enum QualityStatus: String, Codable, Sendable {
    case pass
    case warn
    case fail

    var label: String {
        switch self {
        case .pass: return "Good"
        case .warn: return "Check"
        case .fail: return "Poor"
        }
    }
}

struct QualityMetric: Codable, Sendable, Equatable, Identifiable {
    var id: String { name }
    var name: String
    var status: QualityStatus
    /// Normalized 0...1 score used for display/debugging.
    var score: Double
    var detail: String
}

struct ImageQualityReport: Codable, Sendable, Equatable {
    var sharpness: QualityMetric
    var lighting: QualityMetric
    var framing: QualityMetric
    /// Raw measurements (for debugging / thresholds tuning).
    var laplacianVariance: Double
    var meanLuminance: Double
    var salientCoverage: Double

    var metrics: [QualityMetric] { [sharpness, lighting, framing] }
    var hasWarnings: Bool { metrics.contains { $0.status != .pass } }
    var overallPassed: Bool { !hasWarnings }
}

// MARK: - Shoes & history

struct ShoeProfile: Codable, Identifiable, Hashable, Sendable {
    var id: UUID
    var name: String
    var createdAt: Date

    init(id: UUID = UUID(), name: String, createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
    }
}

// MARK: - Analysis

enum FootStrikePattern: String, Codable, CaseIterable, Sendable {
    case overpronation
    case supination
    case neutral
    case heelStrikeWear

    var title: String {
        switch self {
        case .overpronation: return "Overpronation"
        case .supination: return "Supination (Underpronation)"
        case .neutral: return "Neutral Gait"
        case .heelStrikeWear: return "Heel-Strike Wear"
        }
    }

    var shortTitle: String {
        switch self {
        case .overpronation: return "Overpronation"
        case .supination: return "Supination"
        case .neutral: return "Neutral"
        case .heelStrikeWear: return "Heel-Strike Wear"
        }
    }

    var symbol: String {
        switch self {
        case .overpronation: return "arrow.down.right.circle.fill"
        case .supination: return "arrow.down.left.circle.fill"
        case .neutral: return "checkmark.seal.fill"
        case .heelStrikeWear: return "shoeprints.fill"
        }
    }

    var summary: String {
        switch self {
        case .overpronation:
            return "Wear is concentrated on the inner (medial) edge, suggesting the foot rolls inward more than average through each stride."
        case .supination:
            return "Wear is concentrated on the outer (lateral) edge, suggesting the foot rolls outward and lands on the outside of the sole."
        case .neutral:
            return "Wear is evenly distributed across the outsole, consistent with a balanced, neutral foot strike."
        case .heelStrikeWear:
            return "The outer rear heel shows heavy, angled wear, consistent with landing hard on the heel at initial contact."
        }
    }
}

enum Severity: String, Codable, CaseIterable, Sendable, Comparable {
    case mild
    case moderate
    case pronounced

    private var rank: Int {
        switch self {
        case .mild: return 0
        case .moderate: return 1
        case .pronounced: return 2
        }
    }

    static func < (lhs: Severity, rhs: Severity) -> Bool { lhs.rank < rhs.rank }

    var title: String { rawValue.capitalized }
}

enum WearLevel: String, Codable, Sendable, Comparable {
    case none
    case light
    case moderate
    case heavy

    private var rank: Int {
        switch self {
        case .none: return 0
        case .light: return 1
        case .moderate: return 2
        case .heavy: return 3
        }
    }

    static func < (lhs: WearLevel, rhs: WearLevel) -> Bool { lhs.rank < rhs.rank }
    var title: String { rawValue.capitalized }
    var fraction: Double { Double(rank) / 3.0 }
}

struct WearZoneFinding: Codable, Identifiable, Sendable, Equatable {
    var id: String { zone }
    var zone: String
    var level: WearLevel
    var note: String
}

struct ShoeAnalysisResult: Codable, Identifiable, Sendable, Equatable {
    var id: UUID
    var pattern: FootStrikePattern
    /// 0...1
    var confidence: Double
    var severity: Severity
    var wearZones: [WearZoneFinding]
    var recommendations: [String]
    var analyzedAt: Date
    var engineName: String

    var confidencePercent: Int { Int((confidence * 100).rounded()) }

    init(id: UUID = UUID(), pattern: FootStrikePattern, confidence: Double, severity: Severity,
         wearZones: [WearZoneFinding], recommendations: [String], analyzedAt: Date = Date(), engineName: String) {
        self.id = id
        self.pattern = pattern
        self.confidence = confidence
        self.severity = severity
        self.wearZones = wearZones
        self.recommendations = recommendations
        self.analyzedAt = analyzedAt
        self.engineName = engineName
    }
}

/// Request sent to any `ShoeAnalysisService`. One shoe per scan.
struct ShoeScanRequest: Sendable {
    var scanID: UUID
    var shoe: ShoeProfile
    var side: ShoeSide
    var images: [ShoeAngle: CapturedShoeImage]
}

enum ShoeAnalysisOutcome: Sendable, Equatable {
    case completed(ShoeAnalysisResult)
    /// The algorithm could not use one angle; the user should retake just that angle.
    case retakeRequired(angle: ShoeAngle, reason: String)
}

enum ShoeAnalysisError: LocalizedError, Equatable {
    case missingAngles([ShoeAngle])
    case network(String)
    case server(status: Int, message: String)
    case decoding(String)
    case notConfigured

    var errorDescription: String? {
        switch self {
        case .missingAngles(let angles):
            return "Missing photos: " + angles.map(\.shortTitle).joined(separator: ", ")
        case .network(let m): return "Network error: \(m)"
        case .server(let s, let m): return "Server error \(s): \(m)"
        case .decoding(let m): return "Unexpected response: \(m)"
        case .notConfigured: return "The cloud analysis service is not configured yet."
        }
    }
}

// MARK: - Disclaimer

enum WellnessDisclaimer {
    static let short = "Informational footwear & gait guidance only — not a medical diagnosis."
    static let full = """
    Informational footwear & gait guidance only — not a medical diagnosis. \
    ShoeScan looks at wear patterns on your shoes to offer general footwear and gait guidance. \
    It does not diagnose, treat, or prevent any medical condition. \
    If you have foot, ankle, knee, or hip pain, or concerns about your gait, consult a qualified healthcare professional.
    """
}
