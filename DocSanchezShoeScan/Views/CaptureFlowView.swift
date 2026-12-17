import SwiftUI
import PhotosUI
import UIKit

// MARK: - Session model

@MainActor
@Observable
final class ScanSession {
    enum Phase: Equatable {
        case capture
        case review
        case analyzing
        case results
        case retakeRequired(ShoeAngle, String)
        case failed(String)
    }

    let scanID = UUID()
    var shoe: ShoeProfile
    var side: ShoeSide = .right
    var currentAngle: ShoeAngle = .top
    private(set) var captures: [ShoeAngle: CapturedShoeImage] = [:]
    /// Image currently being reviewed (normalized) before acceptance.
    var pendingReview: PendingCapture?
    var phase: Phase = .capture
    var result: ShoeAnalysisResult?
    var savedRecord: ScanRecord?
    /// Angles that were rejected by the analysis service and still need a retake.
    var rejectedAngle: ShoeAngle?

    struct PendingCapture: Equatable {
        var angle: ShoeAngle
        var normalized: NormalizedImageBox
        var source: CaptureSource
        var report: ImageQualityReport
    }

    /// Wrapper so UIImage can live in an Equatable struct.
    struct NormalizedImageBox: Equatable {
        var normalized: NormalizedImage
        static func == (l: NormalizedImageBox, r: NormalizedImageBox) -> Bool { l.normalized.jpegData == r.normalized.jpegData }
    }

    init(shoe: ShoeProfile) { self.shoe = shoe }

    var completedAngles: Set<ShoeAngle> { Set(captures.keys) }

    func setCapture(_ image: CapturedShoeImage) {
        captures[image.angle] = image
        if rejectedAngle == image.angle { rejectedAngle = nil }
    }

    func advanceAfterAccept() {
        if let next = ShoeAngle.allCases.first(where: { captures[$0] == nil }) {
            currentAngle = next
            phase = .capture
        } else {
            phase = .analyzing
        }
    }

    var allCaptured: Bool { ShoeAngle.allCases.allSatisfy { captures[$0] != nil } }

    /// Normalizes + runs quality checks off the main thread.
    nonisolated static func prepare(_ image: UIImage) async -> (NormalizedImage, ImageQualityReport)? {
        await Task.detached(priority: .userInitiated) {
            guard let n = ImageNormalizer.normalize(image) else { return nil }
            let report = ImageQualityChecker().evaluate(n.image)
            return (n, report)
        }.value
    }
}

// MARK: - Flow

