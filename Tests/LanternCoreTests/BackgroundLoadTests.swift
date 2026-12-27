import XCTest
@testable import LanternCore

final class BackgroundLoadTests: XCTestCase {
    typealias Share = OtherPrograms.Share
    /// On a Mac with 10 cores, `percent` of one core is a tenth of that of the whole.
    func add(_ load: inout BackgroundLoad, _ apps: [(String, Double)]) -> BackgroundLoad.Change { load.add(apps.map { Share(name: $0.0, percent: $0.1) }, cores: 10) }

    func testOnlyALastingLoadCounts() {
        var load = BackgroundLoad()
        XCTAssertEqual(add(&load, [("Brave", 500)]), .none); XCTAssertEqual(add(&load, [("Brave", 500)]), .none)
        XCTAssertEqual(add(&load, [("Brave", 250)]), .none, "one look below the line starts over")
        XCTAssertEqual(add(&load, [("Brave", 500)]), .none); XCTAssertEqual(add(&load, [("Brave", 500)]), .none)
        XCTAssertNil(load.pending)
        XCTAssertEqual(add(&load, [("Brave", 500)]), .heavy(names: ["Brave"], share: 0.5))
        XCTAssertEqual(load.pending?.names, ["Brave"])
    }

    func testTheLoadOfAnOrdinaryEveningIsNotWorthANotice() {
        // Measured on 2026-12-26: about 3 of 14 cores, with 45% of the Mac idle.
        var load = BackgroundLoad()
        for _ in 0..<20 { XCTAssertEqual(load.add([Share(name: "Spotify", percent: 108), Share(name: "League", percent: 130), Share(name: "Ghostty", percent: 60)], cores: 14), .none) }
        // And the state in which the game fell apart: one browser at 565%.
        for _ in 0..<2 { XCTAssertEqual(load.add([Share(name: "Brave", percent: 565)], cores: 14), .none) }
        XCTAssertNotEqual(load.add([Share(name: "Brave", percent: 565)], cores: 14), .none)
    }

    func testHysteresisAndOnceOnly() {
        var load = BackgroundLoad()
        for _ in 0..<3 { _ = add(&load, [("A", 400)]) }
        XCTAssertTrue(load.isHeavy); load.wasTold()
        for v in [280.0, 310, 210, 320, 150, 150, 250] { XCTAssertEqual(add(&load, [("A", v)]), .none, "around the line is the same spell") }
        XCTAssertEqual(add(&load, [("A", 100)]), .none); XCTAssertEqual(add(&load, [("A", 100)]), .none); XCTAssertEqual(add(&load, []), .calm)
        for _ in 0..<2 { _ = add(&load, [("B", 400)]) }
        XCTAssertEqual(add(&load, [("B", 400)]), .heavy(names: ["B"], share: 0.4), "a second spell is logged")
        XCTAssertNil(load.pending, "but the player is told once per game")
    }

    func testOnlyTheAppsThatMatterAreNamed() {
        var load = BackgroundLoad(), change = BackgroundLoad.Change.none
        for _ in 0..<3 { change = add(&load, [("Small", 40), ("Big", 200), ("C", 60), ("D", 55), ("E", 51)]) }
        guard case let .heavy(names, _) = change else { return XCTFail() }
        XCTAssertEqual(names, ["Big", "C", "D"])
        var many = BackgroundLoad()
        for _ in 0..<3 { change = many.add((1...10).map { Share(name: "app\($0)", percent: 35) }, cores: 10) }
        guard case let .heavy(few, _) = change else { return XCTFail() }
        XCTAssertEqual(few.count, 1, "many small ones still give one name")
        let text = BackgroundLoad.message(names: ["Brave Browser", "Spotify"], share: 0.482, game: "Deadlock")
        XCTAssertTrue(text.hasPrefix("Brave Browser and Spotify were very busy while Deadlock was running.") && text.contains("48%"), text)
        XCTAssertTrue(BackgroundLoad.message(names: ["Brave"], share: 0.4, game: "X").hasPrefix("Brave was "))
        XCTAssertTrue(BackgroundLoad.message(names: ["web pages in Safari or another app"], share: 0.4, game: "X").hasPrefix("Web pages in Safari or another app were "))
    }

    func testNames() {
        let name = OtherPrograms.name
        XCTAssertEqual(name("/Applications/Brave Browser.app/Contents/Frameworks/Brave Browser Framework.framework/Versions/1/Helpers/Brave Browser Helper (Renderer).app/Contents/MacOS/Brave Browser Helper (Renderer)"), "Brave Browser")
        XCTAssertEqual(name("/System/Applications/Music.app/Contents/MacOS/Music"), "Music")
        XCTAssertEqual(name("/System/Volumes/Preboot/Cryptexes/App/System/Applications/Safari.app/Contents/MacOS/Safari"), "Safari")
        XCTAssertEqual(name("/opt/homebrew/bin/node"), "node")
        XCTAssertEqual(name("/System/Volumes/Preboot/Cryptexes/OS/System/Library/Frameworks/WebKit.framework/Versions/A/XPCServices/com.apple.WebKit.WebContent.xpc/Contents/MacOS/com.apple.WebKit.WebContent"), "web pages in Safari or another app")
        for system in ["/System/Library/CoreServices/Finder.app/Contents/MacOS/Finder", "/usr/libexec/trustd", "/usr/sbin/cfprefsd"] { XCTAssertNil(name(system)) }
    }

    func testSharesAddHelpersAndLeaveLanternOut() {
        let files: [pid_t: String] = [1: "/Applications/Spotify.app/Contents/MacOS/Spotify", 2: "/Applications/Spotify.app/Contents/Frameworks/Spotify Helper.app/Contents/MacOS/Spotify Helper",
                                      3: "/L/engines/r30/engine/bin/wineserver", 4: "/Applications/New.app/Contents/MacOS/New", 5: "/Applications/Idle.app/Contents/MacOS/Idle"]
        let before = OtherPrograms(at: 100, used: [1: 10, 2: 20, 3: 0, 5: 50], host: [100, 100, 100, 0]), now = OtherPrograms(at: 110, used: [1: 11, 2: 25, 3: 9, 4: 2, 5: 50.05], host: [130, 110, 160, 0])
        XCTAssertEqual(now.shares(since: before, leavingOut: ["/L/engines/"]) { files[$0] }, [Share(name: "Spotify", percent: 60), Share(name: "New", percent: 20)])
        XCTAssertEqual(now.idle(since: before), 60)
        XCTAssertEqual(before.shares(since: before) { files[$0] }, [], "no time passed")
    }

    /// The whole table of processes, every 15 to 20 seconds of a game. Printed, with a generous limit.
    func testCost() {
        let first = OtherPrograms.take(leavingOut: [])
        XCTAssertGreaterThan(first.used.count, 5); XCTAssertNil(first.used[getpid()]); XCTAssertEqual(first.host.count, 4)
        let t = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        for _ in 0..<20 { _ = OtherPrograms.take(leavingOut: []) }
        let each = Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - t) / 1e6 / 20
        print(String(format: "OTHER APPS: %d processes, %.2f ms a look, %.4f%% of a core", first.used.count, each, each / 15_000 * 100))
        XCTAssertLessThan(each, 50)
    }
}
