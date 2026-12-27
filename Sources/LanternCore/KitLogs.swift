import Foundation

/// Follows the files the kit writes for each Wine program it starts, so a run names the ones that
/// belong to it and says how each program ended. The kit gives neither while the program runs.
struct KitLogs {
    struct Found: Sendable { var new: [String] = []; var ended: [(name: String, status: Int, seconds: Int)] = []; var names: Set<String>?; var changed: timespec?; var sizes: [String: Int64] = [:] }
    struct Known: Sendable { var names: Set<String>?; var changed = timespec(); var open: [String: Int64] = [:] }

    private(set) var known = Known()
    private var areas: [String: (LogArea, Int?)] = [:]

    /// Reads the folder only when a file was added or removed, and a file's end only when it grew.
    static func look(in folder: URL, known: Known) -> Found {
        var out = Found(), st = stat()
        guard stat(folder.path, &st) == 0 else { out.names = []; return out }
        if known.names == nil || st.st_mtimespec.tv_sec != known.changed.tv_sec || st.st_mtimespec.tv_nsec != known.changed.tv_nsec {
            let names = Set(((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter(isKitLog))
            if let before = known.names { out.new = names.subtracting(before).sorted() }
            out.names = names; out.changed = st.st_mtimespec
        }
        for (name, size) in known.open.merging(out.new.map { ($0, -1) }, uniquingKeysWith: { old, _ in old }) {
            let url = folder.appending(path: name)
            var st = stat()
            guard lstat(url.path, &st) == 0, st.st_mode & S_IFMT == S_IFREG else { out.sizes[name] = nil; continue }
            out.sizes[name] = st.st_size
            if st.st_size != size, let end = ending(of: url) { out.ended.append((name, end.status, end.seconds)) }
        }
        return out
    }

    static func isKitLog(_ name: String) -> Bool { name.hasSuffix(".log") && name.contains("-\(LanternHome.bottleName)-") }

    /// The kit ends a file with `# exit=0 after 12s` once the program it started is over.
    static func ending(of url: URL) -> (status: Int, seconds: Int)? {
        guard let data = FileTail.read(url, last: 4096) else { return nil }
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n").reversed() {
            if let m = line.wholeMatch(of: #/# exit=(-?\d+).* after (\d+)s/#), let status = Int(m.1), let seconds = Int(m.2) { return (status, seconds) }
        }
        return nil
    }

    mutating func apply(_ found: Found, area: LogArea, act: Int?, log: RunLog) {
        let before = known.names
        if let names = found.names { known.names = (known.names ?? []).union(names); if let c = found.changed { known.changed = c } }
        for name in found.new where before?.contains(name) == false {
            areas[name] = (area, act)
            known.open[name] = -1
            log.write(.info, area, "wine.log", ["file": "logs/\(name)", "program": Self.program(name)], act: act)
            log.change { $0.addWineLog(name) }
        }
        for name in known.open.keys { known.open[name] = found.sizes[name] ?? (found.new.contains(name) ? nil : known.open[name]) }
        for end in found.ended where known.open[end.name] != nil {
            known.open[end.name] = nil
            let (area, act) = areas.removeValue(forKey: end.name) ?? (area, act)
            log.write(.info, area, "wine.exit", ["program": Self.program(end.name), "code": end.status, "dur": "\(end.seconds)s", "file": "logs/\(end.name)"], act: act)
        }
    }

    /// `2026-12-26T170243Z-Games-steam.exe.log` is steam.exe.
    static func program(_ name: String) -> String {
        guard let r = name.range(of: "-\(LanternHome.bottleName)-") else { return name }
        return String(name[r.upperBound...].dropLast(4))
    }
}
