import Foundation

public struct LogLimits: Sendable {
    public var fileBytes = 5_000_000
    public var runs = 15
    public var totalBytes: Int64 = 150_000_000
    public init() {}
}

/// The folders on disk: `logs/runs/<date>_<time>/` for each run and `logs/latest` pointing at the newest.
struct LogFolder: Sendable {
    let logs: URL
    var runs: URL { logs.appending(path: "runs", directoryHint: .isDirectory) }
    var latest: URL { logs.appending(path: "latest", directoryHint: .notDirectory) }

    enum Kind { case missing, folder, link, other }
    /// Looks at the path itself and never through a link.
    static func kind(_ url: URL) -> Kind {
        var st = stat()
        guard lstat(url.path, &st) == 0 else { return .missing }
        switch st.st_mode & S_IFMT { case S_IFDIR: return .folder; case S_IFLNK: return .link; default: return .other }
    }

    static func isRunName(_ name: String) -> Bool { name.wholeMatch(of: #/\d{4}-\d\d-\d\d_\d\d-\d\d-\d\d(-[a-z0-9]+)*/#) != nil }

    /// Makes a folder nobody else has. Nil when the disk refuses.
    func makeRun(named base: String) -> URL? {
        try? FileManager.default.createDirectory(at: runs, withIntermediateDirectories: true)
        guard Self.kind(runs) == .folder else { return nil }
        for n in 1...99 {
            let url = runs.appending(path: n == 1 ? base : "\(base)-\(n)", directoryHint: .isDirectory)
            if mkdir(url.path, 0o700) == 0 { return url }
            if errno != EEXIST { return nil }
        }
        return nil
    }

    /// Swaps the link in one step. Anything at that path that is not a link is left alone.
    @discardableResult
    func pointLatest(at run: URL) -> Bool {
        let now = Self.kind(latest)
        guard now == .missing || now == .link else { return false }
        let temporary = logs.appending(path: ".latest-\(getpid())").path
        unlink(temporary)
        guard symlink("runs/\(run.lastPathComponent)", temporary) == 0 else { return false }
        if rename(temporary, latest.path) != 0 { unlink(temporary); return false }
        return true
    }

    /// The run `latest` names, if it is one of ours.
    func latestName() -> String? {
        guard let target = try? FileManager.default.destinationOfSymbolicLink(atPath: latest.path) else { return nil }
        let name = (target as NSString).lastPathComponent
        return target == "runs/\(name)" && Self.isRunName(name) ? name : nil
    }

    /// Run folders, newest first. Links and anything with another name are not runs.
    func runNames() -> [String] {
        guard Self.kind(runs) == .folder, let names = try? FileManager.default.contentsOfDirectory(atPath: runs.path) else { return [] }
        return names.filter { Self.isRunName($0) && Self.kind(runs.appending(path: $0)) == .folder }.sorted(by: >)
    }

    static func size(of folder: URL) -> Int64 {
        guard let files = FileManager.default.enumerator(atPath: folder.path) else { return 0 }   // never follows links
        var total: Int64 = 0
        while files.nextObject() != nil { total += (files.fileAttributes?[.size] as? NSNumber)?.int64Value ?? 0 }
        return total
    }

    /// Deletes whole old runs, only inside `logs/runs`, and never `keeping` or the one `latest` names.
    @discardableResult
    func prune(limits: LogLimits, keeping current: String?) -> [String] {
        let protected = Set([current, latestName()].compactMap { $0 })
        var kept: [(name: String, size: Int64)] = [], removed: [String] = []
        func remove(_ name: String) {
            // removeItem deletes a link inside the run, not what it points at.
            if (try? FileManager.default.removeItem(at: runs.appending(path: name, directoryHint: .isDirectory))) != nil { removed.append(name) }
        }
        for (i, name) in runNames().enumerated() {
            if i >= limits.runs, !protected.contains(name) { remove(name) }
            else { kept.append((name, Self.size(of: runs.appending(path: name)))) }
        }
        var total = kept.reduce(Int64(0)) { $0 + $1.size }
        for run in kept.reversed() where total > limits.totalBytes && !protected.contains(run.name) { remove(run.name); total -= run.size }
        return removed
    }

    static let readme = """
    Lantern's logs
    ==============

    latest/            the newest run of the app (a link into runs/); a command-line run only when there is none
    runs/<date>_<time> one folder per run; the newest 15 are kept, 150 MB at most
    fps/               measured frame rates, one small file each; made by lantern-check fps, kept until you delete them

    Inside a run, start with summary.json, then problems.log:
      summary.json     versions, setup steps, last actions, counts, list of files
      problems.log     every warning and error, each with the file and line it came from
      app.log          start, quit, clicks, settings
      setup.log        engine download, Windows and Steam installation
      steam.log        opening, stopping, Windows processes
      game-<appid>.log one per game: how it was started, download, start, exit
      health.log       processor, memory, disk and heat while something runs, about every
                       15 seconds, or 20 to 25 during a game

    A line:  14:03:22.145 INFO  steam  open.start  act=7 first_start=true
    act=7 is the number of one click or command. Search for it to follow it across files:
      grep -h "act=7 " latest/*.log | sort

    The files named <UTC time>-Games-<program>.log beside this one are Wine's own output.
    A line "wine.log file=..." in a run says which of them belong to it.
    lantern.log is from an older version and no longer written.

    Names, Steam accounts, SteamIDs, tokens and home folders are taken out of Lantern's own lines.
    Wine's own files are not filtered the same way: look through one before you share it.

    """
    func writeReadme() {
        let url = logs.appending(path: "README.txt")
        let kind = Self.kind(url)
        guard kind == .missing || kind == .other, (try? String(contentsOf: url, encoding: .utf8)) != Self.readme else { return }
        try? Self.readme.write(to: url, atomically: true, encoding: .utf8)
    }
}
