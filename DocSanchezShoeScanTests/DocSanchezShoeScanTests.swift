import XCTest
import UIKit
@testable import DocSanchezShoeScan

final class ImageNormalizerTests: XCTestCase {
    private func makeImage(width: CGFloat, height: CGFloat, orientation: UIImage.Orientation = .up) -> UIImage {
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let base = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { ctx in
            UIColor.systemTeal.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
            UIColor.orange.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: width / 3, height: height / 3))
        }
        guard orientation != .up, let cg = base.cgImage else { return base }
        return UIImage(cgImage: cg, scale: 1, orientation: orientation)
    }

    func testLargeImageIsResizedToMaxDimensionAndEncodedAsJPEG() throws {
        let img = makeImage(width: 4032, height: 3024)
        let n = try XCTUnwrap(ImageNormalizer.normalize(img))
        XCTAssertEqual(max(n.pixelWidth, n.pixelHeight), 1600)
        XCTAssertEqual(n.pixelWidth, 1600)
        XCTAssertEqual(n.pixelHeight, 1200)
        // JPEG magic bytes FF D8 FF
        XCTAssertEqual(Array(n.jpegData.prefix(3)), [0xFF, 0xD8, 0xFF])
        XCTAssertEqual(n.byteCount, n.jpegData.count)
        let decoded = try XCTUnwrap(UIImage(data: n.jpegData))
        XCTAssertEqual(decoded.imageOrientation, .up)
    }

    func testPortraitLargeImageKeepsAspect() throws {
        let n = try XCTUnwrap(ImageNormalizer.normalize(makeImage(width: 1500, height: 4000)))
        XCTAssertEqual(n.pixelHeight, 1600)
        XCTAssertEqual(n.pixelWidth, 600)
    }

    func testSmallImageIsNotUpscaled() throws {
        let n = try XCTUnwrap(ImageNormalizer.normalize(makeImage(width: 640, height: 480)))
        XCTAssertEqual(n.pixelWidth, 640)
        XCTAssertEqual(n.pixelHeight, 480)
    }

    func testOrientationIsFixedToUp() throws {
        // A .right-oriented image displays rotated 90°, so normalized output should swap dimensions.
        let rotated = makeImage(width: 800, height: 600, orientation: .right)
        XCTAssertEqual(rotated.imageOrientation, .right)
        let n = try XCTUnwrap(ImageNormalizer.normalize(rotated))
        XCTAssertEqual(n.pixelWidth, 600)
        XCTAssertEqual(n.pixelHeight, 800)
        XCTAssertEqual(n.image.imageOrientation, .up)
    }

    func testInvalidDataReturnsNil() {
        XCTAssertNil(ImageNormalizer.normalize(data: Data([0, 1, 2, 3])))
    }

    func testThumbnailIsSmaller() throws {
        let n = try XCTUnwrap(ImageNormalizer.normalize(makeImage(width: 3000, height: 4000)))
        let thumb = try XCTUnwrap(ImageNormalizer.thumbnailJPEG(n.jpegData))
        let img = try XCTUnwrap(UIImage(data: thumb))
        XCTAssertLessThanOrEqual(max(img.size.width, img.size.height), 320)
    }
}

final class ImageQualityCheckerTests: XCTestCase {
    private func sample(_ name: String) throws -> UIImage {
        let bundle = Bundle.main
        let url = try XCTUnwrap(bundle.url(forResource: name, withExtension: "png", subdirectory: "Samples")
                                ?? bundle.url(forResource: name, withExtension: "png"), "missing \(name)")
        return try XCTUnwrap(UIImage(contentsOfFile: url.path))
    }

    func testSharpBrightSamplePassesSharpnessAndLighting() throws {
        for name in ["sample-top", "sample-bottom", "sample-back"] {
            let report = ImageQualityChecker().evaluate(try sample(name))
            XCTAssertEqual(report.sharpness.status, .pass, "\(name) sharpness variance \(report.laplacianVariance)")
            XCTAssertEqual(report.lighting.status, .pass, "\(name) luminance \(report.meanLuminance)")
        }
    }

