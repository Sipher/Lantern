import Foundation
import HighballKit

/// The explicit way out when Steam's window has stopped answering. Kept out of `LanternBackend`
/// because only the real backend has a Steam to restart.
public protocol SteamWindowRestarting: Sendable {
    /// Closes Steam and opens it again with sync off, the mode its window never hangs in. Not while a game runs.
    func restartSteamWindow() async
}

/// How far Steam is, whoever started it. Lantern may have been closed and opened since, so this comes from what runs and never from memory.
enum SteamState: Equatable, Sendable {
    case off
    /// Its program runs and can't take a request yet: one sent now could become a second Steam.
    case opening
    case open

    /// A Steam that signed in says so in its log. One where nobody is signed in, or without internet, never does.
    static let readyLimit: TimeInterval = 60
    /// Steam's browser draws every window of it. Without one Steam still updates, or unpacks itself for the first time.
    static let updateLimit: TimeInterval = 600, unpackLimit: TimeInterval = 45 * 60

    /// `age`: since its first program started, nil when none runs. `showedWindow`: its browser has a Dock icon, which comes with the first window.
    static func make(age: TimeInterval?, hasBrowser: Bool, showedWindow: Bool, isUnpacked: Bool, isReady: () -> Bool) -> SteamState {
        guard let age else { return .off }
        guard hasBrowser else { return age < (isUnpacked ? updateLimit : unpackLimit) ? .opening : .open }
        return showedWindow || age >= readyLimit || isReady() ? .open : .opening
    }

    /// Steam's own unpacked client. Missing before its very first start.
    static func isUnpacked(_ steamRoot: URL) -> Bool { FileManager.default.fileExists(atPath: steamRoot.appending(path: "bin/cef").path) }

    /// `opened`: when the Steam that was open at an earlier look had started. That one is asked nothing more.
    static func look(_ running: [WindowsEnvironment.Running], steamRoot: URL, opened: Date?) -> (state: SteamState, began: Date?) {
        guard let began = ProcessList.firstStart(of: Set(running.filter(\.isSteam).map(\.pid))) else { return (.off, nil) }
        if began == opened { return (.open, began) }
        let browser = Set(running.filter(\.isSteamBrowser).map(\.pid))
        return (make(age: Date().timeIntervalSince(began), hasBrowser: !browser.isEmpty, showedWindow: SteamFront.app(of: browser) != nil, isUnpacked: isUnpacked(steamRoot),
                     isReady: { SteamConnectionLog.isReady(steamRoot: steamRoot, since: began) }), began)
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

/// Gets the window of a Steam that runs or was just started, and brings it to the front. It starts nothing. Apart from Steam, so it is tested without it.
struct SteamWindowAsk: Sendable {
    enum Result: Equatable, Sendable { case shown, stopped, gone, noAnswer, noWindow }

    /// No page was asked for, so a window that is there is enough and Steam is asked nothing.
    var onlyWindow: Bool
    var stopped: @Sendable () async -> Bool
    /// One new look at Steam.
    var state: @Sendable () async -> SteamState
    /// Steam is asked beside a game too, but nothing is moved in front of it.
    var gameRuns: @Sendable () async -> Bool
    var isOnScreen: @Sendable () async -> Bool
    /// Sends the request. False when Steam gave no answer.
    var ask: @Sendable (_ number: Int) async -> Bool
    var bring: @Sendable () async -> SteamFront.Outcome
    /// Whether Steam took up a request sent since then. Only looked at when no window came: one that hangs takes none, though its messenger says all is well.
    var heard: @Sendable (_ since: Date) async -> Bool = { _ in true }
    var openLimit: TimeInterval = SteamState.unpackLimit
    /// A request that came too early is lost without a word, so a Steam that just started is asked again while there is no window.
    var mostAsks = 5
    var askAgainAfter: TimeInterval = 15
    var interval: TimeInterval = 1
    /// macOS needs a moment to show a window from another Space, and a Steam that just started one to draw its first.
    var settle: TimeInterval = 1
    /// Steam restarts itself while it updates, so one look without it means nothing.
    var looksUntilGone = 10

    func run() async -> Result {
        let began = Date()
        var gone = 0, asks = 0, firstAsk = began
        while asks < mostAsks {
            while true {
                if await stopped() { return .stopped }
                let now = await state()
                if now == .open { break }
                gone = now == .off ? gone + 1 : 0
                if gone >= looksUntilGone { return .gone }
                if Date().timeIntervalSince(began) >= openLimit { return .noWindow }
                try? await Task.sleep(for: .seconds(interval))
            }
            let playing = await gameRuns()
            if asks == 0, onlyWindow, !playing, await isInFront() { return .shown }
            if await stopped() { return .stopped }
            // Bringing it forward took a moment. A request to a Steam that went away meanwhile would start one.
            guard await state() == .open else { continue }
            if asks == 0 { firstAsk = Date() }
            asks += 1
            let answered = await ask(asks)
            if await stopped() { return .stopped }
            guard answered else { return .noAnswer }
            if playing { return .shown }
            let asked = Date()
            while await !isOnScreen(), Date().timeIntervalSince(asked) < askAgainAfter {
                try? await Task.sleep(for: .seconds(interval))
                if await stopped() { return .stopped }
            }
            if await gameRuns() { return .shown }
            switch await bring() {
            case .keptBehind: return .shown   // it has a window, only not in front
            case .came: if await comesOnScreen() { return .shown }
            case .noWindow: break
            }
        }
        if await state() == .off { return .gone }
        return await heard(firstAsk) ? .noWindow : .noAnswer
    }

    /// Also for a window on another Space, or one that macOS hid.
    private func isInFront() async -> Bool {
        if await isOnScreen() { _ = await bring(); return true }
        guard await bring() == .came else { return false }
        return await comesOnScreen()
    }

    private func comesOnScreen() async -> Bool {
        let from = Date()
        while await !isOnScreen() {
            guard Date().timeIntervalSince(from) < settle else { return false }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return true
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
        isLoggedOn(steamRoot: steamRoot, since: since) || SteamParentalLog.lock(steamRoot: steamRoot, since: since) != nil
    }
}
