import Foundation

/// Abstraction over the analysis engine. The prototype ships `MockShoeAnalysisService`;
/// Doc Sanchez's real engine plugs in as another conformer (see `CloudShoeAnalysisService`).
protocol ShoeAnalysisService: Sendable {
    func analyze(request: ShoeScanRequest) async throws -> ShoeAnalysisOutcome
}

/// Scenarios the mock can produce. Selectable from the in-app Debug menu.
enum MockScenario: String, CaseIterable, Identifiable, Codable, Sendable {
    case automatic
    case overpronation
    case supination
    case neutral
    case heelStrikeWear
    case retakeBack
    case retakeBottom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .automatic: return "Automatic (varies by shoe)"
        case .overpronation: return "Overpronation"
        case .supination: return "Supination"
        case .neutral: return "Neutral"
        case .heelStrikeWear: return "Heel-Strike Wear"
        case .retakeBack: return "Retake Rejection — Back (Heel)"
        case .retakeBottom: return "Retake Rejection — Bottom (Outsole)"
        }
    }
}

/// Thread-safe holder for the debug-selected mock scenario.
final class MockScenarioStore: @unchecked Sendable {
    static let shared = MockScenarioStore()
    private let lock = NSLock()
    private var _scenario: MockScenario = .automatic

    var scenario: MockScenario {
        get { lock.lock(); defer { lock.unlock() }; return _scenario }
        set { lock.lock(); _scenario = newValue; lock.unlock() }
    }
}

/// Returns realistic canned results with simulated network latency.
/// Retake scenarios reject once per scan, then succeed after the angle is retaken,
/// so the full rejection → retake → result loop can be demonstrated.
final class MockShoeAnalysisService: ShoeAnalysisService, @unchecked Sendable {
    private let latency: Duration
    private let scenarioProvider: @Sendable () -> MockScenario
    private let lock = NSLock()
    private var rejectedScans: [UUID: ShoeAngle] = [:]

    init(latency: Duration = .milliseconds(900),
         scenarioProvider: @escaping @Sendable () -> MockScenario = { MockScenarioStore.shared.scenario }) {
        self.latency = latency
        self.scenarioProvider = scenarioProvider
    }

    func analyze(request: ShoeScanRequest) async throws -> ShoeAnalysisOutcome {
        let missing = ShoeAngle.allCases.filter { request.images[$0] == nil }
        guard missing.isEmpty else { throw ShoeAnalysisError.missingAngles(missing) }

        if latency > .zero { try await Task.sleep(for: latency) }
        try Task.checkCancellation()

        let scenario = scenarioProvider()
        switch scenario {
        case .retakeBack, .retakeBottom:
            let angle: ShoeAngle = scenario == .retakeBack ? .back : .bottom
            if shouldReject(scanID: request.scanID, angle: angle) {
                return .retakeRequired(angle: angle, reason: Self.rejectionReason(for: angle))
            }
            return .completed(Self.result(for: .heelStrikeWear, side: request.side))
        case .overpronation:
            return .completed(Self.result(for: .overpronation, side: request.side))
        case .supination:
            return .completed(Self.result(for: .supination, side: request.side))
        case .neutral:
            return .completed(Self.result(for: .neutral, side: request.side))
        case .heelStrikeWear:
            return .completed(Self.result(for: .heelStrikeWear, side: request.side))
        case .automatic:
            return .completed(Self.result(for: Self.automaticPattern(for: request), side: request.side))
        }
    }

    private func shouldReject(scanID: UUID, angle: ShoeAngle) -> Bool {
        lock.lock(); defer { lock.unlock() }
        if rejectedScans[scanID] == angle { return false }
        rejectedScans[scanID] = angle
        return true
    }

    static func rejectionReason(for angle: ShoeAngle) -> String {
        switch angle {
        case .back:
            return "The heel counter isn't clearly visible — the shoe looks turned or the heel is partly cut off. Retake the Back (Heel) photo straight on, with the whole heel and sole edge in frame."
        case .bottom:
            return "The outsole tread is partly obscured or shot at an angle, so wear zones can't be measured reliably. Retake the Bottom (Outsole) photo from directly above."
        case .top:
            return "The top view doesn't show the full shoe. Retake the Top photo with the toe and heel both inside the outline."
        }
    }

    /// Deterministic pseudo-variation so different shoes/sides show different patterns in demos.
    static func automaticPattern(for request: ShoeScanRequest) -> FootStrikePattern {
        let patterns: [FootStrikePattern] = [.overpronation, .neutral, .heelStrikeWear, .supination]
        let seed = request.shoe.name.unicodeScalars.reduce(0) { $0 + Int($1.value) } + (request.side == .left ? 0 : 1)
        return patterns[seed % patterns.count]
    }

