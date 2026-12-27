import AppKit
import LanternCore
import SwiftUI

struct SettingsActions {
    var openLogs: () -> Void = {}
    var openData: () -> Void = {}
    var stopEverything: () -> Void = {}
    var restartSteam: () -> Void = {}
    var canRestartSteam = false
    var restartSteamMessage = ""
    var hasSilencedNotices = false
    var showSilencedNotices: () -> Void = {}
}

/// One tab per question: how it looks, how fast it runs, what to do when it breaks.
struct SettingsView: View {
    static let size = CGSize(width: 540, height: 440)
    @Binding var settings: PlaySettings
    let actions: SettingsActions

    var body: some View {
        TabView {
            PictureSettings(settings: $settings)
                .tabItem { Label("Picture", systemImage: "display") }
            SpeedSettings(settings: $settings)
                .tabItem { Label("Speed", systemImage: "gauge.with.needle") }
            HelpSettings(actions: actions)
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
                Picker(selection: $settings.graphics) {
                    Text("Automatic").tag(PlaySettings.Graphics.automatic)
                    Text("DXMT").tag(PlaySettings.Graphics.dxmt)
                    Text("DXVK").tag(PlaySettings.Graphics.dxvk)
                } label: {
                    Text("Graphics method")
                    Text("Automatic picks the best one for each game. Change it only if a game looks wrong or won't start.")
                }
            }
            Section {
                LabeledContent {
                    Button("Use Recommended") { settings = Self.recommended(settings) }
                        .disabled(settings == Self.recommended(settings))
                } label: {
                    Text("Not sure?")
                    Text("No limit, Retina off, automatic graphics.")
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
    let actions: SettingsActions
    @State private var confirmingStop = false
    @State private var confirmingRestart = false

    var body: some View {
        Form {
            Section("Something stuck?") {
                LabeledContent {
                    Button("Restart Steam…") { confirmingRestart = true }.disabled(!actions.canRestartSteam)
                } label: {
                    Text("Steam's window is frozen")
                    Text("Closes Steam and opens it again. Quit your game first.")
                }
                LabeledContent {
                    Button("Stop Everything…", role: .destructive) { confirmingStop = true }
                } label: {
                    Text("A game won't close")
                    Text("Closes Windows Steam and every game in it.")
                }
            }
            if actions.hasSilencedNotices {
                Section {
                    LabeledContent {
                        Button("Show Again", action: actions.showSilencedNotices)
                    } label: {
                        Text("Hidden messages")
                        Text("Brings back what you chose never to see again.")
                    }
                }
            }
            Section("Files") {
                LabeledContent {
                    Button("Open Folder", action: actions.openLogs).accessibilityLabel("Open logs folder")
                } label: {
                    Text("Logs")
                    Text("What Lantern did, for finding out what went wrong.")
                }
                LabeledContent {
                    Button("Open Folder", action: actions.openData).accessibilityLabel("Open data folder")
                } label: {
                    Text("Games and Windows files")
                    Text("Don't move or delete anything here while Steam runs.")
                }
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Restart Steam?", isPresented: $confirmingRestart) {
            Button("Restart Steam", action: actions.restartSteam)
        } message: {
            Text(actions.restartSteamMessage)
        }
        .confirmationDialog("Stop everything?", isPresented: $confirmingStop) {
            Button("Stop Everything", role: .destructive, action: actions.stopEverything)
        } message: {
            Text(StopCopy.message)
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
                    LabeledContent {
                        if let url = URL(string: credit.url) { Link("Website", destination: url).foregroundStyle(Theme.ember).accessibilityLabel("\(credit.name) website") }
                    } label: {
                        Text(credit.name)
                        Text(credit.role)
                    }
                }
            } header: {
                FormNote("Lantern is free software under GPL-3.0. It stands on the projects below, and isn't affiliated with or endorsed by Valve, Apple or CodeWeavers.")
            }
        }
        .formStyle(.grouped)
    }
}
