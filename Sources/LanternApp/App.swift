import AppKit
import LanternCore
import SwiftUI

@main
enum Entry {
    static func main() {
        let arguments = CommandLine.arguments
        if arguments.contains("--help") || arguments.contains("-h") {
            print(Headless.usage)
        } else if let folder = Headless.value(after: "--render", in: arguments) {
            Headless.render(to: URL(fileURLWithPath: folder, isDirectory: true))
        } else if arguments.contains("--check") {
            Headless.check()
        } else {
            LanternApp.main()
        }
    }
}

struct LanternApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model: LanternModel

    init() {
        let (backend, log) = BackendFactory.make(arguments: CommandLine.arguments)
        let model = LanternModel(backend: backend, log: log, updates: BackendFactory.updates(log: log))
        _model = State(initialValue: model)
        AppDelegate.model = model
    }

    var body: some Scene {
        Window("Lantern", id: "main") {
            RootView(model: model)
                .frame(minWidth: 900, minHeight: 600)
                .preferredColorScheme(.dark)
                .onAppear { model.log.info(.app, "window.open"); model.start() }
                .onDisappear { model.log.info(.app, "window.closed") }
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .defaultSize(width: 1100, height: 720)
        .commands { LanternCommands(model: model) }

        Settings {
            SettingsView(model: model).preferredColorScheme(.dark)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static var model: LanternModel?
    private var log: RunLog { Self.model?.log ?? .disabled }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.appearance = NSAppearance(named: .darkAqua)
        log.info(.app, "app.ready", ["screens": NSScreen.screens.map { "\(Int($0.frame.width))x\(Int($0.frame.height))@\(Int($0.backingScaleFactor))x \($0.maximumFramesPerSecond)Hz" },
                                     "low_power": ProcessInfo.processInfo.isLowPowerModeEnabled])
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(willSleep), name: NSWorkspace.willSleepNotification, object: nil)
        workspace.addObserver(self, selector: #selector(didWake), name: NSWorkspace.didWakeNotification, object: nil)
    }

    @objc private func willSleep() { log.info(.app, "mac.sleep") }
    @objc private func didWake() { log.info(.app, "mac.wake") }
    func applicationDidBecomeActive(_ notification: Notification) { log.debug(.app, "app.front") }
    func applicationDidResignActive(_ notification: Notification) { log.debug(.app, "app.back") }

    /// Windows programs are not tied to Lantern: closing it leaves Steam, its downloads and games
    /// running. Only Lantern's own work can be lost, and that is asked about first.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if Self.model?.isUninstalling == true { return .terminateCancel }
        guard let model = Self.model, let question = model.quitQuestion else { return .terminateNow }
        // When the Mac shuts down or the user logs out, a question would only hold it up.
        let reason = NSAppleEventManager.shared().currentAppleEvent?.attributeDescriptor(forKeyword: AEKeyword(kAEQuitReason))?.enumCodeValue
        if reason == nil || reason == 0 {
            let alert = NSAlert()
            alert.messageText = question.title
            alert.informativeText = question.text
            alert.addButton(withTitle: question.stay)
            alert.addButton(withTitle: "Quit")
            let quits = alert.runModal() == .alertSecondButtonReturn
            log.info(.app, "ui.quit_asked", ["during": model.activity?.name ?? "setup", "answer": quits ? "quit" : "stay"])
            guard quits else { return .terminateCancel }
        } else { log.info(.app, "app.quit_by_system") }
        guard model.isSettingUp else { return .terminateNow }
        Task { await model.endSetUpForQuit(); sender.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) { Self.model?.logQuit() }

    /// A click in the Dock would bring the window back while everything goes.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { Self.model?.isUninstalling != true }

    /// Setup and downloads keep going with the window closed.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

struct LanternCommands: Commands {
    let model: LanternModel

    var body: some Commands {
        CommandGroup(replacing: .newItem) {}
        CommandMenu("Game") {
            Button("Find a Game…") { model.isSearching = true }
                .keyboardShortcut("f")
                .disabled(!model.snapshot.isReady)
            Button(primaryLabel) { model.performPrimary() }
                .keyboardShortcut("p")
                .disabled(!canPerform)
            Divider()
            Button("Next Game") { model.selectNeighbor(1) }
                .keyboardShortcut("]")
                .disabled(!hasLibrary)
            Button("Previous Game") { model.selectNeighbor(-1) }
                .keyboardShortcut("[")
                .disabled(!hasLibrary)
        }
        CommandMenu("Steam") {
            Button(model.steamButton.label) { model.openSteam() }
                .keyboardShortcut("o")
                .disabled(!model.snapshot.isReady || !model.steamButton.isEnabled)
            Button("Restart Steam Window…") { model.confirmingSteamRestart = true }
                .disabled(!model.canRestartSteam)
            if model.offersPIN {
                Button(model.hasPIN ? "Family View PIN…" : "Add Family View PIN…") { model.addingPIN = true }
                    .disabled(!model.snapshot.isReady)
            }
            Divider()
            Button("Stop Everything…") { model.requestStop() }
                .keyboardShortcut(".", modifiers: [.command, .option])
                .disabled(!model.snapshot.isReady)
        }
        CommandGroup(replacing: .help) {
            Button("Open Logs Folder") { model.openLogs() }
                .keyboardShortcut("l", modifiers: [.command, .shift])
            Button("Open Data Folder") { model.openData() }
                .keyboardShortcut("d", modifiers: [.command, .shift])
        }
    }

    private var hasLibrary: Bool { model.snapshot.isReady && !model.snapshot.games.isEmpty }
    private var action: PrimaryAction? { model.selectedGame.map { PrimaryAction(game: $0, activity: model.activity, offer: model.visitedOffer) } }
    private var canPerform: Bool { model.snapshot.isReady && action?.isEnabled == true }
    private var primaryLabel: String {
        guard let game = model.selectedGame, let action else { return "Play" }
        return "\(action.label) \(game.title)"
    }
}
