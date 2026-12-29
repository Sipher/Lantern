import Foundation
import Observation

/// Knows whether a newer Lantern is out. It asks once a day at most, and downloads and installs nothing.
@MainActor @Observable
public final class UpdateChecker {
    public enum Answer: Equatable { case newest, newer(ReleaseVersion), failed }

    /// Nil outside an app bundle, as in checks and pictures. Then nothing is ever asked.
    public let running: ReleaseVersion?
    /// The answer to the player's own check.
    public private(set) var answer: Answer?
    public private(set) var isChecking = false
    public var isOn: Bool {
        didSet {
            guard isOn != oldValue else { return }
            defaults?.set(isOn, forKey: "checksForUpdates")
            log.info(.app, "settings.change", ["key": "update_checks", "from": oldValue, "to": isOn])
        }
    }
    /// While Lantern uninstalls itself: nothing is asked, and an answer on its way is not written down.
    @ObservationIgnored public var isPaused = false
    private var newest: ReleaseVersion?
    /// The version to offer in the main window.
    public var offered: ReleaseVersion? { isOn ? newer : nil }
    private var newer: ReleaseVersion? { newest.flatMap { newest in running.flatMap { newest > $0 ? newest : nil } } }

    @ObservationIgnored private let defaults: UserDefaults?
    @ObservationIgnored private let log: RunLog
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let fetch: @Sendable () async throws -> Data

    public init(running: String, defaults: UserDefaults?, log: RunLog = .disabled, now: @escaping () -> Date = { Date() },
                fetch: @escaping @Sendable () async throws -> Data) {
        self.running = ReleaseVersion(running)
        self.defaults = defaults
        self.log = log
        self.now = now
        self.fetch = fetch
        isOn = defaults?.object(forKey: "checksForUpdates") as? Bool ?? true
        // Known since an earlier run, so the button is there before the next check.
        newest = (defaults?.object(forKey: "newestRelease") as? String).flatMap { ReleaseVersion($0) }
    }

    /// Never asks anything. For previews, renders and checks.
    public static var off: UpdateChecker { UpdateChecker(running: "", defaults: nil) { throw CancellationError() } }

    /// A failed try counts too, so being offline doesn't lead to one try after another. A time in the future means the clock was changed.
    private var isDue: Bool {
        guard let defaults else { return false }
        guard let last = defaults.object(forKey: "updatesAskedAt") as? Date else { return true }
        return last > now() || now().timeIntervalSince(last) >= 86_400
    }

    /// The check that comes by itself. `isQuiet`: no game runs or starts, and Lantern isn't busy.
    public func checkIfDue(isQuiet: Bool) async {
        guard isOn, isQuiet, isDue else { return }
        await ask(byPlayer: false)
    }
    public func check() async { await ask(byPlayer: true) }

    private func ask(byPlayer: Bool) async {
        guard running != nil, !isChecking, !isPaused else { return }
        isChecking = true
        answer = nil
        defer { isChecking = false }
        defaults?.set(now(), forKey: "updatesAskedAt")
        let by = byPlayer ? "player" : "itself"
        do {
            let found = try await Self.newest(fetch)
            guard !isPaused else { return }
            newest = found
            defaults?.set(found.description, forKey: "newestRelease")
            log.info(.app, "update.check", ["by": by, "newest": found.description, "newer": newer != nil])
            if byPlayer { answer = newer.map { .newer($0) } ?? .newest }
        } catch {
            log.info(.app, "update.check_failed", ["by": by, "reason": (error as? UpdateCheck.Failure)?.reason ?? "stopped"])
            if byPlayer { answer = .failed }
        }
    }

    /// Off the main thread, reading included.
    private nonisolated static func newest(_ fetch: @Sendable () async throws -> Data) async throws -> ReleaseVersion { try UpdateCheck.newest(in: await fetch()) }
}
