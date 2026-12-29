import Foundation
import HighballKit

extension LiveBackend {
    // MARK: Play

    public func play(appID: Int) async { await log.asAction { await startGame(appID) } }

    /// `byItself`: the one start after Family View was unlocked. It uses the Steam that runs or does nothing.
    func startGame(_ appID: Int, byItself: Bool = false) async {
        let here = LogArea.game(appID)
        let title = snapshot.games.first { $0.appID == appID }?.title ?? "the game"
        guard begin("starting \(title)", here) else { return }
        defer { end() }
        watchLaunch(appID: appID, title: title)
        if !byItself { steamCameForPlay = false }
        let s = snapshot.settings
        let span = log.span(here, "play", ["title": title, "by_itself": byItself ? true : nil, "graphics_setting": s.graphics.rawValue, "fps_cap": s.fpsCap ?? 0, "retina": s.retina, "hud": s.showPerformanceHUD, "record_frame_times": s.recordFrameTimes ? true : nil])
        var result = "stopped"
        defer { span.end(result) }
        let stops = stopCount
        do {
            var r = try await ready()
            await loadDatabase()
            let entry = database?[appID]
            if entry?.isBlocked == true { throw LanternError(GameRules.advice(appID: appID, entry: entry, supported: true)) }
            let (windows, log, bottle) = (self.windows, self.log, r.bottle)
            let (game, activity, signedIn) = await offload { () -> (SteamGame?, WindowsEnvironment.Activity, Bool) in
                return (SteamLibrary.games(in: bottle).first { $0.appid == appID }, windows.activity(),
                        Self.isSignedIn(steamRoot: bottle.steamFolder))
            }
            log.info(here, "play.found", ["engine": r.engine.id, "signed_in": signedIn, "installed": game?.isInstalled ?? false, "in_database": entry != nil,
                                          "steam_running": activity.steamRunning, "games_running": activity.gameFolders.count])
            guard signedIn else { throw LanternError(Messages.signIn) }
            guard let game, game.isInstalled else { throw LanternError("\(title) isn't installed yet. Install it first.") }
            guard activity.gameFolders.isEmpty else {
                await refresh()   // a game that runs didn't fail to start
                throw LanternError(activity.gameFolders.contains(game.installdir.lowercased()) ? "\(game.name) is already running." : Messages.anotherGame)
            }

            await BottleStore.preflight(runner: r.runner(paths), bottle: r.bottle) { log.warn(here, "windows.repair", ["text": $0]) }
            r = try await applyRecipe(for: entry, to: r)
            r = try await syncRetina(r)
            if let folder = game.installFolder { _ = await offload { AppleDouble.cleanGameFolder(folder) } }

            let plan = try LaunchPlan.make(appID: appID, title: game.name, entry: entry, settings: snapshot.settings, bottle: r.bottle, engine: r.engine, newer: r.newer)
            log.info(here, "play.plan", ["graphics": plan.graphics, "dxmt": plan.dxmt, "reason": plan.graphicsReason, "sync": r.bottle.settings.sync.rawValue,
                                         "game_args": entry?.effectiveLaunchArgs() ?? [], "env": LogRedactor.environment(plan.environment)])
            let runner = r.runner(paths)
            try await waitWhileSteamOpens(stops: stops)
            guard stops == stopCount else { return }
            // A Steam in the wrong mode is about to be replaced. Never quietly while it downloads.
            let wanted = plan.environment, custom = r.bottle.settings.customEnvironmentKeys + Array(plan.launchEnvironment.keys)
            let (live, why) = await offload {
                let live = runner.runningSteamEnvironment()
                return (live != nil, live.flatMap { SteamRestart.reason(live: $0, wanted: wanted, wantedRenderer: plan.graphics, custom: custom) })
            }
            // A new Steam would lock Family View again, so that is for the player to decide.
            if byItself, !live || why != nil {
                log.info(here, "family_view.not_started", ["reason": why ?? "Steam is gone"])
                throw LanternError("Family View is unlocked, but Steam has to restart before \(game.name). Press Play to go on; you enter your PIN once more.")
            }
            if let why {
                log.info(here, "steam.restart", ["reason": why, "downloads": downloading])
                enter(.steamStarts(again: true))
                if let text = Messages.restarting(toPlay: game.name, downloads: downloading) { report(problem: [snapshot.problem, text].compactMap { $0 }.joined(separator: " ")) }
            }
            switch try await runner.restartSteamIfMismatched(renderer: plan.renderer, extraEnvironment: plan.launchEnvironment) {
            case let .kept(why, live):
                log.warn(here, "steam.kept", ["reason": why, "runs_with": live])
                throw LanternError(Messages.anotherGame)
            case let .restarted(why): log.info(here, "steam.restarted", ["reason": why])
            case .noClient: log.info(here, "steam.none", ["what": "this launch starts it"])
            case .serves: log.info(here, "steam.reused", ["reason": "it runs with what this game needs"])
            }
            // Steam is gone, and its old launch must not bring it back beside the new one.
            if await steams().isEmpty, let old = steamProcess { old.cancel(); _ = await Self.isOver(old) }
            guard stops == stopCount else { return }
            try await ensureGameServer(runner, engine: r.engine)
            guard stops == stopCount else { return }
            await checkGameFiles(of: game, graphics: plan.graphics)

            // Steam first, then its lock, then the game: a locked Steam refuses every game.
            var steamReady = true
            if !byItself {
                switch try await unlockBeforePlay(game, plan: plan, ready: r, stops: stops) {
                case .goOn: break
                case .goOnUnready: steamReady = false
                case .stopped: return
                case .waitsForPlayer: result = "waiting for the player to unlock Family View"; return
                }
            }
            guard stops == stopCount else { return }

            log.info(here, "launch.start", ["program": "steam.exe", "app": appID, "before_launch": LogFormat.seconds(span.elapsed)])
            // Remembers where Steam's log ends now, so only this launch's lines count.
            let steamRoot = URL(fileURLWithPath: plan.program).deletingLastPathComponent()
            let (console, parental) = await offload { (SteamConsole(steamRoot: steamRoot), SteamParentalLog(steamRoot: steamRoot)) }
            guard stops == stopCount else { return }
            nameNextPrograms(game.name, appID: appID, steamReady: steamReady, engineID: r.engine.id)
            let began = Date()
            enter(.asked)
            let outcome = launch(here) {
                (try await runner.start(URL(fileURLWithPath: plan.program), arguments: plan.arguments, renderer: plan.renderer, extraEnvironment: plan.launchEnvironment, onOutput: $0), false)
            }
            result = try await waitForGame(game, ready: r, began: began, outcome: outcome, stops: stops, console: console, parental: byItself ? nil : parental,
                                           again: steamReady ? nil : plan.arguments)
        } catch {
            result = "failed"; fail(error, "play")
            if Messages.isCancellation(error) { forgetLaunch() } else { enter(.failed(Messages.friendly(error))) }
        }
    }

