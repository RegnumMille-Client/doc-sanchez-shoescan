import SwiftUI

struct RootView: View {
    @Environment(AppEnvironment.self) private var env
    @AppStorage("hasSeenOnboarding") private var hasSeenOnboarding = false

    var body: some View {
        Group {
            switch env.demo.screen {
            case .none, .home:
                HomeView()
            case .capture, .review, .reviewWarn, .results, .retake:
                CaptureFlowView(shoe: demoShoe, initialSide: .right, demoScreen: env.demo.screen)
            }
        }
        .fullScreenCover(isPresented: Binding(
            get: { !hasSeenOnboarding && !env.demo.isDemo },
            set: { if !$0 { hasSeenOnboarding = true } }
        )) {
            OnboardingView { hasSeenOnboarding = true }
        }
    }

    private var demoShoe: ShoeProfile {
        env.history.shoes.first(where: { $0.name == "Nike Pegasus 41" }) ?? ShoeProfile(name: "Nike Pegasus 41")
    }
}

struct OnboardingView: View {
    var onContinue: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    Text("Welcome to ShoeScan")
                        .font(.largeTitle.bold())
                        .padding(.top, 32)
                    Text("Photograph one shoe from three angles and get footwear and gait guidance based on its wear patterns.")
                        .font(.body)
                        .foregroundStyle(.secondary)
                    step(1, "Top", "Lay the shoe flat and photograph it from directly above.", "shoe.fill")
                    step(2, "Bottom (Outsole)", "Flip the shoe over and capture the full sole.", "square.grid.3x3.fill")
                    step(3, "Back (Heel)", "Stand the shoe up and photograph the heel straight on.", "rectangle.portrait.fill")
                    DisclaimerBanner(compact: false)
                }
                .padding(24)
            }
            Button("I Understand — Continue", action: onContinue)
                .buttonStyle(PrimaryButtonStyle())
                .padding(.horizontal, 24)
                .padding(.bottom, 16)
        }
        .background(Theme.groupedBackground)
    }

    private func step(_ n: Int, _ title: String, _ detail: String, _ symbol: String) -> some View {
        HStack(spacing: 14) {
            ZStack {
                Circle().fill(Theme.accentSoft).frame(width: 46, height: 46)
                Image(systemName: symbol).foregroundStyle(Theme.accent)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("Step \(n): \(title)").font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }
}
