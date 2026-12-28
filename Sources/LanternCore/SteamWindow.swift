import Foundation
import HighballKit

/// The explicit way out when Steam's window has stopped answering. Kept out of `LanternBackend`
/// because only the real backend has a Steam to restart.
public protocol SteamWindowRestarting: Sendable {
    /// Closes Steam and opens it again with sync off, the mode its window never hangs in. Not while a game runs.
    func restartSteamWindow() async
}

/// Whether Open Steam can use the client that runs, or needs a new one.
struct SteamWindowChoice: Equatable {
    let keepsClient: Bool
    let reason: String

    /// A running client is kept, also one started for games: replacing it would take it out of game
    /// mode, so a game started from Steam's window would lose its frame rate, and lock Family View again
    /// (both seen on 2026-12-26). The kit warns that Steam's window can hang under msync; in that session
    /// it did not, and `restartSteamWindow` is there for when it does. Before the sign-in there is
    /// nothing to lose, and a window that hangs would be the end of it, so then the safe mode wins.
    static func make(live: SyncMode?, signedIn: Bool, clients: Set<pid_t>, refusedClients: Set<pid_t>) -> SteamWindowChoice {
        guard let live else { return .init(keepsClient: false, reason: "it does not run") }
        if live == .none { return .init(keepsClient: true, reason: "it already runs in window mode") }
        if !clients.isDisjoint(with: refusedClients) { return .init(keepsClient: true, reason: "a new client would lock Family View again") }
        if signedIn { return .init(keepsClient: true, reason: "it runs in game mode and stays there") }
        return .init(keepsClient: false, reason: "nobody is signed in yet, and the sign-in window can hang in game mode")
    }
}

/// The graphics and variables Steam gets when Lantern starts it for its window.
struct SteamWindowStart {
    let renderer: Renderer?
    let environment: [String: String]
    let gameMode: Bool
    let reason: String
    /// Which DXMT, or nil when Steam gets another graphics method.
    let dxmt: String?

    /// With somebody signed in, Steam starts exactly as Play would start it, so the first Play finds a
    /// client it can use and Family View is unlocked once. `Restart Steam Window` asks for `windowMode`, the way out, which
    /// always has the engine's own DXMT.
    static func make(signedIn: Bool, windowMode: Bool, settings: PlaySettings, bottle: Bottle, engine: InstalledEngine, newer: DXMTChoice = .engine) throws -> SteamWindowStart {
        if signedIn, !windowMode {
            let plan = try LaunchPlan.make(appID: 0, title: "Steam", entry: nil, settings: settings, bottle: bottle, engine: engine, newer: newer)
            // Steam's shortcut switches sync off by itself, so the mode has to be said here.
            return .init(renderer: plan.renderer, environment: plan.launchEnvironment.merging(bottle.settings.sync.environment) { $1 }, gameMode: true,
                         reason: "somebody is signed in, so the first Play can use this Steam", dxmt: plan.dxmt)
        }
        return .init(renderer: Renderer.dxmt.availability(in: engine) == .available ? .dxmt : nil,
                     environment: SyncMode.none.environment.merging(["MTL_HUD_ENABLED": "0"]) { $1 }, gameMode: false,
                     reason: windowMode ? "the player restarted Steam's window" : "nobody is signed in yet, and the sign-in window can hang in game mode", dxmt: DXMTChoice.engine.name)
    }

    /// What steam.exe is started with, and what it is asked once it can answer. A request is in one of the two, never in both.
    struct Opening: Equatable {
        let arguments: [String]
        /// Empty when Steam opens its window by itself.
        let afterwards: [String]
        let reason: String
    }