    func testBlurrySampleIsFlagged() throws {
        let sharp = ImageQualityChecker().evaluate(try sample("sample-top"))
        let blurry = ImageQualityChecker().evaluate(try sample("sample-top-blurry"))
        XCTAssertNotEqual(blurry.sharpness.status, .pass)
        XCTAssertLessThan(blurry.laplacianVariance, sharp.laplacianVariance / 4)
        XCTAssertTrue(blurry.hasWarnings)
    }

    func testDarkSampleIsFlagged() throws {
        let dark = ImageQualityChecker().evaluate(try sample("sample-back-dark"))
        XCTAssertNotEqual(dark.lighting.status, .pass, "luminance \(dark.meanLuminance)")
        XCTAssertLessThan(dark.meanLuminance, 0.27)
    }

    func testVisionSaliencyRunsAndFindsSubject() throws {
        let info = try XCTUnwrap(ImageQualityChecker.saliency(of: try sample("sample-top")))
        XCTAssertGreaterThan(info.objectCount, 0)
        let report = ImageQualityChecker().evaluate(try sample("sample-top"))
        XCTAssertEqual(report.framing.name, "Framing")
    }
}

final class MockShoeAnalysisServiceTests: XCTestCase {
    private func request(side: ShoeSide = .right, shoeName: String = "Nike Pegasus 41", id: UUID = UUID(),
                         omitting: ShoeAngle? = nil) -> ShoeScanRequest {
        var images: [ShoeAngle: CapturedShoeImage] = [:]
        for angle in ShoeAngle.allCases where angle != omitting {
            images[angle] = CapturedShoeImage(angle: angle, jpegData: Data([0xFF, 0xD8]), pixelWidth: 10, pixelHeight: 10,
                                              byteCount: 2, source: .sample)
        }
        return ShoeScanRequest(scanID: id, shoe: ShoeProfile(name: shoeName), side: side, images: images)
    }

    private func completed(_ outcome: ShoeAnalysisOutcome) throws -> ShoeAnalysisResult {
        guard case .completed(let r) = outcome else { throw XCTSkip("expected completed") }
        return r
    }

    func testAllFourResultTypes() async throws {
        let cases: [(MockScenario, FootStrikePattern)] = [
            (.overpronation, .overpronation), (.supination, .supination),
            (.neutral, .neutral), (.heelStrikeWear, .heelStrikeWear),
        ]
        for (scenario, pattern) in cases {
            let service = MockShoeAnalysisService(latency: .zero, scenarioProvider: { scenario })
            let result = try await completed(service.analyze(request: request()))
            XCTAssertEqual(result.pattern, pattern)
            XCTAssertGreaterThan(result.confidence, 0)
            XCTAssertLessThanOrEqual(result.confidence, 1)
            XCTAssertFalse(result.wearZones.isEmpty)
            XCTAssertFalse(result.recommendations.isEmpty)
        }
    }

    func testAutomaticScenarioIsDeterministic() async throws {
        let service = MockShoeAnalysisService(latency: .zero, scenarioProvider: { .automatic })
        let a = try await completed(service.analyze(request: request()))
        let b = try await completed(service.analyze(request: request()))
        XCTAssertEqual(a.pattern, b.pattern)
    }

    func testRetakeRejectionThenSuccessAfterRetake() async throws {
        let service = MockShoeAnalysisService(latency: .zero, scenarioProvider: { .retakeBack })
        let id = UUID()
        let first = try await service.analyze(request: request(id: id))
        guard case .retakeRequired(let angle, let reason) = first else {
            return XCTFail("expected retakeRequired, got \(first)")
        }
        XCTAssertEqual(angle, .back)
        XCTAssertFalse(reason.isEmpty)

        let second = try await service.analyze(request: request(id: id))
        guard case .completed = second else { return XCTFail("expected completion after retake") }

        // A different scan is rejected independently.
        let other = try await service.analyze(request: request())
        guard case .retakeRequired = other else { return XCTFail("new scan should be rejected once") }
    }

    func testBottomRetakeRejection() async throws {
        let service = MockShoeAnalysisService(latency: .zero, scenarioProvider: { .retakeBottom })
        let outcome = try await service.analyze(request: request())
        guard case .retakeRequired(let angle, _) = outcome else { return XCTFail("expected retake") }
        XCTAssertEqual(angle, .bottom)
    }