    static func result(for pattern: FootStrikePattern, side: ShoeSide) -> ShoeAnalysisResult {
        let s = side.shortTitle.lowercased()
        switch pattern {
        case .overpronation:
            return ShoeAnalysisResult(
                pattern: .overpronation, confidence: 0.87, severity: .moderate,
                wearZones: [
                    WearZoneFinding(zone: "Medial forefoot (big-toe side)", level: .heavy,
                                    note: "Exposed midsole foam under the first metatarsal — classic inward roll at toe-off."),
                    WearZoneFinding(zone: "Medial heel", level: .moderate,
                                    note: "Inner heel edge worn more than the outer edge."),
                    WearZoneFinding(zone: "Lateral heel", level: .light,
                                    note: "Outer heel largely intact."),
                    WearZoneFinding(zone: "Lateral forefoot", level: .light,
                                    note: "Tread lugs still well defined."),
                ],
                recommendations: [
                    "Consider a stability or mild motion-control shoe for daily miles to limit excess inward roll.",
                    "Look for a firm medial post or wider base in your next pair.",
                    "Replace the \(s) shoe soon if the medial foam is compressed or creased.",
                    "Calf and hip strengthening can help control pronation over time.",
                ],
                engineName: "Mock engine (prototype)")
        case .supination:
            return ShoeAnalysisResult(
                pattern: .supination, confidence: 0.81, severity: .mild,
                wearZones: [
                    WearZoneFinding(zone: "Lateral heel", level: .moderate,
                                    note: "Outer heel edge shows concentrated abrasion."),
                    WearZoneFinding(zone: "Lateral forefoot (little-toe side)", level: .moderate,
                                    note: "Outer forefoot tread worn down along the edge."),
                    WearZoneFinding(zone: "Medial forefoot (big-toe side)", level: .light,
                                    note: "Inner forefoot shows minimal wear."),
                    WearZoneFinding(zone: "Medial heel", level: .none,
                                    note: "No meaningful wear on the inner heel."),
                ],
                recommendations: [
                    "A neutral, well-cushioned shoe usually suits mild supination better than a stability shoe.",
                    "Avoid shoes with aggressive medial support, which can push the foot further outward.",
                    "Check flexibility: a stiff shoe can exaggerate outward loading.",
                ],
                engineName: "Mock engine (prototype)")
        case .neutral:
            return ShoeAnalysisResult(
                pattern: .neutral, confidence: 0.92, severity: .mild,
                wearZones: [
                    WearZoneFinding(zone: "Lateral heel", level: .light,
                                    note: "Even, light wear consistent with a normal heel strike."),
                    WearZoneFinding(zone: "Medial heel", level: .light,
                                    note: "Matches the lateral heel — balanced loading."),
                    WearZoneFinding(zone: "Medial forefoot (big-toe side)", level: .light,
                                    note: "Even wear across the forefoot."),
                    WearZoneFinding(zone: "Lateral forefoot (little-toe side)", level: .light,
                                    note: "Even wear across the forefoot."),
                ],
                recommendations: [
                    "Your wear pattern looks balanced — most neutral or cushioned shoes should suit you.",
                    "Keep rotating pairs if you run often to extend midsole life.",
                    "Re-scan every few months to spot changes early.",
                ],
                engineName: "Mock engine (prototype)")
        case .heelStrikeWear:
            return ShoeAnalysisResult(
                pattern: .heelStrikeWear, confidence: 0.84, severity: .pronounced,
                wearZones: [
                    WearZoneFinding(zone: "Lateral heel (rear)", level: .heavy,
                                    note: "Rear outer heel worn at a steep angle — hard heel-first landings."),
                    WearZoneFinding(zone: "Heel bevel / outsole edge", level: .heavy,
                                    note: "The rounded heel bevel has flattened on the outer corner."),
                    WearZoneFinding(zone: "Midfoot", level: .light,
                                    note: "Little wear through the midfoot."),
                    WearZoneFinding(zone: "Forefoot", level: .moderate,
                                    note: "Moderate forefoot wear from push-off."),
                ],
                recommendations: [
                    "Shoes with extra heel cushioning and a smooth heel-to-toe transition can soften hard heel strikes.",
                    "The \(s) shoe's heel is heavily worn; consider replacing it to keep cushioning and stability.",
                    "Cadence and stride drills can reduce overstriding and braking forces.",
                ],
                engineName: "Mock engine (prototype)")
        }
    }
}

// MARK: - Future cloud integration (stub)

/// Placeholder for Doc Sanchez's proprietary cloud algorithm.
///
/// To switch the app to the real API, create this conformer and inject it in `AppEnvironment`:
///
///     let service: ShoeAnalysisService = CloudShoeAnalysisService(
///         baseURL: URL(string: "https://api.docsanchez.example")!,
///         tokenProvider: { KeychainTokenStore.shared.token })
///
/// Expected contract (to confirm with Doc Sanchez):
///   POST {baseURL}/v1/shoe-scans            multipart/form-data
///     fields: scan_id, shoe_id, shoe_name, side ("left"|"right")
///     files:  top, bottom, back               (normalized JPEG, max 1600px, q=0.85)
///   200 -> { "status": "completed", "pattern": "overpronation", "confidence": 0.87,
///            "severity": "moderate", "wear_zones": [...], "recommendations": [...] }
///   422 -> { "status": "retake_required", "angle": "back", "reason": "..." }
///
/// Alternative for large uploads: request presigned PUT URLs first
///   POST /v1/shoe-scans/uploads -> { "scan_id", "uploads": { "top": url, ... } }
///   PUT each image, then POST /v1/shoe-scans/{scan_id}/analyze.
struct CloudShoeAnalysisService: ShoeAnalysisService {
    var baseURL: URL
    var session: URLSession = .shared
    var tokenProvider: @Sendable () -> String? = { nil }

    func analyze(request: ShoeScanRequest) async throws -> ShoeAnalysisOutcome {
        // Intentionally not wired up in the prototype (no backend in scope).
        throw ShoeAnalysisError.notConfigured

        // Reference implementation sketch:
        // let boundary = "Boundary-\(UUID().uuidString)"
        // var req = URLRequest(url: baseURL.appending(path: "v1/shoe-scans"))
        // req.httpMethod = "POST"
        // req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        // if let token = tokenProvider() { req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        // req.httpBody = MultipartBuilder(boundary: boundary)
        //     .field("scan_id", request.scanID.uuidString)
        //     .field("side", request.side.rawValue)
        //     .file("top", request.images[.top]!.jpegData, mime: "image/jpeg")
        //     ...
        //     .build()
        // let (data, response) = try await session.data(for: req)
        // map 200 -> .completed(decode), 422 -> .retakeRequired(angle, reason)
    }
}
