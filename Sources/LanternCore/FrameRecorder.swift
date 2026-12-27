import Foundation
import HighballKit

/// `lantern-check fps`. Watches from outside: it starts and stops nothing but Apple's `log` tool.
public enum FrameCommand {
    public struct Failure: Error { public let text: String }

    /// Everything after `lantern-check fps`. Returns what to print at the end.
    public static func run(_ words: [String], options: [String: String], home: URL?, log: RunLog, say: @escaping @Sendable (String) -> Void) async throws -> String {
        do {
            switch words.first {
            case "record": return try await record(options, home: home, log: log, say: say)
            case "list": return list(home: home)
            case "report":
                guard let found = find(words.dropFirst().first, in: FrameRecording.all(home: home)) else { throw LanternError("No such recording. Try: lantern-check fps list") }
                return found.recording.report()
            case "compare": return try compare(Array(words.dropFirst()), home: home)
            case "read":
                guard words.count == 2 else { throw LanternError("read needs a file with metal-HUD lines") }
                return try read(URL(fileURLWithPath: (words[1] as NSString).expandingTildeInPath))
            default: throw LanternError("fps takes record, list, report, compare or read")
            }
        } catch let error as LanternError { throw Failure(text: error.message) }
    }

    // MARK: Looking at recordings

    static func list(home: URL?) -> String {
        let all = FrameRecording.all(home: home)
        return all.isEmpty ? "nothing recorded yet" : all.map { "\($0.name)  \($0.recording.label)  \($0.recording.game)  \($0.recording.runs.count) runs" }.joined(separator: "\n")
    }

    /// By file name, or the newest with that label. Nil asks for the newest of all.
    static func find(_ what: String?, in all: [(name: String, recording: FrameRecording)]) -> (name: String, recording: FrameRecording)? {
        guard let what else { return all.last }
        return all.last { $0.name == what } ?? all.last { $0.recording.label == what }
    }

    /// `compare A B` takes the A before B and, when there is one, the A after it. A third name says which that is.
    static func pick(_ names: [String], in all: [(name: String, recording: FrameRecording)]) throws -> (FrameRecording, FrameRecording, FrameRecording?) {
        guard (2...3).contains(names.count) else { throw LanternError("compare needs a baseline and a change, such as: compare borderless fullscreen") }
        guard let b = find(names[1], in: all) else { throw LanternError("Nothing is recorded as \(names[1]).") }
        let at = b.recording.started
        guard let a = find(names[0], in: all.filter { $0.recording.started < at }) else { throw LanternError("No \(names[0]) was recorded before \(names[1]).") }
        // The first one after the change: a later session is another day.
        let after = all.filter { $0.recording.started > at }, last = names.count == 3 ? names[2] : names[0]
        let again = after.first { $0.name == last } ?? after.first { $0.recording.label == last }
        if names.count == 3, again == nil { throw LanternError("No \(last) was recorded after \(names[1]).") }
        return (a.recording, b.recording, again?.recording)
    }
    private static func compare(_ names: [String], home: URL?) throws -> String {
        let (a, b, again) = try pick(names, in: FrameRecording.all(home: home))
        return "\(a.label) against \(b.label), \(a.game)\n" + FrameComparison(a, b, again: again).report()
    }

    /// Figures for a file with HUD lines in it, one part per process. Saves nothing.
    static func read(_ file: URL) throws -> String {
        guard let data = try? Data(contentsOf: file) else { throw LanternError("That file can't be read.") }
        let text = String(decoding: data, as: UTF8.self)
        let isJSON = text.contains("\"eventMessage\""), found = isJSON ? HUDText.systemLog(text, pids: nil) : HUDText.output(text, pids: nil)
        var out = ["\(found.lines.count) lines read, \(found.odd) unreadable\(found.oddExample.map { ", such as: \($0)" } ?? "")"]
        for (pid, lines) in Dictionary(grouping: found.lines, by: \.pid).sorted(by: { $0.key < $1.key }) {
            let times = lines.map(\.at), first = lines.min { $0.at < $1.at }!
            // A program's first interval is the time since the Mac started, so that line only marks the beginning.
            let window = times.min()!.addingTimeInterval(first.covers > 600_000 ? 0 : -first.covers / 1000)...times.max()!
            out += FrameRecording.text(.init(name: "process \(pid)", stats: .make(lines: lines, shaders: found.shaders, window: window)))
            if let slowest = FrameStats.slowest(lines: lines, shaders: found.shaders, window: window) { out += FrameRecording.text(.init(name: "slowest 30 s", stats: slowest)) }
        }
        return out.joined(separator: "\n")
    }

