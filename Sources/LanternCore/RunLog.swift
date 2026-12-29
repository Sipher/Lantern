import Foundation

/// One run's log: a folder of files split by area, a list of problems and a small summary.
///
/// Callers only hand over a line; one serial queue formats, redacts and writes it. Lines are written
/// at most a second later, warnings and errors at once. When the disk refuses, lines are kept for a
/// while, then dropped and counted. Nothing here throws or waits, except `close`, for two seconds.
public final class RunLog: @unchecked Sendable {
    public enum Kind: String, Sendable { case app, check }

    /// Writes nothing. For previews, tests and commands that only look.
    public static let disabled = RunLog()
    /// The click or command that the current work belongs to. Child tasks inherit it; detached ones don't.
    @TaskLocal public static var action: Int?

    /// Where all runs live, or nil when disabled.
    public let runsFolder: URL?
    var isEnabled: Bool { runsFolder != nil }

    private let queue = DispatchQueue(label: "lantern.log", qos: .utility)
    private let lock = NSLock()
    private var actionCount = 0
    private var waiting = 0
    private var droppedByQueue = 0

    // Everything below belongs to the queue.
    private let folder: LogFolder?
    private let kind: Kind
    private let limits: LogLimits
    private let redactor: LogRedactor
    private let started: Date
    private var run: URL?
    private var files: [String: LogFile] = [:]
    private var flushPlanned = false
    private var retryAt: TimeInterval = 0
    private var dropped = 0
    private var reportedDrops = 0
    private var summary = LogSummary()
    private var summaryChanged = false
    private var summaryWrittenAt: TimeInterval = 0
    private var cpuNanoseconds: UInt64 = 0
    private var closed = false
    private var paused = false

    private init() {
        runsFolder = nil; folder = nil; kind = .check; limits = LogLimits(); redactor = LogRedactor(); started = Date()
    }

    /// Starts a run inside `home` (Lantern's data folder). Returns at once; the disk work follows on the queue.
    public init(home: URL? = nil, kind: Kind = .app, version: String = "dev", limits: LogLimits = LogLimits()) {
        let folder = LogFolder(logs: LanternHome.paths(home: home).logs)
        self.folder = folder
        self.kind = kind
        self.limits = limits
        redactor = LogRedactor()
        started = Date()
        runsFolder = folder.runs
        queue.async { [self] in begin(version: version) }
    }

    deinit { for f in files.values { f.close() } }

    // MARK: For callers

    public func debug(_ area: LogArea, _ event: String, _ fields: LogFields = [:]) { write(.debug, area, event, fields) }
    public func info(_ area: LogArea, _ event: String, _ fields: LogFields = [:]) { write(.info, area, event, fields) }
    public func warn(_ area: LogArea, _ event: String, _ fields: LogFields = [:]) { write(.warn, area, event, fields) }
    public func error(_ area: LogArea, _ event: String, _ fields: LogFields = [:]) { write(.error, area, event, fields) }

    /// Fields that are nil are left out. `act` is taken from the running task unless given.
    public func write(_ level: LogLevel, _ area: LogArea, _ event: String, _ fields: LogFields = [:], act: Int? = RunLog.action) {
        guard isEnabled else { return }
        var list: [(String, String)] = act.map { [("act", String($0))] } ?? []
        for (key, value) in fields { if let value { list.append((key, LogFormat.text(value))) } }
        let date = Date(), ready = list
        lock.lock()
        let full = waiting >= 20_000   // the disk hangs; memory must not grow with it
        if full { droppedByQueue += 1 } else { waiting += 1 }
        lock.unlock()
        guard !full else { return }
        queue.async { [self] in
            lock.lock(); waiting -= 1; lock.unlock()
            measured { append(date, level, area.name, event, ready) }
        }
    }

    public func nextAction() -> Int { lock.lock(); defer { lock.unlock() }; actionCount += 1; return actionCount }

