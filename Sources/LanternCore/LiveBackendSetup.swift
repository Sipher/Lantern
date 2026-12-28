import Foundation
import HighballKit

extension LiveBackend {
    // MARK: Setup

    public func setUp() async { _ = await setUp(through: .steam) }

    /// Runs the missing steps up to `last`. True when they are all done.
    @discardableResult
    public func setUp(through last: SetupStep) async -> Bool { await log.asAction { await startSetup(through: last) } }

    private func startSetup(through last: SetupStep) async -> Bool {
        if let running = setupTask { return await running.value }
        guard begin("setting up", .setup) else { return false }
        let span = log.span(.setup, "setup", ["through": last.rawValue, "free_gb": DiskSpace.free(at: paths.home).map { Double($0) / 1e9 }])
        let task = Task { await self.runSetup(through: last) }
        setupTask = task
        let ok = await task.value
        span.end(ok ? "ok" : task.isCancelled ? "cancelled" : "failed")
        setupTask = nil
        end()
        stepsKnown = false
        installSignature = nil
        await refresh()
        return ok
    }

    public func cancelSetUp() async {
        guard let task = setupTask else { return }
        let span = log.span(.setup, "cancel")
        task.cancel()
        _ = await task.value
        span.end("ok")
    }

    private func runSetup(through last: SetupStep) async -> Bool {
        guard let lock = SetupLock(home: paths.home) else {
            report(problem: "Another copy of Lantern is already setting up. Let it finish, then try again.")
            return false
        }
        defer { withExtendedLifetime(lock) {} }
        change { s in for step in SetupStep.allCases { if case .failed = s.steps[step] { s.steps[step] = .waiting } } }
        let (windows, installer, log) = (self.windows, self.installer, self.log)
        let dxmt = snapshot.settings.graphics.wantsNewerDXMT ? newerDXMT : nil
        let pipeline = SetupPipeline(
            isDone: { step in
                let done = await offload {
                    switch step {
                    case .rosetta: return Rosetta.works()
                    case .engine: return installer.installed() != nil && dxmt.map { $0.state() == .whole } ?? true
                    case .windows:
                        return windows.isWindowsReady() && windows.bottle()?.settings.engineID == installer.installed()?.id
                    case .steam: return windows.isSteamInstalled()
                    }
                }
                log.info(.setup, "step.check", ["step": step.rawValue, "done": done])
                return done
            },
            perform: { step in
                let span = log.span(.setup, step.rawValue)
                do { try await self.perform(step); span.end("ok") }
                catch { span.end(Task.isCancelled || Messages.isCancellation(error) ? "cancelled" : "failed"); throw error }
            },
            report: { step, state in await self.set(step, state) })
        return await pipeline.run(through: last) { error, step in
            log.error(.setup, "step.failed", ["step": step.rawValue, "error": LogError.describe(error)])
            return Messages.friendly(error, during: step)
        }
    }

    private func set(_ step: SetupStep, _ state: StepState) {
        stepToken += 1
        progressSeen = 0
        change { $0.steps[step] = state }
    }

    /// Progress from a background thread. Dropped once the step has moved on.
    private func progress(_ step: SetupStep, token: Int, order: Int, fraction: Double?, detail: String) {
        guard token == stepToken, order > progressSeen, case .running = snapshot.steps[step] else { return }
        progressSeen = order
        change { $0.steps[step] = .running(fraction: fraction, detail: detail) }
    }

    private func perform(_ step: SetupStep) async throws {
        let token = stepToken
        switch step {
        case .rosetta:
            throw LanternError(Messages.rosettaMissing)
        case .engine:
            let order = Counter()
            let show: @Sendable (Double?, String) -> Void = { fraction, detail in
                let n = order.next()
                Task { await self.progress(.engine, token: token, order: n, fraction: fraction, detail: detail) }
            }
            // One bar for both downloads.
            let more = snapshot.settings.graphics.wantsNewerDXMT ? Int64(newerDXMT.archive.size) : 0, installer = self.installer
            let had = await offload { installer.installed() != nil }
            let engine = had ? 0 : (try? installer.manifest()).map { DownloadTally(manifest: $0).total } ?? 0
            _ = try await installer.install(more: more, log: log, progress: show)
            try await fetchDXMTInSetup { part, detail in
                let done = engine + Int64(Double(more) * part), total = max(1, engine + more)
                show(detail == nil ? Double(done) / Double(total) : nil, detail ?? DownloadTally.detail(done, of: total))
            }
        case .windows:
            let installer = self.installer
            guard let engine = await offload({ installer.installed() }) else { throw LanternError(Messages.finishSetup) }
            do { try await windows.prepare(engine: engine, log: log) } catch { await windows.stop(engine: engine, log: log, why: "Windows setup ended early"); throw error }
        case .steam:
            let installer = self.installer, log = self.log, act = RunLog.action
            guard let engine = await offload({ installer.installed() }) else { throw LanternError(Messages.finishSetup) }
            guard let recipe = ResourceLocator.recipe("steam", in: resources) else { throw LanternError(Messages.filesMissing) }
            do {
                try await windows.installSteam(engine: engine, recipe: recipe) { line in
                    if line.hasPrefix("[steam]") { log.write(.info, .setup, "recipe", ["text": line], act: act) }
                }
            } catch {
                await windows.stop(engine: engine, log: log, why: "Steam's installer ended early")
                if case HighballError.checksumMismatch = error { throw LanternError(Messages.steamInstallerChanged) }
                throw error
            }
        }
    }
}
