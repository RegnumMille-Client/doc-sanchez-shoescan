import SwiftUI

struct AngleReviewView: View {
    let pending: ScanSession.PendingCapture
    let side: ShoeSide
    var onAccept: () -> Void
    var onRetake: () -> Void

    private var report: ImageQualityReport { pending.report }
    private var n: NormalizedImage { pending.normalized.normalized }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button(action: onRetake) {
                    Image(systemName: "chevron.left").font(.headline)
                        .frame(width: 38, height: 38)
                        .background(.white.opacity(0.15), in: Circle())
                }
                Spacer()
                VStack(spacing: 1) {
                    Text("Review \(pending.angle.title)").font(.headline)
                    Text("Step \(pending.angle.stepNumber) of 3 · \(side.title)").font(.caption).foregroundStyle(.white.opacity(0.7))
                }
                Spacer()
                Color.clear.frame(width: 38, height: 38)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)

            Image(uiImage: n.image)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(alignment: .topLeading) {
                    Pill(text: pending.source.label, symbol: pending.source == .camera ? "camera.fill" : "photo.fill", color: .white)
                        .padding(10)
                }
                .padding(.horizontal, 16)
                .frame(maxHeight: .infinity)

            qualityCard
                .padding(.horizontal, 16)
                .padding(.top, 12)

            HStack(spacing: 12) {
                Button(action: onRetake) {
                    Label("Retake", systemImage: "arrow.counterclockwise")
                }
                .buttonStyle(SecondaryButtonStyle())
                Button(action: onAccept) {
                    Label(pending.angle.next == nil ? "Accept & Analyze" : "Accept & Continue", systemImage: "checkmark")
                }
                .buttonStyle(PrimaryButtonStyle(color: report.overallPassed ? Theme.accent : Theme.orange))
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 10)
        }
        .background(Color.black.ignoresSafeArea())
    }

    private var qualityCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(report.overallPassed ? "Quality checks passed" : "Some checks need attention",
                      systemImage: report.overallPassed ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(report.overallPassed ? Theme.pass : Theme.warn)
                Spacer()
                Text(n.pixelWidth.description + "×\(n.pixelHeight) · \(n.byteCount / 1024) KB")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.6))
            }
            HStack(spacing: 8) {
                ForEach(report.metrics) { m in
                    qualityTile(m)
                }
            }
            if report.hasWarnings {
                Text("You can still continue, but a clearer photo gives the analysis more to work with.")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.7))
            }
        }
        .padding(14)
        .background(Color(white: 0.11), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func qualityTile(_ m: QualityMetric) -> some View {
        let c = Theme.color(for: m.status)
        let icon: String = {
            switch m.name {
            case "Sharpness": return "camera.aperture"
            case "Lighting": return "sun.max.fill"
            default: return "viewfinder"
            }
        }()
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Image(systemName: icon).font(.caption)
                Text(m.name).font(.caption.weight(.semibold))
            }
            .foregroundStyle(.white.opacity(0.85))
            HStack(spacing: 4) {
                Image(systemName: m.status == .pass ? "checkmark.circle.fill" : (m.status == .warn ? "exclamationmark.circle.fill" : "xmark.octagon.fill"))
                Text(m.status == .pass ? "Good" : (m.status == .warn ? "Check" : "Poor"))
            }
            .font(.caption.weight(.bold))
            .foregroundStyle(c)
            Text(m.detail)
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.65))
                .lineLimit(3, reservesSpace: true)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(c.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(c.opacity(0.35), lineWidth: 1))
    }
}

struct AnalyzingView: View {
    let shoe: ShoeProfile
    let side: ShoeSide
    let captures: [ShoeAngle: CapturedShoeImage]
    @State private var pulse = false

    var body: some View {
        VStack(spacing: 22) {
            HStack(spacing: 10) {
                ForEach(ShoeAngle.allCases) { angle in
                    VStack(spacing: 6) {
                        DataImage(data: captures[angle]?.jpegData)
                            .frame(width: 90, height: 120)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        Text(angle.shortTitle).font(.caption).foregroundStyle(.white.opacity(0.7))
                    }
                }
            }
            .scaleEffect(pulse ? 1.02 : 0.98)
            .animation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true), value: pulse)
            ProgressView().controlSize(.large).tint(.white)
            Text("Analyzing wear patterns…").font(.title3.weight(.semibold)).foregroundStyle(.white)
            Text("\(shoe.name) · \(side.title)").font(.subheadline).foregroundStyle(.white.opacity(0.7))
        }
        .onAppear { pulse = true }
    }
}

struct RetakeRequiredView: View {
    let angle: ShoeAngle
    let reason: String
    let captures: [ShoeAngle: CapturedShoeImage]
    var onRetake: () -> Void
    var onCancel: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            VStack(spacing: 18) {
                ZStack {
                    Circle().fill(Theme.warn.opacity(0.18)).frame(width: 84, height: 84)
                    Image(systemName: "camera.badge.ellipsis")
                        .font(.system(size: 36))
                        .foregroundStyle(Theme.warn)
                }
                Text("Retake the \(angle.title) Photo")
                    .font(.title2.bold())
                    .multilineTextAlignment(.center)
                Text(reason)
                    .font(.body)
                    .foregroundStyle(.white.opacity(0.75))
                    .multilineTextAlignment(.center)

                HStack(spacing: 12) {
                    ForEach(ShoeAngle.allCases) { a in
                        VStack(spacing: 6) {
                            DataImage(data: captures[a]?.jpegData)
                                .frame(width: 84, height: 112)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .stroke(a == angle ? Theme.warn : Theme.pass, lineWidth: a == angle ? 3 : 2))
                                .overlay(alignment: .topTrailing) {
                                    Image(systemName: a == angle ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                                        .foregroundStyle(a == angle ? Theme.warn : Theme.pass)
                                        .background(Circle().fill(.black))
                                        .offset(x: 6, y: -6)
                                }
                            Text(a.shortTitle).font(.caption.weight(a == angle ? .bold : .regular))
                                .foregroundStyle(a == angle ? Theme.warn : .white.opacity(0.7))
                        }
                    }
                }
                .padding(.top, 4)
                Text("Your other two photos are kept.")
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.6))
            }
            .padding(22)
            .background(Color(white: 0.11), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .padding(.horizontal, 18)
            Spacer()
            VStack(spacing: 10) {
                Button(action: onRetake) {
                    Label("Retake \(angle.shortTitle)", systemImage: "arrow.counterclockwise")
                }
                .buttonStyle(PrimaryButtonStyle(color: Theme.orange))
                Button("Cancel Scan", action: onCancel)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.7))
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 12)
        }
        .background(Color.black.ignoresSafeArea())
    }
}
