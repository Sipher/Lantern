import Foundation
import HighballKit

extension LiveBackend {
    // MARK: The newer DXMT

    /// Turned on: fetch it unless it is here. Turned off: stop fetching. The files stay, so turning it on again is quick.
    func newerDXMTSwitched(from before: Bool, to now: Bool) {
        guard before != now else { return }
        let previous = dxmtFetch
        previous?.cancel()
        dxmtFetch = nil
        dxmtFetchNumber += 1
        toldAboutDXMT = false
        change { $0.newerDXMT = .waiting }
        guard now else { return }
        let number = dxmtFetchNumber, dxmt = newerDXMT, log = self.log, order = Counter()
        dxmtFetch = Task {
            await previous?.value   // it may still be writing the same file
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
        if let failure {
            log.error(.setup, "dxmt.failed", ["error": LogError.describe(failure)])
            // Back to off, so the switch never promises what isn't there. Turning it on again is the retry.
            change { $0.newerDXMT = .failed(message: Self.dxmtFailed(failure)); $0.settings.newerDXMT = false }
        } else { change { $0.newerDXMT = .done } }
        saveSettings()
    }

    static func dxmtFailed(_ error: Error) -> String {
        if let e = error as? HighballError, case .checksumMismatch = e { return "The download isn't the file Lantern has checked, so it was not used. Turn this on to try again." }
        if error is LanternError || error is URLError { return Messages.friendly(error) }
        return "It could not be downloaded or unpacked. Check your internet connection and free space, then turn it on again."
    }

    /// What this launch gets, checked file by file. Says once when the chosen one can't be used; the game starts anyway.
    func chooseDXMT() async -> DXMTChoice {
        let wanted = snapshot.settings.newerDXMT, downloading = dxmtFetch != nil, dxmt = newerDXMT
        let choice = await offload(qos: .userInitiated) { DXMTChoice.make(wanted: wanted, downloading: downloading, folder: dxmt.folder, state: dxmt.state) }
        if let trouble = choice.trouble { log.warn(area, "dxmt.fallback", ["wanted": NewerDXMT.version, "used": "engine", "reason": trouble]) }
        if choice.tells, !toldAboutDXMT { toldAboutDXMT = true; report(problem: Messages.newerDXMTUnusable) }
        return choice
    }
}