    // MARK: Recording

    private static func record(_ options: [String: String], home: URL?, log: RunLog, say: @escaping @Sendable (String) -> Void) async throws -> String {
        let routine = options["--routine"] != nil
        func number(_ key: String, _ usual: Double) throws -> Double {
            guard let raw = options[key] else { return usual }
            guard let n = Double(raw), n.isFinite, n >= 0 else { throw LanternError("\(key) needs a number") }
            return n
        }
        guard let label = options["--label"], !label.isEmpty, label.count <= 60, !label.contains(where: \.isNewline) else { throw LanternError("Give the run a short --label, such as: --label borderless") }
        let runs = try number("--runs", routine ? 3 : 1)
        guard runs == runs.rounded() else { throw LanternError("--runs needs a whole number") }
        let blocks = options["--blocks"].map { $0.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } } ?? (routine ? FrameSchedule.routine : [])
        let schedule = try FrameSchedule(delay: number("--delay", routine ? 150 : 20), seconds: number("--seconds", routine ? 120 : 60), runs: Int(min(runs, 1000)), blocks: blocks)

        let paths = LanternHome.paths(home: home), windows = WindowsEnvironment(paths: paths)
        guard let bottle = windows.bottle() else { throw LanternError(Messages.finishSetup) }
        let running = windows.look().running.filter { $0.gameFolder != nil }
        guard let folder = running.first?.gameFolder else { throw LanternError("No game is running in Lantern. Start it with Play first.") }
        let programs = running.filter { $0.gameFolder == folder }, pids = Set(programs.map(\.pid))
        let game = SteamLibrary.games(in: bottle).first { $0.installdir.lowercased() == folder }
        // One known switch is looked at, nothing else of the game's environment.
        guard programs.contains(where: { ProcessTable.commandLineAndEnvironment(of: $0.pid)?.environment["MTL_HUD_LOG_ENABLED"] == "1" }) else {
            throw LanternError("This game was started without frame times. In Lantern's settings turn on Record frame times, quit the game and press Play. Steam restarts once and asks for your Family View PIN.")
        }

        let area = LogArea.game(game?.appid ?? 0)
        let span = log.span(area, "fps.record", ["label": label, "runs": schedule.runs, "seconds": Int(schedule.seconds), "delay": Int(schedule.delay), "blocks": blocks.isEmpty ? nil : blocks])
        var result = "failed"
        defer { span.end(result) }

        let marks = GameEnd.marks(in: paths.logs), began = Date()
        let system = SystemLog(pids: pids, seconds: schedule.length + 3)
        defer { system.stop() }
        say("Recording \(game?.name ?? folder). Start a phone timer now, go to the game, and leave Lantern open.")
        schedule.plan().forEach(say)