    /// Runs `body` as a numbered action, or as part of the one already running.
    func asAction<T>(isolation: isolated (any Actor)? = #isolation, _ body: () async -> T) async -> T {
        guard isEnabled, Self.action == nil else { return await body() }
        return await Self.$action.withValue(nextAction()) { await body() }
    }

    /// Logs `<name>.start` now and `<name>.end` with the time it took when it ends.
    func span(_ area: LogArea, _ name: String, _ fields: LogFields = [:]) -> LogSpan {
        info(area, "\(name).start", fields)
        let span = LogSpan(log: self, area: area, name: name, act: Self.action)
        change { $0.begin(span.act, span.title, at: LogFormat.time(Date())) }
        return span
    }

    /// Changes the summary, on the queue.
    func change(_ edit: @escaping @Sendable (inout LogSummary) -> Void) {
        guard isEnabled else { return }
        queue.async { [self] in measured { edit(&summary); summaryChanged = true; planFlush() } }
    }

    /// Processor time the log itself has used, in milliseconds.
    func ownMilliseconds(_ then: @escaping @Sendable (Double) -> Void) {
        guard isEnabled else { return then(0) }
        queue.async { [self] in then(Double(cpuNanoseconds) / 1e6) }
    }

    /// Writes everything out and marks the run as ended. Waits two seconds at most.
    public func close(reason: String) {
        guard isEnabled else { return }
        let done = DispatchSemaphore(value: 0)
        queue.async { [self] in
            if !closed {
                append(Date(), .info, "app", "log.close", [("reason", reason), ("lines", String(files.values.reduce(0) { $0 + $1.lines }))])
                summary.ended = Self.stamp(Date()); summary.endReason = reason
                retryAt = 0
                flush(all: true)
                closed = true
            }
            done.signal()
        }
        _ = done.wait(timeout: .now() + 2)
    }

    /// Writes everything out, closes the files and then writes nothing until `resume`: a line would make the data folder again after it was moved away.
    func pause() async { await onQueue { self.flush(all: true); for f in self.files.values { f.close() }; self.paused = true } }
    func resume() async { await onQueue { self.paused = false } }
    private func onQueue(_ work: @escaping @Sendable () -> Void) async {
        guard isEnabled else { return }
        await withCheckedContinuation { done in queue.async { work(); done.resume() } }
    }

    /// Waits until everything handed over so far is on disk. For tests and command-line use.
    public func flush() { if isEnabled { queue.sync { flush(all: true) } } }
    /// This run's folder once it exists. For tests and command-line use.
    public var currentFolder: URL? { isEnabled ? queue.sync { run } : nil }

    // MARK: On the queue

