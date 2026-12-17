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
        guard case .completed(let r) = outcome else { XCTFail("expected completed, got \(outcome)"); throw ShoeAnalysisError.notConfigured }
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
        return img.jpegData(compressionQuality: 0.8) ?? Data()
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

// MARK: - Additional coverage

@MainActor
final class ScanSessionFlowTests: XCTestCase {
    private func image(_ tag: UInt8) -> CapturedShoeImage {
        CapturedShoeImage(angle: .top, jpegData: Data([0xFF, 0xD8, tag]), pixelWidth: 10, pixelHeight: 10,
                          byteCount: 3, source: .sample)
    }

    private func capture(_ session: ScanSession, _ angle: ShoeAngle, tag: UInt8) {
        var img = image(tag)
        img.angle = angle
        session.setCapture(img)
    }

    /// Captures and accepts all three angles in order, as the review screen does.
    private func completeAllAngles(_ session: ScanSession) {
        for (i, angle) in ShoeAngle.allCases.enumerated() {
            XCTAssertEqual(session.currentAngle, angle)
            capture(session, angle, tag: UInt8(i + 1))
            session.advanceAfterAccept()
        }
    }

    func testAngleOrderAndStepNumbers() {
        XCTAssertEqual(ShoeAngle.allCases, [.top, .bottom, .back])
        XCTAssertEqual(ShoeAngle.allCases.map(\.stepNumber), [1, 2, 3])
        XCTAssertEqual(ShoeAngle.top.next, .bottom)
        XCTAssertEqual(ShoeAngle.bottom.next, .back)
        XCTAssertNil(ShoeAngle.back.next)
        XCTAssertEqual(ShoeAngle.top.targetPose, .flatOverhead)
        XCTAssertEqual(ShoeAngle.bottom.targetPose, .flatOverhead)
        XCTAssertEqual(ShoeAngle.back.targetPose, .uprightEyeLevel)
    }

    func testAcceptingEachAngleAdvancesToTheNextThenAnalyzes() {
        let session = ScanSession(shoe: ShoeProfile(name: "Test"))
        XCTAssertEqual(session.phase, .capture)
        capture(session, .top, tag: 1)
        session.advanceAfterAccept()
        XCTAssertEqual(session.currentAngle, .bottom)
        XCTAssertEqual(session.phase, .capture)
        XCTAssertEqual(session.completedAngles, [.top])

        capture(session, .bottom, tag: 2)
        session.advanceAfterAccept()
        XCTAssertEqual(session.currentAngle, .back)
        XCTAssertEqual(session.phase, .capture)

        capture(session, .back, tag: 3)
        session.advanceAfterAccept()
        XCTAssertEqual(session.phase, .analyzing)
        XCTAssertEqual(session.captures.count, 3)
    }

    func testRetakingRejectedAngleKeepsOtherTwoAnglesAndReturnsToAnalysis() {
        let session = ScanSession(shoe: ShoeProfile(name: "Test"))
        completeAllAngles(session)
        let topBefore = session.captures[.top]
        let bottomBefore = session.captures[.bottom]

        // Analysis service rejects the back angle; the user chooses to retake it.
        session.rejectedAngle = .back
        session.phase = .retakeRequired(.back, "Heel not visible")
        session.currentAngle = .back
        session.rejectedAngle = .back
        session.phase = .capture

        XCTAssertEqual(session.captures.count, 3, "retake must not discard existing photos")
        capture(session, .back, tag: 9)
        XCTAssertNil(session.rejectedAngle, "accepting the replacement clears the rejection marker")
        session.advanceAfterAccept()

        XCTAssertEqual(session.phase, .analyzing)
        XCTAssertEqual(session.captures[.top], topBefore)
        XCTAssertEqual(session.captures[.bottom], bottomBefore)
        XCTAssertEqual(session.captures[.back]?.jpegData, Data([0xFF, 0xD8, 9]))
    }

    func testRevisitingAnEarlierAngleGoesToTheNextMissingAngle() {
        let session = ScanSession(shoe: ShoeProfile(name: "Test"))
        capture(session, .top, tag: 1)
        session.advanceAfterAccept()
        capture(session, .bottom, tag: 2)
        session.advanceAfterAccept()
        XCTAssertEqual(session.currentAngle, .back)

        // User taps the Top thumbnail to redo it before capturing Back.
        session.currentAngle = .top
        capture(session, .top, tag: 5)
        session.advanceAfterAccept()
        XCTAssertEqual(session.currentAngle, .back, "should continue with the angle that is still missing")
        XCTAssertEqual(session.phase, .capture)
        XCTAssertEqual(session.captures[.top]?.jpegData, Data([0xFF, 0xD8, 5]))
        XCTAssertEqual(session.captures[.bottom]?.jpegData, Data([0xFF, 0xD8, 2]))
    }

