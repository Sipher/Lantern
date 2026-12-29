import Foundation
import HighballKit

extension LiveBackend {
    // MARK: Stop everything

    public func stopEverything() async { await log.asAction { await stopAll() } }

    func stopAll() async {
        let span = log.span(.steam, "stop", ["busy_with": operation ?? "nothing", "steam_running": snapshot.steamRunning, "games": watch.runningGames.values.map(\.title)])
        stopCount += 1
        endFamilyViewWait("Stop pressed")
        forgetLaunch()
        watch.stopping = true
        defer { watch.stopping = false }
        if let setupTask { setupTask.cancel(); _ = await setupTask.value }
        await endLastLaunch(why: "Stop pressed")
        await refresh()
        if snapshot.steamRunning { report(problem: "Some Windows programs didn't stop. Press Stop again.") }
        span.end(snapshot.steamRunning ? "something still runs" : "ok")
    }

    /// Stops what runs, and a launch still on its way, which would start its program after the stop. The kit's launch of
    /// Steam is one for as long as Steam lives: after a known crash it starts Steam a second time by itself.
    func endLastLaunch(why: String) async {
        let launch = steamProcess
        launch?.cancel()
        steamProcess = nil
        await stopProcesses(why: why)
        guard let launch else { return }
        _ = await Self.isOver(launch)
        await stopProcesses(why: "second look: \(why)")
    }

    /// Whether it ended within ten seconds.
    static func isOver(_ launch: Task<Void, Never>) async -> Bool {
        let outcome = LaunchOutcome()
        Task.detached { await launch.value; outcome.end() }
        for _ in 0..<40 where !outcome.isOver { try? await Task.sleep(for: .milliseconds(250)) }
        return outcome.isOver
    }

    func stopProcesses(why: String) async {
        let (windows, paths) = (self.windows, self.paths)
        let engine = await offload { windows.bottle().flatMap { try? EngineStore(paths: paths).engine($0.settings.engineID) } }
        await windows.stop(engine: engine, log: log, why: why)
    }

    // MARK: Stop one game

    public func stopGame(appID: Int) async { await log.asAction { await closeGame(appID) } }

    private func closeGame(_ appID: Int) async {
        let here = LogArea.game(appID), windows = self.windows, paths = self.paths, log = self.log
        guard !closingGames.contains(appID) else { return }
        closingGames.insert(appID)
        if launchWatch == nil || launchWatch?.appID == appID { endHandover() }
        defer { closingGames.remove(appID) }
        let title = snapshot.games.first { $0.appID == appID }?.title ?? "The game"
        let claimed = claim("closing \(title)", here)   // a Play pressed meanwhile waits its turn
        defer { if claimed { end() } }
        let span = log.span(here, "stop_game", ["title": title])
        let (bottle, engine, folder) = await offload { () -> (Bottle?, InstalledEngine?, String?) in
            guard let bottle = windows.bottle() else { return (nil, nil, nil) }
            return (bottle, try? EngineStore(paths: paths).engine(bottle.settings.engineID), SteamLibrary.games(in: bottle).first { $0.appid == appID }?.installdir)
        }
        guard let bottle, let folder, !folder.isEmpty else {
            span.end("refused", reason: "the game is not installed")
            return report(problem: "\(title) isn't installed, so there is nothing to stop.")
        }
        // Marks this end as the player's, so the log doesn't call it a crash.
        watch.stopping = true
        defer { watch.stopping = false }
        let act = RunLog.action
        let result = await GameStop(
            programs: { await offload { windows.programs(ofGameFolder: folder) } },
            ask: { programs in
                let names = await offload { WindowsEnvironment.namesToAsk(programs, running: windows.look().running) }
                log.write(.info, here, "stop_game.ask", ["programs": names, "procs": programs.count], act: act)
                guard let engine, !names.isEmpty else { return }
                let runner = WineRunner(paths: paths, engine: engine, bottle: bottle)
                _ = try? await runner.run(["taskkill"] + names.flatMap { ["/IM", $0] }, label: "taskkill")
            },
            signal: { pid, how in
                let done = await offload { windows.signal(pid, how, ofGameFolder: folder) }
                log.write(.info, here, "stop_game.end_program", ["pid": pid, "how": how == SIGKILL ? "kill" : "end", "sent": done], act: act)
            }).run()
        switch result { case .closed, .ended: forgetLaunch(); case .notRunning, .stillRuns: break }
        await refresh()
        for _ in 0..<12 where isRunning(appID) && !result.leavesPrograms { try? await Task.sleep(for: .milliseconds(250)); await refresh() }
        switch result {
        case .notRunning:
            // Its first moments: Windows has not loaded the program yet, so it can't be told apart or asked.
            let starting = isRunning(appID) || !claimed
            span.end("nothing to stop", reason: starting ? "it is still starting" : nil)
            if starting { report(problem: "\(title) is still starting. Wait a moment, then press Stop again.") }
        case .closed: span.end("closed")
        case let .ended(names): span.end("ended", reason: "it didn't close when asked: \(names.joined(separator: ", "))")
        case let .stillRuns(names):
            span.end("still runs", reason: names.joined(separator: ", "))
            report(problem: "\(title) didn't close. Try again. If it stays open, choose Stop Everything.")
        }
    }

    func isRunning(_ appID: Int) -> Bool { snapshot.games.contains { $0.appID == appID && $0.status == .running } }
}

private extension GameStop.Result {
    var leavesPrograms: Bool { if case .stillRuns = self { true } else { false } }
}