    private func measured(_ body: () -> Void) {
        let before = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        body()
        cpuNanoseconds += clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) &- before
    }

    static func stamp(_ date: Date) -> String { "\(LogFormat.day(date)) \(LogFormat.time(date))" }

    private func begin(version: String) {
        summary.describeMac(version: version, kind: kind.rawValue)
        summary.started = Self.stamp(started)
        guard let folder else { return }
        let previous = kind == .app ? folder.latestName() : nil
        openRun()
        append(started, .info, "app", "run.start", [("kind", kind.rawValue), ("version", version), ("pid", String(getpid())), ("macos", summary.macos),
                                                   ("mac", summary.mac), ("chip", summary.chip), ("memory_gb", String(summary.memoryGB))])
        if let previous { describe(previous: previous, in: folder) }
        let removed = folder.prune(limits: limits, keeping: run?.lastPathComponent)
        if !removed.isEmpty { append(Date(), .info, "app", "log.pruned", [("runs", removed.joined(separator: ","))]) }
        folder.writeReadme()
    }

    private func openRun() {
        guard run == nil, let folder else { return }
        run = folder.makeRun(named: LogFormat.folderName(started) + (kind == .check ? "-check" : ""))
        // A command-line run must not take `latest` away from the app.
        if let run, kind == .app || folder.latestName()?.contains("-check") != false { folder.pointLatest(at: run) }
        if let run { summary.run = run.lastPathComponent }
    }

    /// Says whether the run before this one ended properly.
    private func describe(previous name: String, in folder: LogFolder) {
        let url = folder.runs.appending(path: "\(name)/summary.json")
        guard let data = try? Data(contentsOf: url), let old = try? JSONDecoder().decode(LogSummary.self, from: data) else { return }
        let alive = old.ended == nil && old.pid > 0 && old.pid != getpid() && Self.program(old.pid) == Self.program(getpid())
        let fields = [("run", name), ("ended", old.ended ?? "no"), ("reason", old.endReason ?? "none"), ("last_seen", old.updated),
                      ("steam_was_running", String(old.steamRunning)), ("games_were_running", old.gamesRunning.isEmpty ? "none" : old.gamesRunning.joined(separator: ","))]
        if old.ended != nil { append(Date(), .info, "app", "run.previous", fields) }
        else if alive { append(Date(), .warn, "app", "run.previous_still_open", fields + [("pid", String(old.pid))]) }
        else { append(Date(), .warn, "app", "run.previous_ended_early", fields + [("hint", "it crashed or was killed; see Console, Crash Reports, Lantern")]) }
    }

    /// Process ids are reused, so the name has to match too.
    private static func program(_ pid: pid_t) -> String? {
        ProcessList.path(of: pid).map { ($0 as NSString).lastPathComponent }
    }

    private func append(_ date: Date, _ level: LogLevel, _ area: String, _ event: String, _ fields: [(String, String)]) {
        guard !paused else { return }
        let line = LogFormat.line(date, level, area, event, fields, redactor: redactor)
        let file = put(line, in: area, date: date)
        if level >= .warn {
            if level == .warn { summary.warnings += 1 } else { summary.errors += 1 }
            put("\(line) at=\(area).log:\(file.lines)", in: "problems", date: date)
            flush(all: false)
        } else { planFlush() }
        summaryChanged = true
    }

    @discardableResult
    private func put(_ line: String, in name: String, date: Date) -> LogFile {
        let file = files[name] ?? LogFile(name: name)
        files[name] = file
        let day = LogFormat.day(date)
        func header(_ event: String, _ more: String = "") -> String {
            "\(LogFormat.time(date)) INFO  \(name)  \(event)  date=\(day) utc_offset=\(LogFormat.utcOffset(date))\(more)"
        }
        if file.day.isEmpty { file.add(header("log.open")) } else if file.day < day { file.add(header("log.day")) }
        file.day = max(file.day, day)
        if file.bytes + file.buffer.count + line.utf8.count > limits.fileBytes {
            if writeOut(file), let run, file.rollOver(in: run) {
                file.add(header("log.rollover", " earlier=\(name).1.log"))
                folder?.prune(limits: limits, keeping: run.lastPathComponent)
            } else { dropped += 1; return file }
        }
        file.add(line)
        return file
    }

    private func planFlush() {
        guard !flushPlanned else { return }
        flushPlanned = true
        queue.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self else { return }
            self.flushPlanned = false
            self.measured { self.flush(all: false) }
        }
    }

    private func flush(all: Bool) {
        guard !paused else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if now >= retryAt { openRun() }
        var clean = true
        for file in files.values where !file.buffer.isEmpty { if !writeOut(file) { clean = false } }
        lock.lock(); let lost = dropped + droppedByQueue; lock.unlock()
        if clean, lost > reportedDrops, run != nil {
            let new = lost - reportedDrops
            reportedDrops = lost
            append(Date(), .warn, "app", "log.lines_lost", [("lines", String(new)), ("reason", "the disk was full or did not answer")])
        }
        // Written now and then rather than for every line; the last version is always complete.
        if summaryChanged, let run, all || now - summaryWrittenAt >= 5 {
            summary.updated = Self.stamp(Date()); summary.dropped = lost
            summary.files = files.values.sorted { $0.name < $1.name }.map { .init(name: "\($0.name).log", bytes: $0.bytes, lines: $0.lines) }
            if let data = summary.encoded(redactor), (try? data.write(to: run.appending(path: "summary.json"), options: .atomic)) != nil {
                summaryChanged = false; summaryWrittenAt = now
            }
        }
        if !clean || summaryChanged, !all, !closed { planFlush() }
    }

    /// True when the file has nothing left to write.
    private func writeOut(_ file: LogFile) -> Bool {
        let now = ProcessInfo.processInfo.systemUptime
        if now >= retryAt, let run, file.write(to: run) { return true }
        if now >= retryAt { retryAt = now + 5 }
        if file.buffer.count > 256_000 { dropped += file.dropBuffer() }
        return false
    }
}

