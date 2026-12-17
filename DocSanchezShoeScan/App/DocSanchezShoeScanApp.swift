import SwiftUI

@main
struct DocSanchezShoeScanApp: App {
    @State private var env = AppEnvironment()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(env)
                .tint(Theme.accent)
        }
    }
}

/// Dependency container. Swap `analysisService` for `CloudShoeAnalysisService` when the real API is ready.
@MainActor
@Observable
final class AppEnvironment {
    let history: ScanHistoryStore
    let analysisService: ShoeAnalysisService
    let demo: DemoConfiguration

    var mockScenario: MockScenario = .automatic {
        didSet { MockScenarioStore.shared.scenario = mockScenario }
    }

    init() {
        let demo = DemoConfiguration.current
        self.demo = demo
        if demo.isDemo {
            // Deterministic data for screenshots: isolated directory, reseeded on every launch.
            let dir = FileManager.default.temporaryDirectory.appending(path: "DemoHistory", directoryHint: .isDirectory)
            let store = ScanHistoryStore(directory: dir)
            store.resetAll()
            DemoConfiguration.seed(store)
            history = store
        } else {
            history = ScanHistoryStore()
        }
        analysisService = MockShoeAnalysisService(latency: demo.isDemo ? .milliseconds(300) : .milliseconds(900))
        if let s = demo.scenario {
            mockScenario = s
            MockScenarioStore.shared.scenario = s
        }
    }
}

/// Launch arguments for deterministic UI screenshots:
///   --demo-screen home | capture | review | review-warn | results | retake
///   --demo-scenario overpronation | supination | neutral | heelStrikeWear | retakeBack | retakeBottom
struct DemoConfiguration {
    enum Screen: String {
        case home, capture, review
        case reviewWarn = "review-warn"
        case results, retake
    }

    var screen: Screen?
    var scenario: MockScenario?

    var isDemo: Bool { screen != nil }

    static var current: DemoConfiguration {
        let args = ProcessInfo.processInfo.arguments
        func value(after flag: String) -> String? {
            guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
            return args[i + 1]
        }
        var cfg = DemoConfiguration()
        cfg.screen = value(after: "--demo-screen").flatMap(Screen.init(rawValue:))
        cfg.scenario = value(after: "--demo-scenario").flatMap(MockScenario.init(rawValue:))
        if cfg.screen == .retake, cfg.scenario == nil { cfg.scenario = .retakeBack }
        if cfg.screen == .results, cfg.scenario == nil { cfg.scenario = .overpronation }
        return cfg
    }

    @MainActor
    static func seed(_ store: ScanHistoryStore) {
        let pegasus = store.addShoe(named: "Nike Pegasus 41")
        let clifton = store.addShoe(named: "Hoka Clifton 9")
        store.addShoe(named: "Brooks Ghost 16")
        let now = Date()
        func imgs(_ side: ShoeSide) -> [ShoeAngle: CapturedShoeImage] {
            var out: [ShoeAngle: CapturedShoeImage] = [:]
            for angle in ShoeAngle.allCases {
                if let img = SampleShoeLibrary.image(angle: angle, side: side),
                   let n = ImageNormalizer.normalize(img) {
                    out[angle] = CapturedShoeImage(angle: angle, jpegData: n.jpegData, pixelWidth: n.pixelWidth,
                                                   pixelHeight: n.pixelHeight, byteCount: n.byteCount, source: .sample)
                }
            }
            return out
        }
        store.addScan(shoe: pegasus, side: .right, result: MockShoeAnalysisService.result(for: .overpronation, side: .right),
                      images: imgs(.right), date: now.addingTimeInterval(-3600 * 5))
        store.addScan(shoe: pegasus, side: .left, result: MockShoeAnalysisService.result(for: .neutral, side: .left),
                      images: imgs(.left), date: now.addingTimeInterval(-86400 * 6))
        store.addScan(shoe: clifton, side: .right, result: MockShoeAnalysisService.result(for: .heelStrikeWear, side: .right),
                      images: imgs(.right), date: now.addingTimeInterval(-86400 * 2))
        store.addScan(shoe: clifton, side: .left, result: MockShoeAnalysisService.result(for: .supination, side: .left),
                      images: imgs(.left), date: now.addingTimeInterval(-86400 * 20))
    }
}
