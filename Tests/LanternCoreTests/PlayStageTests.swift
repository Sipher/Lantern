import CoreGraphics
import XCTest
@testable import HighballKit
@testable import LanternCore

/// What the player is told between Play and the game's window. No Wine, no windows.
final class PlayStageTests: TempFolderTests {
    override var firstFolder: String { "steam/logs" }

    private func watch(_ step: PlayWatch.Step = .asked, at: TimeInterval = 0) -> PlayWatch {
        var w = PlayWatch(appID: 1, title: "Game", began: 0)
        w.enter(step, at: at)
        return w
    }
    private func look(_ w: inout PlayWatch, _ at: TimeInterval, process: Bool = false, window: Bool = false, steam: Bool = true, updating: Bool = false) -> PlayStage {
        w.look(.init(steam: steam, updating: updating, process: process, window: window), at: at)
        return w.stage
    }
    private func isFailed(_ stage: PlayStage) -> Bool { if case .failed = stage { true } else { false } }
    private func isNotYet(_ stage: PlayStage) -> Bool { if case .notYet = stage { true } else { false } }

    // MARK: The decision

    func testEachStepHasItsStage() {
        let steps: [(PlayWatch.Step, PlayStage)] = [(.steamStarts(again: false), .steamStarts(again: false)), (.steamStarts(again: true), .steamStarts(again: true)), (.entersPIN, .unlocking), (.needsPIN("p"), .needsPIN("p", canRetry: false)), (.needsPIN("r", canRetry: true), .needsPIN("r", canRetry: true)),
                                                    (.asked, .steamWorks(updating: false)), (.steamAsks("q"), .steamAsks("q")), (.notYet("n"), .notYet("n")), (.failed("f"), .failed("f"))]
        for (step, stage) in steps {
            var w = watch(step)
            XCTAssertEqual(w.stage, stage)
            XCTAssertEqual(look(&w, 5), stage, "a look that sees nothing new changes nothing")
        }
    }

    func testOnlyAWindowMeansRunning() {
        var w = watch()
        XCTAssertEqual(look(&w, 5), .steamWorks(updating: false), "a request that was sent proves nothing")
        XCTAssertEqual(look(&w, 10, process: true), .opening)
        XCTAssertEqual(look(&w, 10 + 119, process: true), .opening)
        XCTAssertEqual(look(&w, 10 + 120, process: true), .openingSlowly)
        XCTAssertEqual(look(&w, 4000, process: true), .openingSlowly, "a process that lives is never called a failure")
        XCTAssertEqual(look(&w, 4005, process: true, window: true), .running)
    }

    /// Counter-Strike 2 on 2026-12-29: it ran, and its full-screen window was hidden while the player was in another app.
    func testAHiddenWindowIsNoEndlessStart() {
        var w = watch()
        func hidden(_ at: TimeInterval) -> PlayStage { w.look(.init(process: true, hidden: true), at: at); return w.stage }
        XCTAssertEqual(hidden(3), .opening)
        XCTAssertEqual(hidden(122), .opening, "it may still be loading")
        XCTAssertEqual(hidden(123), .running); XCTAssertTrue(w.windowIsHidden)
        var slow = watch()
        _ = look(&slow, 3, process: true)
        XCTAssertEqual(look(&slow, 123, process: true), .openingSlowly, "no window at all")
        slow.look(.init(process: true, hidden: true), at: 130); XCTAssertEqual(slow.stage, .running)
        XCTAssertEqual(look(&slow, 140, process: true, window: true), .running); XCTAssertFalse(slow.windowIsHidden)
    }

    /// 2026-12-28: a process for 10 seconds, nothing for 6, then the one that stayed.
    func testDeadlocksFirstStartIsNoFailure() {
        var w = watch()
        XCTAssertEqual(look(&w, 3, process: true), .opening)
        XCTAssertEqual(look(&w, 13), .closedEarly)
        XCTAssertEqual(look(&w, 18), .closedEarly)
        XCTAssertEqual(look(&w, 19, process: true), .opening)
        XCTAssertEqual(look(&w, 135, process: true), .opening, "the time counts from the second process")
        XCTAssertEqual(look(&w, 136, process: true, window: true), .running)
    }

