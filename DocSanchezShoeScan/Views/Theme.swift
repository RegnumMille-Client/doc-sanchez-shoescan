import SwiftUI

enum Theme {
    static let accent = Color(red: 0.05, green: 0.45, blue: 0.50)
    static let accentSoft = Color(red: 0.05, green: 0.45, blue: 0.50).opacity(0.12)
    static let navy = Color(red: 0.13, green: 0.20, blue: 0.33)
    static let orange = Color(red: 0.91, green: 0.48, blue: 0.25)
    static let pass = Color(red: 0.16, green: 0.62, blue: 0.38)
    static let warn = Color(red: 0.90, green: 0.60, blue: 0.12)
    static let fail = Color(red: 0.82, green: 0.25, blue: 0.25)
    static let cardBackground = Color(.secondarySystemGroupedBackground)
    static let groupedBackground = Color(.systemGroupedBackground)

    static func color(for pattern: FootStrikePattern) -> Color {
        switch pattern {
        case .overpronation: return Color(red: 0.85, green: 0.40, blue: 0.20)
        case .supination: return Color(red: 0.40, green: 0.36, blue: 0.78)
        case .neutral: return pass
        case .heelStrikeWear: return Color(red: 0.78, green: 0.24, blue: 0.36)
        }
    }

    static func color(for status: QualityStatus) -> Color {
        switch status {
        case .pass: return pass
        case .warn: return warn
        case .fail: return fail
        }
    }

    static func color(for level: WearLevel) -> Color {
        switch level {
        case .none: return Color(.systemGray3)
        case .light: return pass
        case .moderate: return warn
        case .heavy: return fail
        }
    }

    static func color(for severity: Severity) -> Color {
        switch severity {
        case .mild: return pass
        case .moderate: return warn
        case .pronounced: return fail
        }
    }
}

struct CardModifier: ViewModifier {
    var padding: CGFloat = 16
    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

extension View {
    func card(padding: CGFloat = 16) -> some View { modifier(CardModifier(padding: padding)) }
}

struct PrimaryButtonStyle: ButtonStyle {
    var color: Color = Theme.accent
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .frame(height: 52)
            .background(color.opacity(configuration.isPressed ? 0.8 : 1), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
    }
}

struct SecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(Theme.accent)
            .frame(maxWidth: .infinity)
            .frame(height: 52)
            .background(Theme.accentSoft.opacity(configuration.isPressed ? 1.6 : 1), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

/// Compact status pill.
struct Pill: View {
    var text: String
    var symbol: String? = nil
    var color: Color

    var body: some View {
        HStack(spacing: 4) {
            if let symbol { Image(systemName: symbol).font(.caption2.weight(.bold)) }
            Text(text).font(.caption.weight(.semibold))
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .foregroundStyle(color)
        .background(color.opacity(0.14), in: Capsule())
    }
}

struct DisclaimerBanner: View {
    var compact = true
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "info.circle.fill")
                .foregroundStyle(Theme.accent)
            Text(compact ? WellnessDisclaimer.short : WellnessDisclaimer.full)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(Theme.accentSoft, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

struct DisclaimerSheet: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Image(systemName: "cross.case.circle.fill")
                        .font(.system(size: 48))
                        .foregroundStyle(Theme.accent)
                    Text("Wellness Disclaimer")
                        .font(.title2.bold())
                    Text(WellnessDisclaimer.full)
                        .font(.body)
                        .foregroundStyle(.secondary)
                    Divider()
                    Label("Photos are analyzed on request and stored only on this device in this prototype.", systemImage: "lock.shield")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding(24)
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// Displays JPEG/PNG data or a placeholder.
struct DataImage: View {
    var data: Data?
    var contentMode: ContentMode = .fill

    var body: some View {
        if let data, let ui = UIImage(data: data) {
            Image(uiImage: ui)
                .resizable()
                .aspectRatio(contentMode: contentMode)
        } else {
            ZStack {
                Color(.tertiarySystemFill)
                Image(systemName: "photo").foregroundStyle(.secondary)
            }
        }
    }
}