    /// Started normally, steam.exe and its window each get a Dock icon, and the one of steam.exe does nothing. Started
    /// with -silent and asked for its window later, only the window has one (measured on 2026-12-27).
    static func opening(_ request: [String], signedIn: Bool, unpacked: Bool, windowMode: Bool) -> Opening {
        func normal(_ why: String) -> Opening { .init(arguments: request, afterwards: [], reason: why) }
        guard signedIn else { return normal("nobody is signed in, so the sign-in window has to appear") }
        guard unpacked else { return normal("Steam unpacks itself first, and that window has to appear") }
        // The way out when Steam's window doesn't come: it must not depend on asking Steam for it. A second icon is the smaller harm.
        guard !windowMode else { return normal("the player restarted Steam's window") }
        return .init(arguments: ["-silent"], afterwards: request.isEmpty ? ["steam://open/main"] : request, reason: "one Dock icon instead of two")
    }
}

/// Asks a Steam that was started silently for its window, until the window is there. Apart from Steam, so it is tested without it.
struct SteamWindowAsk: Sendable {
    enum Result: Equatable, Sendable { case shown, stopped, notStarted, noAnswer, noWindow }

    var stopped: @Sendable () async -> Bool
    /// One look at whether Steam and its launcher are gone.
    var isGone: @Sendable () async -> Bool
    var isReady: @Sendable () async -> Bool
    /// Sends the request. False when Steam gave no answer.
    var ask: @Sendable (_ number: Int, _ ready: Bool) async -> Bool
    var hasWindow: @Sendable () async -> Bool
    /// Without a connection Steam never says it is signed in. It is asked anyway then.
    var readyLimit: TimeInterval = 60
    /// A request that came too early is lost without a word, so it is sent again while there is no window.
    var askAgainAfter: TimeInterval = 15
    var mostAsks = 5
    var interval: TimeInterval = 1
    /// Steam restarts itself while it updates, so one look without it means nothing.
    var looksUntilGone = 10

    func run() async -> Result {
        var gone = 0
        /// Waits for `done`. Returns a result only when there is nothing left to wait for.
        func wait(_ limit: TimeInterval, _ done: @Sendable () async -> Bool) async -> (done: Bool, over: Result?) {
            let from = Date()
            repeat {
                try? await Task.sleep(for: .seconds(interval))
                if await stopped() { return (false, .stopped) }
                gone = await isGone() ? gone + 1 : 0
                if gone >= looksUntilGone { return (false, .notStarted) }
                if await done() { return (true, nil) }
            } while Date().timeIntervalSince(from) < limit
            return (false, nil)
        }
        let ready = await wait(readyLimit, isReady)
        if let over = ready.over { return over }
        for number in 1...mostAsks {
            let answered = await ask(number, ready.done)
            if await stopped() { return .stopped }
            guard answered else { return .noAnswer }
            let window = await wait(askAgainAfter, hasWindow)
            if let over = window.over { return over }
            if window.done { return .shown }
        }
        return .noWindow
    }
}

/// Steam's `logs/connection_log.txt`, read for one thing: whether it signed in. The file holds account ids, so only yes or no leaves this.
enum SteamConnectionLog {
    /// `[2026-12-27 10:00:00] [Logged On, 4, 47] [U:1:…] …`, at `since` or later. Steam's times have whole seconds.
    static func isLoggedOn(in text: String, since: Date) -> Bool {
        let from = Date(timeIntervalSince1970: since.timeIntervalSince1970.rounded(.down))
        return text.split(whereSeparator: \.isNewline).map(String.init).contains { line in
            line.firstMatch(of: #/^\[[^\]]*\] \[Logged On,/#) != nil && (SteamConsole.time(of: line).map { $0 >= from } ?? false)
        }
    }
    static func isLoggedOn(steamRoot: URL, since: Date) -> Bool {
        isLoggedOn(in: FileTail.text(steamRoot.appending(path: "logs/connection_log.txt"), last: 262_144), since: since)
    }
    /// Whether a Steam started at `since` can take requests. Family View's lock comes with the sign-in, so either line will do.
    static func isReady(steamRoot: URL, since: Date) -> Bool {
        isLoggedOn(steamRoot: steamRoot, since: since) || SteamParentalLog.state(steamRoot: steamRoot, since: since) != nil
    }
}
