import Foundation
import HighballKit

extension LiveBackend {
    // MARK: Steam's window

    public func openSteam() async { await steamWindow([]) }

    public func install(appID: Int) async { await steamWindow(["steam://install/\(appID)"]) }

    /// Looks at Steam as it is now, not as the button said. A Steam that runs or is opening is never started again: its window
    /// comes to the front (`viewSteam`). One that doesn't is started, in game mode when somebody is signed in (`SteamWindowStart`).
    /// `windowMode` is the way out when its window hangs in game mode: Wine fixes the sync mode when its server starts, so that needs a new server.
    /// True when Steam's window was seen, so nobody needs to ask for it again.
    @discardableResult
    func steamWindow(_ request: [String]) async -> Bool { await log.asAction { await openWindow(request) } }

    @discardableResult
    func openWindow(_ request: [String], windowMode: Bool = false) async -> Bool {
        guard begin("opening Steam", .steam) else { return false }
        defer { end() }
        steamCameForPlay = false   // the player wants to see it
        let span = log.span(.steam, "open", ["request": request.isEmpty ? "window" : request.joined(separator: " ")])
        var result = "stopped"
        defer { span.end(result) }
        let stops = stopCount
        do {
            var r = try await ready()
            let log = self.log, steamRoot = r.bottle.steamFolder
            let ran = snapshot.steamRunning
            await refresh()
            let signedIn = await offload { Self.isSignedIn(steamRoot: steamRoot) }
            log.info(.steam, "open.found", ["steam": "\(steamState)", "ran_before": ran, "signed_in": signedIn, "game_running": !watchedGameFolders.isEmpty])
            // Also a Steam that just went away: it may be restarting itself.
            if ran || steamState != .off {
                let viewed = await viewSteam(request, ready: r, opensNow: steamState != .open, stops: stops)
                if viewed != .gone { result = viewed.logged; return viewed == .shown }
            }
            guard stops == stopCount else { return false }
            guard watchedGameFolders.isEmpty else { throw LanternError("Quit your game first. Then open Steam again.") }
            log.info(.steam, "open.choice", ["what": "start Steam", "reason": "it does not run"])
            await BottleStore.preflight(runner: r.runner(paths), bottle: r.bottle) { log.warn(.steam, "windows.repair", ["text": $0]) }
            r = try await syncRetina(r)
            let runner = r.runner(paths)
            // Both, so that whatever happened meanwhile only one Steam is left: the one that starts now.
            await endLastLaunch(why: "Steam starts with a fresh server")
            try await Task.sleep(for: .seconds(1))
            guard stops == stopCount else { return false }

            var pin = r.bottle.settings.pins.first { $0.path == WindowsEnvironment.steamPath }
                ?? Pin(name: "Steam", path: WindowsEnvironment.steamPath)
            // Steam unpacks its own client on the first start, 15 to 25 minutes that look like a stall.
            let firstStart = !SteamState.isUnpacked(steamRoot)
            let opening = SteamWindowStart.opening(request, signedIn: signedIn, unpacked: !firstStart, windowMode: windowMode)
            pin.arguments += opening.arguments.filter { !pin.arguments.contains($0) }
            let start = try SteamWindowStart.make(signedIn: signedIn, windowMode: windowMode, settings: snapshot.settings, bottle: r.bottle, engine: r.engine, newer: r.newer)
            pin.renderer = start.renderer
            let started = pin, extra = start.environment
            log.info(.steam, "open.mode", ["game_mode": start.gameMode, "dxmt": start.dxmt, "reason": start.reason])
            log.info(.steam, "open.how", ["silent": !opening.afterwards.isEmpty, "reason": opening.reason])
            let outcome = launch(.steam) {
                let ended = try await runner.startResumingKnownSteamCrash(pin: started, extraEnvironment: extra, onOutput: $0)
                return (ended.result, ended.resumed)
            }
            log.info(.steam, "launch.start", ["program": "steam.exe", "graphics": pin.renderer?.rawValue ?? "default", "sync": SyncMode(environment: extra).rawValue, "first_start": firstStart,
                                              "env": LogRedactor.environment(extra), "wait_limit": firstStart ? "45min" : "10min"])
            // Until its launcher is over, a Steam that isn't there yet is on its way.
            let shown = await askForWindow(opening.afterwards, ready: r, opensNow: true, stops: stops, state: { $0 == .off && !outcome.isOver ? .opening : $0 })
            result = shown.logged
            switch shown {
            case .shown: return true
            case .stopped: return false
            case .noAnswer: report(problem: Messages.steamSilent); return false
            case .noWindow where snapshot.steamRunning: report(problem: Messages.steamHidden); return false
            case .gone, .noWindow: throw LanternError(Messages.steamNotStarted)
            }
        } catch { result = "failed"; fail(error, "open"); return false }
    }

