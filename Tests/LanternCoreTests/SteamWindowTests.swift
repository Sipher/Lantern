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

    // MARK: How far Steam is

    func testASteamThatCantAnswerYetIsOpening() {
        func state(_ age: TimeInterval?, browser: Bool = true, window: Bool = false, unpacked: Bool = true, ready: Bool = false) -> SteamState {
            SteamState.make(age: age, hasBrowser: browser, showedWindow: window, isUnpacked: unpacked, isReady: { ready })
        }
        XCTAssertEqual(state(nil), .off)
        XCTAssertEqual(state(2, browser: false, ready: true), .opening, "it updates: a request now could become a second Steam")
        XCTAssertEqual(state(500, browser: false), .opening); XCTAssertEqual(state(700, browser: false), .open, "not for ever, or the button would stay busy")
        XCTAssertEqual(state(1500, browser: false, unpacked: false), .opening, "a first start unpacks for 15 to 25 minutes")
        XCTAssertEqual(state(5), .opening)
        XCTAssertEqual(state(5, ready: true), .open, "started for a game, without a window")
        XCTAssertEqual(state(5, window: true), .open, "the sign-in window")
        XCTAssertEqual(state(61), .open, "without internet it never says it signed in")
    }

    /// A Lantern that was closed and opened again has nothing but the processes to go by.
    func testTheStateComesFromWhatRuns() {
        func program(_ name: String) -> WindowsEnvironment.Running { .init(pid: getpid(), arguments: [#"C:\Program Files (x86)\Steam\"# + name]) }
        XCTAssertEqual(SteamState.look([program("steamwebhelper.exe")], steamRoot: temp, opened: nil).state, .off, "a helper alone is no Steam")
        let seen = SteamState.look([program("steam.exe")], steamRoot: temp, opened: nil)
        XCTAssertEqual(seen.state, .opening); XCTAssertNotNil(seen.began)
        XCTAssertEqual(SteamState.look([program("steam.exe")], steamRoot: temp, opened: seen.began).state, .open, "one that was open stays open")
        XCTAssertEqual(SteamState.look([program("steam.exe")], steamRoot: temp, opened: .distantPast).state, .opening, "another one is new")
    }

    // MARK: The window

    /// A made-up Steam. `states` are the looks at it, the last one stays. `opensAfter`: how many requests bring its window, nil for never.
    private final class Fake: @unchecked Sendable {
        var states: [SteamState] = [.open], asks = 0, brought = 0, onScreen = false, opensAfter: Int? = 1
        var front = SteamFront.Outcome.came, showsWhenBrought = false, answers = true, playing = false, stopAfterAsks: Int?, isStopped = false
        var onlyWindow = true, mostAsks = 1, hears = true

        func run() async -> SteamWindowAsk.Result {
            var a = SteamWindowAsk(
                onlyWindow: onlyWindow, stopped: { self.isStopped || self.stopAfterAsks.map { self.asks >= $0 } ?? false },
                state: { self.states.count > 1 ? self.states.removeFirst() : self.states[0] },
                gameRuns: { self.playing }, isOnScreen: { self.onScreen },
                ask: { _ in self.asks += 1; if let n = self.opensAfter, self.asks >= n { self.onScreen = true; self.front = .came }; return self.answers },
                bring: { self.brought += 1; if self.showsWhenBrought { self.onScreen = true }; return self.front },
                heard: { _ in self.hears })
            (a.mostAsks, a.askAgainAfter, a.interval, a.settle, a.looksUntilGone, a.openLimit) = (mostAsks, 0.03, 0.005, 0.01, 3, 0.5)
            return await a.run()
        }
    }

    private func expect(_ result: SteamWindowAsk.Result, asks: Int, brought: Int? = nil, _ why: String, line: UInt = #line, _ edit: (Fake) -> Void) async {
        let steam = Fake(); edit(steam)
        let got = await steam.run()
        XCTAssertEqual(got, result, why, line: line); XCTAssertEqual(steam.asks, asks, why, line: line)
        if let brought { XCTAssertEqual(steam.brought, brought, why, line: line) }
    }

    func testAWindowIsOnlyBroughtForward() async {
        await expect(.shown, asks: 0, brought: 1, "nothing is started") { $0.onScreen = true }
        await expect(.shown, asks: 0, brought: 1, "on another Space, or hidden by macOS") { $0.showsWhenBrought = true }
        await expect(.shown, asks: 1, "an install page has to be asked for, window or not") { $0.onScreen = true; $0.onlyWindow = false }
    }

    func testAnOpenSteamWithoutAWindowIsAskedOnce() async {
        await expect(.shown, asks: 1, brought: 2, "closed to the tray") { _ in }
        await expect(.shown, asks: 1, "never had a window") { $0.front = .noWindow }
        await expect(.noWindow, asks: 1, "said, not tried for ever") { $0.opensAfter = nil }
        await expect(.noAnswer, asks: 1, "") { $0.answers = false }
        await expect(.shown, asks: 1, "another app stayed in front of it") { $0.opensAfter = nil; $0.front = .keptBehind(nil) }
    }

    /// Its Dock icon still comes forward and the messenger says all is well, as on 2026-12-29. Only Steam's own log tells.
    func testASteamThatHangsIsNotTakenForOneWithoutAWindow() async {
        await expect(.noAnswer, asks: 1, "closed with the red X, and it took up no request") { $0.opensAfter = nil; $0.hears = false }
        await expect(.noAnswer, asks: 1, "the same for an install or store page") { $0.opensAfter = nil; $0.hears = false; $0.onlyWindow = false }
        await expect(.shown, asks: 1, "a window counts, whatever the log says") { $0.hears = false }
        await expect(.gone, asks: 1, "it went away meanwhile") { $0.opensAfter = nil; $0.hears = false; $0.states = [.open, .open, .off] }
    }

    func testOnlyThisRequestInSteamsLogCounts() throws {
        let sent = try XCTUnwrap(SteamConsole.time(of: "[2026-12-29 12:01:44] x")).addingTimeInterval(0.6)
        func noted(_ lines: String...) -> Bool { SteamConsole.noted("steam://open/main", in: lines.joined(separator: "\r\n") + "\r\n", since: sent) }
        let command = #"ExecCommandLine: ""C:\Program Files (x86)\Steam\steam.exe" "#
        XCTAssertTrue(noted("[2026-12-29 12:01:44] " + command + #"steam://open/main""#, "[2026-12-29 12:01:45] something else"), "Steam's times have whole seconds")
        XCTAssertFalse(noted("[2026-12-29 12:01:43] " + command + #"steam://open/main""#), "an older one")
        XCTAssertFalse(noted("[2026-12-29 12:01:50] " + command + #"steam://install/730""#), "another one")
        XCTAssertFalse(noted("[2026-12-29 12:01:50] Could not bind socket"))
        XCTAssertTrue(SteamConsole.noted("steam://open/main", steamRoot: temp, since: sent), "without a log nobody can tell")
    }

    func testOnlyAMissingWindowOffersToRestartSteam() {
        func offers(_ problem: String?) -> Bool { BackendSnapshot(steamRunning: true, problem: problem).suggestsSteamRestart }
        XCTAssertTrue(offers(Messages.steamSilent)); XCTAssertTrue(offers(Messages.steamHidden))
        XCTAssertFalse(offers(nil)); XCTAssertFalse(offers(Messages.anotherGame))
    }

    func testAnOpeningSteamIsWaitedForAndNotAsked() async {
        await expect(.shown, asks: 0, "its window comes by itself") { $0.states = [.opening, .opening, .open]; $0.onScreen = true }
        await expect(.shown, asks: 1, "started silently") { $0.states = [.opening, .opening, .open] }
        await expect(.shown, asks: 1, "it restarted itself while it updated") { $0.states = [.opening, .off, .off, .opening, .off, .open] }
        await expect(.shown, asks: 2, "a request that got lost is sent again") { $0.opensAfter = 2; $0.mostAsks = 5; $0.front = .noWindow }
        await expect(.noWindow, asks: 0, "it never came up") { $0.states = [.opening] }
    }

    /// `steam.exe` with a request starts a Steam when none is there. So a Steam that went away is never asked.
    func testASteamThatWentAwayIsNeverAsked() async {
        await expect(.gone, asks: 0, "then it can be started") { $0.states = [.off] }
        await expect(.gone, asks: 0, "gone while it was brought forward") { $0.states = [.open, .off] }
        await expect(.shown, asks: 1, "back again") { $0.states = [.open, .off, .opening, .open] }
    }

    func testNothingIsMovedInFrontOfAGame() async {
        await expect(.shown, asks: 1, brought: 0, "asked as before") { $0.playing = true; $0.onScreen = true }
    }

    func testStopEndsTheWaitQuietly() async {
        await expect(.stopped, asks: 0, "") { $0.isStopped = true; $0.states = [.opening] }
        await expect(.stopped, asks: 1, "") { $0.opensAfter = nil; $0.stopAfterAsks = 1; $0.mostAsks = 3 }
        await expect(.stopped, asks: 1, "Stop closed Steam, so its silence is no problem to report") { $0.answers = false; $0.stopAfterAsks = 1 }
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
