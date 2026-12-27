import Darwin
import Foundation
import HighballKit

/// The one Windows environment ("Games") and what is running in it.
struct WindowsEnvironment: Sendable {
    let paths: HighballPaths

    var store: BottleStore { BottleStore(paths: paths) }
    var url: URL { paths.bottle(LanternHome.bottleName) }
    /// Written once the Windows setup finished, so a half-made environment is never taken for a good one.
    private var readyMarker: URL { url.appending(path: ".lantern-ready") }
    static let steamPath = "Program Files (x86)/Steam/steam.exe"

    func bottle() -> Bottle? { try? store.get(LanternHome.bottleName) }

    func isWindowsReady() -> Bool {
        guard let b = bottle(), FileManager.default.fileExists(atPath: readyMarker.path) else { return false }
        return !BottleStore.needsPreflightRepair(b)
    }

    func isSteamInstalled() -> Bool {
        guard let b = bottle(), b.settings.recipes.contains("steam") else { return false }
        return hasSteamProgram(b)
    }
    func hasSteamProgram(_ b: Bottle) -> Bool { PEExportName.isWindowsExecutable(at: b.driveC.appending(path: Self.steamPath)) }

    /// Makes the environment, or repairs one that was left unfinished. An environment that holds a
    /// Steam folder is repaired in place, never deleted, because it may hold installed games.
    func prepare(engine: InstalledEngine, log: RunLog = .disabled) async throws {
        let fm = FileManager.default
        // An engine update with the same Wine inside only needs the environment pointed at it.
        if isWindowsReady(), var b = bottle(), b.settings.engineID != engine.id {
            let old = try? EngineManifest.load(from: paths.engine(b.settings.engineID).appending(path: "manifest.json"))
            if !EngineManifest.needsPrefixRefresh(from: old, to: engine.manifest) {
                log.info(.setup, "windows.choice", ["what": "point at new engine", "reason": "same Wine inside", "from": b.settings.engineID, "to": engine.id])
                await stop(engine: engine, log: log, why: "engine changed")
                b.settings.engineID = engine.id
                try b.save()
                return
            }
        }
        if fm.fileExists(atPath: url.path) {
            if fm.fileExists(atPath: url.appending(path: "drive_c/Program Files (x86)/Steam").path) {
                log.info(.setup, "windows.choice", ["what": "repair in place", "reason": "it holds a Steam folder", "engine": engine.id])
                var b: Bottle
                if let existing = bottle() { b = existing } else {
                    var s = BottleSettings(name: LanternHome.bottleName, engineID: engine.id)
                    s.renderer = .dxmt
                    b = Bottle(url: url, settings: s)
                }
                b.settings.engineID = engine.id
                try b.save()
                try await BottleStore.refreshPrefix(runner: WineRunner(paths: paths, engine: engine, bottle: b), bottle: b)
                try Task.checkCancellation()
                separateUserFolders(log: log)
                fm.createFile(atPath: readyMarker.path, contents: nil)
                return
            }
            log.info(.setup, "windows.choice", ["what": "delete and make again", "reason": "unfinished and without Steam"])
            await stop(engine: engine, log: log, why: "unfinished environment")
            try store.delete(LanternHome.bottleName)
        }
        log.info(.setup, "windows.create", ["engine": engine.id, "graphics": "dxmt"])
        let made = try await store.create(name: LanternHome.bottleName, engine: engine, renderer: .dxmt)
        try Task.checkCancellation()
        separateUserFolders(log: log)
        fm.createFile(atPath: made.url.appending(path: ".lantern-ready").path, contents: nil)
    }

    func installSteam(engine: InstalledEngine, recipe: Recipe, log: @escaping @Sendable (String) -> Void) async throws {
        guard let b = bottle() else { throw HighballError.missing("environment") }
        // A runner's own copy of the settings is saved at the end, so nothing else may change them meanwhile.
        var runner = RecipeRunner(paths: paths, engine: engine, bottle: b)
        _ = try await runner.apply(recipe, resolve: nil, log: log)
        try Task.checkCancellation()
        guard isSteamInstalled() else { throw LanternError("Steam's installer ended early. Try again.") }
    }

    /// Wine links Desktop, Documents, Downloads, Music, Pictures and Videos to the Mac's own folders.
    /// Each link becomes a real folder inside the environment. Only links are removed, never what they
    /// point at, and nothing changes while a Windows program runs. Drive Z: still shows the whole Mac.
    func separateUserFolders(log: RunLog = .disabled) {
        let fm = FileManager.default
        guard let b = bottle(), ProcessTable.isIdle(prefix: url) else { return }
        let inside = url.resolvingSymlinksInPath().path + "/"
        var changed: [String] = []
        for user in UserFolders.userDirectories(driveC: b.driveC) {
            for name in ["Desktop", "Documents", "Downloads", "Music", "Pictures", "Videos"] {
                let folder = user.appending(path: name)
                guard (try? fm.destinationOfSymbolicLink(atPath: folder.path)) != nil,
                      !(folder.resolvingSymlinksInPath().path + "/").hasPrefix(inside) else { continue }
                // unlink removes the link itself and refuses a real folder.
                guard unlink(folder.path) == 0 else { log.warn(.app, "folders.separate_failed", ["folder": name, "errno": Int(errno)]); continue }
                do { try fm.createDirectory(at: folder, withIntermediateDirectories: false); changed.append(name) }
                catch { log.warn(.app, "folders.separate_failed", ["folder": name, "error": LogError.describe(error)]) }
            }
        }
        if !changed.isEmpty { log.info(.app, "folders.separated", ["folders": changed]) }
    }

