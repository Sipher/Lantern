import Foundation
import HighballKit

/// Exactly how a game will be started. Built without starting anything, so `lantern-check env` can
/// print it.
public struct LaunchPlan: Sendable {
    public let appID: Int
    public let title: String
    /// "dxmt", "dxvk" or "wined3d".
    public let graphics: String
    public let graphicsReason: String
    /// Which DXMT: "engine" or "0.81". Nil when the game uses another graphics method.
    public let dxmt: String?
    public let program: String
    public let arguments: [String]
    /// What Lantern sets on top of the Mac's own environment.
    public let environment: [String: String]
    /// The subset passed for this launch alone.
    public let launchEnvironment: [String: String]
    let renderer: Renderer

    /// The frame-cap variables the kit derives from the setting. They are passed as launch variables
    /// too, because a running Steam is only restarted for variables a launch names.
    static let frameCapKeys = ["DXMT_CONFIG", "DXVK_FRAME_RATE", "HB_PRESENT_PACE_FPS"]

    /// Apple's names. Both need `MTL_HUD_ENABLED=1`, which `PlaySettings.apply` switches on with them.
    static let frameLogging = ["MTL_HUD_LOG_ENABLED": "1", "MTL_HUD_LOG_SHADER_ENABLED": "1"]
    /// Apple only logs while its display is on, so a recording the player doesn't want to look at makes it see-through.
    static let hiddenDisplay = ["MTL_HUD_OPACITY": "0.0"]

    /// `newer` is DXMT 0.81 when it can be used. Whether this game gets it is decided here.
    static func make(appID: Int, title: String, entry: GameDBEntry?, settings: PlaySettings,
                     bottle: Bottle, engine: InstalledEngine, newer: DXMTChoice = .engine) throws -> LaunchPlan {
        let choice = GameRules.graphics(setting: settings.graphics, appID: appID, entry: entry) { $0.availability(in: engine) == .available }
        let dxmt = choice.newerDXMT ? newer : .engine
        var extra = bottle.settings.environment(forGame: entry?.id)
        // Launch variables, so a running Steam without them is restarted, and one with them once the recording is off.
        if settings.recordFrameTimes {
            extra.merge(frameLogging) { $1 }
            if !settings.showPerformanceHUD { extra.merge(hiddenDisplay) { $1 } }
        }
        let first = try bottle.environment(engine: engine, renderer: choice.renderer, extra: extra)
        for key in frameCapKeys { if let v = first[key] { extra[key] = v } }
        // A launch variable wins over the kit's own path, and a running Steam with another one is restarted.
        if choice.renderer == .dxmt, dxmt.folder != nil { extra["WINEDLLPATH_PREPEND"] = dxmt.path(first["WINEDLLPATH_PREPEND"], engine: engine) }
        return LaunchPlan(
            appID: appID, title: title, graphics: choice.renderer.rawValue, graphicsReason: choice.reason,
            dxmt: choice.renderer == .dxmt ? dxmt.name : nil,
            program: bottle.driveC.appending(path: WindowsEnvironment.steamPath).path,
            arguments: ["-silent", "-applaunch", String(appID)] + (entry?.effectiveLaunchArgs() ?? []),
            environment: try bottle.environment(engine: engine, renderer: choice.renderer, extra: extra),
            launchEnvironment: extra, renderer: choice.renderer)
    }
}

extension PlaySettings {
    /// Settings as they may be used: a frame cap outside 15 to 500 is no cap.
    var normalized: PlaySettings {
        var s = self
        if let cap = fpsCap, !(15...500).contains(cap) { s.fpsCap = nil }
        return s
    }

    static func load(from url: URL) -> PlaySettings {
        ((try? JSONDecoder().decode(PlaySettings.self, from: Data(contentsOf: url))) ?? PlaySettings()).normalized
    }
    func save(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: url, options: .atomic)
    }

    /// Copies the settings the kit applies per launch. Retina is a Windows registry value, so it is
    /// written separately, when it changes.
    func apply(to s: inout BottleSettings) {
        s.metalHUD = showPerformanceHUD || recordFrameTimes
        s.fpsCap = fpsCap ?? 0
        s.renderer = graphics == .dxvk ? .dxvk : .dxmt
        s.rendererExplicit = graphics != .automatic
    }
}
