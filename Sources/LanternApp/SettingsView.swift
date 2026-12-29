import AppKit
import LanternCore
import SwiftUI

/// One tab per question: how it looks, how fast it runs, what to do when it breaks.
struct SettingsView: View {
    static let size = CGSize(width: 540, height: 440)
    let model: LanternModel

    var body: some View {
        let settings = Binding(get: { model.snapshot.settings }, set: { model.update($0) })
        TabView {
            PictureSettings(settings: settings, newerDXMT: model.snapshot.newerDXMT)
                .tabItem { Label("Picture", systemImage: "display") }
            SpeedSettings(settings: settings)
                .tabItem { Label("Speed", systemImage: "gauge.with.needle") }
            HelpSettings(model: model)
                .tabItem { Label("Help", systemImage: "lifepreserver") }
            CreditsView()
                .tabItem { Label("Credits", systemImage: "text.book.closed") }
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .tint(Theme.ember)
    }
}

private let appliesNextStart = "Changes apply the next time you start a game."

struct PictureSettings: View {
    @Binding var settings: PlaySettings
    var newerDXMT = StepState.waiting

    /// The displays' own rates are offered too: more frames than the display shows arrive unevenly.
    private var displays: [Int: String] {
        Dictionary(NSScreen.screens.map { ($0.maximumFramesPerSecond, $0.localizedName) }.filter { (15...500).contains($0.0) }, uniquingKeysWith: { "\($0), \($1)" })
    }
    static func caps(displays: [Int], chosen: Int?) -> [Int] { Set([30, 60, 90, 120] + displays + (chosen.map { [$0] } ?? [])).sorted() }

    /// Only this tab's settings: a test recording or a notice the player chose stays as it is.
    static func recommended(_ settings: PlaySettings) -> PlaySettings {
        var out = settings
        let usual = PlaySettings()
        out.graphics = usual.graphics; out.fpsCap = usual.fpsCap; out.retina = usual.retina
        return out
    }

    static func name(_ graphics: PlaySettings.Graphics) -> String {
        switch graphics {
        case .automatic: "Automatic (recommended)"
        case .newerDXMT: "DXMT 0.81"
        case .engineDXMT: "DXMT, older. No Shift+Tab menu"
        case .dxvk: "DXVK"
        }
    }
    static func meaning(_ graphics: PlaySettings.Graphics) -> String {
        switch graphics {
        case .automatic: "DXMT 0.81, or what a game needs instead."
        case .newerDXMT: "For every game, even if it needs another one."
        case .engineDXMT: "For games that fail with DXMT 0.81."
        case .dxvk: "For games that fail with DXMT."
        }
    }

    var body: some View {
        Form {
            Section {
                Picker(selection: $settings.fpsCap) {
                    Text("No limit").tag(Int?.none)
                    ForEach(Self.caps(displays: Array(displays.keys), chosen: settings.fpsCap), id: \.self) { cap in
                        Text(displays[cap].map { "\(cap) fps (\($0))" } ?? "\(cap) fps").tag(Int?.some(cap))
                    }
                } label: {
                    Text("Frame rate limit")
                    Text("A limit keeps the Mac cooler and can feel steadier.")
                }
                Toggle(isOn: $settings.retina) {
                    Text("Retina resolution")
                    Text("Sharper on Retina displays, but costs a lot of speed.")
                }
            } header: {
                FormNote(appliesNextStart)
            }
            Section {
                VStack(alignment: .leading, spacing: 3) {
                    Picker("Graphics", selection: $settings.graphics) {
                        ForEach(PlaySettings.Graphics.allCases, id: \.self) { Text(Self.name($0)).tag($0) }
                    }
                    // Not in the picker's label, where a long choice would squeeze it into three lines.
                    Text("\(Self.meaning(settings.graphics)) Steam may restart at the next Play.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                switch settings.graphics.wantsNewerDXMT ? newerDXMT : .waiting {
                case let .running(fraction, detail):
                    ProgressView(value: fraction) { Text(detail).font(.callout).foregroundStyle(.secondary) }
                case let .failed(message):
                    Label(message, systemImage: "exclamationmark.triangle")
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                case .waiting, .done: EmptyView()
                }
            }
            Section {
                Row("Not sure?", "No limit, Retina off, automatic graphics.") {
                    Button("Use Recommended") { settings = Self.recommended(settings) }
                        .disabled(settings == Self.recommended(settings))
                }
            }
        }
        .formStyle(.grouped)
    }
}

struct SpeedSettings: View {
    @Binding var settings: PlaySettings

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $settings.showPerformanceHUD) {
                    Text("Show frame rate in games")
                    Text("Apple's display in the corner of the game.")
                }
            } header: {
                FormNote(appliesNextStart)
            }
            Section {
                Toggle(isOn: $settings.warnsAboutOtherApps) {
                    Text("Tell me when other apps slow my game")
                    Text("Names them in Lantern, once per game. It never closes anything.")
                }
            }
            Section("Speed test") {
                Toggle(isOn: $settings.recordFrameTimes) {
                    Text("Record frame times")
                    Text("Writes each frame's time to the log, out of sight. Leave it off for normal play.")
                }
                Label("Turning this on or off restarts Steam at the next Play. While it records, so does showing or hiding the frame rate. With Family View, you enter your PIN once.", systemImage: "arrow.clockwise")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
    }
}

