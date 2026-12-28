import Foundation
import HighballKit

/// Installs the Windows engine (Wine plus the DXMT and DXVK graphics layers) from the shipped manifest.
struct EngineInstaller: Sendable {
    let paths: HighballPaths
    let resources: URL
    /// Room for the download, the unpacked engine and a new Windows environment.
    static let neededBytes: Int64 = 5_000_000_000

    var store: EngineStore { EngineStore(paths: paths) }

    func manifest() throws -> EngineManifest {
        let url = resources.appending(path: ResourceLocator.manifestName)
        guard FileManager.default.fileExists(atPath: url.path) else { throw LanternError(Messages.filesMissing) }
        return Self.trimmed(try EngineManifest.load(from: url))
    }

    /// The manifest without anything that belongs to Apple's D3DMetal: components behind a licence
    /// and the shim that only sits in front of D3DMetal. Nothing here ever accepts that licence.
    /// Without winetricks too: Lantern never runs it, and it downloads files that nobody has pinned.
    static func trimmed(_ manifest: EngineManifest) -> EngineManifest {
        var m = manifest
        m.components = m.components.filter { name, c in c.acceptance == nil && name != "winetricks" && !name.lowercased().hasPrefix("d3dmetal") }
        m.licenses = nil
        m.acceptedLicenses = nil
        return m
    }

    /// The shipped engine when it is installed whole, else nil.
    func installed() -> InstalledEngine? {
        guard let id = try? manifest().id, let engine = try? store.engine(id), Self.isWhole(engine),
              engine.rendererDir("dxmt") != nil, engine.rendererDir("dxvk") != nil,
              !engine.ships("d3dmetal") else { return nil }
        return engine
    }

    /// A `wine` that Lantern's own naming lost is put back first: nobody should download an engine again for that.
    static func isWhole(_ engine: InstalledEngine) -> Bool {
        if engine.isComplete { return true }
        LoaderNames(bin: engine.wineBinary.deletingLastPathComponent()).repair()
        return engine.isComplete
    }

    /// `more` is what setup downloads after the engine, so that its bar counts all of it.
    func install(more: Int64 = 0, log: RunLog = .disabled, progress: @escaping @Sendable (Double?, String) -> Void) async throws -> InstalledEngine {
        if let done = installed() { log.info(.setup, "engine.present", ["id": done.id]); return done }
        let manifest = try manifest()
        try paths.ensure()
        let free = DiskSpace.free(at: paths.home)
        log.info(.setup, "engine.plan", ["id": manifest.id, "components": manifest.orderedComponents.map(\.0), "free_gb": free.map { Double($0) / 1e9 },
                                         "needed_gb": Double(Self.neededBytes) / 1e9])
        if let free, free < Self.neededBytes {
            throw LanternError("Your Mac needs at least 5 GB of free space for this step. Free up some space, then try again.")
        }

        // Fetched one by one first, so files already on disk count towards the bar. The install
        // below finds them in the cache and checks them again.
        let tally = DownloadTally(manifest: manifest, more: more)
        progress(tally.fraction, tally.detail)
        for (name, component) in manifest.orderedComponents {
            try Task.checkCancellation()
            let watch = DownloadLog(log: log, name: name, size: component.size.map { Int64($0) })
            defer { watch.end() }
            _ = try await store.download(component, name: name) { _, received, _ in
                watch.update(received)
                if tally.update(url: component.url, received: received) { progress(tally.fraction, tally.detail) }
            }
            watch.finished()
            tally.finish(component.url)
            progress(tally.fraction, tally.detail)
        }
        progress(nil, "Unpacking, about a minute")
        let unpack = log.span(.setup, "unpack")
        let engine: InstalledEngine
        do { engine = try await store.install(manifest) } catch { unpack.end("failed", reason: LogError.describe(error)); throw error }
        unpack.end("ok")
        Self.removeD3DMetal(from: engine)
        guard let whole = installed() else {
            throw LanternError("The Windows engine did not unpack completely. Check your free disk space, then try again.")
        }
        log.info(.setup, "engine.installed", ["id": whole.id])
        // The engine is whole, so its archives only take up space (one of them also carries D3DMetal).
        for component in manifest.components.values {
            if let file = try? store.downloadFile(for: component.url) { try? FileManager.default.removeItem(at: file) }
        }
        return whole
    }

