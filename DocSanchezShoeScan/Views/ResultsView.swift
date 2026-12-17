import SwiftUI

struct ResultsView: View {
    let result: ShoeAnalysisResult
    let shoe: ShoeProfile
    let side: ShoeSide
    let captures: [ShoeAngle: CapturedShoeImage]
    var saved: Bool
    var onDone: () -> Void
    var onScanAgain: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                ResultsContent(result: result, shoeName: shoe.name, side: side, date: result.analyzedAt,
                               images: Dictionary(uniqueKeysWithValues: captures.map { ($0.key, $0.value.jpegData) }),
                               imageInfo: captures,
                               saved: saved)
                .padding(16)
            }
            .background(Theme.groupedBackground)
            .navigationTitle("Results")
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 8) {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "info.circle.fill").foregroundStyle(Theme.accent)
                        Text(WellnessDisclaimer.short).foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                    }
                    .font(.caption)
                    HStack(spacing: 12) {
                        Button("Scan Again", action: onScanAgain).buttonStyle(SecondaryButtonStyle())
                        Button("Done", action: onDone).buttonStyle(PrimaryButtonStyle())
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.bar)
            }
        }
    }
}

struct ResultsContent: View {
    let result: ShoeAnalysisResult
    let shoeName: String
    let side: ShoeSide
    let date: Date
    /// angle -> image data
    let images: [ShoeAngle: Data]
    var imageInfo: [ShoeAngle: CapturedShoeImage] = [:]
    var saved: Bool = false

    private var patternColor: Color { Theme.color(for: result.pattern) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            angleStrip
            wearZones
            recommendations
            DisclaimerBanner(compact: false)
            HStack {
                Label(result.engineName, systemImage: "cpu")
                Spacer()
                if saved { Label("Saved to history", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.pass) }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                ZStack {
                    Circle().fill(patternColor.opacity(0.15)).frame(width: 60, height: 60)
                    Image(systemName: result.pattern.symbol).font(.system(size: 28)).foregroundStyle(patternColor)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Primary finding").font(.caption.weight(.semibold)).foregroundStyle(.secondary).textCase(.uppercase)
                    Text(result.pattern.title).font(.title2.bold()).foregroundStyle(patternColor)
                    Text("\(shoeName) · \(side.title)").font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 8) {
                Pill(text: "\(result.confidencePercent)% confidence", symbol: "gauge.with.needle", color: Theme.accent)
                Pill(text: "\(result.severity.title) severity", symbol: "chart.bar.fill", color: Theme.color(for: result.severity))
            }
            ConfidenceBar(value: result.confidence, color: patternColor)
            Text(result.pattern.summary)
                .font(.subheadline)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            Text(date, format: .dateTime.month(.wide).day().year().hour().minute())
                .font(.caption).foregroundStyle(.secondary)
        }
        .card()
    }

    private var angleStrip: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Captured Angles").font(.headline)
            HStack(spacing: 10) {
                ForEach(ShoeAngle.allCases) { angle in
                    VStack(spacing: 6) {
                        DataImage(data: images[angle])
                            .frame(maxWidth: .infinity)
                            .frame(height: 140)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        Text(angle.shortTitle).font(.caption.weight(.semibold))
                        if let info = imageInfo[angle], let q = info.quality {
                            HStack(spacing: 3) {
                                Circle().fill(q.overallPassed ? Theme.pass : Theme.warn).frame(width: 6, height: 6)
                                Text(q.overallPassed ? "Quality OK" : "Quality warn").font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
        .card()
    }

    private var wearZones: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Wear-Zone Breakdown").font(.headline)
            ForEach(result.wearZones) { zone in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(zone.zone).font(.subheadline.weight(.semibold))
                        Spacer()
                        Pill(text: zone.level.title, color: Theme.color(for: zone.level))
                    }
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color(.tertiarySystemFill))
                            Capsule().fill(Theme.color(for: zone.level))
                                .frame(width: max(6, geo.size.width * max(0.04, zone.level.fraction)))
                        }
                    }
                    .frame(height: 7)
                    Text(zone.note).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if zone.id != result.wearZones.last?.id { Divider() }
            }
        }
        .card()
    }

    private var recommendations: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Recommendations").font(.headline)
            ForEach(Array(result.recommendations.enumerated()), id: \.offset) { i, rec in
                HStack(alignment: .top, spacing: 10) {
                    ZStack {
                        Circle().fill(Theme.accentSoft).frame(width: 24, height: 24)
                        Text("\(i + 1)").font(.caption.weight(.bold)).foregroundStyle(Theme.accent)
                    }
                    Text(rec).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .card()
    }
}

struct ConfidenceBar: View {
    var value: Double
    var color: Color
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color(.tertiarySystemFill))
                Capsule().fill(color).frame(width: geo.size.width * min(1, max(0, value)))
            }
        }
        .frame(height: 8)
    }
}

/// Read-only detail for a saved scan from history.
struct SavedScanDetailView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    let record: ScanRecord

    var body: some View {
        ScrollView {
            ResultsContent(result: record.result, shoeName: record.shoeName, side: record.side, date: record.createdAt,
                           images: Dictionary(uniqueKeysWithValues: ShoeAngle.allCases.compactMap { a in
                               env.history.thumbnailData(for: record, angle: a).map { (a, $0) }
                           }))
            .padding(16)
        }
        .background(Theme.groupedBackground)
        .navigationTitle("Saved Scan")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
    }
}
