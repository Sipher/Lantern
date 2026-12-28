import Foundation
import HighballKit
import notify

/// macOS's own Game Mode, as macOS announces it to every program. Lantern can read it and nothing more: only macOS switches it.
/// It is not the "game mode" in Steam's log lines, which is about msync.
public struct MacGameMode: Equatable, Sendable {
    let status: UInt64?
    /// The number macOS gives a session with a game in full screen, 0 without one.
    let fullScreenSession: UInt64?

    /// What the numbers mean on macOS 26.2 (2026-12-28): the log said "on" while 1 was read and "paused" while 2 was.
    /// macOS's gamepolicyd posts the same value that it writes to the log as a word, and lists the words in the order off, on, paused.
    /// 0 was not read live yet.
    var word: String {
        switch status { case 0: "off"; case 1: "on"; case 2: "paused"; case nil: "unknown"; case let other?: String(other) }
    }
    var hasFullScreenGame: Bool? { fullScreenSession.map { $0 != 0 } }

    public static func now() -> MacGameMode { MacGameMode(status: read(statusToken), fullScreenSession: read(sessionToken)) }

    private static let statusToken = register("com.apple.system.game_mode_status_changed")
    private static let sessionToken = register("com.apple.system.fullscreen_gaming_session_changed")
    private static func register(_ name: String) -> Int32? {
        var token: Int32 = 0
        return notify_register_check(name, &token) == NOTIFY_STATUS_OK ? token : nil
    }
    private static func read(_ token: Int32?) -> UInt64? {
        var state: UInt64 = 0
        guard let token, notify_get_state(token, &state) == NOTIFY_STATUS_OK else { return nil }
        return state
    }

    // MARK: For lantern-check

    private static let wanted = ["Found game ", "Game mode status is now ", "Full screen gaming session is now ", "Game exited "]

    /// `log show --style compact` lines, cut down to the time and what was said.
    static func remarks(in output: String) -> [String] {
        output.split(whereSeparator: \.isNewline).compactMap { line in
            guard let said = wanted.compactMap({ line.range(of: $0)?.lowerBound }).min(), line.first?.isNumber == true else { return nil }
            var text = String(line[said...])
            // This one lists every game that is left, at length.
            if text.hasPrefix("Game exited"), let end = text.range(of: "Games is now") { text = String(text[..<end.lowerBound]).trimmingCharacters(in: .whitespaces) }
            return "\(line.prefix(19))  \(text)"
        }
    }

    public static func report(minutes: Int) -> String {
        let mode = now()
        var text = "Game Mode: \(mode.word)\ngame in full screen: \(mode.hasFullScreenGame.map { $0 ? "yes" : "no" } ?? "unknown")\n"
        text += "\"paused\" means that macOS knows a game that is open, but it is not in front in full screen. Lantern itself counts as one.\n\n"
        let filter = "subsystem == \"com.apple.gamepolicyd\" AND (" + wanted.map { "eventMessage CONTAINS \"\($0)\"" }.joined(separator: " OR ") + ")"
        do {
            let lines = remarks(in: try Shell.capture("/usr/bin/log", ["show", "--last", "\(minutes)m", "--info", "--style", "compact", "--predicate", filter]))
            text += lines.isEmpty ? "macOS noted nothing about games in the last \(minutes) minutes." : "macOS's own notes, last \(minutes) minutes:\n" + lines.joined(separator: "\n")
        } catch { text += "macOS's log can't be read here; that takes an administrator's account. \(LogError.describe(error))" }
        return text
    }
}