struct HelpSettings: View {
    let model: LanternModel
    @State private var confirmingStop = false
    @State private var confirmingRestart = false

    var body: some View {
        Form {
            Section("Something stuck?") {
                Row("Steam's window is frozen", "Closes Steam and opens it again. Quit your game first.") {
                    Button("Restart Steam…") { confirmingRestart = true }.disabled(!model.canRestartSteam)
                }
                Row("A game won't close", "Closes Windows Steam and every game in it.") {
                    Button("Stop Everything…", role: .destructive) { confirmingStop = true }
                }
            }
            if model.hidesNotices {
                Section {
                    Row("Hidden messages", "Brings back what you chose never to see again.") {
                        Button("Show Again") { model.showSilencedAgain() }
                    }
                }
            }
            UpdateSettings(updates: model.updates)
            Section("Files") {
                Row("Logs", "What Lantern did, for finding out what went wrong.") {
                    Button("Open Folder") { model.openLogs() }.accessibilityLabel("Open logs folder")
                }
                Row("Games and Windows files", "Don't move or delete anything here while Steam runs.") {
                    Button("Open Folder") { model.openData() }.accessibilityLabel("Open data folder")
                }
            }
            Section {
                Row("Uninstall", model.uninstallBytes.map { "Lantern and its games use \(UninstallCopy.size($0))." } ?? "Measuring how much space Lantern and its games use…") {
                    Button("Uninstall Lantern…", role: .destructive) { Task { await UninstallFlow.ask(model) } }.disabled(model.isUninstalling)
                }
            }
        }
        .formStyle(.grouped)
        .task { await model.measureForUninstall() }
        .confirmationDialog("Restart Steam?", isPresented: $confirmingRestart) {
            Button("Restart Steam") { model.restartSteam() }
        } message: {
            Text(model.restartSteamMessage)
        }
        .confirmationDialog("Stop everything?", isPresented: $confirmingStop) {
            Button("Stop Everything", role: .destructive) { model.stopEverything() }
        } message: {
            Text(StopCopy.message)
        }
    }
}

/// A title, a line about it, and its control on the right.
private struct Row<Control: View>: View {
    let title: String, note: String
    @ViewBuilder let control: Control
    init(_ title: String, _ note: String, @ViewBuilder control: () -> Control) {
        self.title = title
        self.note = note
        self.control = control()
    }

    var body: some View {
        LabeledContent { control } label: {
            Text(title)
            Text(note)
        }
    }
}

private struct FormNote: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct CreditsView: View {
    private struct Credit: Identifiable {
        let name: String, role: String, url: String
        var id: String { name }
    }

    private let credits = [
        Credit(name: "Highball", role: "The launcher code Lantern is built on. GPL-3.0.", url: "https://github.com/gauthierpiarrette/highball"),
        Credit(name: "Wine", role: "Runs Windows programs on other systems.", url: "https://www.winehq.org"),
        Credit(name: "CodeWeavers", role: "Publishes the CrossOver Wine source the engine draws on.", url: "https://www.codeweavers.com/crossover/source"),
        Credit(name: "DXMT", role: "Direct3D 10 and 11 on Metal.", url: "https://github.com/3Shain/dxmt"),
        Credit(name: "DXVK", role: "Direct3D 8 to 11 on Vulkan.", url: "https://github.com/doitsujin/dxvk"),
    ]

    var body: some View {
        Form {
            Section {
                ForEach(credits) { credit in
                    Row(credit.name, credit.role) {
                        if let url = URL(string: credit.url) { Link("Website", destination: url).foregroundStyle(Theme.ember).accessibilityLabel("\(credit.name) website") }
                    }
                }
            } header: {
                FormNote("\(AppVersion.name) is free software under GPL-3.0 and comes with no warranty. It stands on the projects below, and isn't affiliated with or endorsed by Valve, Apple or CodeWeavers. Steam and its logo are trademarks of Valve.")
            }
        }
        .formStyle(.grouped)
    }
}
