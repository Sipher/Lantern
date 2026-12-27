import Foundation

/// Something a player should know about a game, behind a small button beside Play. It informs and never holds Play back.
/// Say only what is known: no promise that a game is safe to play here.
public struct GameNote: Equatable, Sendable {
    public let title: String
    public let paragraphs: [String]
    public var linkTitle = ""
    public var link: URL?

    /// The game's own note, else the general one about its anti-cheat. A blocked game can't start here, so it carries no risk.
    public static func about(_ game: GameInfo) -> GameNote? {
        guard game.rating != .blocked else { return nil }
        return own[game.appID] ?? antiCheat(game.antiCheat)
    }

    private static func antiCheat(_ names: [String]) -> GameNote? {
        guard !names.isEmpty else { return nil }
        return GameNote(title: "Uses \(names.formatted(.list(type: .and))) anti-cheat", paragraphs: [
            names.contains("VAC")
                ? "Valve doesn't officially support online play through Wine, so it carries some risk to your account."
                : "Online play through Wine isn't officially supported and carries some risk to your account.",
        ])
    }

    /// By Steam app id.
    private static let own: [Int: GameNote] = [
        730: GameNote(
            title: "Before you play competitive",
            paragraphs: [
                "Valve doesn't officially support playing Counter-Strike 2 this way. We found no report of a VAC ban caused by Wine, but nobody can promise it won't happen.",
                "One player on a similar setup reported two competitive cooldowns for \u{201C}irregular gameplay\u{201D}. The cause is unknown.",
                "If you get such a cooldown, stop playing competitive here before it grows. A second account is safer for competitive.",
            ],
            linkTitle: "Read that player's report",
            link: URL(string: "https://github.com/Sikarugir-App/Sikarugir/issues/301")),
    ]
}

/// Decides when a note opens by itself: once per game, in a quiet moment, and one at most for each game the player selects.
public struct GameNoteTurn: Sendable {
    private var isUsed = false
    public init() {}

    /// How a shown note is remembered, among the messages the player never wants to see again.
    public static func mark(appID: Int) -> String { "game-note \(appID)" }
    public static func isMark(_ id: String) -> Bool { id.hasPrefix("game-note ") }

    /// `isBusy`: Lantern works on something, or something else is open over the library.
    public func isDue(_ game: GameInfo?, in snapshot: BackendSnapshot, isBusy: Bool, seen: Set<String>) -> Bool {
        guard let game, GameNote.about(game) != nil, !seen.contains(Self.mark(appID: game.appID)) else { return false }
        return !isUsed && !isBusy && snapshot.isReady && !snapshot.isGameRunning
    }
    public mutating func opened() { isUsed = true }
    public mutating func playerSelectedAnotherGame() { isUsed = false }
}
