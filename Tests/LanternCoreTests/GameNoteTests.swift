import XCTest
@testable import LanternCore

final class GameNoteTests: XCTestCase {
    func testOnlyCounterStrikeHasANote() {
        XCTAssertNotNil(GameNote.about(appID: 730))
        XCTAssertNil(GameNote.about(appID: 1_422_450))
        XCTAssertEqual(Array(GameNote.all.keys), [730])
    }

    func testTheNoteSaysWhatIsKnownAndPromisesNothing() throws {
        let note = try XCTUnwrap(GameNote.about(appID: 730))
        let text = ([note.title] + note.paragraphs).joined(separator: " ")
        for part in ["doesn't officially support", "nobody can promise", "The cause is unknown", "stop playing competitive here", "second account"] {
            XCTAssertTrue(text.contains(part), part)
        }
        XCTAssertNil(text.firstMatch(of: #/(?i)\b(safe|approved|allowed|undetect\w*|guarantee\w*)\b/#))
        XCTAssertEqual(note.link?.absoluteString, "https://github.com/Sikarugir-App/Sikarugir/issues/301")
    }
}
