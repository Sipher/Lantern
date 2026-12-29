import Foundation
import HighballKit

extension LiveBackend {
    // MARK: What is really going on after Play

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    func watchLaunch(appID: Int, title: String) {
        endHandover()
        launchWatch = PlayWatch(appID: appID, title: title, began: now, act: RunLog.action)
        change { $0.launch = GameLaunch(appID: appID, title: title, stage: .preparing) }
    }
    func forgetLaunch() { endHandover(); launchWatch = nil; change { $0.launch = nil } }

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
        log.write(isBad ? .warn : .info, .game(watch.appID), "play.stage", ["stage": stage.word, "was": before.word, "after": LogFormat.seconds(now - watch.began), "reason": isBad ? stage.reason : nil,
                  "on_screen": stage == .running && watch.windowIsHidden ? false : nil], act: watch.act)
        if stage == .opening { handOver(watch) }
        if isBad, let reason = stage.reason, snapshot.problem != reason { report(problem: reason) }
    }

    /// Steam's folder name for the game that is being watched.
    var watchedFolder: String? {
        launchWatch.flatMap { watch in installedGames.first { $0.appid == watch.appID }?.installdir.lowercased() }.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// What one look saw of it. Nil when that look was about an earlier launch, or while Stop Game is closing it.
    func seen(_ look: WindowsEnvironment.Activity, window: GameWindow.State, folder: String?, began: TimeInterval?, games: [GameInfo]) -> PlayWatch.Seen? {
        guard let launchWatch, launchWatch.began == began, !closingGames.contains(launchWatch.appID) else { return nil }
        return .init(steam: look.steamRunning || operation != nil,   // while Lantern works on it, that work decides
                     updating: games.contains { $0.appID == launchWatch.appID && $0.status.isInstalling },
                     process: folder.map(look.gameFolders.contains) ?? false, window: window == .shown, hidden: window == .hidden)
    }

    // MARK: Its turn in front

    func endHandover() { handover?.cancel(); handover = nil }

    /// Watches for the game's first window and lets it come to the front, by the rules in `GameFront`. One at a time.
    private func handOver(_ watch: PlayWatch) {
        guard handover == nil, let folder = watchedFolder else { return }
        let (windows, log, stops, engines) = (self.windows, self.log, stopCount, paths.engines)
        let front = GameFront(
            stopped: { [weak self] in
                guard !Task.isCancelled, let self else { return true }
                return await self.stopCount != stops
            },
            programs: { await offload(qos: .userInitiated) { Set(WindowsEnvironment.engineProcesses(under: engines)) } },
            app: { programs in await offload(qos: .userInitiated) { GameFront.app(of: programs, folder: folder, in: windows) } },
            holder: { await GameFront.holder(folder: folder, in: windows) },
            steamMayGive: { [weak self] in await self?.steamCameForPlay == true },
            bring: { await GameFront.bring($0) },
            ended: { await GameFront.end(of: $0) },
            tell: { pid, result, took in
                let after = ProcessInfo.processInfo.systemUptime - watch.began
                if result == .came { try? await Task.sleep(for: .seconds(1)) }   // a game that hid its window may need a moment to show it
                let shown = await offload { GameWindow.isShown(of: [pid]) }
                var isKept = false
                if case .keptBehind = result { isKept = true }
                log.write(isKept ? .warn : .info, .game(watch.appID), "play.front", ["result": result.logged, "pid": Int(pid), "took": LogFormat.seconds(took), "after": LogFormat.seconds(after), "on_screen": shown], act: watch.act)
            })
        handover = Task.detached(priority: .userInitiated) { [weak self] in
            await front.run()
            if !Task.isCancelled { await self?.handoverIsOver() }   // a cancelled one was replaced or forgotten already
        }
    }
    private func handoverIsOver() { handover = nil }

    /// For a player who has to do something in Steam's window. Unlike Open Steam it leaves the wait for the game alone.
    public func showSteam() async {
        await log.asAction {
            guard let stage = launchWatch?.stage, stage.needsSteamWindow, let r = try? await ready() else { return }
            await refresh()
            guard watchedGameFolders.isEmpty else { return }
            steamCameForPlay = true
            _ = await viewSteam([], ready: r, opensNow: steamState != .open, stops: stopCount) { await self.launchWatch?.stage.needsSteamWindow == true }
        }
    }
}