    func testAProcessThatEndsWithoutAWindowDidntStart() {
        var w = watch()
        _ = look(&w, 3, process: true)
        XCTAssertEqual(look(&w, 13), .closedEarly)
        XCTAssertEqual(look(&w, 42), .closedEarly)
        XCTAssertTrue(isFailed(look(&w, 43)))
        XCTAssertEqual(look(&w, 60, process: true), .opening, "it came after all")
    }

    func testAnUpdateIsNeverALongWait() {
        var w = watch()
        XCTAssertEqual(look(&w, 3000, updating: true), .steamWorks(updating: true))
        XCTAssertEqual(look(&w, 3359), .steamWorks(updating: false))
        XCTAssertTrue(isNotYet(look(&w, 3360)), "not called a failure")
        XCTAssertEqual(look(&w, 3400, process: true), .opening)
    }

    func testSteamGoneIsAFailureOnlyWhenItStaysGone() {
        var w = watch()
        XCTAssertEqual(look(&w, 10, steam: false), .steamWorks(updating: false))
        XCTAssertEqual(look(&w, 39, steam: false), .steamWorks(updating: false))
        XCTAssertEqual(look(&w, 40), .steamWorks(updating: false), "it restarted itself")
        _ = look(&w, 50, steam: false)
        XCTAssertTrue(isFailed(look(&w, 80, steam: false)))
        var pin = watch(.needsPIN("p"))
        XCTAssertEqual(look(&pin, 100, steam: false), .needsPIN("p", canRetry: false), "the wait for the PIN watches Steam by itself")
    }

    // MARK: Windows

    func testAWindowCountsByOwnerLayerAndSize() {
        func window(_ pid: pid_t, layer: Int = 0, _ width: Double = 1920, _ height: Double = 1080) -> [String: Any] {
            [kCGWindowOwnerPID as String: pid, kCGWindowLayer as String: layer, kCGWindowBounds as String: CGRect(x: 0, y: 0, width: width, height: height).dictionaryRepresentation]
        }
        XCTAssertTrue(GameWindow.isShown(of: [7], in: [window(3), window(7)]))
        XCTAssertTrue(GameWindow.isShown(of: [7], in: [window(7, layer: 26)]), "full screen lies above the menu bar")
        XCTAssertFalse(GameWindow.isShown(of: [7], in: [window(3)]), "Steam's window is not the game's")
        XCTAssertFalse(GameWindow.isShown(of: [7], in: [window(7, 1, 1), window(7, layer: -1)]))
        XCTAssertFalse(GameWindow.isShown(of: [7], in: [[kCGWindowOwnerPID as String: pid_t(7)], [:]]), "incomplete")
        XCTAssertTrue(GameWindow.isHidden(of: [7], in: [window(7, 500, 500), window(7, layer: 27, 2560, 1440)]), "as macOS listed Counter-Strike 2")
        XCTAssertTrue(GameWindow.isHidden(of: [7], in: [window(7, 640, 480)]))
        XCTAssertFalse(GameWindow.isHidden(of: [7], in: [window(7, 500, 500), window(3)]), "a helper is no game window")
        XCTAssertEqual(GameWindow.look(of: []), .none); XCTAssertEqual(GameWindow.look(of: [getpid()]), .none)
        XCTAssertFalse(GameWindow.isShown(of: []))
        XCTAssertFalse(GameWindow.isShown(of: [getpid()]), "macOS is really asked; this test has no window")
    }

    // MARK: In the backend

