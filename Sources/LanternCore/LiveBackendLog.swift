import Foundation
import HighballKit

/// What the log remembers between two looks at the environment.
struct ActivityWatch {
    struct Game { let title: String; let since: TimeInterval; let date: Date; let marks: [String: Int64] }
    struct Download { var first: Int64; var firstAt: TimeInterval; var bytes: Int64; var at: TimeInterval; var stalled = false }
    var looked = false
    var programs: [pid_t: (program: WindowsEnvironment.Running, since: TimeInterval)] = [:]
    var kit = KitLogs()
    var health = HealthLog()
    var load = BackgroundLoad()
    var engineID = ""
    var macGameMode: MacGameMode?
    var steamSince: TimeInterval?
    var runningGames: [Int: Game] = [:]
    var downloads: [Int: Download] = [:]
    var downloadsCheckedAt = -Double.infinity
    var rate = ""
    var ended: [GameEnd] = []
    var stopping = false
}

/// Turns what the backend sees into lines. Nothing here changes what the app does.
extension LiveBackend {
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    /// Every change the interface gets to see, once.
    func logChanges(from old: BackendSnapshot, to new: BackendSnapshot) {
        guard log.isEnabled else { return }
        for step in SetupStep.allCases where Self.word(old.steps[step]) != Self.word(new.steps[step]) {
            log.info(.setup, "step.state", ["step": step.rawValue, "from": Self.word(old.steps[step]), "to": Self.word(new.steps[step])])
        }
        if old.steps != new.steps {
            let steps = Dictionary(uniqueKeysWithValues: SetupStep.allCases.map { ($0.rawValue, Self.word(new.steps[$0])) })
            log.change { $0.steps = steps }
        }
        if old.steamRunning != new.steamRunning {
            let ran = watch.steamSince.map { LogFormat.seconds(now - $0) }
            log.info(.steam, "steam.state", ["running": new.steamRunning, "ran": new.steamRunning ? nil : ran, "busy_with": area == .app ? nil : area.name])
            watch.steamSince = new.steamRunning ? now : nil
        }
        if old.steamOpening != new.steamOpening { log.info(.steam, "steam.opening", ["now": new.steamOpening]) }
        if old.macSteamRunning != new.macSteamRunning { log.info(.steam, "mac_steam.state", ["running": new.macSteamRunning]) }
        if !old.hasLooked, new.hasLooked {
            log.info(.steam, "library.loaded", ["games": new.games.count, "installed": new.games.filter { $0.status != .notInstalled }.count, "signed_in": new.isSignedIn])
        }
        if new.hasLooked, !old.hasLooked || old.guideStep != new.guideStep { log.info(.app, "guide.step", ["now": new.guideStep.map { "\($0)" } ?? "over"]) }
        if old.games != new.games { logGames(from: old.games, to: new.games) }
        let running = new.games.filter { $0.status == .running }.map(\.title), steam = new.steamRunning
        if old.steamRunning != steam || old.games.filter({ $0.status == .running }).map(\.title) != running {
            log.change { $0.steamRunning = steam; $0.gamesRunning = running }
        }
        if !new.steamRunning, running.isEmpty { watch.health.reset() }
        if let problem = old.problem, new.problem == nil { log.debug(.app, "problem.cleared", ["text": problem]) }
        if old.settings != new.settings {
            for (key, a, b) in Self.settings(old.settings, new.settings) where a != b { log.info(.app, "settings.change", ["key": key, "from": a, "to": b]) }
        }
    }

    private func logGames(from old: [GameInfo], to new: [GameInfo]) {
        let before = Dictionary(old.map { ($0.appID, $0) }, uniquingKeysWith: { $1 })
        for game in new {
            let was = before[game.appID].map { Self.word($0.status) }, now = Self.word(game.status)
            if was == nil {
                log.info(.steam, "library.game", ["app": game.appID, "title": game.title, "status": now, "rating": game.rating.rawValue, "size_gb": game.sizeOnDisk.map { Double($0) / 1e9 }])
            } else if was != now {
                log.info(.game(game.appID), "game.state", ["title": game.title, "from": was, "to": now])
            }
            guard was != now else { continue }
            if game.status == .running { watch.runningGames[game.appID] = .init(title: game.title, since: self.now, date: Date(), marks: GameEnd.marks(in: paths.logs)) }
            else if let ended = watch.runningGames.removeValue(forKey: game.appID) {
                watch.ended.append(GameEnd(appID: game.appID, title: ended.title, ran: self.now - ended.since, marks: ended.marks, startedAt: ended.date,
                                           stopped: watch.stopping, endedAt: self.now))
            }
        }
        for gone in old where !new.contains(where: { $0.appID == gone.appID }) { log.info(.steam, "library.removed", ["app": gone.appID, "title": gone.title]) }
    }

