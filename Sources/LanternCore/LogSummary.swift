import Foundation

/// summary.json: what an agent should read first. Small, and rewritten as things change.
struct LogSummary: Codable, Sendable {
    struct Action: Codable, Sendable { var act: Int?; var name: String; var started: String; var seconds: Double?; var result: String }
    struct File: Codable, Sendable { var name: String; var bytes: Int; var lines: Int }

    var run = "", kind = "", version = "", kit = "HighballKit 0.10.32"
    var pid: Int32 = getpid()
    var macos = "", mac = "", chip = "", cores = 0, memoryGB = 0
    var engine: String?
    var started = "", updated = "", ended: String?, endReason: String?
    var steps: [String: String] = [:]
    var steamRunning = false
    var gamesRunning: [String] = []
    var warnings = 0, errors = 0, dropped = 0
    var actions: [Action] = []
    var files: [File] = []
    /// Wine's own files that belong to this run, in the folder above `runs`.
    var wineLogs: [String] = []

    mutating func describeMac(version: String, kind: String) {
        func system(_ name: String) -> String {
            var size = 0
            guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return "unknown" }
            var buffer = [CChar](repeating: 0, count: size)
            sysctlbyname(name, &buffer, &size, nil, 0)
            return String(cString: buffer)
        }
        let info = ProcessInfo.processInfo, v = info.operatingSystemVersion
        self.version = version; self.kind = kind
        macos = "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
        mac = system("hw.model"); chip = system("machdep.cpu.brand_string")
        cores = info.processorCount; memoryGB = Int(info.physicalMemory >> 30)
    }

    mutating func begin(_ act: Int?, _ name: String, at time: String) {
        actions.append(Action(act: act, name: name, started: time, result: "running"))
        if actions.count > 20 { actions.removeFirst(actions.count - 20) }
    }
    mutating func finish(_ act: Int?, _ name: String, result: String, seconds: Double) {
        guard let i = actions.lastIndex(where: { $0.act == act && $0.name == name && $0.result == "running" }) else { return }
        actions[i].result = result
        actions[i].seconds = (seconds * 100).rounded() / 100
    }
    mutating func addWineLog(_ name: String) {
        wineLogs.append(name)
        if wineLogs.count > 40 { wineLogs.removeFirst() }
    }

    func encoded(_ redactor: LogRedactor) -> Data? {
        var s = self
        s.steps = s.steps.mapValues(redactor.clean)
        s.gamesRunning = s.gamesRunning.map(redactor.clean)
        s.wineLogs = s.wineLogs.map(redactor.clean)
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try? encoder.encode(s)
    }
}
