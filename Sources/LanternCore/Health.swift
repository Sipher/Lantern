import Foundation

/// Raw readings for one line of health.log. Reading them takes a few microseconds per process.
struct HealthReading: Sendable {
    struct Use: Sendable { let cpuSeconds: Double; let bytes: UInt64 }
    let at: TimeInterval
    let lantern: Use
    let programs: [(program: WindowsEnvironment.Running, use: Use)]
    let freeDisk: Int64?
    let pressure: String
    let swapBytes: UInt64
    let thermal: String
    let macGameMode: MacGameMode
    /// Only read while a game runs.
    var others: OtherPrograms?

    private static let secondsPerTick: Double = {
        var base = mach_timebase_info_data_t()
        mach_timebase_info(&base)
        return Double(base.numer) / Double(base.denom) / 1e9
    }()

    static func use(of pid: pid_t) -> Use? {
        var info = rusage_info_v2()
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V2, $0) }
        }
        guard result == 0 else { return nil }
        return Use(cpuSeconds: Double(info.ri_user_time + info.ri_system_time) * secondsPerTick, bytes: info.ri_phys_footprint)
    }

    /// `running` comes from the refresh that just looked at the process table.
    static func take(running: [WindowsEnvironment.Running], home: URL, others: Bool = false) -> HealthReading {
        var disk = statfs(), level: Int32 = 0, size = MemoryLayout<Int32>.size, swap = xsw_usage(), swapSize = MemoryLayout<xsw_usage>.size
        var folder = home
        while statfs(folder.path, &disk) != 0, folder.path != "/" { folder.deleteLastPathComponent() }
        let known = sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0
        sysctlbyname("vm.swapusage", &swap, &swapSize, nil, 0)
        return HealthReading(
            at: ProcessInfo.processInfo.systemUptime, lantern: use(of: getpid()) ?? Use(cpuSeconds: 0, bytes: 0),
            programs: running.compactMap { p in use(of: p.pid).map { (p, $0) } },
            freeDisk: Int64(disk.f_bavail) * Int64(disk.f_bsize), pressure: known ? ([1: "normal", 2: "warning", 4: "critical"][level] ?? "\(level)") : "unknown",
            swapBytes: swap.xsu_used, thermal: name(ProcessInfo.processInfo.thermalState), macGameMode: .now(),
            others: others ? OtherPrograms.take(leavingOut: Set(running.map(\.pid))) : nil)
    }

    static func name(_ state: ProcessInfo.ThermalState) -> String {
        switch state { case .nominal: "nominal"; case .fair: "fair"; case .serious: "serious"; case .critical: "critical"; @unknown default: "unknown" }
    }
}

/// Turns readings into lines: one per sample, and a warning when something crosses a line.
struct HealthLog {
    static let interval: TimeInterval = 15
    private var last: HealthReading?
    private var takenAt = -Double.infinity
    private var lowDisk = false

    /// Claims the next sample, so two refreshes at once don't both take it.
    mutating func claim(now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        guard now - takenAt >= Self.interval - 1 else { return false }
        takenAt = now
        return true
    }
    /// Nothing runs any more: the next session starts afresh.
    mutating func reset() { last = nil; takenAt = -Double.infinity }

    /// Returns what other apps used since the last sample, or nil when that was not looked at.
    @discardableResult
    mutating func write(_ now: HealthReading, games: [String], ownFolders: [String] = [], to log: RunLog) -> [OtherPrograms.Share]? {
        defer { last = now }
        let mb = { (bytes: UInt64) in Int(bytes / 1_000_000) }
        var lanternCPU: Double?, windowsCPU: Double?, top: [String] = []
        if let last, now.at - last.at > 1 {
            let wall = now.at - last.at
            let before = Dictionary(last.programs.map { ($0.program.pid, $0.use.cpuSeconds) }, uniquingKeysWith: { $1 })
            // A process that is new since the last sample counts from its start.
            let shares = now.programs.map { ($0.program.name, max(0, $0.use.cpuSeconds - (before[$0.program.pid] ?? 0)) / wall * 100) }
            lanternCPU = max(0, now.lantern.cpuSeconds - last.lantern.cpuSeconds) / wall * 100
            windowsCPU = shares.reduce(0) { $0 + $1.1 }
            top = shares.sorted { $0.1 > $1.1 }.prefix(3).filter { $0.1 >= 1 }.map { "\($0.0):\(Int($0.1))%" }
        }
        var apps: [OtherPrograms.Share]?, idle: Double?
        if let others = now.others, let before = last?.others, others.at - before.at > 1 {
            apps = others.shares(since: before, leavingOut: ownFolders)
            idle = others.idle(since: before)
        }
        let otherCPU = apps.map { Int($0.reduce(0) { $0 + $1.percent }) }, macIdle = idle.map { Int($0) }
        let otherTop = apps?.prefix(5).map { "\($0.name):\(Int($0.percent))%" } ?? []
        let programs = now.programs, own = lanternCPU, theirs = windowsCPU, busiest = top
        log.ownMilliseconds { logCPU in
            log.write(.info, .health, "sample", [
                "lantern_cpu_pct": own, "lantern_mb": mb(now.lantern.bytes), "win_cpu_pct": theirs.map { Int($0) },
                "win_mb": mb(programs.reduce(0) { $0 + $1.use.bytes }), "win_procs": programs.count, "top": busiest.isEmpty ? nil : busiest,
                "other_cpu_pct": otherCPU, "other_top": otherTop.isEmpty ? nil : otherTop, "mac_idle_pct": macIdle,
                "game": games.isEmpty ? nil : games, "free_gb": now.freeDisk.map { Double($0) / 1e9 }, "mem_pressure": now.pressure,
                "swap_mb": mb(now.swapBytes), "thermal": now.thermal,
                "mac_game_mode": now.macGameMode.word, "full_screen_game": now.macGameMode.hasFullScreenGame, "log_cpu_ms": logCPU,
            ], act: nil)
        }
        if let last, last.thermal != now.thermal {
            log.write(["serious", "critical"].contains(now.thermal) ? .warn : .info, .health, "thermal.change", ["from": last.thermal, "to": now.thermal], act: nil)
        }
        if let last, last.pressure != now.pressure {
            log.write(now.pressure == "normal" ? .info : .warn, .health, "memory_pressure.change", ["from": last.pressure, "to": now.pressure], act: nil)
        }
        if let free = now.freeDisk {
            if free < 5_000_000_000, !lowDisk { lowDisk = true; log.write(.warn, .health, "disk.low", ["free_gb": Double(free) / 1e9], act: nil) }
            else if free > 7_000_000_000 { lowDisk = false }
        }
        return apps
    }
}
