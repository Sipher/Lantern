import Foundation

/// The way from a new Lantern to the first game. Read from what is there and never remembered, so Lantern opens on the right step.
public enum GuideStep: Int, CaseIterable, Sendable, Identifiable {
    case downloadSteam = 1, signIn, firstGame
    public var id: Int { rawValue }
}

extension BackendSnapshot {
    /// The step the player is on. Nil from the first game on, also when a part of Lantern has to be set up again.
    public var guideStep: GuideStep? {
        guard shelf.isEmpty else { return nil }
        return !isReady ? .downloadSteam : !isSignedIn ? .signIn : .firstGame
    }

    /// The games on this Mac. When there are none yet, a download that waits for Steam to open is shown too.
    public var shelf: [GameInfo] {
        let here = games.filter { $0.status != .notInstalled }
        return here.isEmpty ? games : here
    }
}