    /// Corrects the known settings that crash a game here. Trouble with it never stops the launch.
    private func checkGameFiles(of game: SteamGame, graphics: String) async {
        guard let folder = game.installFolder else { return }
        for rule in GameFileRule.all where rule.appID == game.appid && rule.graphics.contains(graphics) {
            let windows = self.windows, name = game.installdir.lowercased()
            let outcome = await offload { windows.activity().gameFolders.contains(name) ? GameFileRule.Outcome.failed("the game is running") : rule.apply(in: folder) }
            switch outcome {
            case .fine: log.info(area, "game_file.fine", ["file": rule.path, "key": rule.key])
            case .missing: log.info(area, "game_file.missing", ["file": rule.path])
            case let .changed(first):
                log.info(area, "game_file.changed", ["file": rule.path, "key": rule.key, "from": rule.bad, "to": rule.good, "backup": rule.path + GameFileRule.backupSuffix, "told": first])
                if first { report(problem: rule.told) }
            case let .failed(why): log.warn(area, "game_file.failed", ["file": rule.path, "reason": why])
            }
        }
    }

    /// Games need a server running msync. One left by Steam's window runs without it, and a game that
    /// joins it silently loses a good part of its frame rate, so an idle one is stopped first.
    private func ensureGameServer(_ runner: WineRunner, engine: InstalledEngine) async throws {
        let prefix = windows.url, wanted = runner.bottle.settings.sync
        let live = await offload { WindowsEnvironment.mayHaveProcesses(prefix: prefix) ? ProcessTable.liveServerSync(forPrefix: prefix) : nil }
        guard Self.needsNewServer(live: live, wanted: wanted) else { return }
        log.info(area, "server.replace", ["reason": "the running Wine server has another sync mode", "wanted": wanted.rawValue])
        for _ in 0..<30 {   // Steam's helpers outlive the client by a moment
            if await offload({ ProcessTable.isIdle(prefix: prefix) }) { break }
            try await Task.sleep(for: .milliseconds(500))
        }
        guard await offload({ ProcessTable.isIdle(prefix: prefix) }) else {
            throw LanternError("Another Windows program is still open. Press Stop, then press Play again.")
        }
        await windows.stop(engine: engine, log: log, why: "games need another sync mode")
        try await Task.sleep(for: .seconds(1))
    }