    /// The runtime archive also carries Apple's D3DMetal. Lantern does not use it, so it goes.
    static func removeD3DMetal(from engine: InstalledEngine) {
        for name in ["d3dmetal", "apple_gptk"] {
            try? FileManager.default.removeItem(at: engine.frameworksDir.appending(path: "renderer/\(name)"))
        }
        try? FileManager.default.removeItem(at: engine.renderersDir.appending(path: "d3dmetal"))
    }
}

/// Bytes received across every archive of an engine, as one fraction. Safe from any thread.
final class DownloadTally: @unchecked Sendable {
    private let lock = NSLock()
    private let sizes: [URL: Int64]
    private var received: [URL: Int64] = [:]
    private var lastReport = Date.distantPast
    let total: Int64

    init(manifest: EngineManifest, more: Int64 = 0) {
        var sizes: [URL: Int64] = [:]
        for c in manifest.components.values { sizes[c.url] = Int64(c.size ?? 0) }
        self.sizes = sizes
        total = sizes.values.reduce(0, +) + more
    }

    /// Records progress and says whether it is time to show it (at most four times a second).
    func update(url: URL, received bytes: Int64, now: Date = Date()) -> Bool {
        lock.lock(); defer { lock.unlock() }
        received[url] = min(max(bytes, received[url] ?? 0), sizes[url] ?? 0)
        guard now.timeIntervalSince(lastReport) >= 0.25 else { return false }
        lastReport = now
        return true
    }
    func finish(_ url: URL) { lock.lock(); received[url] = sizes[url] ?? 0; lock.unlock() }

    private var done: Int64 { lock.lock(); defer { lock.unlock() }; return received.values.reduce(0, +) }
    var fraction: Double? { total > 0 ? min(1, Double(done) / Double(total)) : nil }
    var detail: String { Self.detail(done, of: total) }
    static func detail(_ done: Int64, of total: Int64) -> String { "Downloading, \(done / 1_000_000) of \(total / 1_000_000) MB" }
}

enum DiskSpace {
    static func free(at url: URL) -> Int64? {
        var dir = url
        while !FileManager.default.fileExists(atPath: dir.path), dir.path != "/" { dir = dir.deletingLastPathComponent() }
        return (try? dir.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage
    }
}

/// Follows one archive: a line when it starts, every ten seconds, on a restart of the transfer and at the end.
final class DownloadLog: @unchecked Sendable {
    private let log: RunLog, name: String, size: Int64?, act = RunLog.action
    private let lock = NSLock()
    private let began = ProcessInfo.processInfo.systemUptime
    private var first: Int64?
    private var last: Int64 = 0
    private var loggedAt: TimeInterval, loggedBytes: Int64 = 0
    private var complete = false

    init(log: RunLog, name: String, size: Int64?) {
        self.log = log; self.name = name; self.size = size
        loggedAt = began
        log.info(.setup, "download.start", ["file": name, "total_mb": size.map(LogFormat.megabytes)])
    }

    func update(_ received: Int64) {
        lock.lock(); defer { lock.unlock() }
        let now = ProcessInfo.processInfo.systemUptime
        if first == nil {
            first = received; loggedBytes = received
            if received > 2_000_000 { log.write(.info, .setup, "download.resumed", ["file": name, "have_mb": LogFormat.megabytes(received)], act: act) }
        } else if received < last - 1_000_000 {
            log.write(.warn, .setup, "download.restarted", ["file": name, "had_mb": LogFormat.megabytes(last), "have_mb": LogFormat.megabytes(received)], act: act)
            loggedBytes = received
        }
        last = received
        guard now - loggedAt >= 10 else { return }
        log.write(.info, .setup, "download.progress", ["file": name, "mb": LogFormat.megabytes(received), "total_mb": size.map(LogFormat.megabytes),
                  "pct": size.map { $0 > 0 ? Int(received * 100 / $0) : 0 }, "mb_per_s": LogFormat.megabytes(received - loggedBytes) / (now - loggedAt)], act: act)
        loggedAt = now; loggedBytes = received
    }

    func finished() { lock.lock(); complete = true; lock.unlock() }

    func end() {
        lock.lock(); defer { lock.unlock() }
        let took = ProcessInfo.processInfo.systemUptime - began, got = max(0, last - (first ?? 0))
        log.write(.info, .setup, "download.end", ["file": name, "result": complete ? (first == nil ? "already here" : "ok") : "stopped", "mb": LogFormat.megabytes(last),
                  "dur": LogFormat.seconds(took), "mb_per_s": took > 0.5 && got > 0 ? LogFormat.megabytes(got) / took : nil], act: act)
    }
}
