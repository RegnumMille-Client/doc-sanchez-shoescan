import SwiftUI

struct HomeView: View {
    @Environment(AppEnvironment.self) private var env
    @State private var selectedShoeID: UUID?
    @State private var showNewShoe = false
    @State private var newShoeName = ""
    @State private var activeScan: ScanLaunch?
    @State private var showDisclaimer = false
    @State private var showDebug = false
    @State private var selectedRecord: ScanRecord?

    struct ScanLaunch: Identifiable {
        let id = UUID()
        let shoe: ShoeProfile
    }

    private var history: ScanHistoryStore { env.history }

    private var selectedShoe: ShoeProfile? {
        history.shoes.first(where: { $0.id == selectedShoeID }) ?? history.groups.first?.shoe
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    scanCard
                    historySection
                    DisclaimerBanner()
                        .onTapGesture { showDisclaimer = true }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .background(Theme.groupedBackground)
            .navigationTitle("ShoeScan")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showDisclaimer = true } label: { Image(systemName: "info.circle") }
                        .accessibilityLabel("Wellness disclaimer")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showDebug = true } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "ladybug")
                            if env.mockScenario != .automatic {
                                Text(env.mockScenario.title).font(.caption2).lineLimit(1)
                            }
                        }
                    }
                    .accessibilityLabel("Debug options")
                }
            }
            .sheet(isPresented: $showDisclaimer) { DisclaimerSheet() }
            .sheet(isPresented: $showDebug) { DebugSettingsView() }
            .sheet(item: $selectedRecord) { record in
                NavigationStack {
                    SavedScanDetailView(record: record)
                }
            }
            .alert("Add a Shoe", isPresented: $showNewShoe) {
                TextField("e.g. Nike Pegasus 41", text: $newShoeName)
                Button("Add") {
                    let shoe = history.addShoe(named: newShoeName)
                    selectedShoeID = shoe.id
                    newShoeName = ""
                }
                Button("Cancel", role: .cancel) { newShoeName = "" }
            } message: {
                Text("Name the pair so scans can be grouped by shoe.")
            }
            .fullScreenCover(item: $activeScan) { launch in
                CaptureFlowView(shoe: launch.shoe, initialSide: .right, demoScreen: nil)
            }
        }
    }

    // MARK: Scan card

    private var scanCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Scan one shoe")
                .font(.headline)
            Menu {
                ForEach(history.shoes) { shoe in
                    Button {
                        selectedShoeID = shoe.id
                    } label: {
                        if shoe.id == selectedShoe?.id {
                            Label(shoe.name, systemImage: "checkmark")
                        } else {
                            Text(shoe.name)
                        }
                    }
                }
                Divider()
                Button { showNewShoe = true } label: { Label("Add New Shoe…", systemImage: "plus") }
            } label: {
                HStack {
                    Image(systemName: "shoe.fill").foregroundStyle(Theme.accent)
                    Text(selectedShoe?.name ?? "Choose a shoe")
                        .foregroundStyle(.primary)
                        .font(.body.weight(.medium))
                    Spacer()
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 14)
                .frame(height: 48)
                .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            Button {
                let shoe = selectedShoe ?? history.addShoe(named: "My Shoe")
                activeScan = ScanLaunch(shoe: shoe)
            } label: {
                Label("New Shoe Scan", systemImage: "camera.viewfinder")
            }
            .buttonStyle(PrimaryButtonStyle())
            Text("3 guided photos: Top · Bottom (Outsole) · Back (Heel)")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
        }
        .card()
    }

    // MARK: History

    @ViewBuilder
    private var historySection: some View {
        HStack {
            Text("Scan History").font(.title3.bold())
            Spacer()
            Text("\(history.scans.count) scan\(history.scans.count == 1 ? "" : "s")")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .padding(.top, 4)

        if history.scans.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "clock.arrow.circlepath").font(.largeTitle).foregroundStyle(.secondary)
                Text("No scans yet").font(.headline)
                Text("Your results will appear here, grouped by shoe.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .card(padding: 28)
        } else {
            ForEach(history.groups.filter { !$0.scans.isEmpty }) { group in
                shoeGroup(group)
            }
        }
    }

    private func shoeGroup(_ group: ShoeHistoryGroup) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "shoe.2.fill").foregroundStyle(Theme.accent)
                Text(group.shoe.name).font(.headline)
                Spacer()
                Text("\(group.scans.count)").font(.caption.weight(.semibold))
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Theme.accentSoft, in: Capsule())
                Menu {
                    Button(role: .destructive) {
                        if selectedShoeID == group.shoe.id { selectedShoeID = nil }
                        history.deleteShoe(group.shoe)
                    } label: {
                        Label("Delete Shoe & Scans", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle").font(.title3)
                }
                .accessibilityLabel("More options for \(group.shoe.name)")
                Button {
                    selectedShoeID = group.shoe.id
                    activeScan = ScanLaunch(shoe: group.shoe)
                } label: {
                    Image(systemName: "plus.circle.fill").font(.title3)
                }
                .accessibilityLabel("Scan \(group.shoe.name) again")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            Divider().padding(.leading, 16)
            ForEach(Array(group.scans.enumerated()), id: \.element.id) { idx, record in
                Button { selectedRecord = record } label: { scanRow(record) }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button(role: .destructive) { history.deleteScan(record) } label: {
                            Label("Delete Scan", systemImage: "trash")
                        }
                    }
                if idx < group.scans.count - 1 { Divider().padding(.leading, 84) }
            }
        }
        .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func scanRow(_ record: ScanRecord) -> some View {
        HStack(spacing: 12) {
            HStack(spacing: 3) {
                ForEach([ShoeAngle.top, .back], id: \.self) { angle in
                    DataImage(data: history.thumbnailData(for: record, angle: angle))
                        .frame(width: 28, height: 52)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(record.result.pattern.shortTitle)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Theme.color(for: record.result.pattern))
                HStack(spacing: 6) {
                    Image(systemName: record.side.symbol).font(.caption)
                    Text(record.side.shortTitle)
                    Text("·")
                    Text(record.createdAt, format: .dateTime.month(.abbreviated).day().hour().minute())
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 4) {
                Pill(text: record.result.severity.title, color: Theme.color(for: record.result.severity))
                Text("\(record.result.confidencePercent)% conf.")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }
}

struct DebugSettingsView: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var env = env
        NavigationStack {
            Form {
                Section {
                    Picker("Mock scenario", selection: $env.mockScenario) {
                        ForEach(MockScenario.allCases) { s in
                            Text(s.title).tag(s)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } header: {
                    Text("Mock Analysis Scenario")
                } footer: {
                    Text("Controls what the mock analysis engine returns. Retake scenarios reject that angle once, then succeed after it's retaken.")
                }
                Section("Engine") {
                    LabeledContent("Analysis service", value: "Mock (prototype)")
                    LabeledContent("Camera available", value: CameraController.isCameraHardwareAvailable ? "Yes" : "No")
                }
                Section {
                    NavigationLink("Wellness Disclaimer") {
                        ScrollView { Text(WellnessDisclaimer.full).padding() }
                    }
                }
            }
            .navigationTitle("Debug")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}
