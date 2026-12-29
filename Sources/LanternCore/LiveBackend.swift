import Foundation
import HighballKit

/// The real engine behind the app. All data lives under one home folder; nothing here reads or
/// writes Highball's, CrossOver's or Steam for Mac's data.
///
/// `play`, `openSteam`, `install` and `setUp` return when their work is over: the game's process is
/// there (or failed to appear), Steam is up, setup ended. The UI can show progress for as long as
/// the call takes.
public actor LiveBackend: LanternBackend, SteamWindowRestarting, StartsGamesItself {
    nonisolated let paths: HighballPaths
    nonisolated let resources: URL
    nonisolated let installer: EngineInstaller
    nonisolated let windows: WindowsEnvironment
    nonisolated let log: RunLog
    nonisolated let newerDXMT: NewerDXMT
    private nonisolated var settingsFile: URL { paths.home.appending(path: "settings.json") }

    /// What the log needs to remember between two looks. See LiveBackendLog.swift.
    var watch = ActivityWatch()
    private(set) var snapshot = BackendSnapshot(steps: Dictionary(uniqueKeysWithValues: SetupStep.allCases.map { ($0, .waiting) }))
    private var subscribers: [UUID: AsyncStream<BackendSnapshot>.Continuation] = [:]
    private var poller: Task<Void, Never>?
    nonisolated let uninstaller: Uninstaller?
    /// Nothing may be written into the data folder any more.
    var isUninstalling = false
    var stepsKnown = false

    var setupTask: Task<Bool, Never>?
    var stepToken = 0
    var progressSeen = 0
    /// What the backend is in the middle of ("starting Deadlock"). One Windows action at a time.
    var operation: String?
    /// The log file that operation belongs to.
    private(set) var area = LogArea.app
    /// Raised by Stop, so a launch that is waiting gives up quietly.
    var stopCount = 0
    var steamProcess: Task<Void, Never>?
    /// Whether the check for a hung first start is over for this run.
    var firstStartSettled = false
    /// Games with a live process at the last look.
    var watchedGameFolders: Set<String> = []
    /// Steam at the last look, and when the one that was seen open had started. See LiveBackendSteam.swift.
    var steamState = SteamState.off
    var steamOpened: Date?
    /// While Steam's window is being fetched, so that a second click doesn't fetch it too.
    var isViewingSteam = false
    /// The game that starts by itself once Family View is unlocked. Any other action ends the wait.
    var familyViewWait: FamilyViewWait?
    /// The game that Play is about, until its window is there. See LiveBackendStage.swift.
    var launchWatch: PlayWatch?
    var pinStore: any FamilyViewPINStore
    var unlocker: any FamilyViewUnlocker
    /// The Steam that had its one try with the saved PIN.
    var pinTriedClients: Set<pid_t> = []
    var pinGate: @Sendable () async -> Bool = LiveBackend.askTheOwner
    /// Games a Stop is closing right now.
    var closingGames: Set<Int> = []
    /// From the moment a game's name is set until its launch is over.
    var dockNameIsTaken = false
    /// The last trouble with names, so it is logged once.
    var dockNameTrouble: String?
    /// The download of the newer DXMT, while it runs. See LiveBackendDXMT.swift.
    var dxmtFetch: Task<Void, Never>?
    /// The last one that was stopped.
    var dxmtStopped: Task<Void, Never>?
    var dxmtFetchNumber = 0
    var dxmtProgressSeen = (number: 0, order: 0)
    var toldAboutDXMT = false
    /// When to look at its files again: at the start, and an hour after a failed download.
    var dxmtLookAt = Date.distantPast
    var ownLaunchListeners: [UUID: AsyncStream<OwnLaunch>.Continuation] = [:]

    private(set) var database: GameDB?
    private var scores: [Int: [Int]] = [:]
    private(set) var installedGames: [SteamGame] = []
    var installSignature: String?
    private var listKey: ListKey?
    private struct ListKey: Equatable { let signature: String?; let activity: WindowsEnvironment.Activity; let engineID: String }
    private var diskCheckedAt = Date.distantPast
    private var latestLook: Task<Void, Never>?
    private var databaseLoad: Task<Void, Never>?

    /// Give it a `RunLog` started on the same home, or nothing to log nothing. Without an uninstaller it refuses to uninstall.
    public init(home: URL? = nil, resources: URL? = nil, log: RunLog = .disabled, uninstaller: Uninstaller? = nil) {
        self.init(home: home, resources: resources, log: log, newerDXMT: nil, uninstaller: uninstaller)
    }

    init(home: URL?, resources: URL?, log: RunLog, newerDXMT: NewerDXMT?, uninstaller: Uninstaller? = nil) {
        self.uninstaller = uninstaller
        let paths = LanternHome.paths(home: home)
        self.paths = paths
        self.newerDXMT = newerDXMT ?? NewerDXMT(paths: paths)
        self.resources = ResourceLocator.locate(explicit: resources)
        installer = EngineInstaller(paths: paths, resources: self.resources)
        windows = WindowsEnvironment(paths: paths)
        pinStore = FilePINStore(file: paths.home.appending(path: "family-view-pin"))
        unlocker = WineFamilyViewUnlocker(resources: self.resources)
        self.log = log
        snapshot.settings = PlaySettings.load(from: paths.home.appending(path: "settings.json"))
    }

    // MARK: Snapshots

    public func snapshots() -> AsyncStream<BackendSnapshot> {
        let id = UUID()
        let (stream, continuation) = AsyncStream.makeStream(of: BackendSnapshot.self, bufferingPolicy: .bufferingNewest(1))
        subscribers[id] = continuation
        continuation.yield(snapshot)
        continuation.onTermination = { [weak self] _ in Task { await self?.unsubscribe(id) } }
        startPolling()
        return stream
    }

    /// One up-to-date snapshot, without watching.
    public func currentSnapshot() async -> BackendSnapshot {
        await refresh()
        return snapshot
    }

    private func unsubscribe(_ id: UUID) {
        subscribers[id] = nil
        if subscribers.isEmpty { poller?.cancel(); poller = nil }
    }

    func change(_ edit: (inout BackendSnapshot) -> Void) {
        let before = snapshot
        edit(&snapshot)
        guard snapshot != before else { return }
        logChanges(from: before, to: snapshot)
        for c in subscribers.values { c.yield(snapshot) }
    }

    func report(problem: String) { log.warn(area, "problem.shown", ["text": problem]); change { $0.problem = problem } }

    /// Looks every 3 seconds while something runs, every 5 while a game opens and every 12 when nothing goes on.
    func startPolling() {
        guard poller == nil, !isUninstalling, !subscribers.isEmpty else { return }
        poller = Task(priority: .utility) { [weak self] in
            while !Task.isCancelled {
                guard let busy = await self?.pollOnce() else { return }
                let playing = await self?.isJustPlaying() ?? false
                let wait = await self?.launchWatch?.stage == .opening ? 5 : playing ? 10 : busy ? 3 : 12
                try? await Task.sleep(for: .seconds(wait), tolerance: .seconds(wait > 5 ? 3 : 1))
            }
        }
    }

    /// Returns once the last look is over.
    func stopLooking() async { poller?.cancel(); poller = nil; await latestLook?.value }

    /// A game runs and nothing else is going on: look less often, the game wants the processor.
    private func isJustPlaying() -> Bool {
        operation == nil && setupTask == nil && snapshot.isGameRunning
    }

    private func pollOnce() async -> Bool {
        await refresh()
        if operation == nil, setupTask == nil, snapshot.isReady { restDockName(engineID: listKey?.engineID ?? "") }
        keepNewerDXMT()
        if snapshot.steamRunning, operation == nil, !firstStartSettled { await restartSteamIfFirstStartHung() }
        return snapshot.steamRunning || operation != nil || setupTask != nil || snapshot.isGameRunning || launchWatch?.stage.isOver == false
    }

    private struct Scan: Sendable {
        var done: [SetupStep: Bool]?
        var activity = WindowsEnvironment.Activity()
        var gameWindow = false
        var macSteam = false
        var signature: String?
        var games: [SteamGame]?
        var engineID = ""
        var running: [WindowsEnvironment.Running] = []
        var kit = KitLogs.Found()
        var health: HealthReading?
        var freeDisk: Int64?
        var macGameMode: MacGameMode?
        var steam: (state: SteamState, began: Date?) = (.off, nil)
    }

    /// Looks again. One look at a time, in the order they were asked for: two at once could put an older state over a newer one.
    func refresh() async {
        let before = latestLook
        let look = Task { await before?.value; await self.look() }
        latestLook = look
        await look.value
    }

    private func look() async {
        let began = ProcessInfo.processInfo.systemUptime
        await loadDatabase()
        let detect = !stepsKnown && setupTask == nil
        let known = installSignature
        let (windows, installer, resources, db) = (self.windows, self.installer, self.resources, database)
        let logs = log.isEnabled ? paths.logs : nil, knownLogs = watch.kit.known
        let sample = log.isEnabled && (snapshot.steamRunning || !watch.runningGames.isEmpty) && watch.health.claim()
        let home = paths.home, playing = !watch.runningGames.isEmpty
        let watched = watchedFolder, watchedSince = launchWatch?.began, opened = steamOpened
        // Only the setup screen shows it, and it differs at nearly every look.
        let measuresDisk = !snapshot.isReady && Date().timeIntervalSince(diskCheckedAt) > 60
        if measuresDisk { diskCheckedAt = Date() }
        let scan = await offload { () -> Scan in
            var s = Scan()
            if measuresDisk { s.freeDisk = DiskSpace.free(at: home) }
            if detect {
                s.done = [.rosetta: Rosetta.works(), .engine: installer.installed() != nil,
                          .windows: windows.isWindowsReady(), .steam: windows.isSteamInstalled()]
            }
            (s.activity, s.running) = windows.look()
            if let watched { s.gameWindow = GameWindow.isShown(of: Set(s.running.filter { $0.gameFolder == watched }.map(\.pid))) }
            if sample { s.health = HealthReading.take(running: s.running, home: home, others: playing) }
            if let logs { s.kit = KitLogs.look(in: logs, known: knownLogs); s.macGameMode = .now() }
            s.macSteam = MacSteamApp.isRunning()
            guard let bottle = windows.bottle() else { return s }
            s.engineID = bottle.settings.engineID
            s.steam = SteamState.look(s.running, steamRoot: bottle.steamFolder, opened: opened)
            s.signature = SteamLibrary.installSignature(of: bottle)
            if s.signature != known { s.games = SteamLibrary.games(in: bottle) }
            return s
        }
        if log.isEnabled { note(running: scan.running, kit: scan.kit, health: scan.health, engineID: scan.engineID, macGameMode: scan.macGameMode) }
        installSignature = scan.signature
        if let games = scan.games { installedGames = games } else if scan.signature == nil { installedGames = [] }

        steamState = scan.steam.state
        steamOpened = steamState == .open ? scan.steam.began : nil
        let games = installedGames, activity = scan.activity
        let settledEngine = scan.engineID.isEmpty ? ((try? installer.manifest().id) ?? "") : scan.engineID
        let scores = self.scores
        let key = ListKey(signature: scan.signature, activity: activity, engineID: settledEngine)
        var list = snapshot.games
        if key != listKey {   // Steam rewrites its records as a download advances, so this catches progress too
            list = await offload {
                Self.gameList(installed: games, activity: activity, database: db, scores: scores, engineID: settledEngine,
                              recipe: { ResourceLocator.recipe($0, in: resources) })
            }
            listKey = key
        }
        let seen = seen(activity, window: scan.gameWindow, folder: watched, began: watchedSince, games: list), time = ProcessInfo.processInfo.systemUptime
        follow({ if let seen { $0.look(seen, at: time) } }) { s in
            if let done = scan.done, setupTask == nil {
                for (step, ok) in done {
                    if ok { s.steps[step] = .done } else if s.steps[step] == .done { s.steps[step] = .waiting }
                }
            }
            s.steamRunning = scan.activity.steamRunning
            s.steamOpening = scan.steam.state == .opening
            s.macSteamRunning = scan.macSteam
            s.games = list
            if let disk = scan.freeDisk { s.freeDiskBytes = disk }
        }
        if let done = scan.done {
            stepsKnown = true
            log.info(.setup, "steps.checked", ["done": SetupStep.allCases.filter { done[$0] == true }.map(\.rawValue), "missing": SetupStep.allCases.filter { done[$0] != true }.map(\.rawValue)])
        }
        watchedGameFolders = scan.activity.gameFolders
        tellAboutOtherApps()
        if log.isEnabled { await noteDownloads(); await noteEnded() }
        let took = ProcessInfo.processInfo.systemUptime - began
        if took > 1.5 { log.debug(.app, "refresh.slow", ["dur": LogFormat.seconds(took), "procs": scan.running.count]) }
    }

    /// Only words in Lantern's own window, which stays where it is. Waits while something else is shown there.
    private func tellAboutOtherApps() {
        guard let load = watch.load.pending, snapshot.settings.warnsAboutOtherApps, snapshot.problem == nil, operation == nil,
              let game = snapshot.games.first(where: { $0.status == .running }) else { return }
        watch.load.wasTold()
        report(problem: BackgroundLoad.message(names: load.names, share: load.share, game: game.title))
    }

    /// Reads the database once, however many ask for it at the same time.
    func loadDatabase() async {
        guard database == nil else { return }
        let load = databaseLoad ?? Task { await self.readDatabase() }
        databaseLoad = load
        await load.value
    }

    private func readDatabase() async {
        let dir = resources.appending(path: "db-games", directoryHint: .isDirectory)
        let (db, scores) = await offload { () -> (GameDB, [Int: [Int]]) in
            let db = GameDB(directories: [dir])
            return (db, db.byAppID.mapValues { GameRules.playerScores(in: $0.provenance) })
        }
        self.scores = scores
        database = db
        log.info(.app, "database.loaded", ["games": db.byAppID.count])
    }

    /// Pure apart from reading Steam's records of downloads in progress.
    static func gameList(installed: [SteamGame], activity: WindowsEnvironment.Activity, database: GameDB?, scores: [Int: [Int]] = [:],
                         engineID: String, recipe: (String) -> Recipe?) -> [GameInfo] {
        func info(_ appID: Int, _ title: String, _ game: SteamGame?) -> GameInfo {
            let entry = database?[appID]
            let supported = GameRules.isSupported(entry: entry, recipe: entry.flatMap { recipe($0.id) }, engineID: engineID)
            var status = GameInfo.Status.notInstalled
            if let game {
                let running = !game.installdir.isEmpty && activity.gameFolders.contains(game.installdir.lowercased())
                var fraction: Double?
                if game.stateFlags != 4, let lib = game.libraryRoot,
                   let text = try? String(contentsOf: lib.appending(path: "steamapps/appmanifest_\(appID).acf"), encoding: .utf8) {
                    fraction = GameRules.downloadFraction(manifest: text)
                }
                status = GameRules.status(stateFlags: game.stateFlags, isRunning: running, steamRunning: activity.steamRunning, fraction: fraction)
            }
            return GameInfo(appID: appID, title: title, status: status,
                            rating: GameRules.rating(entry: entry, scores: scores[appID], supported: supported),
                            advice: GameRules.advice(appID: appID, entry: entry, supported: supported),
                            antiCheat: entry?.anticheat?.names ?? [],
                            sizeOnDisk: game.flatMap { $0.sizeOnDisk > 0 ? $0.sizeOnDisk : nil }, lastPlayed: game?.lastPlayed,
                            capsuleURL: GameRules.capsule(appID), heroURL: GameRules.hero(appID),
                            isFeatured: GameRules.featured.contains { $0.appID == appID })
        }
        var list = installed.map { info($0.appid, $0.name, $0) }
        for f in GameRules.featured where !installed.contains(where: { $0.appid == f.appID }) { list.append(info(f.appID, f.title, nil)) }
        return GameRules.sorted(list)
    }

    // MARK: Actions

    func begin(_ what: String, _ area: LogArea) -> Bool {
        if let operation {
            log.info(area, "action.refused", ["wanted": what, "busy_with": operation])
            report(problem: "Lantern is still \(operation). Wait for it to finish, then try again.")
            return false
        }
        endFamilyViewWait("another action: \(what)")
        operation = what
        self.area = area
        change { $0.problem = nil }
        return true
    }
    func end() { operation = nil; area = .app; dockNameIsTaken = false }
    /// `begin` for an action that goes ahead either way. True when it is now the one that others wait for.
    func claim(_ what: String, _ area: LogArea) -> Bool { operation == nil && begin(what, area) }

    struct Ready: Sendable { let engine: InstalledEngine; let bottle: Bottle; var newer = DXMTChoice.engine
        func runner(_ paths: HighballPaths) -> WineRunner { WineRunner(paths: paths, engine: engine, bottle: bottle) } }

    /// The engine and environment with the player's settings saved into it, or nil before setup is done.
    func ready() async throws -> Ready {
        let (windows, paths, settings) = (self.windows, self.paths, snapshot.settings)
        let found = await offload { () -> Ready? in
            guard windows.isWindowsReady(), windows.isSteamInstalled(), var bottle = windows.bottle(),
                  let engine = try? EngineStore(paths: paths).engine(bottle.settings.engineID), EngineInstaller.isWhole(engine) else { return nil }
            settings.apply(to: &bottle.settings)
            guard (try? bottle.save()) != nil else { return nil }
            return Ready(engine: engine, bottle: bottle)
        }
        guard var found else { throw LanternError(Messages.finishSetup) }
        found.newer = await chooseDXMT()
        restDockName(engineID: found.engine.id)
        let log = self.log
        await offload { windows.separateUserFolders(log: log) }
        let pruned = await offload { Self.pruneKitLogs(in: paths.logs) }
        if pruned > 0 { log.info(.app, "wine_logs.pruned", ["files": pruned]) }
        return found
    }

    /// Writes the Retina switch into the Windows registry when it changed.
    func syncRetina(_ r: Ready) async throws -> Ready {
        let wanted = snapshot.settings.retina
        guard r.bottle.settings.retinaAt100 != wanted else { return r }
        log.info(area, "retina.write", ["on": wanted])
        try await r.runner(paths).setDpi(logPixels: r.bottle.settings.dpiScale, retinaAt100: wanted)
        var fresh = try Bottle.load(r.bottle.url)
        fresh.settings.retinaAt100 = wanted
        try fresh.save()
        return Ready(engine: r.engine, bottle: fresh, newer: r.newer)
    }

    func fail(_ error: Error, _ what: String) {
        guard !Messages.isCancellation(error) else { return log.info(area, "\(what).cancelled") }
        log.error(area, "\(what).failed", ["error": LogError.describe(error), "shown": Messages.friendly(error)])
        if error as? LanternError == LanternError(Messages.finishSetup) { stepsKnown = false }   // look again
        change { $0.problem = Messages.friendly(error) }
    }

    public func update(settings: PlaySettings) async {
        guard !isUninstalling else { return }
        let s = settings.normalized
        let before = snapshot.settings
        change { $0.settings = s }
        do { try s.save(to: settingsFile) } catch {
            log.error(.app, "settings.not_saved", ["error": LogError.describe(error)])
            return change { $0.settings = before; $0.problem = "Your settings could not be saved. Check your free disk space, then try again." }
        }
        if s.graphics != before.graphics { graphicsChanged() }
    }

    public func clearProblem() async { change { $0.problem = nil } }

    /// The folder that holds every run, or the one above it when nothing was logged yet.
    public func logsFolder() async -> URL {
        if let runs = log.runsFolder, FileManager.default.fileExists(atPath: runs.path) { return runs }
        if !isUninstalling { try? FileManager.default.createDirectory(at: paths.logs, withIntermediateDirectories: true) }
        return paths.logs
    }
    public func dataFolder() async -> URL { paths.home }
}
