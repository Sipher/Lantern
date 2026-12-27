import Foundation
import HighballKit

/// The explicit way out when Steam's window has stopped answering. Kept out of `LanternBackend`
/// because only the real backend has a Steam to restart.
public protocol SteamWindowRestarting: Sendable {
    /// Closes Steam and opens it again with sync off, the mode its window never hangs in. Not while a game runs.
    func restartSteamWindow() async
}

/// Whether Open Steam can use the client that runs, or needs a new one.
struct SteamWindowChoice: Equatable {
    let keepsClient: Bool
    let reason: String

    /// A running client is kept, also one started for games: replacing it would take it out of game
    /// mode, so a game started from Steam's window would lose its frame rate, and lock Family View again
    /// (both seen on 2026-12-26). The kit warns that Steam's window can hang under msync; in that session
    /// it did not, and `restartSteamWindow` is there for when it does. Before the sign-in there is
    /// nothing to lose, and a window that hangs would be the end of it, so then the safe mode wins.
    static func make(live: SyncMode?, signedIn: Bool, clients: Set<pid_t>, refusedClients: Set<pid_t>) -> SteamWindowChoice {
        guard let live else { return .init(keepsClient: false, reason: "it does not run") }
        if live == .none { return .init(keepsClient: true, reason: "it already runs in window mode") }
        if !clients.isDisjoint(with: refusedClients) { return .init(keepsClient: true, reason: "a new client would lock Family View again") }
        if signedIn { return .init(keepsClient: true, reason: "it runs in game mode and stays there") }
        return .init(keepsClient: false, reason: "nobody is signed in yet, and the sign-in window can hang in game mode")
    }
}

/// The graphics and variables Steam gets when Lantern starts it for its window.
struct SteamWindowStart {
    let renderer: Renderer?
    let environment: [String: String]
    let gameMode: Bool
    let reason: String

    /// With somebody signed in, Steam starts exactly as Play would start it, so the first Play finds a
    /// client it can use and Family View is unlocked once. `Restart Steam Window` asks for `windowMode`.
    static func make(signedIn: Bool, windowMode: Bool, settings: PlaySettings, bottle: Bottle, engine: InstalledEngine) throws -> SteamWindowStart {
        if signedIn, !windowMode {
            let plan = try LaunchPlan.make(appID: 0, title: "Steam", entry: nil, settings: settings, bottle: bottle, engine: engine)
            // Steam's shortcut switches sync off by itself, so the mode has to be said here.
            return .init(renderer: plan.renderer, environment: plan.launchEnvironment.merging(bottle.settings.sync.environment) { $1 }, gameMode: true,
                         reason: "somebody is signed in, so the first Play can use this Steam")
        }
        return .init(renderer: Renderer.dxmt.availability(in: engine) == .available ? .dxmt : nil,
                     environment: SyncMode.none.environment.merging(["MTL_HUD_ENABLED": "0"]) { $1 }, gameMode: false,
                     reason: windowMode ? "the player restarted Steam's window" : "nobody is signed in yet, and the sign-in window can hang in game mode")
    }
}
