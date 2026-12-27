import Foundation

/// Processor time of the other programs on this Mac, read with the health sample while a game runs.
/// Only what this user's own processes show; macOS keeps the rest (the window server, Spotlight) to itself.
struct OtherPrograms: Sendable {
    /// `percent` is of one core.
    struct Share: Equatable, Codable, Sendable { let name: String; let percent: Double }
    let at: TimeInterval
    /// Seconds used so far by each process, Lantern's own and its Windows programs left out.
    let used: [pid_t: Double]
    let host: [UInt32]

    static func take(leavingOut known: Set<pid_t>) -> OtherPrograms {
        var used: [pid_t: Double] = [:]
        for pid in ProcessList.all() where pid != getpid() && !known.contains(pid) {
            if let use = HealthReading.use(of: pid) { used[pid] = use.cpuSeconds }
        }
        return OtherPrograms(at: ProcessInfo.processInfo.systemUptime, used: used, host: ticks())
    }

    private static func ticks() -> [UInt32] {
        var info = host_cpu_load_info(), count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count) }
        }
        return result == KERN_SUCCESS ? [info.cpu_ticks.0, info.cpu_ticks.1, info.cpu_ticks.2, info.cpu_ticks.3] : []   // user, system, idle, nice
    }

    /// How idle the whole Mac was since `before`, in percent.
    func idle(since before: OtherPrograms) -> Double? {
        guard host.count == 4, before.host.count == 4 else { return nil }
        let spent = zip(host, before.host).map { Double($0 &- $1) }, all = spent.reduce(0, +)
        return all > 0 ? spent[2] / all * 100 : nil
    }

    /// The use of each app since `before`, busiest first, helpers counted with their app. `program` finds a
    /// process's file and is asked only for the ones that did something.
    func shares(since before: OtherPrograms, leavingOut folders: [String] = [], program: (pid_t) -> String? = { ProcessList.path(of: $0) }) -> [Share] {
        let wall = at - before.at
        guard wall > 1 else { return [] }
        var sums: [String: Double] = [:]
        for (pid, now) in used {
            // A process that is new since the last look counts from its start.
            let percent = max(0, now - (before.used[pid] ?? 0)) / wall * 100
            guard percent >= 1, let path = program(pid), !folders.contains(where: path.hasPrefix), let name = Self.name(path) else { continue }
            sums[name, default: 0] += percent
        }
        return sums.map { Share(name: $0.key, percent: $0.value) }.sorted { ($1.percent, $0.name) < ($0.percent, $1.name) }
    }

    /// The app as the player knows it, or nil for parts of macOS, which nobody can quit.
    static func name(_ path: String) -> String? {
        // Safari's pages run in a program of macOS that any app may use.
        if path.contains("/com.apple.WebKit.") { return "web pages in Safari or another app" }
        let parts = path.split(separator: "/").map(String.init)
        let isApple = path.hasPrefix("/System/") && !path.contains("/System/Applications/")
        guard !isApple, !["/usr/libexec/", "/usr/sbin/", "/sbin/", "/Library/Apple/"].contains(where: path.hasPrefix) else { return nil }
        let name = parts.first { $0.hasSuffix(".app") }.map { String($0.dropLast(4)) } ?? parts.last
        return name.map { String($0.prefix(40)) }
    }

    /// What never counts as another app: Lantern's engines, and the app this runs in.
    static func ownFolders(home: URL) -> [String] {
        var out: [String] = []
        if let real = realpath(home.appending(path: "engines").path, nil) { out.append(String(cString: real) + "/"); free(real) }
        let app = Bundle.main.bundleURL
        if app.pathExtension == "app" { out.append(app.resolvingSymlinksInPath().path + "/") }
        return out
    }
}

/// Decides when other apps take so much of the processor, for so long, that the player should know.
struct BackgroundLoad: Sendable {
    /// Together this share of the whole processor, in three samples in a row (about a minute).
    static let high = 0.30, needed = 3
    /// Over only once it stayed below this for as long, so a load around the first line is one spell, not ten.
    static let low = 0.20
    enum Change: Equatable, Sendable { case none, heavy(names: [String], share: Double), calm }

    private var streak: [[OtherPrograms.Share]] = []
    private var quiet = 0
    private(set) var isHeavy = false
    /// The words for the player, until they were shown. Once per game.
    private(set) var pending: (names: [String], share: Double)?
    private var told = false

    mutating func add(_ apps: [OtherPrograms.Share], cores: Int) -> Change {
        let share = apps.reduce(0) { $0 + $1.percent } / 100 / Double(max(1, cores))
        if isHeavy {
            quiet = share < Self.low ? quiet + 1 : 0
            guard quiet >= Self.needed else { return .none }
            isHeavy = false; quiet = 0; streak = []
            return .calm
        }
        guard share >= Self.high else { streak = []; return .none }
        streak.append(apps)
        guard streak.count >= Self.needed else { return .none }
        isHeavy = true
        var sums: [String: Double] = [:]
        for app in streak.joined() { sums[app.name, default: 0] += app.percent / Double(streak.count) }
        let all = sums.sorted { ($1.value, $0.key) < ($0.value, $1.key) }
        // The ones that matter: half a core or more, three at most, and always the first.
        let names = all.prefix(3).enumerated().filter { $0.offset == 0 || $0.element.value >= 50 }.map(\.element.key)
        let average = all.reduce(0) { $0 + $1.value } / 100 / Double(max(1, cores))
        if !told { pending = (names, average) }
        streak = []
        return .heavy(names: names, share: average)
    }

    mutating func wasTold() { told = true; pending = nil }

    static func message(names: [String], share: Double, game: String) -> String {
        let list = names.formatted(.list(type: .and).locale(Locale(identifier: "en_US")))
        let what = list.prefix(1).uppercased() + list.dropFirst()
        return "\(what) \(names.count == 1 && !names[0].hasPrefix("web pages") ? "was" : "were") very busy while \(game) was running. Other apps took about \(Int((share * 100).rounded()))% of your Mac's processor. If the game stutters, quit what you don't need. Lantern never closes other apps."
    }
}
