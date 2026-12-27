import Foundation

/// Runs the setup steps in order. Each step is checked first, so a second run does only what is
/// missing; a failure or a cancel stops there and the next run starts again at that step.
struct SetupPipeline: Sendable {
    var isDone: @Sendable (SetupStep) async -> Bool
    var perform: @Sendable (SetupStep) async throws -> Void
    var report: @Sendable (SetupStep, StepState) async -> Void

    /// Returns true when every step through `last` is done.
    @discardableResult
    func run(through last: SetupStep = .steam, describe: @Sendable (Error, SetupStep) -> String) async -> Bool {
        for step in SetupStep.allCases {
            if Task.isCancelled { return false }
            if await isDone(step) {
                await report(step, .done)
            } else {
                await report(step, .running(fraction: nil, detail: Self.opening(step)))
                do {
                    try await perform(step)
                    await report(step, .done)
                } catch {
                    if Task.isCancelled || Messages.isCancellation(error) { await report(step, .waiting) }
                    else { await report(step, .failed(message: describe(error, step))) }
                    return false
                }
            }
            if step == last { return true }
        }
        return true
    }

    static func opening(_ step: SetupStep) -> String {
        switch step {
        case .rosetta: return "Checking your Mac"
        case .engine: return "Starting the download"
        case .windows: return "Preparing Windows, about two minutes"
        case .steam: return "Installing Steam, about a minute"
        }
    }
}

/// Keeps two copies of Lantern (the app and lantern-check) from setting up the same folder at once.
final class SetupLock {
    private let fd: Int32
    init?(home: URL) {
        try? FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        fd = open(home.appending(path: ".setup.lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return nil }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { close(fd); return nil }
    }
    deinit { flock(fd, LOCK_UN); close(fd) }
}