    private var steam: URL { temp.appending(path: "steam") }
    private func wait(limit: TimeInterval = 60, clients: Set<pid_t> = [getpid()]) -> FamilyViewWait {
        var w = FamilyViewWait(appID: 730, title: "Counter-Strike 2", clients: clients, refusedAt: Date(), parental: SteamParentalLog(steamRoot: steam), console: SteamConsole(steamRoot: steam))
        w.limit = limit; w.interval = 0.05
        return w
    }
    private func ended(_ backend: LiveBackend) async -> Bool {
        for _ in 0..<200 { if await backend.familyViewWait == nil { return true }; try? await Task.sleep(for: .milliseconds(25)) }
        return false
    }

    /// What went wrong on 2026-12-28: the message was dismissed, and nothing else said what Lantern waited for.
    func testTheWaitForThePINStaysWhenTheMessageIsDismissed() async throws {
        let log = RunLog(home: temp), backend = LiveBackend(home: temp, resources: temp, log: log)
        await RunLog.$action.withValue(7) { await backend.watchLaunch(appID: 730, title: "Counter-Strike 2") }
        var w = wait(); w.text = FamilyViewWait.entering
        await backend.waitForFamilyView(w)
        var s = await backend.currentSnapshot(); XCTAssertEqual(s.launch?.stage, .unlocking)
        await backend.clearProblem()
        await backend.sayWait(w, nil)
        for _ in 0..<3 { s = await backend.currentSnapshot() }
        XCTAssertNil(s.problem); XCTAssertEqual(s.launch?.stage, .needsPIN(wait().message, canRetry: false)); XCTAssertEqual(s.launch?.appID, 730)
        await backend.showSteam()
        let waiting = await backend.familyViewWait; XCTAssertNotNil(waiting, "looking at Steam doesn't end the wait")
        await backend.stopEverything()
        s = await backend.currentSnapshot(); XCTAssertNil(s.launch)
        let lines = text(log, "game-730.log")
        XCTAssertEqual(lines.components(separatedBy: "play.stage").count - 1, 2, "once per change, not per look: \(lines)")
        XCTAssertTrue(lines.contains("play.stage  act=7 "), lines)
    }

    func testEveryEndOfTheWaitIsSaid() async throws {
        let backend = LiveBackend(home: temp, resources: temp)
        func stage(after wait: FamilyViewWait) async -> PlayStage? {
            await backend.watchLaunch(appID: 730, title: "Counter-Strike 2")
            await backend.waitForFamilyView(wait)
            let over = await ended(backend); XCTAssertTrue(over)
            return await backend.currentSnapshot().launch?.stage
        }
        var s = await stage(after: wait(limit: 0.1)); XCTAssertEqual(s, .failed(FamilyViewWait.expired))
        s = await stage(after: wait(clients: [999_999_9])); XCTAssertEqual(s?.isOver, true); XCTAssertTrue(s?.reason?.contains("Steam closed") == true)
        await backend.watchLaunch(appID: 730, title: "Counter-Strike 2")
        await backend.waitForFamilyView(wait())
        await backend.openSteam()
        s = await backend.currentSnapshot().launch?.stage; XCTAssertNil(s, "another action ends it")
    }

    func testTheWatchIsOverOnceTheWindowIsThere() async {
        let log = RunLog(home: temp), backend = LiveBackend(home: temp, resources: temp, log: log)
        await backend.watchLaunch(appID: 730, title: "Counter-Strike 2")
        await backend.follow { $0.look(.init(process: true), at: 1) }
        var launch = await backend.snapshot.launch; XCTAssertEqual(launch?.stage, .opening)
        await backend.follow { $0.look(.init(process: true, window: true), at: 2) }
        launch = await backend.snapshot.launch; XCTAssertNil(launch)
        let watch = await backend.launchWatch; XCTAssertNil(watch, "nothing more is looked at than before")
        XCTAssertTrue(text(log, "game-730.log").contains(#"stage="its window is there""#))
    }

    func testAPlayThatIsRefusedSaysWhy() async {
        let backend = LiveBackend(home: temp, resources: temp)
        await backend.play(appID: 730)
        let s = await backend.currentSnapshot()
        XCTAssertEqual(s.launch?.stage, .failed(Messages.finishSetup)); XCTAssertEqual(s.problem, Messages.finishSetup)
    }
}
