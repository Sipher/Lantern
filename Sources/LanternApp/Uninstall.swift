import AppKit
import LanternCore
import SwiftUI

extension Uninstaller {
    /// The one that reaches the player's own folders, Trash and app. Only the app makes it, never a test or a check.
    static var real: Uninstaller {
        Uninstaller(userHome: URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true), bundle: Bundle.main.bundleURL,
                    otherCopyRuns: { Bundle.main.bundleIdentifier.map { NSRunningApplication.runningApplications(withBundleIdentifier: $0).contains { $0.processIdentifier != getpid() && !$0.isTerminated } } ?? false },
                    trash: { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) })
    }
}

extension LanternModel {
    /// The size takes a while to add up, so it is measured once per visit to Settings and kept.
    func measureForUninstall() async { uninstallBytes = await backend.uninstallOverview(measuring: true).bytes ?? uninstallBytes }

    func uninstallOverview() async -> UninstallOverview {
        var overview = await backend.uninstallOverview(measuring: false)
        overview.bytes = uninstallBytes
        // The interface is busy a moment before the backend is.
        if overview.refusal == nil, activity != nil || isSettingUp { overview.refusal = "Lantern is starting something. Wait for it to finish, then try again." }
        return overview
    }

    /// After `.moved` nothing in this process may write again, so it stays marked as uninstalling until it ends.
    func uninstall() async -> UninstallResult {
        guard !isUninstalling else { return .refused("Lantern is already uninstalling.") }
        log.info(.app, "ui.uninstall")
        isUninstalling = true
        updates.isPaused = true
        await settingsAreWritten()
        // What macOS still holds back goes to the file now, while the file is there.
        let memory = defaults
        memory?.synchronize()
        defaults = nil
        await ArtStore.shared.pause()
        let result = await backend.uninstall()
        if case .refused = result {
            ArtStore.shared.resume()
            defaults = memory
            isUninstalling = false
            updates.isPaused = false
        }
        return result
    }
}

/// What the player reads.
enum UninstallCopy {
    static func size(_ bytes: Int64) -> String { bytes.formatted(.byteCount(style: .file)) }

    static func confirmation(_ overview: UninstallOverview, hasPIN: Bool) -> String {
        let games = switch overview.games {
        case 0: "with no games in it"
        case 1: "and the game in it (\(size(overview.gameBytes)))"
        default: "and all \(overview.games) games in it (\(size(overview.gameBytes)))"
        }
        var parts = ["""
            These go to the Trash:
            •  \(overview.appStays == nil ? "Lantern" : "Lantern's data")
            •  its Windows Steam \(games)
            •  your settings\(hasPIN ? " and the saved PIN" : "")
            """,
            "Game saves that are not in Steam Cloud go too.",
            "You can put everything back until you empty the Trash. Only then do you get the space back\(overview.bytes.map { ", about \(size($0))" } ?? "").",
            "Steam for Mac, CrossOver and the games on your Steam account are not touched."]
        if !overview.stays.isEmpty { parts.append("These folders stay:\n" + overview.stays.joined(separator: "\n")) }
        if let appStays = overview.appStays { parts.append(appStays) }
        return parts.joined(separator: "\n\n")
    }

    static func farewell(_ report: UninstallReport) -> (title: String, text: String) {
        let free = "Empty it to free \(size(report.bytes))."
        guard report.left.isEmpty else {
            return ("Not everything could be moved", "The rest of Lantern is in the Trash. \(free) These are still there, and you can move them to the Trash yourself:\n\n"
                + (report.left + [report.appStays].compactMap { $0 }).joined(separator: "\n\n"))
        }
        if let appStays = report.appStays { return ("Lantern's data is in the Trash", "\(free)\n\n\(appStays)") }
        return ("Lantern is in the Trash", free)
    }
}

/// The question, the wait and the last message.
@MainActor enum UninstallFlow {
    static func ask(_ model: LanternModel) async {
        let overview = await model.uninstallOverview()
        if let refusal = overview.refusal { return tell("Lantern can't be uninstalled now", refusal, button: "OK") }
        guard confirmed(overview, hasPIN: model.hasPIN) else { return }
        // Hidden, a window can't be moved or resized, which macOS would write into the settings file. Neither can the menu open another.
        let windows = NSApp.windows.filter(\.isVisible), menu = NSApp.mainMenu
        windows.forEach { $0.orderOut(nil) }
        NSApp.mainMenu = nil
        let panel = NSPanel(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.contentView = NSHostingView(rootView: UninstallProgress())
        panel.setContentSize(UninstallProgress.size)
        panel.center()
        panel.makeKeyAndOrderFront(nil)
        let result = await model.uninstall()
        let icon = NSApp.applicationIconImage
        panel.orderOut(nil)
        switch result {
        case let .refused(why):
            NSApp.mainMenu = menu
            windows.reversed().forEach { $0.makeKeyAndOrderFront(nil) }
            tell("Lantern was not uninstalled", why, button: "OK")
        case let .moved(report):
            let last = UninstallCopy.farewell(report)
            tell(last.title, last.text, button: "Quit", icon: icon)
            // Not `terminate`: AppKit, the picture cache and the settings would write on the way out and make their files again.
            _exit(0)
        }
    }

    /// Return and Escape both cancel.
    static func question(_ overview: UninstallOverview, hasPIN: Bool) -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Uninstall Lantern?"
        alert.informativeText = UninstallCopy.confirmation(overview, hasPIN: hasPIN)
        alert.addButton(withTitle: "Cancel").keyEquivalent = "\r"
        alert.addButton(withTitle: "Move to Trash").hasDestructiveAction = true
        return alert
    }

    private static func confirmed(_ overview: UninstallOverview, hasPIN: Bool) -> Bool {
        let alert = question(overview, hasPIN: hasPIN)
        let escape = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.keyCode == 53 else { return event }
            alert.buttons[0].performClick(nil)
            return nil
        }
        defer { escape.map(NSEvent.removeMonitor) }
        return alert.runModal() == .alertSecondButtonReturn
    }

    private static func tell(_ title: String, _ text: String, button: String, icon: NSImage? = nil) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        if let icon { alert.icon = icon }
        alert.addButton(withTitle: button)
        alert.runModal()
    }
}

struct UninstallProgress: View {
    static let size = CGSize(width: 340, height: 96)
    var body: some View {
        HStack(spacing: 14) {
            ProgressView().controlSize(.small)
            VStack(alignment: .leading, spacing: 3) {
                Text("Uninstalling Lantern").font(.headline)
                Text("Closing Steam, then moving everything to the Trash.").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(20)
        .frame(width: Self.size.width, height: Self.size.height)
    }
}