        var recording = FrameRecording(label: label, note: options["--note"], game: game?.name ?? folder, started: began, engine: bottle.settings.engineID,
                                       settings: PlaySettings.load(from: paths.home.appending(path: "settings.json")))
        let own = OtherPrograms.ownFolders(home: paths.home)
        try await wait(until: schedule.start(ofRun: 0, from: began))
        var before = OtherPrograms.take(leavingOut: pids)
        for i in 0..<schedule.runs {
            try await wait(until: schedule.start(ofRun: i + 1, from: began))
            let now = HealthReading.take(running: programs, home: paths.home, others: true)
            var run = FrameRecording.Run(number: i + 1, started: schedule.start(ofRun: i, from: began), blocks: [])
            run.mac = .init(thermal: now.thermal, memoryPressure: now.pressure, swapMB: Int(now.swapBytes / 1_000_000))
            if let others = now.others {
                run.macIdlePercent = others.idle(since: before)
                run.otherApps = Array(others.shares(since: before, leavingOut: own).prefix(5))
                before = others
            }
            recording.runs.append(run)
        }
        // The HUD writes at least once a second, so the last line comes a moment later.
        try await Task.sleep(for: .seconds(2.5))
        let ended = Date()
        let fromSystem = system.finish()
        let fromWine = await offload { output(in: paths.logs, since: marks, pids: pids) }
        let shaders = await offload { SystemLog.shaders(pids: pids, from: began, to: ended) }

        let found = choose(fromWine, fromSystem)
        recording.source = found.source; recording.lines = found.lines.count; recording.oddLines = found.odd
        recording.oddExample = found.example.map(LogRedactor().clean)
        for i in recording.runs.indices {
            recording.runs[i].blocks = schedule.windows(ofRun: i, from: began).map { .init(name: $0.name, stats: .make(lines: found.lines, shaders: shaders, window: $0.window)) }
            // A match has calm and fights in it; its average alone says little about the fights.
            if schedule.blocks.isEmpty, let window = schedule.windows(ofRun: i, from: began).first?.window,
               let slowest = FrameStats.slowest(lines: found.lines, shaders: shaders, window: window) {
                recording.runs[i].blocks.append(.init(name: "slowest 30 s", stats: slowest))
            }
        }
        let gone = pids.allSatisfy { kill($0, 0) != 0 }
        let complete = recording.runs.filter { !$0.blocks.isEmpty && $0.blocks.allSatisfy(\.stats.isComplete) }.count
        let level: LogLevel = found.lines.isEmpty ? .warn : .info
        for run in recording.runs {
            for b in run.blocks {
                log.info(area, "fps.block", ["label": label, "run": run.number, "block": b.name, "avg_fps": b.stats.averageFPS, "low1_fps": b.stats.low1FPS, "longest_ms": b.stats.longestMS,
                                             "over25_per_min": b.stats.over25PerMinute, "gpu_ms": b.stats.gpuMedianMS, "coverage_pct": Int(min(b.stats.coverage, 99) * 100)])
            }
        }
        log.write(level, area, "fps.source", ["from": found.source.isEmpty ? "nothing" : found.source, "lines": found.lines.count, "odd": found.odd, "game_gone": gone ? true : nil])
        let file: URL
        do { file = try recording.save(home: home) }
        catch { throw LanternError("The recording could not be saved: \(LogError.describe(error))\n\(recording.report())") }
        result = found.lines.isEmpty ? "no frame times" : "ok"
        var out = recording.report()
        if found.lines.isEmpty { out += "\nNo frame times came through. Lantern has to stay open from Play to the end; quit the game, press Play and try again." }
        else if complete < recording.runs.count { out += "\n\(recording.runs.count - complete) of \(recording.runs.count) runs are incomplete." }
        if gone { out += "\nThe game had ended by the end of the recording." }
        return out + "\n\nsaved: \(file.path)"
    }

    /// Wine's file has every frame. The system log is the second choice: on macOS 26.2 it only gives an average.
    static func choose(_ wine: HUDText.Found, _ system: HUDText.Found) -> (lines: [HUDText.Line], source: String, odd: Int, example: String?) {
        func main(_ found: HUDText.Found) -> [HUDText.Line] {
            // A game can have a helper that draws too. The one with the most frames is the game.
            func size(_ lines: [HUDText.Line]) -> (Int, Int) { (lines.reduce(0) { $0 + $1.frames.count }, lines.count) }
            return Dictionary(grouping: found.lines, by: \.pid).values.max { size($0) < size($1) } ?? []
        }
        let a = main(wine), b = main(system)
        if !a.isEmpty { return (a, "Wine's file", wine.odd, wine.oddExample) }
        if !b.isEmpty { return (b, "the system log", system.odd, system.oddExample) }
        return ([], "", wine.odd + system.odd, wine.oddExample ?? system.oddExample)
    }

    /// The HUD lines written to Wine's files since `marks`. Other lines are passed over and go nowhere.
    static func output(in logs: URL, since marks: [String: Int64], pids: Set<pid_t>) -> HUDText.Found {
        var out = HUDText.Found()
        for (name, size) in GameEnd.marks(in: logs).sorted(by: { $0.key < $1.key }) {
            let from = marks[name] ?? 0
            guard size > from, let h = try? FileHandle(forReadingFrom: logs.appending(path: name)) else { continue }
            defer { try? h.close() }
            guard (try? h.seek(toOffset: UInt64(from))) != nil, let data = try? h.read(upToCount: Int(min(size - from, 300_000_000))) else { continue }
            let found = HUDText.output(String(decoding: data, as: UTF8.self), pids: pids)
            out.lines += found.lines; out.odd += found.odd; out.oddExample = out.oddExample ?? found.oddExample
        }
        return out
    }

    private static func wait(until date: Date) async throws {
        let left = date.timeIntervalSinceNow
        if left > 0 { try await Task.sleep(for: .seconds(left)) }
    }
}

