import XCTest
@testable import LanternCore

/// How Steam is started for its window, and how a silent one is asked for it. Nothing here touches a Steam.
final class SteamWindowTests: TempFolderTests {
    override var firstFolder: String { "logs" }

    // MARK: The start

    func testOnlyASteamThatNeedsNoWindowAtFirstStartsSilently() {
        for request in [[], ["steam://install/730"]] {
            func opening(signedIn: Bool = true, unpacked: Bool = true, windowMode: Bool = false) -> SteamWindowStart.Opening {
                SteamWindowStart.opening(request, signedIn: signedIn, unpacked: unpacked, windowMode: windowMode)
            }
            let silent = opening()
            XCTAssertEqual(silent.arguments, ["-silent"], "the request is not sent twice")
            XCTAssertEqual(silent.afterwards, request.isEmpty ? ["steam://open/main"] : request)
            for normal in [opening(signedIn: false), opening(unpacked: false), opening(windowMode: true), opening(signedIn: false, unpacked: false)] {
                XCTAssertEqual(normal.arguments, request); XCTAssertEqual(normal.afterwards, [])
            }
        }
    }

    // MARK: The question

    private func ask(ready: Bool = true, gone: Bool = false, answers: Bool = true, windowAfter: Int? = 1, stopAfterLooks: Int? = nil,
                     stopsWhileAsked: Bool = false) async -> (SteamWindowAsk.Result, asks: [Bool]) {
        let asks = Box<[Bool]>([]), looks = Box(0)
        var a = SteamWindowAsk(
            stopped: { looks.value += 1; return stopAfterLooks.map { looks.value > $0 } ?? false || (stopsWhileAsked && !asks.value.isEmpty) },
            isGone: { gone }, isReady: { ready }, ask: { _, ready in asks.value.append(ready); return answers },
            hasWindow: { windowAfter.map { asks.value.count >= $0 } ?? false })
        a.readyLimit = gone ? 5 : 0.05; a.askAgainAfter = 0.03; a.mostAsks = 3; a.interval = 0.01; a.looksUntilGone = 2
        return (await a.run(), asks.value)
    }

    func testASilentSteamIsAskedUntilItsWindowIsThere() async {
        var r = await ask(); XCTAssertEqual(r.0, .shown); XCTAssertEqual(r.asks, [true], "once is enough")
        r = await ask(windowAfter: 2); XCTAssertEqual(r.0, .shown); XCTAssertEqual(r.asks.count, 2, "a request that got lost is sent again")
        r = await ask(ready: false); XCTAssertEqual(r.0, .shown); XCTAssertEqual(r.asks, [false], "asked anyway after the limit")
        r = await ask(windowAfter: nil); XCTAssertEqual(r.0, .noWindow); XCTAssertEqual(r.asks.count, 3, "not for ever")
        r = await ask(windowAfter: 0); XCTAssertEqual(r.asks.count, 1, "a window that is already there doesn't replace the request")
        r = await ask(answers: false); XCTAssertEqual(r.0, .noAnswer); XCTAssertEqual(r.asks.count, 1)
        r = await ask(ready: false, gone: true); XCTAssertEqual(r.0, .notStarted); XCTAssertEqual(r.asks, [])
    }

    func testStopEndsTheWaitQuietly() async {
        var r = await ask(ready: false, stopAfterLooks: 0); XCTAssertEqual(r.0, .stopped); XCTAssertEqual(r.asks, [])
        r = await ask(windowAfter: nil, stopsWhileAsked: true); XCTAssertEqual(r.0, .stopped); XCTAssertEqual(r.asks.count, 1)
        r = await ask(answers: false, stopsWhileAsked: true); XCTAssertEqual(r.0, .stopped, "Stop closed Steam, so its silence is no problem to report")
    }

    // MARK: Steam's log

    func testOnlyThisSteamsSignInCounts() throws {
        let start = try XCTUnwrap(SteamConsole.time(of: "[2026-12-27 10:00:00] x")).addingTimeInterval(0.6)
        func on(_ lines: String...) -> Bool { SteamConnectionLog.isLoggedOn(in: lines.joined(separator: "\r\n") + "\r\n", since: start) }
        let before = "[2026-12-27 09:59:59] [Logged On, 4, 47] [U:1:11] RecvMsgClientLogOnResponse() : processing complete"
        let trying = "[2026-12-27 10:00:09] [Logging On, 4, 47] [U:1:11] RecvMsgClientLogOnResponse() : [U:1:11] 'OK'"
        XCTAssertFalse(on(before, trying))
        XCTAssertFalse(on("[2026-12-27 10:00:09] [Logged Off, 4, 47] [U:1:0] Logged On, or not"))
        XCTAssertTrue(on(before, trying, "[2026-12-27 10:00:09] [Logged On, 4, 47] [U:1:11] RecvMsgClientLogOnResponse() : processing complete"))
        XCTAssertFalse(SteamConnectionLog.isLoggedOn(steamRoot: temp, since: .distantPast), "no file yet")
        try append(before + "\r\n", to: temp.appending(path: "logs/connection_log.txt"))
        XCTAssertTrue(SteamConnectionLog.isLoggedOn(steamRoot: temp, since: .distantPast))
    }
}
