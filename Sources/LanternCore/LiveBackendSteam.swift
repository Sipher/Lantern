import Foundation
import HighballKit

extension LiveBackend {
    // MARK: Steam's window

    public func openSteam() async { await steamWindow([]) }

    public func install(appID: Int) async { await steamWindow(["steam://install/\(appID)"]) }

    /// A Steam that runs is asked (`SteamWindowChoice`); one that doesn't is started, in game mode when
    /// somebody is signed in (`SteamWindowStart`). `windowMode` is the way out when its window hangs in
    /// game mode: Wine fixes the sync mode when its server starts, so that needs a new server.
    /// True when a new Steam's window was seen, so nobody needs to ask for it again.
    @discardableResult
    func steamWindow(_ request: [String]) async -> Bool { await log.asAction { await openWindow(request) } }

    @discardableResult
    func openWindow(_ request: [String], windowMode: Bool = false) async -> Bool {
        guard begin("opening Steam", .steam) else { return false }
        defer { end() }
        let span = log.span(.steam, "open", ["request": request.isEmpty ? "window" : request.joined(separator: " ")])
        var result = "stopped"
        defer { span.end(result) }
        let stops = stopCount
        do {
            var r = try await ready()
            let log = self.log
            await BottleStore.preflight(runner: r.runner(paths), bottle: r.bottle) { log.warn(.steam, "windows.repair", ["text": $0]) }
            r = try await syncRetina(r)
            let runner = r.runner(paths)
            let windows = self.windows
            let steamRoot = r.bottle.steamFolder
            let (look, live, signedIn) = await offload { (windows.look(), runner.runningSteamEnvironment(), Self.isSignedIn(steamRoot: steamRoot)) }
            let activity = look.activity
            let choice = SteamWindowChoice.make(live: live.map { SyncMode(environment: $0) }, signedIn: signedIn, clients: Set(look.running.filter(\.isSteam).map(\.pid)), refusedClients: refusedClients)
            log.info(.steam, "open.found", ["steam_running": live != nil, "sync": live.map { SyncMode(environment: $0).rawValue }, "signed_in": signedIn, "game_running": !activity.gameFolders.isEmpty])
            if !activity.gameFolders.isEmpty, !choice.keepsClient {
                throw LanternError("Quit your game first. Then open Steam again.")
            }
            if choice.keepsClient {
                log.info(.steam, "open.choice", ["what": "ask the running Steam", "reason": choice.reason])
                let answered = await forward(request.isEmpty ? ["steam://open/main"] : request, to: runner)
                await refresh()
                result = answered || stops != stopCount ? "ok" : "no answer"
                if !answered, stops == stopCount { report(problem: Messages.steamSilent) }
                return false
            }
            log.info(.steam, "open.choice", ["what": "start Steam", "reason": choice.reason])
            if live != nil { try await runner.stopSteam() }
            await windows.stop(engine: r.engine, log: log, why: "Steam starts with a fresh server")
            try await Task.sleep(for: .seconds(1))
            guard stops == stopCount else { return false }

            let steam = r.bottle.driveC.appending(path: WindowsEnvironment.steamPath)
            var pin = r.bottle.settings.pins.first { $0.path == WindowsEnvironment.steamPath }
                ?? Pin(name: "Steam", path: WindowsEnvironment.steamPath)
            // Steam unpacks its own client on the first start, 15 to 25 minutes that look like a stall.
            let client = steam.deletingLastPathComponent().appending(path: "bin/cef")
            let firstStart = !FileManager.default.fileExists(atPath: client.path)
            let opening = SteamWindowStart.opening(request, signedIn: signedIn, unpacked: !firstStart, windowMode: windowMode)
            pin.arguments += opening.arguments.filter { !pin.arguments.contains($0) }
            let start = try SteamWindowStart.make(signedIn: signedIn, windowMode: windowMode, settings: snapshot.settings, bottle: r.bottle, engine: r.engine)
            pin.renderer = start.renderer
            let started = pin, extra = start.environment
            log.info(.steam, "open.mode", ["game_mode": start.gameMode, "reason": start.reason])
            log.info(.steam, "open.how", ["silent": !opening.afterwards.isEmpty, "reason": opening.reason])
            let began = Date()
            let outcome = launch(.steam) {
                let ended = try await runner.startResumingKnownSteamCrash(pin: started, extraEnvironment: extra, onOutput: $0)
                return (ended.result, ended.resumed)
            }
            log.info(.steam, "launch.start", ["program": "steam.exe", "graphics": pin.renderer?.rawValue ?? "default", "sync": SyncMode(environment: extra).rawValue, "first_start": firstStart,
                                              "env": LogRedactor.environment(extra), "wait_limit": firstStart ? "45min" : "3min"])
            if !opening.afterwards.isEmpty {
                let asked = await askForWindow(opening.afterwards, runner: runner, steamRoot: steamRoot, began: began, outcome: outcome, stops: stops)
                switch asked {
                case .shown: result = "ok"; return true
                case .stopped: return false
                case .noAnswer: result = "no answer"; report(problem: Messages.steamSilent); return false
                case .noWindow where snapshot.steamRunning: result = "no window"; report(problem: Messages.steamHidden); return false
                case .notStarted, .noWindow: throw LanternError(Messages.steamNotStarted)
                }
            }
            var ticker = WaitTicker()
            let deadline = Date().addingTimeInterval(firstStart ? 45 * 60 : 180)
            var gone = 0   // Steam restarts itself while it updates, so one look without it means nothing
            while Date() < deadline {
                try await Task.sleep(for: .seconds(firstStart ? 3 : 1))
                guard stops == stopCount else { return false }
                await refresh()
                if snapshot.steamRunning, FileManager.default.fileExists(atPath: client.path) { result = "ok"; return false }
                gone = outcome.isOver && !snapshot.steamRunning ? gone + 1 : 0
                if ticker.isDue() {
                    log.info(.steam, "open.wait", ["elapsed": LogFormat.seconds(ticker.elapsed), "steam_running": snapshot.steamRunning,
                                                   "client_unpacked": FileManager.default.fileExists(atPath: client.path), "launcher_over": outcome.isOver])
                }
                if gone >= 10 { break }
            }
            throw LanternError(Messages.steamNotStarted)
        } catch { result = "failed"; fail(error, "open"); return false }
    }

    /// Waits until a silent Steam has signed in, passes the request on and looks for the window.
    private func askForWindow(_ request: [String], runner: WineRunner, steamRoot: URL, began: Date, outcome: LaunchOutcome, stops: Int) async -> SteamWindowAsk.Result {
        let (windows, log) = (self.windows, self.log)
        return await SteamWindowAsk(
            stopped: { await self.stopCount != stops },
            isGone: { await self.refresh(); return await !self.snapshot.steamRunning && outcome.isOver },
            // Family View's lock comes with the sign-in, so either line will do.
            isReady: { await offload { SteamConnectionLog.isLoggedOn(steamRoot: steamRoot, since: began) || SteamParentalLog.state(steamRoot: steamRoot, since: began) != nil } },
            ask: { number, ready in
                log.info(.steam, "open.ask", ["number": number, "signed_in": ready, "after": LogFormat.seconds(Date().timeIntervalSince(began))])
                return await self.forward(request, to: runner)
            },
            hasWindow: { await SteamFront.hasWindow(await Self.steamWindowPrograms(windows)) }
        ).run()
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
                refusedClients = []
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
            await openWindow([])
        }
    }
}