    /// A server that already runs the wanted mode, or none at all, is left alone.
    static func needsNewServer(live: SyncMode?, wanted: SyncMode) -> Bool { live.map { $0 != wanted } ?? false }

    /// Returns how it ended, for the log. With `parental`, a game refused over Family View starts again once it is unlocked.
    /// `again`: the request for a Steam that wasn't ready when it came. It may be lost, so it is sent once more if Steam never mentions the game.
    private func waitForGame(_ game: SteamGame, ready r: Ready, began: Date, outcome: LaunchOutcome, stops: Int, console: SteamConsole,
                             parental: SteamParentalLog?, again: [String]?) async throws -> String {
        let root = r.bottle.steamFolder
        func showSteam() async { steamCameForPlay = true; await forward(["steam://open/main"], to: r.runner(paths)) }
        var told = false, asks: String?, gone = 0, again = again
        let deadline = began.addingTimeInterval(PlayWatch.steamLimit)
        var ticker = WaitTicker()
        while Date() < deadline {
            try await Task.sleep(for: .seconds(2))
            guard stops == stopCount else { return "stopped" }
            await refresh()
            if isRunning(game.appid) { return "its process runs" }   // the regular look watches for its window
            if ticker.isDue() {
                log.info(area, "play.wait", ["elapsed": LogFormat.seconds(ticker.elapsed), "limit": "6min", "steam_running": snapshot.steamRunning, "launcher_over": outcome.isOver])
            }
            await offload { console.read() }
            if let request = again, Date().timeIntervalSince(began) > 30, snapshot.steamRunning {
                again = nil
                if !console.hasHeard(of: game.appid) {
                    log.info(area, "play.ask_again", ["reason": "Steam wasn't ready and never mentioned the game"])
                    await forward(request, to: r.runner(paths))
                    continue
                }
            }
            if let refusal = console.refusal(of: game.appid, since: began) {
                let hint = await offload { SteamParentalLog.isUsed(steamRoot: root) }
                log.warn(area, "steam.refused", ["code": refusal.code, "after": LogFormat.seconds(ticker.elapsed), "family_view_hint": hint,
                                                 "what": "keep this Steam and show its window"])
                let refusedClients = refusal.isProbablyFamilyView ? await offload { [windows] in Self.clients(windows.look().running, server: ProcessTable.liveServer(forPrefix: windows.url)) } : []
                guard stops == stopCount else { return "stopped" }
                if refusal.isProbablyFamilyView, hint, let parental, !refusedClients.isEmpty {
                    var wait = FamilyViewWait(appID: game.appid, title: game.name, clients: refusedClients, refusedAt: refusal.at, parental: parental, console: console)
                    let mayEnter = await mayEnterPIN(clients: refusedClients)
                    guard stops == stopCount else { return "stopped" }
                    if mayEnter {
                        wait.text = FamilyViewWait.entering
                        waitForFamilyView(wait)
                        await showSteam()
                        await enterPIN(for: wait, steamRoot: root, ready: r, stops: stops)
                        return "refused by Steam, \(refusal.code)"
                    }
                    waitForFamilyView(wait)
                } else {
                    let message = refusal.message(game: game.name, familyViewHint: hint)
                    report(problem: message); enter(.failed(message))
                }
                await showSteam()
                return "refused by Steam, \(refusal.code)"
            }
            let waiting = console.pending().flatMap { $0.appID == game.appid && $0.since >= began.addingTimeInterval(-1) ? $0 : nil }
            asks = waiting.map { SteamGameAction.message(for: $0, name: game.name) }
            enter(asks.map { .steamAsks($0) } ?? .asked)
            if !told, let asks {
                told = true
                log.info(area, "steam.asks", ["reason": "Steam waits for an answer in its own window"])
                report(problem: asks)
                await showSteam()
            }
            gone = outcome.isOver && !snapshot.steamRunning ? gone + 1 : 0
            if gone >= 10 {
                throw LanternError("\(game.name) didn't start. Press Play to try again. The logs folder has the details.")
            }
        }
        // Not a failure: it may still come, and the regular look goes on watching for it.
        if let asks { enter(.notYet(asks)); return "waiting for the player in Steam" }
        await refresh()
        return "no process of it after 6 minutes"
    }

