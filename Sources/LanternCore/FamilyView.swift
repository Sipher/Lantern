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

    enum Lock: String, Sendable {
        case locked, open
        /// This Steam was unlocked, and then only wrote "Enabling" again. It does that when its connection comes back. On 2026-12-28 a game
        /// started in such a Steam without another unlock. Seen once, so it is no proof that Steam is open: starting the game tells.
        case unclear
    }

    /// What Steam said about the lock at `since` or later, or nil when it said nothing. Give it the start of the Steam that runs: an unlock
    /// in an earlier one says nothing, because every new one is locked. Steam's times have whole seconds.
    static func lock(in text: String, since: Date) -> Lock? {
        let from = Date(timeIntervalSince1970: since.timeIntervalSince1970.rounded(.down))
        var lock: Lock?, account: Substring?, unlocked: Set<Substring> = []
        for line in text.split(whereSeparator: \.isNewline) {
            guard let m = line.firstMatch(of: #/^\[[^\]]*\] (Enabling parental settings for|Disabling parental settings for|Locked account ID|Unlocked account ID) (\d+)/#),
                  let at = SteamConsole.time(of: String(line)), at >= from else { continue }
            switch m.1.prefix(while: { $0 != " " }) {
            case "Enabling": (lock, account) = (unlocked.contains(m.2) ? .unclear : .locked, m.2)
            case "Locked": (lock, account) = (.locked, m.2); unlocked.remove(m.2)
            case let word:
                if account == nil || account == m.2 { lock = .open }
                if word == "Unlocked", at > from { unlocked.insert(m.2) }   // one in the very second Steam started was in the Steam before
            }
        }
        return lock
    }
    static func lock(steamRoot: URL, since: Date) -> Lock? { lock(in: recentText(steamRoot), since: since) }

    /// After Steam refused a game over Family View it counts as locked, whatever its log said before, until it notes an unlock.
    static func isLocked(steamRoot: URL, afterRefusal at: Date) -> Bool { [nil, .locked].contains(lock(steamRoot: steamRoot, since: at)) }

    /// The end of Steam's file. It holds account ids: answer with a word, never pass it on.
    private static func recentText(_ steamRoot: URL) -> String { FileTail.text(steamRoot.appending(path: "logs/parental_log.txt"), last: 262_144) }

    /// Whether this Steam has used Family View lately. Without it there is no lock to wait for.
    static func isUsed(steamRoot: URL) -> Bool { recentText(steamRoot).contains("] Enabling parental settings for") }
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
