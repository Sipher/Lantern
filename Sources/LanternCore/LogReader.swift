import Foundation

/// Reads a run back for `lantern-check logs`. Only looks; never creates anything.
public struct LogReader {
    public struct Line: Sendable {
        public let file: String, number: Int, day: String, text: String
        /// The time and everything after it, split at the fixed columns.
        public let time: String, level: String, area: String, event: String
        func has(act: Int) -> Bool { text.contains(" act=\(act) ") || text.hasSuffix(" act=\(act)") }
    }
    public let folder: URL

    /// `name` is a run's folder name, or "latest".
    public init?(home: URL?, run name: String = "latest") {
        let logs = LogFolder(logs: LanternHome.paths(home: home).logs)
        let wanted = name == "latest" ? logs.latestName() ?? logs.runNames().first : logs.runNames().first { $0 == name }
        guard let wanted else { return nil }
        folder = logs.runs.appending(path: wanted, directoryHint: .isDirectory)
    }

    public static func runs(home: URL?) -> [String] { LogFolder(logs: LanternHome.paths(home: home).logs).runNames() }

    public func areas() -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return Set(names.filter { $0.hasSuffix(".log") }.map { String($0.dropLast(4)) }.map { $0.hasSuffix(".1") ? String($0.dropLast(2)) : $0 }).sorted()
    }

    /// Lines of one area, the rolled-over file first.
    public func lines(area: String) -> [Line] {
        guard areas().contains(area) else { return [] }
        var out: [Line] = [], day = ""
        for file in ["\(area).1.log", "\(area).log"] {
            guard let data = try? Data(contentsOf: folder.appending(path: file)) else { continue }
            for (i, text) in String(decoding: data, as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: false).enumerated() where !text.isEmpty {
                let words = text.split(separator: " ", maxSplits: 4, omittingEmptySubsequences: true).map(String.init)
                guard words.count >= 4 else { continue }
                if words[3] == "log.open" || words[3] == "log.day" || words[3] == "log.rollover", let r = text.firstMatch(of: #/date=(\S+)/#) { day = String(r.1) }
                out.append(Line(file: file, number: i + 1, day: day, text: String(text), time: words[0], level: words[1], area: words[2], event: words[3]))
            }
        }
        return out
    }

    /// Lines of several areas in the order they happened.
    public func merged(_ areas: [String]) -> [Line] {
        areas.flatMap(lines).enumerated().sorted { ($0.element.day, $0.element.time, $0.offset) < ($1.element.day, $1.element.time, $1.offset) }.map(\.element)
    }

    /// The compact view: what the run was, its problems, then the last lines that matter.
    public func report(area: String? = nil, problemsOnly: Bool = false, act: Int? = nil, limit: Int = 60) -> String {
        var out: [String] = []
        if let data = try? Data(contentsOf: folder.appending(path: "summary.json")), let s = try? JSONDecoder().decode(LogSummary.self, from: data) {
            out.append("run \(s.run) (\(s.kind) \(s.version)), macOS \(s.macos), \(s.chip), engine \(s.engine ?? "none")")
            out.append("started \(s.started), \(s.ended.map { "ended \($0) (\(s.endReason ?? "?"))" } ?? "not ended, last written \(s.updated)")")
            out.append("steam running: \(s.steamRunning), games running: \(s.gamesRunning.isEmpty ? "none" : s.gamesRunning.joined(separator: ", ")), warnings: \(s.warnings), errors: \(s.errors), lost lines: \(s.dropped)")
            if act == nil, area == nil, !problemsOnly, !s.actions.isEmpty {
                out.append("last actions: " + s.actions.suffix(8).map { "\($0.act.map { "act=\($0) " } ?? "")\($0.name) -> \($0.result)\($0.seconds.map { " (\($0)s)" } ?? "")" }.joined(separator: "; "))
            }
        } else { out.append("run \(folder.lastPathComponent), no readable summary.json") }
        let bookkeeping: Set<String> = ["log.open", "log.day", "log.rollover"]
        func wanted(_ l: Line) -> Bool { !bookkeeping.contains(l.event) && (act.map(l.has) ?? true) }

        let problems = lines(area: "problems").filter { wanted($0) && (area == nil || $0.area == area) }
        out.append("")
        out.append(problems.isEmpty ? "== problems: none" : "== problems (\(problems.count)\(problems.count > 20 && !problemsOnly ? ", last 20" : ""))")
        out += problems.suffix(problemsOnly ? limit : 20).map(\.text)
        if problemsOnly { return out.joined(separator: "\n") }

        let from = area.map { [$0] } ?? areas().filter { $0 != "problems" && (act != nil || $0 != "health") }
        let rest = merged(from).filter(wanted)
        out.append("")
        out.append("== \(area ?? (act.map { "act \($0)" } ?? "all but health")): \(rest.count) lines\(rest.count > limit ? ", last \(limit)" : "")")
        out += rest.suffix(limit).map(\.text)
        if area == nil, act == nil { out.append(""); out.append("areas: \(areas().joined(separator: " "))") }
        return out.joined(separator: "\n")
    }
}