    /// Processes that came or went, files the kit made, and the periodic sample.
    func note(running: [WindowsEnvironment.Running], kit: KitLogs.Found, health: HealthReading?, engineID: String, macGameMode: MacGameMode? = nil) {
        let act = RunLog.action
        if !watch.looked, !running.isEmpty {
            log.info(.steam, "env.found_running", ["procs": running.count, "steam": running.contains(where: \.isSteam), "games": Set(running.compactMap(\.gameFolder)).sorted(),
                                                   "what": "started before this run; Lantern follows it"])
        }
        watch.looked = true
        let ids = Set(running.map(\.pid))
        for p in running where watch.programs[p.pid]?.program != p {
            watch.programs[p.pid] = (p, now)
            log.write(.info, place(of: p), "proc.start", ["pid": p.pid, "program": p.name], act: act)
        }
        for (pid, old) in watch.programs where !ids.contains(pid) {
            watch.programs[pid] = nil
            log.write(.info, place(of: old.program), "proc.end", ["pid": pid, "program": old.program.name, "ran": LogFormat.seconds(now - old.since)], act: act)
        }
        watch.kit.apply(kit, area: area, act: act, log: log)
        if watch.runningGames.isEmpty { watch.load = BackgroundLoad() }   // the next game gets its own notice
        if let health {
            let apps = watch.health.write(health, games: watch.runningGames.values.map(\.title).sorted(), ownFolders: OtherPrograms.ownFolders(home: paths.home), to: log)
            if let apps, !watch.runningGames.isEmpty { note(load: watch.load.add(apps, cores: ProcessInfo.processInfo.activeProcessorCount)) }
        }
        if let mode = macGameMode, mode != watch.macGameMode {
            log.write(.info, .health, "mac_game_mode", ["status": mode.word, "was": watch.macGameMode?.word, "full_screen_game": mode.hasFullScreenGame], act: nil)
            watch.macGameMode = mode
        }
        if engineID != watch.engineID, !engineID.isEmpty {
            watch.engineID = engineID
            log.info(.app, "engine", ["id": engineID])
            log.change { $0.engine = engineID }
        }
    }

    private func note(load: BackgroundLoad.Change) {
        switch load {
        case .none: break
        case let .heavy(names, share): log.write(.info, .health, "other_apps.heavy", ["apps": names, "mac_pct": Int(share * 100)], act: nil)
        case .calm: log.write(.info, .health, "other_apps.calm", act: nil)
        }
    }

    private func place(of program: WindowsEnvironment.Running) -> LogArea {
        guard let folder = program.gameFolder, let game = installedGames.first(where: { $0.installdir.lowercased() == folder }) else { return .steam }
        return .game(game.appid)
    }

    /// How Steam's own downloads advance: at most one line per game every 15 seconds, and one when they stand still.
    func noteDownloads() async {
        let active = snapshot.games.filter(\.status.isInstalling).map(\.appID)
        for id in watch.downloads.keys where !active.contains(id) {
            guard let d = watch.downloads.removeValue(forKey: id) else { continue }
            let took = d.at - d.firstAt
            log.info(.game(id), "download.over", ["mb_seen": LogFormat.megabytes(d.bytes - d.first), "dur": LogFormat.seconds(now - d.firstAt),
                                                  "mb_per_s": took > 1 ? LogFormat.megabytes(d.bytes - d.first) / took : nil])
        }
        guard !active.isEmpty, now - watch.downloadsCheckedAt >= 14 else { return }
        watch.downloadsCheckedAt = now
        if let root = installedGames.first(where: { active.contains($0.appid) })?.libraryRoot {
            // Steam saves a download's progress rarely, but notes its speed once a minute.
            let file = root.appending(path: "logs/content_log.txt")
            if let found = await offload({ Self.lastRate(in: file) }), found.line != watch.rate {
                watch.rate = found.line
                log.info(active.count == 1 ? .game(active[0]) : .steam, "download.rate", ["mb_per_s": found.megabits / 8, "source": "Steam's content_log.txt"])
            }
        }
        for id in active {
            guard let root = installedGames.first(where: { $0.appid == id })?.libraryRoot else { continue }
            let file = root.appending(path: "steamapps/appmanifest_\(id).acf")
            guard let bytes = await offload({ (try? String(contentsOf: file, encoding: .utf8)).flatMap(GameRules.downloadBytes) }) else { continue }
            guard var d = watch.downloads[id] else {
                watch.downloads[id] = .init(first: bytes.have, firstAt: now, bytes: bytes.have, at: now)
                log.info(.game(id), "download.found", ["mb": LogFormat.megabytes(bytes.have), "total_mb": LogFormat.megabytes(bytes.want)])
                continue
            }
            if bytes.have != d.bytes {
                log.info(.game(id), "download.progress", ["mb": LogFormat.megabytes(bytes.have), "total_mb": LogFormat.megabytes(bytes.want),
                         "pct": Int(bytes.have * 100 / bytes.want), "mb_per_s": LogFormat.megabytes(max(0, bytes.have - d.bytes)) / (now - d.at)])
                d.bytes = bytes.have; d.at = now; d.stalled = false
            } else if !d.stalled, now - d.at > 90 {
                d.stalled = true
                log.info(.game(id), "download.still", ["mb": LogFormat.megabytes(bytes.have), "for": LogFormat.seconds(now - d.at), "reason": "paused, unpacking, or Steam has not saved its progress"])
            }
            watch.downloads[id] = d
        }
    }

