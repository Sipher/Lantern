import AppKit
import LanternCore
import SwiftUI

extension LanternModel {
    /// Looks four times an hour whether the daily check is due, and lets it wait while anything goes on.
    func watchForUpdates() {
        guard updates.running != nil else { return }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(30))
            while let self {
                await updates.checkIfDue(isQuiet: isQuiet)
                try? await Task.sleep(for: .seconds(900), tolerance: .seconds(60))
            }
        }
    }
    var isQuiet: Bool { snapshot.isReady && !snapshot.isGameRunning && !isStarting && activity == nil && !isSettingUp }
}

/// In the top bar, only while a newer Lantern is out.
struct UpdateButton: View {
    let version: ReleaseVersion
    @State private var showingSteps = false

    var body: some View {
        Button {
            showingSteps = true
            NSWorkspace.shared.open(UpdateCheck.website)
        } label: { BarLabel("Update", .symbol("arrow.down.circle.fill")) }
        .buttonStyle(BarButtonStyle(accent: Theme.ember))
        .help("Lantern \(version) is available")
        .accessibilityLabel("Lantern \(version) is available")
        .popover(isPresented: $showingSteps, arrowEdge: .bottom) { UpdateSteps(version: version).preferredColorScheme(.dark) }
    }
}

struct UpdateSteps: View {
    let version: ReleaseVersion

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Lantern \(version) is available").fontWeight(.semibold).accessibilityAddTraits(.isHeader)
            Text("Get it from the website that just opened. Then:")
            VStack(alignment: .leading, spacing: 5) {
                Text("1. Quit Lantern.")
                Text("2. Open the download.")
                Text("3. Drag Lantern onto Applications and choose Replace.")
            }
            Text("Your games and settings stay. macOS may ask for Open Anyway again.").foregroundStyle(Theme.secondary)
            Link("What's new", destination: UpdateCheck.releasesPage).foregroundStyle(Theme.ember)
        }
        .font(.system(size: 13))
        .foregroundStyle(Theme.text)
        .lineSpacing(2)
        .fixedSize(horizontal: false, vertical: true)
        .padding(16)
        .frame(width: 320, alignment: .leading)
        .background(Theme.raised)
    }
}

/// The part of Settings about new versions.
struct UpdateSettings: View {
    @Bindable var updates: UpdateChecker

    var body: some View {
        Section("New versions") {
            Toggle(isOn: $updates.isOn) {
                Text("Check for new versions")
                Text("Asks GitHub once a day and sends nothing about you. Like any website, GitHub sees your IP address.")
            }
            LabeledContent {
                if case .newer = updates.answer { Link("Download", destination: UpdateCheck.website).foregroundStyle(Theme.ember) }
                Button("Check Now") { Task { await updates.check() } }.disabled(updates.running == nil || updates.isChecking)
            } label: {
                Text(updates.running.map { "Lantern \($0)" } ?? AppVersion.name)
                Text(note)
            }
        }
    }

    private var note: String {
        if updates.isChecking { return "Checking…" }
        return switch updates.answer {
        case nil: "The version on this Mac."
        case .newest: "You have the newest version."
        case let .newer(version): "Lantern \(version) is available."
        case .failed: "Couldn't check. Try again later."
        }
    }
}
