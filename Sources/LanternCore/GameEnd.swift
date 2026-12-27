import Foundation

/// Finds out how a game ended, from what Steam and Wine wrote while it ran.
struct GameEnd: Sendable {
    let appID: Int
    let title: String
    let ran: TimeInterval
    /// The sizes of Wine's files when the game appeared, so only what came after counts.
    let marks: [String: Int64]
    let startedAt: Date
    /// Stop was pressed, so an odd ending is no surprise.
    let stopped: Bool
    let endedAt: TimeInterval

    var isShort: Bool { ran < 120 }
    struct Traces: Sendable { var exitCode: Int?; var crashLines: [(file: String, text: String)] = [] }

    static func marks(in logs: URL) -> [String: Int64] {
        var out: [String: Int64] = [:]
        for name in (try? FileManager.default.contentsOfDirectory(atPath: logs.path)) ?? [] where KitLogs.isKitLog(name) {
            var st = stat()
            if lstat(logs.appending(path: name).path, &st) == 0, st.st_mode & S_IFMT == S_IFREG { out[name] = st.st_size }
        }
        return out
    }

    static func isCrashLine(_ line: Substring) -> Bool {
        line.range(of: #"vkQueueSubmit|_wassert|\bfatal\b|unhandled exception|mvk-error"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// The last five telling lines, each once, from what was written since the game appeared.
    func traces(logs: URL, steamRoot: URL?) -> Traces {
        var out = Traces()
        for (name, size) in Self.marks(in: logs).sorted(by: { $0.key < $1.key }) {
            let from = marks[name] ?? 0
            guard size > from, let data = FileTail.read(logs.appending(path: name), last: 1_000_000, notBefore: UInt64(max(0, from))) else { continue }
            for line in String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline) where Self.isCrashLine(line) {
                let entry = (file: name, text: String(line.prefix(400)))
                if !out.crashLines.contains(where: { $0.text == entry.text }) { out.crashLines.append(entry) }
            }
        }
        out.crashLines = out.crashLines.suffix(5)
        if let steamRoot, let data = FileTail.read(steamRoot.appending(path: "logs/gameprocess_log.txt"), last: 262_144) {
            out.exitCode = Self.exitCode(of: appID, since: startedAt, in: String(decoding: data, as: UTF8.self))
        }
        return out
    }

    /// Steam notes each process of a game and its exit code. The game's own one lies in steamapps\common;
    /// Steam's error reporter is tracked too and does not count.
    static func exitCode(of appID: Int, since: Date, in text: String) -> Int? {
        let from = LogFormat.day(since.addingTimeInterval(-120)) + " " + LogFormat.time(since.addingTimeInterval(-120)).prefix(8)
        var own: Set<String> = [], code: Int?
        for line in text.split(whereSeparator: \.isNewline) {
            guard let m = line.firstMatch(of: #/^\[(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d)\] AppID (\d+) (adding|no longer tracking) PID (\d+)(.*)/#),
                  String(m.1) >= from, Int(m.2) == appID else { continue }
            if m.3 == "adding" { if m.5.lowercased().contains(#"steamapps\common\"#) { own.insert(String(m.4)) } }
            else if own.contains(String(m.4)), let c = m.5.firstMatch(of: #/exit code (-?\d+)/#) { code = Int(c.1) }
        }
        return code
    }
}