struct CaptureFlowView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    let initialSide: ShoeSide
    let demoScreen: DemoConfiguration.Screen?

    @State private var session: ScanSession
    @State private var camera = CameraController()
    @State private var motion = MotionLevelMonitor()
    @State private var debugBarVisible = false
    @State private var photoItem: PhotosPickerItem?
    @State private var showPhotoPicker = false
    @State private var isProcessingImage = false
    @State private var focusIndicator: CGPoint?
    @State private var errorMessage: String?
    @State private var didApplyDemo = false

    init(shoe: ShoeProfile, initialSide: ShoeSide, demoScreen: DemoConfiguration.Screen?) {
        self.initialSide = initialSide
        self.demoScreen = demoScreen
        _session = State(initialValue: ScanSession(shoe: shoe))
    }

    private var cameraUsable: Bool { camera.status == .running }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            switch session.phase {
            case .capture:
                captureScreen
            case .review:
                if let pending = session.pendingReview {
                    AngleReviewView(
                        pending: pending,
                        side: session.side,
                        onAccept: { acceptPending() },
                        onRetake: { session.pendingReview = nil; session.phase = .capture }
                    )
                    .transition(.move(edge: .trailing))
                }
            case .analyzing:
                AnalyzingView(shoe: session.shoe, side: session.side, captures: session.captures)
            case .results:
                if let result = session.result {
                    ResultsView(result: result, shoe: session.shoe, side: session.side,
                                captures: session.captures, saved: session.savedRecord != nil,
                                onDone: { dismiss() },
                                onScanAgain: { restart() })
                }
            case .retakeRequired(let angle, let reason):
                RetakeRequiredView(angle: angle, reason: reason, captures: session.captures,
                                   onRetake: { retake(angle) },
                                   onCancel: { dismiss() })
            case .failed(let message):
                failureView(message)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: session.phase)
        .preferredColorScheme(session.phase == .results ? nil : .dark)
        .task {
            session.side = initialSide
            debugBarVisible = !CameraController.isCameraHardwareAvailable
            await applyDemoIfNeeded()
            motion.targetPose = session.currentAngle.targetPose
            motion.start()
            await camera.start()
        }
        .onDisappear {
            camera.stop()
            motion.stop()
        }
        .onChange(of: session.currentAngle) { _, new in
            motion.targetPose = new.targetPose
        }
        .onChange(of: session.phase) { _, phase in
            if phase == .analyzing { Task { await runAnalysis() } }
        }
        .photosPicker(isPresented: $showPhotoPicker, selection: $photoItem, matching: .images)
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: data) {
                    await process(img, source: .photoLibrary)
                }
                photoItem = nil
            }
        }
        .alert("Capture Problem", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    // MARK: Capture screen

    private var captureScreen: some View {
        VStack(spacing: 0) {
            topBar
            viewfinder
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                .padding(.horizontal, 10)
            if debugBarVisible || !cameraUsable {
                debugBar
                    .padding(.horizontal, 10)
                    .padding(.top, 8)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            bottomControls
        }
    }

    private var topBar: some View {
        VStack(spacing: 10) {
            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.headline)
                        .frame(width: 38, height: 38)
                        .background(.white.opacity(0.15), in: Circle())
                }
                .accessibilityLabel("Close scan")
                Spacer()
                VStack(spacing: 1) {
                    Text(session.shoe.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text("Step \(session.currentAngle.stepNumber) of 3 · \(session.currentAngle.title)")
                        .font(.caption).foregroundStyle(.white.opacity(0.7))
                }
                Spacer()
                Button {
                    withAnimation { debugBarVisible.toggle() }
                } label: {
                    Image(systemName: "ladybug")
                        .font(.headline)
                        .frame(width: 38, height: 38)
                        .background(.white.opacity(debugBarVisible ? 0.35 : 0.15), in: Circle())
                }
                .accessibilityLabel("Debug options")
            }
            StepProgressBar(current: session.currentAngle, completed: session.completedAngles)
            HStack(spacing: 10) {
                Picker("Shoe side", selection: Binding(get: { session.side }, set: { session.side = $0 })) {
                    ForEach(ShoeSide.allCases) { side in
                        Text(side.title).tag(side)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 200, height: 34)
                Spacer()
                if let rejected = session.rejectedAngle {
                    Pill(text: "Retake \(rejected.shortTitle)", symbol: "exclamationmark.triangle.fill", color: Theme.warn)
                }
            }
            .frame(height: 36)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 10)
    }

    private var viewfinder: some View {
        GeometryReader { geo in
            ZStack {
                if cameraUsable {
                    CameraPreviewView(session: camera.session) { devicePoint, viewPoint in
                        camera.focusAndExpose(at: devicePoint)
                        focusIndicator = viewPoint
                        Task {
                            try? await Task.sleep(for: .seconds(1))
                            focusIndicator = nil
                        }
                    }
                } else {
                    simulatedBackdrop
                }

                AlignmentSilhouetteOverlay(angle: session.currentAngle, side: session.side, aligned: motion.isLevel)

                if let p = focusIndicator {
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(Color.yellow, lineWidth: 1.5)
                        .frame(width: 70, height: 70)
                        .position(p)
                        .transition(.opacity)
                }

                VStack {
                    HStack(alignment: .top) {
                        LevelIndicatorView(monitor: motion)
                        Spacer()
                        if camera.hasTorch {
                            Button {
                                camera.setTorch(!camera.isTorchOn)
                            } label: {
                                Image(systemName: camera.isTorchOn ? "bolt.fill" : "bolt.slash.fill")
                                    .font(.headline)
                                    .foregroundStyle(camera.isTorchOn ? .yellow : .white)
                                    .frame(width: 42, height: 42)
                                    .background(.black.opacity(0.45), in: Circle())
                            }
                            .accessibilityLabel("Toggle flash")
                        }
                    }
                    Spacer()
                    Text(session.currentAngle.guidance)
                        .font(.footnote.weight(.medium))
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .background(.black.opacity(0.5), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .padding(12)

                if isProcessingImage {
                    Color.black.opacity(0.45)
                    ProgressView("Checking photo…").tint(.white).foregroundStyle(.white)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    /// Shown when the camera isn't available (Simulator) — a neutral studio backdrop.
    private var simulatedBackdrop: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.20, green: 0.21, blue: 0.24), Color(red: 0.10, green: 0.10, blue: 0.12)],
                           startPoint: .top, endPoint: .bottom)
            VStack(spacing: 8) {
                Spacer()
                HStack(spacing: 6) {
                    Image(systemName: camera.status == .denied ? "lock.slash" : "video.slash")
                    Text(simulatedMessage)
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(.white.opacity(0.75))
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(.black.opacity(0.35), in: Capsule())
                .padding(.bottom, 70)
            }
        }
    }

    private var simulatedMessage: String {
        switch camera.status {
        case .denied: return "Camera access denied — enable it in Settings, or use a sample"
        case .configuring, .idle: return "Starting camera…"
        default: return "No camera — use the sample or library options below"
        }
    }

    // MARK: Debug / simulator bar

    private var debugBar: some View {
        @Bindable var env = env
        return VStack(spacing: 8) {
            HStack {
                Label("Simulator / Debug", systemImage: "ladybug.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Theme.orange)
                Spacer()
                Menu {
                    Picker("Mock scenario", selection: $env.mockScenario) {
                        ForEach(MockScenario.allCases) { s in Text(s.title).tag(s) }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(env.mockScenario == .automatic ? "Scenario: Auto" : "Scenario: \(env.mockScenario.title)").lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down")
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(.white.opacity(0.14), in: Capsule())
                }
            }
            HStack(spacing: 8) {
                Button { showPhotoPicker = true } label: {
                    Label("Photo Library", systemImage: "photo.on.rectangle")
                        .font(.footnote.weight(.semibold))
                        .frame(maxWidth: .infinity).frame(height: 38)
                        .background(.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                Menu {
                    ForEach(SampleShoeLibrary.availableQualities(for: session.currentAngle)) { q in
                        Button(q.title) { useSample(quality: q) }
                    }
                    Divider()
                    Button("Fill all 3 angles with good samples") { fillAllSamples() }
                } label: {
                    Label("Sample Shoe Photo", systemImage: "shoe.fill")
                        .font(.footnote.weight(.semibold))
                        .frame(maxWidth: .infinity).frame(height: 38)
                        .background(Theme.accent.opacity(0.85), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }
            .foregroundStyle(.white)
        }
        .padding(10)
        .background(Color(white: 0.12), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.orange.opacity(0.35), lineWidth: 1))
    }

    // MARK: Bottom controls

    private var bottomControls: some View {
        HStack {
            // Thumbnails of captured angles (tap to revisit)
            HStack(spacing: 6) {
                ForEach(ShoeAngle.allCases) { angle in
                    Button {
                        if session.captures[angle] != nil || angle == session.currentAngle {
                            session.currentAngle = angle
                        }
                    } label: {
                        ZStack {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(.white.opacity(0.12))
                            if let c = session.captures[angle] {
                                DataImage(data: c.jpegData)
                                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            } else {
                                Text("\(angle.stepNumber)").font(.caption.bold()).foregroundStyle(.white.opacity(0.6))
                            }
                        }
                        .frame(width: 40, height: 52)
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(angle == session.currentAngle ? Color.white : Color.clear, lineWidth: 2))
                    }
                }
            }
            .frame(width: 132, alignment: .leading)

            Spacer()
            Button {
                Task { await captureFromCamera() }
            } label: {
                ZStack {
                    Circle().stroke(Color.white, lineWidth: 4).frame(width: 76, height: 76)
                    Circle().fill(cameraUsable ? Color.white : Color.white.opacity(0.35)).frame(width: 62, height: 62)
                }
            }
            .disabled(!cameraUsable || camera.isCapturing || isProcessingImage)
            .accessibilityLabel("Take photo")
            Spacer()

            VStack(spacing: 4) {
                Image(systemName: session.side.symbol).font(.title3)
                Text(session.side.shortTitle).font(.caption2)
            }
            .foregroundStyle(.white.opacity(0.8))
            .frame(width: 132, alignment: .trailing)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }

    private func failureView(_ message: String) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 44)).foregroundStyle(Theme.warn)
            Text("Analysis failed").font(.title2.bold())
            Text(message).multilineTextAlignment(.center).foregroundStyle(.secondary)
            Button("Try Again") { session.phase = .analyzing }.buttonStyle(PrimaryButtonStyle())
            Button("Close") { dismiss() }.buttonStyle(SecondaryButtonStyle())
        }
        .padding(24)
        .foregroundStyle(.white)
    }

    // MARK: Actions

    private func captureFromCamera() async {
        do {
            let img = try await camera.capturePhoto()
            await process(img, source: .camera)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func useSample(quality: SampleQuality) {
        guard let img = SampleShoeLibrary.image(angle: session.currentAngle, side: session.side, quality: quality) else {
            errorMessage = "Sample image missing from bundle."
            return
        }
        Task { await process(img, source: .sample) }
    }

    private func fillAllSamples() {
        Task {
            for angle in ShoeAngle.allCases where session.captures[angle] == nil {
                if let img = SampleShoeLibrary.image(angle: angle, side: session.side),
                   let (n, report) = await ScanSession.prepare(img) {
                    session.setCapture(makeCaptured(angle: angle, n: n, source: .sample, report: report))
                }
            }
            session.advanceAfterAccept()
        }
    }

    private func process(_ image: UIImage, source: CaptureSource) async {
        isProcessingImage = true
        defer { isProcessingImage = false }
        guard let (n, report) = await ScanSession.prepare(image) else {
            errorMessage = "Couldn't process that image."
            return
        }
        session.pendingReview = .init(angle: session.currentAngle, normalized: .init(normalized: n), source: source, report: report)
        session.phase = .review
    }

    private func makeCaptured(angle: ShoeAngle, n: NormalizedImage, source: CaptureSource, report: ImageQualityReport?) -> CapturedShoeImage {
        CapturedShoeImage(angle: angle, jpegData: n.jpegData, pixelWidth: n.pixelWidth, pixelHeight: n.pixelHeight,
                          byteCount: n.byteCount, source: source, quality: report)
    }

    private func acceptPending() {
        guard let p = session.pendingReview else { return }
        session.setCapture(makeCaptured(angle: p.angle, n: p.normalized.normalized, source: p.source, report: p.report))
        session.pendingReview = nil
        session.advanceAfterAccept()
    }

    private func retake(_ angle: ShoeAngle) {
        session.currentAngle = angle
        session.rejectedAngle = angle
        session.phase = .capture
    }

    private func restart() {
        let fresh = ScanSession(shoe: session.shoe)
        fresh.side = session.side
        session = fresh
    }

    private func runAnalysis() async {
        let request = ShoeScanRequest(scanID: session.scanID, shoe: session.shoe, side: session.side, images: session.captures)
        do {
            let outcome = try await env.analysisService.analyze(request: request)
            switch outcome {
            case .completed(let result):
                session.result = result
                if session.savedRecord == nil && demoScreen != .results {
                    session.savedRecord = env.history.addScan(shoe: session.shoe, side: session.side, result: result, images: session.captures)
                } else if demoScreen == .results {
                    session.savedRecord = ScanRecord(id: UUID(), shoeID: session.shoe.id, shoeName: session.shoe.name, side: session.side,
                                                     createdAt: Date(), result: result, thumbnails: [:])
                }
                session.phase = .results
            case .retakeRequired(let angle, let reason):
                session.rejectedAngle = angle
                session.phase = .retakeRequired(angle, reason)
            }
        } catch {
            session.phase = .failed(error.localizedDescription)
        }
    }

    // MARK: Demo setup

    private func applyDemoIfNeeded() async {
        guard let demoScreen, !didApplyDemo else { return }
        didApplyDemo = true
        func sample(_ angle: ShoeAngle, _ q: SampleQuality = .good) async -> ScanSession.PendingCapture? {
            guard let img = SampleShoeLibrary.image(angle: angle, side: session.side, quality: q),
                  let (n, report) = await ScanSession.prepare(img) else { return nil }
            return .init(angle: angle, normalized: .init(normalized: n), source: .sample, report: report)
        }
        switch demoScreen {
        case .home, .capture:
            break
        case .review:
            session.currentAngle = .top
            if let p = await sample(.top) { session.pendingReview = p; session.phase = .review }
        case .reviewWarn:
            session.currentAngle = .back
            if let p = await sample(.back, .dark) { session.pendingReview = p; session.phase = .review }
        case .results, .retake:
            for angle in ShoeAngle.allCases {
                if let p = await sample(angle) {
                    session.setCapture(makeCaptured(angle: angle, n: p.normalized.normalized, source: .sample, report: p.report))
                }
            }
            session.phase = .analyzing
        }
    }
}