    func testPrepareNormalizesAndReportsQuality() async throws {
        let sample = try XCTUnwrap(SampleShoeLibrary.image(angle: .top, side: .right))
        let prepared = await ScanSession.prepare(sample)
        let (normalized, report) = try XCTUnwrap(prepared)
        XCTAssertLessThanOrEqual(max(normalized.pixelWidth, normalized.pixelHeight), 1600)
        XCTAssertEqual(report.sharpness.status, .pass)
    }
}

final class CloudShoeAnalysisServiceTests: XCTestCase {
    private func request() -> ShoeScanRequest {
        var images: [ShoeAngle: CapturedShoeImage] = [:]
        for angle in ShoeAngle.allCases {
            images[angle] = CapturedShoeImage(angle: angle, jpegData: Data([0xFF, 0xD8]), pixelWidth: 10, pixelHeight: 10,
                                              byteCount: 2, source: .sample)
        }
        return ShoeScanRequest(scanID: UUID(), shoe: ShoeProfile(name: "Test"), side: .left, images: images)
    }

    func testStubReportsNotConfiguredInsteadOfCrashing() async throws {
        let baseURL = try XCTUnwrap(URL(string: "https://api.docsanchez.example"))
        let service = CloudShoeAnalysisService(baseURL: baseURL)
        XCTAssertNil(service.tokenProvider(), "no token is configured in the prototype")
        do {
            _ = try await service.analyze(request: request())
            XCTFail("stub must not return a result")
        } catch let error as ShoeAnalysisError {
            XCTAssertEqual(error, .notConfigured)
        }
    }

    func testAnalysisErrorsHaveUserFacingDescriptions() {
        let errors: [ShoeAnalysisError] = [.missingAngles([.top, .back]), .network("offline"),
                                           .server(status: 500, message: "oops"), .decoding("bad json"), .notConfigured]
        for error in errors {
            XCTAssertFalse((error.errorDescription ?? "").isEmpty, String(describing: error))
        }
        XCTAssertEqual(ShoeAnalysisError.missingAngles([.top, .back]).errorDescription, "Missing photos: Top, Back")
    }
}

final class SampleShoeLibraryTests: XCTestCase {
    func testEveryAngleAndSideHasABundledGoodSample() {
        for angle in ShoeAngle.allCases {
            for side in ShoeSide.allCases {
                XCTAssertNotNil(SampleShoeLibrary.image(angle: angle, side: side), "\(angle) \(side)")
            }
        }
    }

    func testDegradedSamplesMatchTheAnglesOfferedInTheDebugMenu() throws {
        XCTAssertEqual(SampleShoeLibrary.availableQualities(for: .top), [.good, .blurry])
        XCTAssertEqual(SampleShoeLibrary.availableQualities(for: .bottom), [.good])
        XCTAssertEqual(SampleShoeLibrary.availableQualities(for: .back), [.good, .dark])
        XCTAssertNotNil(SampleShoeLibrary.image(angle: .top, side: .right, quality: .blurry))
        XCTAssertNotNil(SampleShoeLibrary.image(angle: .back, side: .left, quality: .dark))
        XCTAssertEqual(SampleShoeLibrary.resourceName(angle: .top, side: .left, quality: .good), "sample-top-left")
        XCTAssertEqual(SampleShoeLibrary.resourceName(angle: .top, side: .right, quality: .good), "sample-top")
    }
}

final class DemoConfigurationTests: XCTestCase {
    func testScreenRawValuesMatchDocumentedLaunchArguments() {
        XCTAssertEqual(DemoConfiguration.Screen(rawValue: "review-warn"), .reviewWarn)
        XCTAssertEqual(DemoConfiguration.Screen(rawValue: "retake"), .retake)
        XCTAssertNil(DemoConfiguration.Screen(rawValue: "not-a-screen"))
        XCTAssertFalse(DemoConfiguration().isDemo)
        var demo = DemoConfiguration()
        demo.screen = .home
        XCTAssertTrue(demo.isDemo)
    }
}