/// Something with a beginning and an end.
struct LogSpan: Sendable {
    let log: RunLog
    let area: LogArea
    let name: String
    let act: Int?
    private let began = ProcessInfo.processInfo.systemUptime

    init(log: RunLog, area: LogArea, name: String, act: Int?) { self.log = log; self.area = area; self.name = name; self.act = act }

    var elapsed: TimeInterval { ProcessInfo.processInfo.systemUptime - began }
    /// As the summary lists it: "steam open", "game-730 play", "setup".
    var title: String { area.name == name ? name : "\(area.name) \(name)" }

    func end(_ result: String, _ level: LogLevel = .info, reason: String? = nil) {
        let took = elapsed
        log.write(level, area, "\(name).end", ["result": result, "dur": LogFormat.seconds(took), "reason": reason], act: act)
        let title = self.title
        log.change { $0.finish(act, title, result: result, seconds: took) }
    }
}

/// One file of a run. Belongs to the writer's queue.
final class LogFile {
    let name: String
    var buffer = Data()
    private(set) var bytes = 0
    /// Lines in the current file, those still in the buffer included.
    private(set) var lines = 0
    var day = ""
    private var fd: Int32 = -1

    init(name: String) { self.name = name }

    func add(_ line: String) { buffer.append(Data((line + "\n").utf8)); lines += 1 }

    func dropBuffer() -> Int {
        let lost = buffer.reduce(0) { $1 == 0x0A ? $0 + 1 : $0 }
        // A line that is half on disk is ended, so the next one starts clean.
        lines -= lost
        buffer = midLine ? Data([0x0A]) : Data()
        return lost
    }
    private var midLine = false

    func write(to run: URL) -> Bool {
        if fd >= 0 {   // someone may have emptied the logs folder while we run
            var st = stat()
            if fstat(fd, &st) != 0 || st.st_nlink == 0 { close(); bytes = 0 }
        }
        if fd < 0 {
            if LogFolder.kind(run) == .missing { try? FileManager.default.createDirectory(at: run, withIntermediateDirectories: true) }
            fd = open(run.appending(path: "\(name).log").path, O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC | O_NOFOLLOW, 0o600)
            guard fd >= 0 else { return false }
        }
        while !buffer.isEmpty {
            let n = buffer.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
            if n < 0, errno == EINTR { continue }
            guard n > 0 else { return false }
            midLine = buffer[buffer.startIndex + n - 1] != 0x0A
            bytes += n
            buffer = Data(buffer.dropFirst(n))
        }
        return true
    }

    /// `steam.log` becomes `steam.1.log`, over the one before it.
    func rollOver(in run: URL) -> Bool {
        guard rename(run.appending(path: "\(name).log").path, run.appending(path: "\(name).1.log").path) == 0 else { return false }
        close(); bytes = 0; lines = 0
        return true
    }

    func close() { if fd >= 0 { Darwin.close(fd); fd = -1 } }
}
