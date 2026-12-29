import Foundation

/// Tells the interface when the backend starts a game without a click, so it can show it as usual.
public enum OwnLaunch: Equatable, Sendable { case began(appID: Int, title: String), ended }

public protocol StartsGamesItself: Sendable {
    func ownLaunches() async -> AsyncStream<OwnLaunch>
}

/// Follows Steam's `logs/parental_log.txt` from one moment on, and knows one thing about it: when
/// Family View was last unlocked. The file holds account ids, so no text from it is kept or passed on.
/// Lantern waits for the player to unlock it in Steam, or enters the saved PIN once (FamilyViewUnlocker.swift).
final class SteamParentalLog: @unchecked Sendable {
    private let tail: NewLines
    private let lock = NSLock()
    private var unlocked: Date?

    init(steamRoot: URL) { tail = NewLines(file: steamRoot.appending(path: "logs/parental_log.txt")) }

    /// Reads what is new. True when Steam noted an unlock at `since` or later; its times have whole seconds.
    func isUnlocked(since: Date) -> Bool {
        lock.lock(); defer { lock.unlock() }
        for line in tail.read() where line.range(of: #"^\[[^\]]*\] Unlocked account\b"#, options: .regularExpression) != nil {
            if let at = SteamConsole.time(of: line) { unlocked = at }
        }
        return unlocked.map { $0 >= Date(timeIntervalSince1970: since.timeIntervalSince1970.rounded(.down)) } ?? false
    }

    /// Whether the account Steam switched Family View on for last was not unlocked since. Steam does that at every start.
    static func isLocked(steamRoot: URL) -> Bool {
        isLocked(in: recentText(steamRoot))
    }
    /// The end of Steam's file. It holds account ids: answer yes or no, never pass it on.
    private static func recentText(_ steamRoot: URL) -> String { FileTail.text(steamRoot.appending(path: "logs/parental_log.txt"), last: 262_144) }

    /// What Steam said about the lock at `since` or later: locked, open, or nothing yet. Steam's times have whole seconds.
    static func state(in text: String, since: Date) -> Bool? {
        let from = Date(timeIntervalSince1970: since.timeIntervalSince1970.rounded(.down))
        let fresh = text.split(whereSeparator: \.isNewline).map(String.init).filter { line in
            line.firstMatch(of: #/^\[[^\]]*\] (?:Enabling|Disabling|Locked account|Unlocked account)/#) != nil && (SteamConsole.time(of: line).map { $0 >= from } ?? false)
        }
        return fresh.isEmpty ? nil : isLocked(in: fresh.joined(separator: "\n"))
    }
    static func state(steamRoot: URL, since: Date) -> Bool? { state(in: recentText(steamRoot), since: since) }
    /// Whether this Steam has used Family View lately. Without it there is no lock to wait for.
    static func isUsed(steamRoot: URL) -> Bool { recentText(steamRoot).contains("] Enabling parental settings for") }

    static func isLocked(in text: String) -> Bool {
        var locked: Substring?
        for line in text.split(whereSeparator: \.isNewline) {
            if let m = line.firstMatch(of: #/^\[[^\]]*\] (?:Enabling parental settings for|Locked account ID) (\d+)/#) { locked = m.1 }
            else if let m = line.firstMatch(of: #/^\[[^\]]*\] (?:Disabling parental settings for|Unlocked account ID) (\d+)/#), m.1 == locked { locked = nil }
        }
        return locked != nil
    }
}

/// A game that Steam refused over Family View, waiting for the player to unlock it.
struct FamilyViewWait: Sendable {
    static let limit: TimeInterval = 300

    let id = UUID()
    let appID: Int
    let title: String
    /// Steam's processes when it refused. A new client is locked again, so these have to live on.
    let clients: Set<pid_t>
    let refusedAt: Date
    let parental: SteamParentalLog
    let console: SteamConsole
    var limit = Self.limit
    var interval: TimeInterval = 2

    /// What the player reads instead of the usual request.
    var text: String?

    var message: String { text ?? "Steam's Family View is locked. Enter your PIN in the Steam window and Lantern will start \(title)." }
    static let entering = "Lantern is entering your Family View PIN. Don't type in Steam for a moment."
    var noUnlock: String { "Steam stayed locked after Lantern entered your PIN. Enter it yourself in the Steam window to start \(title). Then check the saved one with Test PIN." }
    var interrupted: String { "Lantern couldn't finish entering your PIN. Clear the box in the Steam window and type it yourself to start \(title)." }
    /// Without the other app's name: what the player reads here is logged too.
    var keptBehind: String { "Another app stayed in front of Steam, so Lantern typed nothing. Your PIN is still saved. Leave the other app, a full-screen game for example, click Lantern and press Try Again. Or enter your PIN in the Steam window to start \(title)." }
    /// Nothing was typed, and what was in the way is something the player can move.
    var canRetry: Bool { text == keptBehind }
    static let expired = "Steam's Family View is still locked. Enter your PIN in the Steam window, then press Play."

    enum Step: Equatable { case wait, start, giveUp(String) }

    static func step(clientAlive: Bool, gameRunning: Bool, startedInSteam: Bool, unlocked: Bool, waited: TimeInterval, limit: TimeInterval = limit) -> Step {
        if !clientAlive { return .giveUp("Steam exited") }
        if gameRunning { return .giveUp("a game already runs") }
        if startedInSteam { return .giveUp("the player started it in Steam") }
        if unlocked { return .start }
        return waited >= limit ? .giveUp("time limit") : .wait
    }

    static func isAlive(_ clients: Set<pid_t>) -> Bool { clients.contains { kill($0, 0) == 0 } }
}