    /// Says how a game ended, a moment later: Steam writes the exit code only after its process is gone.
    func noteEnded() async {
        let due = watch.ended.filter { now - $0.endedAt >= 2 }
        watch.ended.removeAll { e in due.contains { $0.appID == e.appID && $0.endedAt == e.endedAt } }
        for end in due {
            let logs = paths.logs, root = installedGames.first { $0.appid == end.appID }?.libraryRoot
            let traces = await offload { end.traces(logs: logs, steamRoot: root) }
            let crashed = !end.stopped && (!traces.crashLines.isEmpty || (end.isShort && (traces.exitCode ?? 0) != 0))
            let level: LogLevel = crashed ? .warn : .info, area = LogArea.game(end.appID)
            log.write(level, area, "game.ended", ["title": end.title, "ran": LogFormat.seconds(end.ran), "under_2_min": end.isShort, "code": traces.exitCode.map(String.init) ?? "unknown",
                      "stopped_by_player": end.stopped, "looks_like": crashed ? "a crash" : "a normal end", "crash_lines": traces.crashLines.count], act: nil)
            for line in traces.crashLines { log.write(level, area, "game.crash_line", ["text": line.text, "file": "logs/\(line.file)"], act: nil) }
        }
    }

    /// `[2026-12-26 14:24:31] Current download rate: 418.834 Mbps`
    static func lastRate(in file: URL) -> (line: String, megabits: Double)? {
        for line in FileTail.text(file, last: 16_384).split(whereSeparator: \.isNewline).reversed() {
            if let m = line.firstMatch(of: #/^\[[^\]]+\] Current download rate: ([\d.]+) Mbps/#), let rate = Double(m.1) { return (String(m.0), rate) }
        }
        return nil
    }

    // MARK: Words

    static func word(_ state: StepState?) -> String {
        switch state { case .done: "done"; case .running: "running"; case .failed: "failed"; case .waiting, nil: "waiting" }
    }
    static func word(_ status: GameInfo.Status) -> String {
        switch status { case .notInstalled: "not installed"; case .installing: "installing"; case .updateNeeded: "update needed"; case .ready: "ready"; case .running: "running" }
    }
    static func settings(_ a: PlaySettings, _ b: PlaySettings) -> [(String, String, String)] {
        [("graphics", a.graphics.rawValue, b.graphics.rawValue), ("fps_cap", "\(a.fpsCap ?? 0)", "\(b.fpsCap ?? 0)"),
         ("retina", "\(a.retina)", "\(b.retina)"), ("hud", "\(a.showPerformanceHUD)", "\(b.showPerformanceHUD)"),
         ("record_frame_times", "\(a.recordFrameTimes)", "\(b.recordFrameTimes)"), ("warn_other_apps", "\(a.warnsAboutOtherApps)", "\(b.warnsAboutOtherApps)"),
         ("game_names", "\(a.gameNames)", "\(b.gameNames)"), ("mac_game_mode", "\(a.macGameMode)", "\(b.macGameMode)")]
    }

    /// How a program Lantern started ended. One that Stop ended is not a problem.
    static func launchEnded(_ r: LaunchResult, resumed: Bool = false, _ area: LogArea, _ act: Int?, _ log: RunLog) {
        let bad = r.crashedEarly && !Task.isCancelled
        log.write(bad ? .warn : .info, area, "launch.end", ["code": r.exitStatus, "dur": LogFormat.seconds(r.duration), "stopped": Task.isCancelled,
                  "resumed_after_crash": resumed ? true : nil, "file": "logs/\(r.log.lastPathComponent)", "note": r.note], act: act)
    }

    /// The kit's own remarks among a program's output.
    static func note(_ line: String, _ area: LogArea, _ act: Int?, _ log: RunLog) {
        guard line.hasPrefix("note: ") || line.hasPrefix("Steam's updater hit") else { return }
        log.write(.info, area, "kit.note", ["text": line], act: act)
    }

    /// The kit's rules for its own files, minus the ones that are not a launch.
    static func pruneKitLogs(in folder: URL) -> Int {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys))) ?? []
        let entries = files.compactMap { url -> LogPruner.Entry? in
            guard KitLogs.isKitLog(url.lastPathComponent), let v = try? url.resourceValues(forKeys: keys), v.isRegularFile == true else { return nil }
            return .init(url: url, size: Int64(v.fileSize ?? 0), modified: v.contentModificationDate ?? .distantPast)
        }
        let old = LogPruner.plan(entries)
        for url in old { try? FileManager.default.removeItem(at: url) }
        return old.count
    }

    // MARK: Folders for the player

    /// The folder that holds every run, or the one above it when nothing was logged yet.
    public func logsFolder() async -> URL {
        if let runs = log.runsFolder, FileManager.default.fileExists(atPath: runs.path) { return runs }
        if !isUninstalling { try? FileManager.default.createDirectory(at: paths.logs, withIntermediateDirectories: true) }
        return paths.logs
    }
    public func dataFolder() async -> URL { paths.home }
}
