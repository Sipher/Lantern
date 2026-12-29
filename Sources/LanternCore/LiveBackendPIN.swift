import Foundation
import HighballKit
import LocalAuthentication

extension LiveBackend {
    // MARK: The Family View PIN

    public func canEnterFamilyViewPIN() async -> Bool { unlocker.isAvailable }

    public func hasFamilyViewPIN() async -> Bool {
        let store = pinStore
        return await offload(qos: .userInitiated) { store.hasPIN() }
    }

    public func revealFamilyViewPIN() async throws -> String? {
        let allowed = await pinGate()
        log.info(.app, "family_view.pin_shown", ["result": allowed ? "ok" : "not allowed by the Mac's owner"])
        guard allowed else { return nil }
        guard let pin = await savedPIN() else { throw FamilyViewPINError.notShown }
        return String(decoding: pin.secretBytes, as: UTF8.self)
    }

    /// The only way the PIN leaves its file; it goes to the helper's input or the player's eyes, nowhere else.
    private func savedPIN() async -> FamilyViewPIN? {
        let store = pinStore
        return await offload(qos: .userInitiated) { store.pin() }
    }

    /// macOS's own question: Touch ID, a watch or the login password. Lantern never sees the answer, only yes or no.
    static func askTheOwner() async -> Bool {
        (try? await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "show your Family View PIN")) ?? false
    }

    public func setFamilyViewPIN(_ pin: String?) async throws {
        let store = pinStore
        guard let pin else {
            let result = await offload(qos: .userInitiated) { Result { try store.remove() } }
            log.info(.app, "family_view.pin_removed", ["result": Self.word(result)])
            return try result.get()
        }
        guard let valid = FamilyViewPIN(pin) else { throw FamilyViewPINError.notFourDigits }
        guard unlocker.isAvailable else { throw FamilyViewPINError.unavailable }
        let result = await offload(qos: .userInitiated) { Result { try store.save(valid) } }
        log.info(.app, "family_view.pin_saved", ["result": Self.word(result)])
        try result.get()
        resumePIN()
    }

    /// A PIN that didn't unlock Steam is kept but not typed by itself again, also after Lantern restarts. The file holds nothing.
    private nonisolated var pauseFile: URL { paths.home.appending(path: "pin-paused") }
    var pinIsPaused: Bool { FileManager.default.fileExists(atPath: pauseFile.path) }
    func pausePIN() {
        if !FileManager.default.createFile(atPath: pauseFile.path, contents: nil) { log.warn(.app, "family_view.pause_failed", ["what": "the PIN may be tried with the next Steam"]) }
    }
    func resumePIN() { try? FileManager.default.removeItem(at: pauseFile) }

    /// What every try leaves behind, whoever asked for it. The one place that decides whether the PIN may be typed again.
    func settle(_ result: FamilyViewAttempt.Result) {
        switch result {
        case .unlocked: resumePIN()
        case .notTyped, .noBox, .keptBehind: pinTriedClients = []   // no key was sent, so the next Play may try
        case .interrupted: break               // Enter was not pressed, or Stop closed Steam: this Steam had its try
        // Never a second time by itself, not even with the next Steam: too many wrong ones and Steam locks.
        case .noUnlock, .unclear: pausePIN()
        }
    }

    /// Steam's own programs that could own its window.
    static func steamWindowPrograms(_ windows: WindowsEnvironment) async -> Set<pid_t> {
        await offload { Set(windows.look().running.filter { $0.name.lowercased() == "steamwebhelper.exe" }.map(\.pid)) }
    }

    static func bringSteamForward(_ windows: WindowsEnvironment, log: RunLog) async -> SteamFront.Outcome {
        let outcome = await SteamFront.bring(await steamWindowPrograms(windows))
        log.info(.steam, "family_view.front", ["result": outcome.logged])
        return outcome
    }

    private static func word(_ result: Result<Void, Error>) -> String {
        if case let .failure(error) = result { return (error as? FamilyViewPINError).map { "\($0)" } ?? "failed" }
        return "ok"
    }

    /// Whether Lantern enters the PIN for this Steam: there is a way, a PIN, and this Steam had no try yet.
    func mayEnterPIN(clients: Set<pid_t>) async -> Bool {
        guard unlocker.isAvailable, !pinIsPaused, !clients.isEmpty, clients.isDisjoint(with: pinTriedClients) else { return false }
        let store = pinStore
        return await offload { store.hasPIN() }
    }

    /// The one try for this Steam. Afterwards the player is told what to do, unless it worked.
    func enterPIN(for wait: FamilyViewWait, steamRoot: URL, ready r: Ready, stops: Int) async {
        guard pinTriedClients.isDisjoint(with: wait.clients) else { return }
        pinTriedClients = wait.clients
        let span = log.span(area, "family_view.pin", ["what": "one try with the saved PIN"])
        guard let pin = await savedPIN() else {
            pinTriedClients = []
            span.end("not typed", reason: "the saved PIN couldn't be read")
            return sayWait(wait, nil)
        }
        let result = await tryPIN(pin, page: wait.appID, steamRoot: steamRoot, ready: r, parental: wait.parental, since: wait.refusedAt, stops: stops)
        let (word, reason) = result.logged
        span.end(word, reason: reason)
        if result == .unlocked { enter(.preparing) } else { sayWait(wait, wait.text(after: result)) }
    }

    /// The try itself, for all callers: brings up Steam's PIN box, types once, reads Steam's log for the answer and settles what follows.
    /// `showSteam`: Steam's window isn't up yet.
    private func tryPIN(_ pin: FamilyViewPIN, page: Int, steamRoot: URL, ready r: Ready, parental: SteamParentalLog, since: Date, showSteam: Bool = false,
                        boxLimit: TimeInterval = FamilyViewAttempt.freshBoxLimit, stops: Int) async -> FamilyViewAttempt.Result {
        let (unlocker, windows, runner, log) = (self.unlocker, self.windows, r.runner(paths), self.log)
        let box = await offload { SteamPINBox(steamRoot: steamRoot) }
        if showSteam { await forward(["steam://open/main"], to: runner) }
        let result = await FamilyViewAttempt(
            isLocked: { await offload { SteamParentalLog.isLocked(steamRoot: steamRoot) } },
            gameRuns: { await offload { !windows.activity().gameFolders.isEmpty } },
            askForBox: { await self.forward(["steam://nav/games/details/\(page)"], to: runner) },
            boxOpened: { since in await offload { box.opened(since: since) } },
            stopped: { await self.stopCount != stops },
            bringForward: { await Self.bringSteamForward(windows, log: log) },
            type: { await unlocker.type(pin, bottle: r.bottle, engine: r.engine) { log.info(.steam, "family_view.typed", ["text": $0]) } },
            isUnlocked: { _ in await offload { parental.isUnlocked(since: since) } },
            boxLimit: boxLimit
        ).run()
        settle(result)
        return result
    }

    // MARK: Before a game starts

    enum BeforePlay {
        case goOn, stopped, waitsForPlayer
        /// Steam was started and said nothing in time. The game is started all the same.
        case goOnUnready
    }

    /// Opens Steam if it isn't open, waits until it says whether Family View is locked, and unlocks it with the saved PIN.
    /// A Steam that already ran and shows no sign of its PIN box is restarted once, and the fresh one gets the try.
    /// Without a PIN, or when that fails, the player unlocks it and the game then starts by itself.
    func unlockBeforePlay(_ game: SteamGame, plan: LaunchPlan, ready r: Ready, stops: Int) async throws -> BeforePlay {
        let here = area, log = self.log, runner = r.runner(paths)
        let steamRoot = r.bottle.steamFolder
        guard await offload({ SteamParentalLog.isUsed(steamRoot: steamRoot) }) else {
            log.info(here, "before_play.skipped", ["reason": "this Steam doesn't use Family View"])
            return try await openSteamFirst(game, plan: plan, ready: r, stops: stops)
        }
        defer { if snapshot.problem == FamilyViewWait.entering { change { $0.problem = nil } } }
        var clients = await steams(), alreadyRan = !clients.isEmpty
        while true {
            var locked: Bool? = await offload { SteamParentalLog.isLocked(steamRoot: steamRoot) }
            if clients.isEmpty {
                locked = try await startSteamAlone(plan, runner: runner, stops: stops, limit: 90) { SteamParentalLog.state(steamRoot: steamRoot, since: $0) }
                guard stops == stopCount else { return .stopped }
                await refresh()
                clients = await steams()
            }
            log.info(here, "before_play.steam", ["running": !clients.isEmpty, "family_view": locked.map { $0 ? "locked" : "open" } ?? "Steam didn't say"])
            // Steam said nothing in time: start the game as before. A refusal is still handled there.
            guard !clients.isEmpty, let locked else { return .goOnUnready }
            guard locked else { return .goOn }

            let (parental, console) = await offload { (SteamParentalLog(steamRoot: steamRoot), SteamConsole(steamRoot: steamRoot)) }
            var wait = FamilyViewWait(appID: game.appid, title: game.name, clients: clients, refusedAt: Date(), parental: parental, console: console)
            refusedClients = clients
            if await mayEnterPIN(clients: clients), let pin = await savedPIN() {
                pinTriedClients = clients
                enter(.entersPIN)
                if snapshot.problem != FamilyViewWait.entering { report(problem: FamilyViewWait.entering) }
                let span = log.span(here, "family_view.pin", ["what": "before the game starts", "steam_already_ran": alreadyRan])
                let result = await tryPIN(pin, page: game.appid, steamRoot: steamRoot, ready: r, parental: parental, since: wait.refusedAt, showSteam: true,
                                          boxLimit: alreadyRan ? FamilyViewAttempt.runningBoxLimit : FamilyViewAttempt.freshBoxLimit, stops: stops)
                guard stops == stopCount else { span.end("stopped"); return .stopped }
                let (word, reason) = result.logged
                span.end(word, reason: reason)
                if result == .unlocked { enter(.preparing); return .goOn }
                if result == .noBox, try await closeSteamForPINBox(runner, steamRoot: steamRoot, alreadyRan: alreadyRan, stops: stops) {
                    guard stops == stopCount else { return .stopped }
                    (clients, alreadyRan) = ([], false)   // so never a second time
                    continue
                }
                guard stops == stopCount else { return .stopped }
                wait.text = wait.text(after: result)
            } else { await forward(["steam://open/main"], to: runner) }
            waitForFamilyView(wait)
            return .waitsForPlayer
        }
    }

    /// Closes a Steam that showed no sign of its PIN box. False when it has to stay, with the reason in the log.
    private func closeSteamForPINBox(_ runner: WineRunner, steamRoot: URL, alreadyRan: Bool, stops: Int) async throws -> Bool {
        await refresh()
        let windows = self.windows
        let (locked, gameRuns) = await offload { (SteamParentalLog.isLocked(steamRoot: steamRoot), !windows.activity().gameFolders.isEmpty) }
        if let keep = FamilyViewAttempt.reasonToKeepSteam(after: .noBox, alreadyRan: alreadyRan, stillLocked: locked, gameRuns: gameRuns,
                                                          downloads: !downloading.isEmpty, stopped: stops != stopCount) {
            log.info(area, "family_view.steam_kept", ["reason": keep])
            return false
        }
        log.info(area, "family_view.steam_restart", ["reason": "no sign of its PIN box, and nothing was typed", "what": "once, then one more look for the box"])
        enter(.steamStarts(again: true))
        try await runner.stopSteam()
        refusedClients = []
        return true
    }

    // MARK: Testing the PIN

    public func testFamilyViewPIN() async -> PINTestResult { await log.asAction { await runPINTest() } }

    private func runPINTest() async -> PINTestResult {
        let span = log.span(.steam, "family_view.test", ["what": "lock Steam, then unlock it with the saved PIN"])
        func over(_ result: PINTestResult, _ why: String? = nil) -> PINTestResult { span.end("\(result)".components(separatedBy: "(")[0], reason: why); return result }
        let (windows, paths) = (self.windows, self.paths)
        guard unlocker.isAvailable, let pin = await savedPIN() else { return over(.couldNot("There is no saved PIN to test."), "no PIN") }
        guard await offload({ windows.activity().gameFolders.isEmpty }) else { return over(.couldNot("Quit your game first. The test restarts Steam."), "a game runs") }
        guard let r = try? await ready() else { return over(.couldNot("Finish setting up Steam first."), "not set up") }
        guard operation == nil else { return over(.couldNot("Lantern is still \(operation ?? "busy"). Try again in a moment."), "busy") }
        let stops = stopCount, steamRoot = r.bottle.steamFolder

        // Always a fresh Steam: it starts locked, with no PIN box, menu or counted tries left over.
        if await !steams().isEmpty {
            guard begin("restarting Steam", .steam) else { return over(.couldNot("Lantern is busy. Try again in a moment."), "busy") }
            try? await r.runner(paths).stopSteam()
            await windows.stop(engine: r.engine, log: log, why: "PIN test")
            refusedClients = []
            end()
        }
        guard stops == stopCount else { return over(.couldNot("The test was stopped."), "stopped") }
        let began = Date()
        let hasWindow = await steamWindow([])
        for _ in 0..<90 where stops == stopCount {
            if await offload({ SteamParentalLog.state(steamRoot: steamRoot, since: began) }) != nil { break }
            try? await Task.sleep(for: .seconds(1))
        }
        guard stops == stopCount else { return over(.couldNot("The test was stopped."), "stopped") }
        let clients = await steams()
        guard !clients.isEmpty else { return over(.couldNot("Steam didn't start, so the PIN wasn't tested."), "no Steam") }
        guard await offload({ SteamParentalLog.isLocked(steamRoot: steamRoot) }) else {
            return over(.couldNot("Steam didn't lock itself. Check that Family View is on and that you're signed in."), "Steam didn't lock")
        }
        guard begin("testing your PIN", .steam) else { return over(.couldNot("Lantern is busy. Try again in a moment."), "busy") }
        defer { end() }
        pinTriedClients = clients
        let page = snapshot.games.first { $0.status != .notInstalled }?.appID ?? 730
        let since = Date(), parental = await offload { SteamParentalLog(steamRoot: steamRoot) }
        let result = await tryPIN(pin, page: page, steamRoot: steamRoot, ready: r, parental: parental, since: since, showSteam: !hasWindow, stops: stops)
        switch result {
        case .unlocked: return over(.works)
        case .noUnlock: return over(.stayedLocked)
        case let .unclear(why):
            return over(.couldNot("Steam stayed locked, and Lantern can't tell whether your PIN reached it. It stays saved, but Play won't use it until a test works. Clear the box in Steam, then test again."), why)
        case .notTyped, .noBox:
            return over(.couldNot("Lantern couldn't reach Steam's PIN box, so nothing was typed. Your PIN is still saved."), result.logged.reason)
        case let .keptBehind(app): return over(.couldNot(Messages.keptBehind(by: app)), result.logged.reason)
        case .interrupted: return over(.couldNot("Steam's window lost focus while the PIN was typed. Clear the box in Steam, then test again without touching anything."), "interrupted")
        }
    }
}

extension FamilyViewAttempt.Result {
    /// How a try reads in the log, and why it went that way.
    var logged: (word: String, reason: String?) {
        switch self {
        case .unlocked: ("unlocked", nil)
        case .interrupted: ("interrupted", nil)
        case let .notTyped(why): ("not typed", why)
        case .noBox: ("not typed", "no sign of Steam's PIN box in its log")
        case .keptBehind: ("not typed", "another app stayed in front of Steam")   // never which one
        case .noUnlock: ("no unlock", "wrong PIN or keys that didn't arrive; kept, not used again until a test works")
        case let .unclear(why): ("unclear", "the helper: \(why); kept, not used again until a test works")
        }
    }
}

extension FamilyViewWait {
    /// What the player reads while this wait goes on after a try, or nil for the usual request.
    func text(after result: FamilyViewAttempt.Result) -> String? {
        switch result {
        case .unlocked, .notTyped, .noBox: nil
        case .keptBehind: keptBehind
        case .interrupted: interrupted
        case .noUnlock: noUnlock
        case .unclear: "Steam is still locked, and Lantern can't tell whether your PIN reached it. Clear the box in the Steam window and type it yourself to start \(title). Lantern won't use the saved one until Test PIN works."
        }
    }
}
