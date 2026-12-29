import AppKit
import Foundation
import HighballKit

extension LiveBackend {
    // MARK: What several actions need

    /// Starts a program that nobody awaits. `body` runs it with the place its output goes to, and says how it ended.
    @discardableResult
    func launch(_ area: LogArea, _ body: @escaping @Sendable (_ output: @escaping @Sendable (String) -> Void) async throws -> (result: LaunchResult, resumed: Bool)) -> LaunchOutcome {
        let outcome = LaunchOutcome(), log = self.log, act = RunLog.action
        steamProcess = Task.detached {
            do {
                let ended = try await body { Self.note($0, area, act, log) }
                Self.launchEnded(ended.result, resumed: ended.resumed, area, act, log)
            } catch { log.write(.warn, area, "launch.failed", ["error": LogError.describe(error)], act: act) }
            outcome.end()
        }
        return outcome
    }

    /// Steam's client processes right now.
    func steams() async -> Set<pid_t> {
        let windows = self.windows
        return await offload { Set(windows.look().running.filter(\.isSteam).map(\.pid)) }
    }

    // MARK: For lantern-check

    /// How `play` would start a game right now. Starts nothing and changes nothing.
    public func launchPlan(appID: Int) async throws -> LaunchPlan {
        await loadDatabase()
        let (windows, installer) = (self.windows, self.installer)
        guard let engine = await offload({ installer.installed() }) else {
            throw NSError(domain: "Lantern", code: 1, userInfo: [NSLocalizedDescriptionKey: "The Windows engine isn't installed yet. Run: lantern-check setup --through engine"])
        }
        var bottle = windows.bottle() ?? Bottle(url: windows.url, settings: BottleSettings(name: LanternHome.bottleName, engineID: engine.id))
        snapshot.settings.apply(to: &bottle.settings)
        let entry = database?[appID]
        let title = GameRules.featured.first { $0.appID == appID }?.title ?? entry?.title ?? "App \(appID)"
        return try LaunchPlan.make(appID: appID, title: title, entry: entry, settings: snapshot.settings, bottle: bottle, engine: engine, newer: await chooseDXMT())
    }

    /// The installed engine's id and size on disk.
    public func installedEngine() async -> (id: String, bytes: Int64)? {
        let installer = self.installer
        return await offload { installer.installed().map { ($0.id, EngineStore.diskBytes(of: $0.root)) } }
    }
}

extension Bottle {
    /// Where Windows Steam lives in this environment, installed or not.
    var steamFolder: URL { driveC.appending(path: WindowsEnvironment.steamPath).deletingLastPathComponent() }
}

/// Whether a launch that nobody awaits has ended.
final class LaunchOutcome: @unchecked Sendable {
    private let lock = NSLock()
    private var over = false
    func end() { lock.lock(); over = true; lock.unlock() }
    var isOver: Bool { lock.lock(); defer { lock.unlock() }; return over }
}

final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    func next() -> Int { lock.lock(); defer { lock.unlock() }; value += 1; return value }
}

enum Rosetta {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var known = false
    /// Runs a real Intel program: the files can be there while Rosetta is broken. A yes is remembered.
    static func works() -> Bool {
        lock.lock(); defer { lock.unlock() }
        if known { return true }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/arch")
        p.arguments = ["-x86_64", "/usr/bin/true"]
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return false }
        p.waitUntilExit()
        known = p.terminationStatus == 0
        return known
    }
}

/// Steam for Mac, looked at and never touched.
enum MacSteamApp {
    static func isRunning() -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: MacSteam.bundleID).filter { !$0.isTerminated }.isEmpty
    }
}
