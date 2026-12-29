import Foundation
import HighballKit

extension LiveBackend {
    // MARK: Family View

    /// Changes what a wait tells the player, while it still is what they see.
    func sayWait(_ wait: FamilyViewWait, _ text: String?) {
        guard var now = familyViewWait, now.id == wait.id else { return }
        let shown = snapshot.problem == now.message
        now.text = text
        familyViewWait = now
        enter(.needsPIN(now.message, canRetry: now.canRetry))
        if shown { report(problem: now.message) }
    }

    /// Shows the message and waits beside everything else, so no button is blocked. Reads two small logs every two seconds.
    func waitForFamilyView(_ wait: FamilyViewWait) {
        familyViewWait = wait
        enter(wait.text == FamilyViewWait.entering ? .entersPIN : .needsPIN(wait.message, canRetry: wait.canRetry))   // stays on the game's button when the message is dismissed
        let here = LogArea.game(wait.appID)
        log.info(here, "family_view.wait", ["limit": LogFormat.seconds(wait.limit), "what": "the player unlocks it in Steam, then the game starts once"])
        report(problem: wait.message)
        // Keeps the number of the click that asked for the game.
        Task { [weak self] in
            let began = ProcessInfo.processInfo.systemUptime
            while await self?.checkFamilyView(wait, waited: { ProcessInfo.processInfo.systemUptime - began }) == true {
                try? await Task.sleep(for: .seconds(wait.interval))
            }
        }
    }

    /// False when the wait is over.
    private func checkFamilyView(_ wait: FamilyViewWait, waited: @Sendable () -> TimeInterval) async -> Bool {
        func look() async -> FamilyViewWait.Step {
            let (alive, unlocked, again) = await offload { () -> (Bool, Bool, Bool) in
                wait.console.read()
                return (FamilyViewWait.isAlive(wait.clients), wait.parental.isUnlocked(since: wait.refusedAt), wait.console.startedAgain(wait.appID, after: wait.refusedAt))
            }
            return FamilyViewWait.step(clientAlive: alive, gameRunning: snapshot.isGameRunning, startedInSteam: again,
                                       unlocked: unlocked, waited: waited(), limit: wait.limit)
        }
        guard familyViewWait?.id == wait.id else { return false }
        var step = await look()
        if step == .start {
            // A moment for a player who pressed Play in Steam at once: then that start counts, not a second one.
            try? await Task.sleep(for: .seconds(wait.interval))
            await refresh()
            step = await look()
        }
        guard familyViewWait?.id == wait.id else { return false }
        switch step {
        case .wait: return true
        case let .giveUp(why):
            endFamilyViewWait(why, message: why == "time limit" ? FamilyViewWait.expired : nil)
            return false
        case .start:
            guard operation == nil else { return true }   // the refused start is still showing Steam's window
            familyViewWait = nil
            log.info(.game(wait.appID), "family_view.unlocked", ["after": LogFormat.seconds(waited()), "what": "starting \(wait.title) once"])
            tellOwnLaunch(.began(appID: wait.appID, title: wait.title))
            await startGame(wait.appID, byItself: true)
            tellOwnLaunch(.ended)
            return false
        }
    }

    /// Takes the promise off the screen too, unless something else is shown by now.
    func endFamilyViewWait(_ why: String, message: String? = nil) {
        guard let wait = familyViewWait else { return }
        familyViewWait = nil
        log.info(.game(wait.appID), "family_view.wait_over", ["reason": why])
        if snapshot.problem == wait.message { change { $0.problem = message } }
        switch why {
        case "time limit": enter(.failed(FamilyViewWait.expired))
        case "Steam exited": enter(.failed("Steam closed before Family View was unlocked, so \(wait.title) didn't start."))
        case "the player started it in Steam": enter(.asked)
        default: if launchWatch?.step != .asked { forgetLaunch() }   // Stop, another action or another game
        }
    }

    public func ownLaunches() -> AsyncStream<OwnLaunch> {
        let id = UUID()
        let (stream, continuation) = AsyncStream.makeStream(of: OwnLaunch.self)
        ownLaunchListeners[id] = continuation
        continuation.onTermination = { [weak self] _ in Task { await self?.dropOwnLaunchListener(id) } }
        return stream
    }
    private func dropOwnLaunchListener(_ id: UUID) { ownLaunchListeners[id] = nil }
    private func tellOwnLaunch(_ event: OwnLaunch) { for c in ownLaunchListeners.values { c.yield(event) } }
}
