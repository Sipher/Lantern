import Foundation

/// Something a player should know about one game, behind a small button beside Play. It informs and never holds Play back.
/// Say only what is known: no promise that a game is safe to play here.
public struct GameNote: Equatable, Sendable {
    public let title: String
    public let paragraphs: [String]
    public let linkTitle: String
    public let link: URL?

    public static func about(appID: Int) -> GameNote? { all[appID] }

    /// By Steam app id.
    public static let all: [Int: GameNote] = [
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