@MainActor
final class ScanHistoryStoreEdgeCaseTests: XCTestCase {
    private var dir: URL!

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appending(path: "HistoryEdgeTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: dir)
    }

    private func images() throws -> [ShoeAngle: CapturedShoeImage] {
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let img = UIGraphicsImageRenderer(size: CGSize(width: 300, height: 400), format: format).image { ctx in
            UIColor.blue.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 300, height: 400))
        }
        let jpeg = try XCTUnwrap(img.jpegData(compressionQuality: 0.8))
        var d: [ShoeAngle: CapturedShoeImage] = [:]
        for a in ShoeAngle.allCases {
            d[a] = CapturedShoeImage(angle: a, jpegData: jpeg, pixelWidth: 300, pixelHeight: 400,
                                     byteCount: jpeg.count, source: .sample)
        }
        return d
    }

    func testBlankShoeNameFallsBackAndIsTrimmed() {
        let store = ScanHistoryStore(directory: dir)
        XCTAssertEqual(store.addShoe(named: "   \n").name, "My Shoe")
        XCTAssertEqual(store.addShoe(named: "  Hoka Clifton 9  ").name, "Hoka Clifton 9")
        XCTAssertEqual(store.shoes.count, 2)
    }

    func testEmptyShoesSortAfterShoesWithScansOldestFirst() {
        let store = ScanHistoryStore(directory: dir)
        let scanned = store.addShoe(named: "Scanned")
        store.addShoe(named: "Empty A")
        store.addShoe(named: "Empty B")
        store.addScan(shoe: scanned, side: .right, result: MockShoeAnalysisService.result(for: .neutral, side: .right), images: [:])
        XCTAssertEqual(store.groups.map(\.shoe.name), ["Scanned", "Empty A", "Empty B"])
        XCTAssertTrue(store.groups[1].scans.isEmpty)
    }

    func testDeleteScanRemovesOnlyThatScanAndItsThumbnails() throws {
        let store = ScanHistoryStore(directory: dir)
        let shoe = store.addShoe(named: "Brooks Ghost 16")
        let first = store.addScan(shoe: shoe, side: .right, result: MockShoeAnalysisService.result(for: .neutral, side: .right), images: try images())
        let second = store.addScan(shoe: shoe, side: .left, result: MockShoeAnalysisService.result(for: .supination, side: .left), images: try images())
        store.deleteScan(first)
        XCTAssertEqual(store.scans.map(\.id), [second.id])
        XCTAssertEqual(store.shoes.count, 1, "deleting a scan keeps the shoe")
        for angle in ShoeAngle.allCases {
            XCTAssertNil(store.thumbnailData(for: first, angle: angle))
            XCTAssertNotNil(store.thumbnailData(for: second, angle: angle))
        }
        let reloaded = ScanHistoryStore(directory: dir)
        XCTAssertEqual(reloaded.scans.map(\.id), [second.id])
    }

    func testDeleteShoeRemovesItsThumbnailsFromDisk() throws {
        let store = ScanHistoryStore(directory: dir)
        let shoe = store.addShoe(named: "Temp")
        let record = store.addScan(shoe: shoe, side: .right, result: MockShoeAnalysisService.result(for: .neutral, side: .right), images: try images())
        store.deleteShoe(shoe)
        for angle in ShoeAngle.allCases {
            XCTAssertNil(store.thumbnailData(for: record, angle: angle))
        }
        XCTAssertTrue(ScanHistoryStore(directory: dir).shoes.isEmpty)
    }

    func testCorruptIndexIsIgnoredWithoutCrashing() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("{ not json".utf8).write(to: dir.appending(path: "scan-history.json"))
        let store = ScanHistoryStore(directory: dir)
        XCTAssertTrue(store.shoes.isEmpty)
        XCTAssertTrue(store.scans.isEmpty)
        // The store stays usable and overwrites the corrupt index.
        store.addShoe(named: "Recovered")
        XCTAssertEqual(ScanHistoryStore(directory: dir).shoes.map(\.name), ["Recovered"])
    }

    func testAddingScanForUnknownShoeRegistersTheShoe() {
        let store = ScanHistoryStore(directory: dir)
        let shoe = ShoeProfile(name: "Unregistered")
        store.addScan(shoe: shoe, side: .left, result: MockShoeAnalysisService.result(for: .neutral, side: .left), images: [:])
        XCTAssertEqual(store.shoes.map(\.id), [shoe.id])
        XCTAssertEqual(store.groups.first?.scans.count, 1)
    }
}
