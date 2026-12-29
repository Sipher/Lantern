import Foundation
import HighballKit

/// Pure rules that turn Steam's records and the compatibility database into what the app shows and
/// how a game is launched.
enum GameRules {
    /// The games we tried ourselves, Counter-Strike 2 and Deadlock. They lead the shelf when they are installed and are never suggested.
    /// The advice sums up each one's database entry, which is too long to show.
    static let tried: [(appID: Int, advice: String)] = [
        (730, "Runs well for most players. Expect small stutters for the first few minutes while it prepares graphics."),
        (1_422_450, "Playable, with some frame drops in big fights. The first ten minutes stutter while it prepares graphics."),
    ]

    // MARK: Rating

    /// Scores out of five that players gave, as the database quotes them ("rated 4 of 5").
    static func playerScores(in provenance: String?) -> [Int] {
        guard let provenance else { return [] }
        return provenance.matches(of: #/rated (\d)\b/#).compactMap { Int($0.1) }.filter { (1...5).contains($0) }
    }

    /// Conservative on purpose. "Great" needs a hands-on check by the database's maintainer plus
    /// several high scores; one lone report proves nothing; a game that wants something Lantern
    /// does not have (D3DMetal, another engine, extra Windows components) is "rough" at best.
    static func rating(entry: GameDBEntry?, scores: [Int]? = nil, supported: Bool) -> GameInfo.Rating {
        guard let entry else { return .unknown }
        if entry.isBlocked || entry.anticheat?.macVerdict == "blocked" { return .blocked }
        if !supported { return .rough }
        let scores = scores ?? playerScores(in: entry.provenance)
        let mean = scores.isEmpty ? nil : Double(scores.reduce(0, +)) / Double(scores.count)
        if let mean, mean < 3.5 { return .rough }
        if entry.status == "verified-local" {
            if let mean, scores.count >= 3, mean >= 4.3 { return .great }
            return .good
        }
        return scores.count >= 2 ? .good : .unknown
    }

    /// Whether Lantern can run the game the way the database says it runs.
    static func isSupported(entry: GameDBEntry?, recipe: Recipe?, engineID: String, osMajor: Int = Renderer.hostMacOSMajor) -> Bool {
        if let wanted = entry?.effectiveRenderer(osMajor: osMajor), wanted == .d3dmetal || wanted == .vkd3d, entry?.nativeVulkan != true { return false }
        guard let recipe, !recipe.isOptIn else { return true }
        if let r = recipe.renderer, r == .d3dmetal || r == .vkd3d { return false }
        return recipeFits(recipe, engineID: engineID)
    }

    /// Recipes Play applies itself: quick settings on this engine. Ones that need another engine or
    /// long Windows installers are left alone.
    static func recipeFits(_ recipe: Recipe, engineID: String) -> Bool {
        if let wanted = recipe.engine, !EngineManifest.isAtOrAfter(current: engineID, wanted: wanted) { return false }
        guard recipe.blocked == nil, (recipe.requires ?? []).allSatisfy({ $0 == "steam" }) else { return false }
        return recipe.steps.allSatisfy { step in
            switch step {
            case .installer, .winetricks: return false
            case let .renderer(r): return r != .d3dmetal && r != .vkd3d
            default: return true
            }
        }
    }

    /// At most two sentences of the database's notes, without its issue references.
    static func advice(appID: Int, entry: GameDBEntry?, supported: Bool) -> String {
        if let own = tried.first(where: { $0.appID == appID }) { return own.advice }
        guard let entry else { return "" }
        if entry.status == "blocked-publisher" { return "Its publisher blocks this game on Macs, so it won't start." }
        if entry.isBlocked || entry.anticheat?.macVerdict == "blocked" { return "Its anti-cheat doesn't work on Macs, so it won't start." }
        if !supported { return "This game needs extra components Lantern doesn't include. It may not start." }
        let notes = (entry.notes ?? "").replacing(#/\s*\([^()]*(?:highball|github)[^()]*\)/#, with: "")
        var out = ""
        var count = 0
        notes.enumerateSubstrings(in: notes.startIndex..., options: .bySentences) { sentence, _, _, stop in
            let s = (sentence ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !s.isEmpty else { return }
            if count == 2 || out.count + s.count > 240 { stop = true; return }
            out += (out.isEmpty ? "" : " ") + s
            count += 1
        }
        return out
    }

    // MARK: Graphics

    /// `newerDXMT` says which DXMT, and means nothing for another method.
    struct GraphicsChoice: Equatable { let renderer: Renderer; let reason: String; var newerDXMT = false }

    /// The player's choice, else the database's for this macOS, else DXMT; whatever this engine
    /// can't run falls back to one it can. DXMT means 0.81, unless the player chose the engine's own or, under Automatic, the game needs it.
    static func graphics(setting: PlaySettings.Graphics, appID: Int? = nil, entry: GameDBEntry?, osMajor: Int = Renderer.hostMacOSMajor,
                         available: (Renderer) -> Bool) -> GraphicsChoice {
        var choice = method(setting: setting, entry: entry, osMajor: osMajor, available: available)
        guard choice.renderer == .dxmt else { return choice }
        if setting == .automatic, let need = (appID ?? entry?.steam_appid).flatMap({ NewerDXMT.unfit[$0] }) {
            return .init(renderer: .dxmt, reason: "\(choice.reason); the engine's DXMT because \(need)")
        }
        choice.newerDXMT = setting != .engineDXMT
        return choice
    }

    private static func method(setting: PlaySettings.Graphics, entry: GameDBEntry?, osMajor: Int, available: (Renderer) -> Bool) -> GraphicsChoice {
        let wanted: Renderer, why: String
        switch setting {
        case .newerDXMT, .engineDXMT: (wanted, why) = (.dxmt, "chosen in settings")
        case .dxvk: (wanted, why) = (.dxvk, "chosen in settings")
        case .automatic:
            if let r = entry?.effectiveRenderer(osMajor: osMajor) { (wanted, why) = (r, "from the compatibility database") }
            else { (wanted, why) = (.dxmt, "Lantern's default") }
        }
        if wanted != .d3dmetal, available(wanted) { return .init(renderer: wanted, reason: why) }
        let instead = Renderer.fallbackOrder.first { $0 != wanted && available($0) } ?? .wined3d
        return .init(renderer: instead, reason: "\(Renderer.displayName(wanted)) (\(why)) is not available here")
    }

    // MARK: Status

    /// Bytes fetched and wanted, from a Steam install record.
    static func downloadBytes(manifest text: String) -> (have: Int64, want: Int64)? {
        func number(_ key: String) -> Int64? {
            guard let r = text.range(of: #""\#(key)"\s+"\d+""#, options: .regularExpression) else { return nil }
            return Int64(text[r].split(separator: "\"").last ?? "")
        }
        guard let want = number("BytesToDownload"), want > 0, let have = number("BytesDownloaded") else { return nil }
        return (have, want)
    }
    static func downloadFraction(manifest text: String) -> Double? {
        downloadBytes(manifest: text).map { min(1, max(0, Double($0.have) / Double($0.want))) }
    }

    /// `steamRunning` matters because Steam only downloads while it is open: a half-finished
    /// install with Steam closed is offered as Install again, and Steam resumes it.
    static func status(stateFlags f: Int, isRunning: Bool, steamRunning: Bool, fraction: Double?) -> GameInfo.Status {
        if isRunning { return .running }
        if isLeaving(stateFlags: f) { return .notInstalled }
        let installed = f & 4 != 0
        let working = f & (256 | 1024) != 0
        if f == 4 { return .ready }
        if steamRunning, working || (!installed && f & (2 | 512) != 0) { return .installing(fraction: fraction) }
        return installed ? .updateNeeded : .notInstalled
    }

    /// Steam is removing the game, or has and still keeps its record.
    static func isLeaving(stateFlags f: Int) -> Bool { f & (1 | 2048) != 0 }

    static func capsule(_ appID: Int) -> URL? { URL(string: "https://cdn.akamai.steamstatic.com/steam/apps/\(appID)/library_600x900.jpg") }
    static func hero(_ appID: Int) -> URL? { URL(string: "https://cdn.akamai.steamstatic.com/steam/apps/\(appID)/library_hero.jpg") }

    /// The games we tried first, then recently played, then by name.
    static func sorted(_ games: [GameInfo]) -> [GameInfo] {
        let rank = Dictionary(uniqueKeysWithValues: tried.enumerated().map { ($1.appID, $0) })
        return games.sorted { a, b in
            let (ra, rb) = (rank[a.appID] ?? .max, rank[b.appID] ?? .max)
            if ra != rb { return ra < rb }
            if a.lastPlayed != b.lastPlayed { return (a.lastPlayed ?? .distantPast) > (b.lastPlayed ?? .distantPast) }
            return a.title.localizedCaseInsensitiveCompare(b.title) == .orderedAscending
        }
    }
}
