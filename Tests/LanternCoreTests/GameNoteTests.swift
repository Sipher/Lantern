import XCTest
@testable import LanternCore

final class GameNoteTests: XCTestCase {
    private let cs2 = GameInfo(appID: 730, title: "Counter-Strike 2", status: .ready, rating: .great, antiCheat: ["VAC"])
    private let deadlock = GameInfo(appID: 1_422_450, title: "Deadlock", status: .ready, rating: .good, antiCheat: ["VAC"])
    private let portal = GameInfo(appID: 620, title: "Portal 2", status: .ready, rating: .great)
    private func library(running: Bool = false) -> BackendSnapshot {
        var game = cs2
        if running { game.status = .running }
        return BackendSnapshot(steps: Dictionary(uniqueKeysWithValues: SetupStep.allCases.map { ($0, .done) }), games: [game, deadlock, portal])
    }

    func testAGameHasItsOwnNoteOrTheGeneralOneOrNone() throws {
        XCTAssertEqual(GameNote.about(cs2)?.title, "Before you play competitive")
        let general = try XCTUnwrap(GameNote.about(deadlock))
        XCTAssertEqual(general.title, "Uses VAC anti-cheat")
        XCTAssertEqual(general.paragraphs, ["Valve doesn't officially support online play through Wine, so it carries some risk to your account."])
        XCTAssertNil(general.link)
        var other = deadlock
        other.antiCheat = ["Example"]
        XCTAssertEqual(GameNote.about(other)?.paragraphs, ["Online play through Wine isn't officially supported and carries some risk to your account."])
        XCTAssertNil(GameNote.about(portal), "no anti-cheat, nothing to say")
    }

    func testABlockedGameHasNoNote() {
        for var game in [cs2, deadlock] {
            game.rating = .blocked
            XCTAssertNil(GameNote.about(game))
            XCTAssertFalse(GameNoteTurn().isDue(game, in: library(), isBusy: false, seen: []))
        }
    }

    func testTheNoteSaysWhatIsKnownAndPromisesNothing() throws {
        let note = try XCTUnwrap(GameNote.about(cs2))
        let text = ([note.title] + note.paragraphs).joined(separator: " ")
        for part in ["doesn't officially support", "nobody can promise", "The cause is unknown", "stop playing competitive here", "second account"] {
            XCTAssertTrue(text.contains(part), part)
        }
        XCTAssertNil(text.firstMatch(of: #/(?i)\b(safe|approved|allowed|undetect\w*|guarantee\w*)\b/#))
        XCTAssertEqual(note.link?.absoluteString, "https://github.com/Sikarugir-App/Sikarugir/issues/301")
    }

    func testANoteOpensByItselfOncePerGameAndNeverTwoInARow() {
        var turn = GameNoteTurn(), seen: Set<String> = []
        XCTAssertTrue(turn.isDue(cs2, in: library(), isBusy: false, seen: seen))
        turn.opened(); seen.insert(GameNoteTurn.mark(appID: 730))
        XCTAssertFalse(turn.isDue(cs2, in: library(), isBusy: false, seen: seen))
        XCTAssertFalse(turn.isDue(deadlock, in: library(), isBusy: false, seen: seen), "the screen moved on by itself: the player didn't select it")
        turn.playerSelectedAnotherGame()
        XCTAssertTrue(turn.isDue(deadlock, in: library(), isBusy: false, seen: seen))
        XCTAssertFalse(turn.isDue(cs2, in: library(), isBusy: false, seen: seen), "going back doesn't show it again")
        XCTAssertFalse(GameNoteTurn().isDue(cs2, in: library(), isBusy: false, seen: seen), "nor does a restart")
    }

    func testANoteWaitsForAQuietMoment() {
        let turn = GameNoteTurn()
        XCTAssertFalse(turn.isDue(cs2, in: library(running: true), isBusy: false, seen: []))
        XCTAssertFalse(turn.isDue(deadlock, in: library(running: true), isBusy: false, seen: []), "another game runs")
        XCTAssertFalse(turn.isDue(cs2, in: library(), isBusy: true, seen: []))
        XCTAssertFalse(turn.isDue(cs2, in: BackendSnapshot(games: [cs2]), isBusy: false, seen: []), "setup isn't done")
        XCTAssertFalse(turn.isDue(nil, in: library(), isBusy: false, seen: []))
    }

    /// Players' Macs keep these words, so they must not change.
    func testTheMarkStaysReadable() {
        XCTAssertEqual(GameNoteTurn.mark(appID: 730), "game-note 730")
        XCTAssertTrue(GameNoteTurn.isMark("game-note 730"))
        XCTAssertFalse(GameNoteTurn.isMark("mac-steam") || GameNoteTurn.isMark("steam-new"))
    }
}
