import AppKit
import Foundation

/// Lets the game that Play started come to the front, once. macOS 14 and later refuse a program that takes the front by itself
/// unless the app in front agrees. While Lantern is that app nobody else can agree, and Counter-Strike 2 hid its full-screen window (2026-12-29).
struct GameFront: Sendable {
    /// Whose app is in front. No name of another app leaves this.
    enum Holder: Equatable, Sendable { case lantern, steam, game, other, nobody }
    enum Result: Equatable, Sendable {
        case came, keptBehind(Holder), playerElsewhere
        /// It ended before it could come.
        case ended

        var logged: String {
            switch self {
            case .came: "ok"
            case .keptBehind(.steam): "macOS kept Steam in front"
            case .keptBehind: "macOS kept Lantern in front"
            case .playerElsewhere: "the player was elsewhere"
            case .ended: "it ended first"
            }
        }
    }

    /// Stop, Stop Game or a new Play.
    var stopped: @Sendable () async -> Bool
    /// Every program of Lantern's engines right now. Goes through the process table, so only once a second.
    var programs: @Sendable () async -> Set<pid_t>
    /// The game's one among them that is an app for macOS: Wine makes it one when it shows its first window.
    var app: @Sendable (Set<pid_t>) async -> pid_t?
    var holder: @Sendable () async -> Holder
    /// Whether Steam is in front because this Play put it there. Otherwise the player did.
    var steamMayGive: @Sendable () async -> Bool
    var bring: @Sendable (pid_t) async -> Void
    /// Returns when that program is over. Costs nothing meanwhile.
    var ended: @Sendable (pid_t) async -> Void
    var tell: @Sendable (pid_t, Result, _ took: TimeInterval) async -> Void
    /// As long as Lantern looks more often for the window.
    var limit = PlayWatch.slowAfter
    var patience: TimeInterval = 3
    var interval: TimeInterval = 0.25
    var programsEvery: TimeInterval = 1

    func run() async {
        let until = Date().addingTimeInterval(limit)
        var known: Set<pid_t> = [], looked = Date.distantPast
        while Date() < until, await !stopped() {
            if Date().timeIntervalSince(looked) >= programsEvery { known = await programs(); looked = Date() }
            guard let app = await app(known) else { try? await Task.sleep(for: .seconds(interval)); continue }
            let from = Date()
            guard let result = await handOver(to: app) else { return }
            await tell(app, result, Date().timeIntervalSince(from))
            // Its one turn is over, however it went. Only a program that takes its place gets another: a launcher's game, or Deadlock's second start.
            await ended(app)
            (known, looked) = ([], .distantPast)
        }
    }

    /// Nil when it was stopped. Looks who is in front before every try, so a player who went elsewhere is never pulled back.
    private func handOver(to app: pid_t) async -> Result? {
        let from = Date()
        while true {
            guard await !stopped() else { return nil }
            guard await self.app([app]) != nil else { return .ended }
            let holder = await holder(), isLate = Date().timeIntervalSince(from) >= patience
            switch holder {
            case .game: return .came
            case .other: return .playerElsewhere
            case .steam: guard await steamMayGive() else { return .playerElsewhere }
            case .nobody: if isLate { return .playerElsewhere }
            case .lantern: break
            }
            if isLate { return .keptBehind(holder) }
            if holder != .nobody { await bring(app) }
            try? await Task.sleep(for: .seconds(interval))
        }
    }
}

extension GameFront {
    /// Asks macOS first, which is quick, and reads a command line only of the few that are apps.
    static func app(of programs: Set<pid_t>, folder: String, in windows: WindowsEnvironment) -> pid_t? {
        programs.first { NSRunningApplication(processIdentifier: $0)?.activationPolicy == .regular && windows.isProcess($0, ofGameFolder: folder) }
    }

    @MainActor static func holder(folder: String, in windows: WindowsEnvironment) -> Holder {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return .nobody }
        if pid == getpid() { return .lantern }
        if windows.isProcess(pid, ofGameFolder: folder) { return .game }
        guard let arguments = windows.arguments(of: pid) else { return .other }
        let program = WindowsEnvironment.Running(pid: pid, arguments: arguments)
        return program.isSteam || program.isSteamBrowser ? .steam : .other
    }

    /// The front app agrees, then the game is asked to come. The same two steps bring Steam forward.
    @MainActor static func bring(_ pid: pid_t) {
        guard let app = NSRunningApplication(processIdentifier: pid) else { return }
        NSApplication.shared.yieldActivation(to: app)
        app.activate()
    }

    /// The kernel says when it is over, so nothing is looked at while the game runs. Cancelling ends the wait.
    static func end(of pid: pid_t) async {
        let over = AsyncStream<Void> { stream in
            let source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .global(qos: .userInitiated))
            source.setEventHandler { stream.finish() }
            stream.onTermination = { _ in source.cancel() }
            source.resume()
            if kill(pid, 0) != 0 { stream.finish() }   // it was over already
        }
        for await _ in over {}
    }
}