    /// The window of a Steam that runs or is opening, in front. Starts no Steam. `.gone` when there is none to show.
    func viewSteam(_ request: [String], ready r: Ready, opensNow: Bool, stops: Int, while wanted: @escaping @Sendable () async -> Bool = { true }) async -> SteamWindowAsk.Result {
        guard !isViewingSteam else { return .stopped }
        isViewingSteam = true
        defer { isViewingSteam = false }
        log.info(.steam, "open.choice", ["what": "view the running Steam", "opens_now": opensNow])
        let result = await askForWindow(request, ready: r, opensNow: opensNow, stops: stops, while: wanted)
        switch result {
        case .shown, .stopped, .gone: break
        case .noAnswer: report(problem: Messages.steamSilent)
        case .noWindow: report(problem: Messages.steamHidden)
        }
        return result
    }

    /// `opensNow`: its first requests may be lost, and it may restart itself.
    private func askForWindow(_ request: [String], ready r: Ready, opensNow: Bool, stops: Int, while wanted: @escaping @Sendable () async -> Bool = { true },
                              state: @escaping @Sendable (SteamState) -> SteamState = { $0 }) async -> SteamWindowAsk.Result {
        let (windows, log, runner, steamRoot) = (self.windows, self.log, r.runner(paths), r.bottle.steamFolder)
        let asked = request.isEmpty ? ["steam://open/main"] : request
        var ask = SteamWindowAsk(
            onlyWindow: request.isEmpty,
            stopped: {
                if await self.stopCount != stops { return true }
                guard await wanted() else { return true }
                // The regular look restarts one that hangs, and does so only when nothing else goes on.
                return await offload { !Self.isSignedIn(steamRoot: steamRoot) && SteamFirstStart.isHung(steamRoot: steamRoot) }
            },
            state: { await self.refresh(); return state(await self.steamState) },
            gameRuns: { await self.refresh(); return await !self.watchedGameFolders.isEmpty },
            isOnScreen: { GameWindow.isShown(of: await Self.steamWindowPrograms(windows)) },
            ask: { number in
                let began = await self.steamOpened
                log.info(.steam, "open.ask", ["number": number, "signed_in": await offload { began.map { SteamConnectionLog.isReady(steamRoot: steamRoot, since: $0) } },
                                              "after": began.map { LogFormat.seconds(Date().timeIntervalSince($0)) }])
                return await self.forward(asked, to: runner)
            },
            bring: { await Self.bringSteamForward(windows, log: log, event: "open.front") },
            heard: { since in
                let noted = await offload { SteamConsole.noted(asked[0], steamRoot: steamRoot, since: since) }
                log.info(.steam, "open.heard", ["steam_noted_the_request": noted])
                return noted
            })
        ask.openLimit = await offload { SteamState.isUnpacked(steamRoot) } ? SteamState.updateLimit : SteamState.unpackLimit
        if opensNow { ask.settle = 10 } else { (ask.mostAsks, ask.looksUntilGone) = (1, 5) }
        return await ask.run()
    }

