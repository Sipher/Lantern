import Foundation
import HighballKit

extension LiveBackend {
    // MARK: The newer DXMT

    /// After every look at Steam. Fetches 0.81 in the background when the setting wants it and it isn't here, and tries again
    /// after an hour when that failed. Never beside a game, which wants the connection. A Play in the meantime doesn't wait: it uses the engine's.
    func keepNewerDXMT() {
        guard snapshot.isReady, operation == nil, !snapshot.isGameRunning, Date() >= dxmtLookAt else { return }
        fetchNewerDXMT()
    }

    /// The player chose another graphics method. One that wants 0.81 is also the way to try again at once.
    func graphicsChanged() {
        toldAboutDXMT = false
        guard snapshot.settings.graphics.wantsNewerDXMT else {
            _ = stopFetchingDXMT()
            return change { $0.newerDXMT = .waiting }
        }
        dxmtLookAt = .distantPast
        // Before setup is over there is nothing to use it with; setup brings it.
        if snapshot.isReady { fetchNewerDXMT() }
    }

    /// Gives the stopped task back: it may still be writing the file, so the next one waits for it.
    private func stopFetchingDXMT() -> Task<Void, Never>? {
        let running = dxmtFetch ?? dxmtStopped
        running?.cancel()
        dxmtFetch = nil
        dxmtStopped = running
        dxmtFetchNumber += 1
        return running
    }

    private func fetchNewerDXMT() {
        guard snapshot.settings.graphics.wantsNewerDXMT, dxmtFetch == nil, setupTask == nil else { return }
        let previous = stopFetchingDXMT()
        let number = dxmtFetchNumber, dxmt = newerDXMT, log = self.log, order = Counter()
        dxmtLookAt = .distantFuture
        dxmtFetch = Task {
            await previous?.value
            var failure: Error?
            do {
                try await dxmt.fetch(log: log) { fraction, detail in
                    let n = order.next()
                    Task { await self.dxmtProgress(number, order: n, .running(fraction: fraction, detail: detail)) }
                }
            } catch { failure = error }
            self.dxmtFetched(number, failure)
        }
    }

    private func dxmtProgress(_ number: Int, order: Int, _ state: StepState) {
        guard number == dxmtFetchNumber, dxmtFetch != nil, order > dxmtProgressSeen.order || number != dxmtProgressSeen.number else { return }
        dxmtProgressSeen = (number, order)
        change { $0.newerDXMT = state }
    }

    private func dxmtFetched(_ number: Int, _ failure: Error?) {
        guard number == dxmtFetchNumber else { return }
        dxmtFetch = nil
        dxmtEnded(failure)
    }

    private func dxmtEnded(_ failure: Error?) {
        guard let failure else {
            dxmtLookAt = .distantFuture
            return change { $0.newerDXMT = .done }
        }
        // Another file at the address doesn't change within the hour: not again before the next start.
        let isOther = if case .checksumMismatch? = failure as? HighballError { true } else { false }
        dxmtLookAt = isOther ? .distantFuture : Date().addingTimeInterval(3600)
        log.warn(.setup, "dxmt.failed", ["error": LogError.describe(failure), "again": isOther ? "next start" : "in an hour"])
        change { $0.newerDXMT = .failed(message: Self.dxmtFailed(failure, isOther: isOther)) }
    }

    static func dxmtFailed(_ error: Error, isOther: Bool) -> String {
        if isOther { return "The download of DXMT 0.81 isn't the file Lantern has checked, so it was not used. Games use the older DXMT." }
        return "\((error as? LanternError)?.message ?? "DXMT 0.81 could not be downloaded.") Lantern tries again by itself. Until then games use the older DXMT."
    }

    /// The end of setup's engine step. Setup goes on without it: games then use the engine's DXMT, and `keepNewerDXMT` tries again.
    func fetchDXMTInSetup(progress: @escaping @Sendable (_ received: Double, _ detail: String?) -> Void) async throws {
        guard snapshot.settings.graphics.wantsNewerDXMT else { return }
        await stopFetchingDXMT()?.value
        do {
            try await newerDXMT.fetch(log: log) { fraction, detail in progress(fraction ?? 1, fraction == nil ? detail : nil) }
            dxmtEnded(nil)
        } catch {
            if Task.isCancelled || Messages.isCancellation(error) { dxmtLookAt = .distantPast; throw error }
            dxmtEnded(error)
        }
    }

    /// What this launch can have, checked file by file. The game starts either way; a player who chose 0.81 by name hears once that it can't be used.
    func chooseDXMT() async -> DXMTChoice {
        let setting = snapshot.settings.graphics, downloading = dxmtFetch != nil, dxmt = newerDXMT
        let choice = await offload(qos: .userInitiated) {
            DXMTChoice.make(wanted: setting.wantsNewerDXMT, isChosen: setting == .newerDXMT, downloading: downloading, folder: dxmt.folder, state: dxmt.state)
        }
        if let trouble = choice.trouble {
            log.warn(area, "dxmt.fallback", ["wanted": NewerDXMT.version, "used": "engine", "reason": trouble])
            // It was here and is gone or changed. After a failed download the hour still counts.
            if snapshot.newerDXMT == .done { dxmtLookAt = .distantPast }
        }
        if choice.tells, !toldAboutDXMT { toldAboutDXMT = true; report(problem: Messages.newerDXMTUnusable) }
        return choice
    }
}
