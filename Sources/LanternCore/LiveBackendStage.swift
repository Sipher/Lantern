import Foundation
import HighballKit

extension LiveBackend {
    // MARK: What is really going on after Play

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    func watchLaunch(appID: Int, title: String) {
        launchWatch = PlayWatch(appID: appID, title: title, began: now, act: RunLog.action)
        change { $0.launch = GameLaunch(appID: appID, title: title, stage: .preparing) }
    }
    func forgetLaunch() { launchWatch = nil; change { $0.launch = nil } }

    /// Lantern goes on to its next step. Does nothing once Stop was pressed or the window is there.
    func enter(_ step: PlayWatch.Step) { follow { $0.enter(step, at: now) } }

    /// Changes the watch, shows the stage that follows from it together with `more`, and logs it once.
    func follow(_ edit: (inout PlayWatch) -> Void, and more: (inout BackendSnapshot) -> Void = { _ in }) {
        guard var watch = launchWatch else { return change { more(&$0); $0.launch = nil } }
        let before = watch.stage
        edit(&watch)
        let stage = watch.stage
        launchWatch = stage == .running ? nil : watch   // the look every 10 seconds is enough from here on
        change { s in
            more(&s)
            s.launch = stage == .running ? nil : GameLaunch(appID: watch.appID, title: watch.title, stage: stage)
        }
        guard stage != before else { return }
        let isBad = stage.isOver && stage != .running
        log.write(isBad ? .warn : .info, .game(watch.appID), "play.stage", ["stage": stage.word, "was": before.word, "after": LogFormat.seconds(now - watch.began), "reason": isBad ? stage.reason : nil], act: watch.act)
        if isBad, let reason = stage.reason, snapshot.problem != reason { report(problem: reason) }
    }

    /// Steam's folder name for the game that is being watched.
    var watchedFolder: String? {
        launchWatch.flatMap { watch in installedGames.first { $0.appid == watch.appID }?.installdir.lowercased() }.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// What one look saw of it. Nil when that look was about an earlier launch, or while Stop Game is closing it.
    func seen(_ look: WindowsEnvironment.Activity, window: Bool, folder: String?, began: TimeInterval?, games: [GameInfo]) -> PlayWatch.Seen? {
        guard let launchWatch, launchWatch.began == began, !closingGames.contains(launchWatch.appID) else { return nil }
        return .init(steam: look.steamRunning || operation != nil,   // while Lantern works on it, that work decides
                     updating: games.contains { $0.appID == launchWatch.appID && $0.status.isInstalling },
                     process: folder.map(look.gameFolders.contains) ?? false, window: window)
    }

    /// For a player who has to do something in Steam's window. Unlike Open Steam it leaves the wait for the game alone.
    public func showSteam() async {
        await log.asAction {
            guard let stage = launchWatch?.stage, stage.needsSteamWindow, let r = try? await ready() else { return }
            let windows = self.windows
            guard await offload({ windows.activity().gameFolders.isEmpty }) else { return }
            guard await forward(["steam://open/main"], to: r.runner(paths)) else { return report(problem: Messages.steamSilent) }
            guard await offload({ windows.activity().gameFolders.isEmpty }), launchWatch?.stage.needsSteamWindow == true else { return }
            if await Self.bringSteamForward(windows, log: log) == .noWindow { report(problem: Messages.steamHidden) }
        }
    }
}