    /// Play needs a Steam that can take requests, or none. One that is opening, or restarting itself, would become two.
    func waitWhileSteamOpens(stops: Int) async throws {
        var opens = snapshot.steamRunning, gone = 0
        await refresh()
        while stops == stopCount, steamState != .open {
            if steamState == .opening { (opens, gone) = (true, 0); enter(.steamStarts(again: false)) } else { gone += 1 }
            guard opens, gone < 5 else { return }
            try await Task.sleep(for: .seconds(1))
            await refresh()
        }
    }

    /// Hands a request to the running Steam. The messenger normally exits at once; it gets 45 seconds.
    @discardableResult
    func forward(_ arguments: [String], to runner: WineRunner) async -> Bool {
        let outcome = LaunchOutcome(), log = self.log, act = RunLog.action, area = self.area
        let span = log.span(area, "request", ["text": arguments.joined(separator: " ")])
        let messenger = Task.detached {
            do {
                if let ended = try await runner.forwardToRunningSteam(arguments) { Self.launchEnded(ended, .steam, act, log) }
                else { log.write(.warn, area, "request.nobody", ["reason": "Steam was gone"], act: act) }
            } catch { log.write(.warn, area, "request.failed", ["error": LogError.describe(error)], act: act) }
            outcome.end()
        }
        for _ in 0..<90 where !outcome.isOver { try? await Task.sleep(for: .milliseconds(500)) }
        span.end(outcome.isOver ? "ok" : "gave up after 45 s")
        guard outcome.isOver else { messenger.cancel(); return false }
        return true
    }

    public func restartSteamWindow() async {
        await log.asAction {
            guard begin("restarting Steam", .steam) else { return }
            let span = log.span(.steam, "restart", ["reason": "the player asked for it", "downloads": downloading])
            await refresh()
            guard watchedGameFolders.isEmpty else {
                span.end("refused", reason: "a game is running")
                end()
                return report(problem: "Quit your game first. Then restart Steam.")
            }
            do {
                let r = try await ready()
                // Asks Steam to close first, so it can put its downloads away properly.
                try await r.runner(paths).stopSteam()
                await windows.stop(engine: r.engine, log: log, why: "Steam window restart")
                await refresh()
                span.end("closed")
            } catch { span.end("failed"); fail(error, "restart"); return end() }
            end()
            await openWindow([], windowMode: true)
        }
    }

    /// Titles of the games Steam is fetching right now.
    var downloading: [String] { snapshot.games.filter(\.status.isInstalling).map(\.title) }

    /// Whether somebody signed in to this Steam: that the file exists, never what it says.
    static func isSignedIn(steamRoot: URL) -> Bool { FileManager.default.fileExists(atPath: steamRoot.appending(path: "config/loginusers.vdf").path) }

    /// Steam's very first start can lock up right after it updates itself. Starting it again fixes it.
    func restartSteamIfFirstStartHung() async {
        let windows = self.windows
        let found = await offload { () -> (signedIn: Bool, hung: Bool)? in
            guard let bottle = windows.bottle(), let root = SteamLibrary.steamRoot(of: bottle) else { return nil }
            // It can only hang before the first sign-in. Afterwards Steam's logs, which only grow, needn't be read at every look.
            if Self.isSignedIn(steamRoot: root) { return (true, false) }
            return (false, SteamFirstStart.isHung(steamRoot: root))
        }
        guard let found else { return }
        if found.signedIn { firstStartSettled = true; return }
        guard found.hung, operation == nil else { return }
        firstStartSettled = true
        await log.asAction {
            log.warn(.steam, "first_start.hung", ["what": "restarting Steam once", "reason": "it never connected after unpacking itself"])
            await stopProcesses(why: "Steam's first start hung")
            await refresh()
            await openWindow([])
        }
    }
}

private extension SteamWindowAsk.Result {
    var logged: String {
        switch self { case .shown: "ok"; case .stopped: "stopped"; case .gone: "Steam is gone"; case .noAnswer: "no answer"; case .noWindow: "no window" }
    }
}