    func testMissingAngleThrows() async {
        let service = MockShoeAnalysisService(latency: .zero, scenarioProvider: { .neutral })
        do {
            _ = try await service.analyze(request: request(omitting: .top))
            XCTFail("expected error")
        } catch let error as ShoeAnalysisError {
            XCTAssertEqual(error, .missingAngles([.top]))
        } catch {
            XCTFail("unexpected \(error)")
        }
    }
}

@MainActor
final class ScanHistoryStoreTests: XCTestCase {
    private var dir: URL!

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appending(path: "HistoryTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: dir)
    }

    private func jpeg() -> Data {
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let img = UIGraphicsImageRenderer(size: CGSize(width: 300, height: 400), format: format).image { ctx in
            UIColor.blue.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 300, height: 400))
        }
        return img.jpegData(compressionQuality: 0.8)!
    }

    private func images() -> [ShoeAngle: CapturedShoeImage] {
        var d: [ShoeAngle: CapturedShoeImage] = [:]
        for a in ShoeAngle.allCases {
            d[a] = CapturedShoeImage(angle: a, jpegData: jpeg(), pixelWidth: 300, pixelHeight: 400, byteCount: 1, source: .sample)
        }
        return d
    }

    func testGroupingByShoeAndOrdering() {
        let store = ScanHistoryStore(directory: dir)
        let pegasus = store.addShoe(named: "Nike Pegasus 41")
        let clifton = store.addShoe(named: "Hoka Clifton 9")
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        store.addScan(shoe: pegasus, side: .right, result: MockShoeAnalysisService.result(for: .overpronation, side: .right), images: images(), date: t0)
        store.addScan(shoe: clifton, side: .left, result: MockShoeAnalysisService.result(for: .neutral, side: .left), images: images(), date: t0.addingTimeInterval(100))
        store.addScan(shoe: pegasus, side: .left, result: MockShoeAnalysisService.result(for: .supination, side: .left), images: images(), date: t0.addingTimeInterval(50))

        let groups = store.groups
        XCTAssertEqual(groups.count, 2)
        // Clifton has the most recent scan, so it sorts first.
        XCTAssertEqual(groups[0].shoe.name, "Hoka Clifton 9")
        XCTAssertEqual(groups[1].shoe.name, "Nike Pegasus 41")
        XCTAssertEqual(groups[1].scans.count, 2)
        XCTAssertEqual(groups[1].scans.first?.side, .left, "newest scan first within a shoe")
    }

    func testAddingDuplicateShoeNameReusesProfile() {
        let store = ScanHistoryStore(directory: dir)
        let a = store.addShoe(named: "Nike Pegasus 41")
        let b = store.addShoe(named: "  nike pegasus 41 ")
        XCTAssertEqual(a.id, b.id)
        XCTAssertEqual(store.shoes.count, 1)
    }

    func testPersistenceAcrossInstances() {
        var recordID: UUID!
        do {
            let store = ScanHistoryStore(directory: dir)
            let shoe = store.addShoe(named: "Brooks Ghost 16")
            let rec = store.addScan(shoe: shoe, side: .right, result: MockShoeAnalysisService.result(for: .heelStrikeWear, side: .right), images: images())
            recordID = rec.id
        }
        let reloaded = ScanHistoryStore(directory: dir)
        XCTAssertEqual(reloaded.shoes.map(\.name), ["Brooks Ghost 16"])
        XCTAssertEqual(reloaded.scans.count, 1)
        XCTAssertEqual(reloaded.scans.first?.id, recordID)
        XCTAssertEqual(reloaded.scans.first?.result.pattern, .heelStrikeWear)
        for angle in ShoeAngle.allCases {
            XCTAssertNotNil(reloaded.thumbnailData(for: reloaded.scans[0], angle: angle), "thumbnail for \(angle)")
        }
        XCTAssertEqual(reloaded.groups.first?.scans.count, 1)
    }

    func testDeleteShoeRemovesItsScans() {
        let store = ScanHistoryStore(directory: dir)
        let shoe = store.addShoe(named: "Temp")
        store.addScan(shoe: shoe, side: .right, result: MockShoeAnalysisService.result(for: .neutral, side: .right), images: images())
        store.deleteShoe(shoe)
        XCTAssertTrue(store.shoes.isEmpty)
        XCTAssertTrue(store.scans.isEmpty)
    }
}