    /// Ends this environment's processes and no others. Does nothing when none run.
    func stop(engine: InstalledEngine?, log: RunLog = .disabled, why: String = "") async {
        let act = RunLog.action, began = ProcessInfo.processInfo.systemUptime
        await offload {
            guard Self.mayHaveProcesses(prefix: url) else { return log.write(.debug, .steam, "env.stop_skipped", ["why": why, "reason": "nothing runs"], act: act) }
            let pids = ProcessTable.processes(ofPrefix: url)
            guard !pids.isEmpty else { return log.write(.debug, .steam, "env.stop_skipped", ["why": why, "reason": "nothing runs"], act: act) }
            let names = Dictionary(grouping: pids.compactMap { pid in ProcessTable.commandLineAndEnvironment(of: pid).map { Running(pid: pid, arguments: $0.arguments).name } }, by: { $0 })
            log.write(.info, .steam, "env.stop", ["why": why, "procs": pids.count, "programs": names.keys.sorted()], act: act)
            var forced: [pid_t] = []
            if let engine, let b = bottle() {
                do { forced = try WineRunner(paths: paths, engine: engine, bottle: b).kill() }
                catch { log.write(.warn, .steam, "env.stop_failed", ["error": LogError.describe(error)], act: act) }
            } else { forced = ProcessTable.terminate(pids) }
            let left = ProcessTable.processes(ofPrefix: url).count
            log.write(left == 0 ? .info : .warn, .steam, "env.stopped", ["ended_by_hand": forced.count, "left": left,
                      "dur": LogFormat.seconds(ProcessInfo.processInfo.systemUptime - began)], act: act)
        }
    }

    /// A cheap first look: Wine makes a server folder for a prefix before anything runs in it.
    static func mayHaveProcesses(prefix: URL) -> Bool {
        guard let dir = ProcessTable.serverDirectory(forPrefix: prefix) else { return false }
        return FileManager.default.fileExists(atPath: dir.path)
    }

    // MARK: What is running

    struct Activity: Equatable, Sendable {
        var steamRunning = false
        /// Steam folder names (lowercased) of the games with a live process.
        var gameFolders: Set<String> = []
        mutating func add(_ role: Role) {
            switch role { case .steam: steamRunning = true; case let .game(folder): gameFolders.insert(folder); case .other: break }
        }
    }

    /// What one Windows process is, read from its command line.
    enum Role: Equatable, Sendable {
        case steam, game(folder: String), other
        init(arguments: [String]) {
            self = .other
            guard let program = arguments.first else { return }
            if WineRunner.isSteamExecutable(program) || program.lowercased() == "steam.exe" { self = .steam; return }
            if SteamRestart.isClientProcess(argv0: program) { return }
            let line = arguments.joined(separator: " ").replacingOccurrences(of: "\\", with: "/").lowercased()
            guard let r = line.range(of: "steamapps/common/") else { return }
            let folder = line[r.upperBound...].prefix { $0 != "/" }
            // Steam's own redistributable installers live beside the games.
            if !folder.isEmpty, folder != "steamworks shared" { self = .game(folder: String(folder)) }
        }
    }

    func activity() -> Activity { look().activity }

    /// One Windows process, by program name only: command lines can hold sign-in data.
    struct Running: Equatable, Sendable {
        let pid: pid_t
        let name: String
        /// The Steam folder (lowercased) of the game it belongs to.
        let gameFolder: String?
        var isSteam: Bool { name.lowercased() == "steam.exe" }
        init(pid: pid_t, arguments: [String]) { self.init(pid: pid, arguments: arguments, role: Role(arguments: arguments)) }
        fileprivate init(pid: pid_t, arguments: [String], role: Role) {
            self.pid = pid
            let program = arguments.first ?? ""
            name = String((program.split(whereSeparator: { $0 == "\\" || $0 == "/" }).last ?? "unknown").prefix(60))
            gameFolder = if case let .game(folder) = role { folder } else { nil }
        }
    }

    /// What runs, from one pass over the process table.
    func look() -> (activity: Activity, running: [Running]) {
        guard Self.mayHaveProcesses(prefix: url) else { return (Activity(), []) }
        let prefix = url.resolvingSymlinksInPath().path
        var activity = Activity(), running: [Running] = []
        for pid in Self.engineProcesses(under: paths.home.appending(path: "engines")) {
            guard let info = ProcessTable.commandLineAndEnvironment(of: pid), let declared = info.environment["WINEPREFIX"],
                  URL(fileURLWithPath: declared).resolvingSymlinksInPath().path == prefix else { continue }
            let role = Role(arguments: info.arguments)
            activity.add(role)
            running.append(Running(pid: pid, arguments: info.arguments, role: role))
        }
        return (activity, running)
    }

    /// Processes whose program file is in Lantern's engines. Reading every command line on the Mac cost
    /// five times as much, every few seconds, during a game. Stop keeps the kit's full scan.
    static func engineProcesses(under engines: URL) -> [pid_t] {
        // realpath, not resolvingSymlinksInPath: that one drops /private, which the kernel's paths keep.
        guard let real = realpath(engines.path, nil) else { return [] }
        defer { free(real) }
        return ProcessList.inside(String(cString: real) + "/")
    }

    static func activity(commandLines: [[String]]) -> Activity {
        var out = Activity()
        for arguments in commandLines { out.add(Role(arguments: arguments)) }
        return out
    }
}

/// Runs blocking work off the cooperative thread pool.
func offload<T: Sendable>(qos: DispatchQoS.QoSClass = .utility, _ body: @escaping @Sendable () -> T) async -> T {
    await withCheckedContinuation { c in DispatchQueue.global(qos: qos).async { c.resume(returning: body()) } }
}