/// Apple's `log` tool, asked only for Metal HUD entries of the given processes.
final class SystemLog: @unchecked Sendable {
    static func predicate(pids: Set<pid_t>, _ what: String) -> String {
        "(" + pids.sorted().map { "processIdentifier == \($0)" }.joined(separator: " OR ") + ") AND (\(what))"
    }
    private let process = Process(), pipe = Pipe(), lock = NSLock(), over = DispatchSemaphore(value: 0)
    private var data = Data()
    private let pids: Set<pid_t>

    init(pids: Set<pid_t>, seconds: TimeInterval) {
        self.pids = pids
        process.executableURL = URL(fileURLWithPath: "/usr/bin/log")
        // The time limit ends it even if this program is killed.
        process.arguments = ["stream", "--style", "ndjson", "--timeout", String(Int(seconds.rounded(.up)) + 30),
                             "--predicate", Self.predicate(pids: pids, #"eventMessage BEGINSWITH "metal-HUD""#)]
        process.standardOutput = pipe; process.standardError = FileHandle.nullDevice; process.standardInput = FileHandle.nullDevice
        process.qualityOfService = .utility
        guard (try? process.run()) != nil else { over.signal(); return }
        DispatchQueue.global(qos: .utility).async { [self] in
            while true {
                let chunk = pipe.fileHandleForReading.availableData
                if chunk.isEmpty { break }
                lock.lock(); data.append(chunk); lock.unlock()
            }
            over.signal()
        }
    }

    func stop() { if process.isRunning { process.terminate() } }

    func finish() -> HUDText.Found {
        stop()
        _ = over.wait(timeout: .now() + 3)
        lock.lock(); defer { lock.unlock() }
        return HUDText.systemLog(String(decoding: data, as: UTF8.self), pids: pids)
    }

    /// Shader compilations are signposts, which `log stream` leaves out; `log show` has them. Nil when it can't be asked.
    static func shaders(pids: Set<pid_t>, from: Date, to: Date) -> [HUDText.Shader]? {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/log")
        p.arguments = ["show", "--signpost", "--style", "ndjson", "--start", "@\(Int(from.timeIntervalSince1970))", "--end", "@\(Int(to.timeIntervalSince1970) + 1)",
                       "--predicate", predicate(pids: pids, #"subsystem == "com.apple.metal.hud""#)]
        p.standardOutput = pipe; p.standardError = FileHandle.nullDevice; p.standardInput = FileHandle.nullDevice
        p.qualityOfService = .background
        guard (try? p.run()) != nil else { return nil }
        let limit = DispatchWorkItem { if p.isRunning { p.terminate() } }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 120, execute: limit)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit(); limit.cancel()
        guard p.terminationStatus == 0 else { return nil }
        return HUDText.systemLog(String(decoding: data, as: UTF8.self), pids: pids).shaders
    }
}