    /// The Steam that refused, by its processes. If none can be told apart, the Windows server stands in: it goes when Steam is
    /// stopped, and without anything here the game would not start by itself after the PIN (2026-12-26, 16:43:55).
    static func clients(_ running: [WindowsEnvironment.Running], server: pid_t?) -> Set<pid_t> {
        let steam = Set(running.filter(\.isSteam).map(\.pid))
        return steam.isEmpty ? Set([server].compactMap { $0 }) : steam
    }

    /// Applies the game's quick settings from the database once. Ones that need more than this
    /// engine or a long installer are skipped, and the game's rating already says so.
    private func applyRecipe(for entry: GameDBEntry?, to r: Ready) async throws -> Ready {
        guard let entry, let recipe = ResourceLocator.recipe(entry.id, in: resources), recipe.kind == .game, !recipe.isOptIn,
              GameRules.recipeFits(recipe, engineID: r.engine.id) else {
            log.info(area, "recipe.skipped", ["reason": entry == nil ? "the game is not in the database" : "it has none that Play may apply"])
            return r
        }
        if r.bottle.settings.recipes.contains(recipe.id),
           recipe.artifactsPresent(driveC: r.bottle.driveC, steamGames: SteamLibrary.games(in: r.bottle)) {
            log.info(area, "recipe.skipped", ["id": recipe.id, "reason": "already applied"])
            return r
        }
        let span = log.span(area, "recipe", ["id": recipe.id, "steps": recipe.steps.count])
        var runner = RecipeRunner(paths: paths, engine: r.engine, bottle: r.bottle)
        let log = self.log, area = self.area, act = RunLog.action
        do {
            _ = try await runner.apply(recipe, resolve: nil) { if $0.hasPrefix("[") { log.write(.info, area, "recipe", ["text": $0], act: act) } }
            span.end("ok")
        } catch { span.end("failed", reason: LogError.describe(error)); throw error }
        // The recipe may move the shared defaults; the player's settings go back on top.
        var fresh = try Bottle.load(r.bottle.url)
        snapshot.settings.apply(to: &fresh.settings)
        try fresh.save()
        return Ready(engine: r.engine, bottle: fresh, newer: r.newer)
    }
}
