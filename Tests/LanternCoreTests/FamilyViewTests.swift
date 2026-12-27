import XCTest
@testable import HighballKit
@testable import LanternCore

/// The wait for the player to unlock Family View. Nothing here starts Wine: the folder has no engine,
/// so the start that follows is refused at once, which is enough to see that it was tried.
final class FamilyViewTests: XCTestCase {
    var home: URL!, log: RunLog!, backend: LiveBackend!
    var steam: URL { home.appending(path: "steam") }
    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appending(path: "lantern-family-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: steam.appending(path: "logs"), withIntermediateDirectories: true)
        log = RunLog(home: home)
        backend = LiveBackend(home: home, resources: home, log: log)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: home) }

    func stamp(_ date: Date) -> String {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm:ss"; f.locale = Locale(identifier: "en_US_POSIX")
        return f.string(from: date)
    }
    func add(_ text: String, to name: String, at: Date = Date()) throws {
        let file = steam.appending(path: "logs/\(name)")
        if !FileManager.default.fileExists(atPath: file.path) { try Data().write(to: file) }
        let h = try FileHandle(forWritingTo: file); defer { try? h.close() }
        _ = try h.seekToEnd(); try h.write(contentsOf: Data("[\(stamp(at))] \(text)\r\n".utf8))
    }
    func unlock(at: Date = Date()) throws { try add("Unlocked account ID 987654", to: "parental_log.txt", at: at) }
    func wait(clients: Set<pid_t> = [getpid()], refusedAt: Date = Date(), limit: TimeInterval = 60) -> FamilyViewWait {
        var w = FamilyViewWait(appID: 730, title: "Counter-Strike 2", clients: clients, refusedAt: refusedAt,
                               parental: SteamParentalLog(steamRoot: steam), console: SteamConsole(steamRoot: steam))
        w.limit = limit; w.interval = 0.1
        return w
    }
    func over() async -> Bool {
        for _ in 0..<100 { if await backend.familyViewWait == nil { return true }; try? await Task.sleep(for: .milliseconds(50)) }
        return false
    }
    func text(_ file: String = "game-730.log") -> String {
        log.flush()
        return (try? String(contentsOf: log.currentFolder!.appending(path: file), encoding: .utf8)) ?? ""
    }
    func starts() -> Int { text().components(separatedBy: "play.start").count - 1 }

    func testUnlockIsReadFromNewLinesOnly() throws {
        try unlock()
        let parental = SteamParentalLog(steamRoot: steam), refused = Date()
        XCTAssertFalse(parental.isUnlocked(since: refused), "an unlock from before")
        try add("Setting parental settings for 987654", to: "parental_log.txt")
        try unlock(at: refused.addingTimeInterval(-30))
        XCTAssertFalse(parental.isUnlocked(since: refused), "a new line about an older unlock")
        try unlock()
        XCTAssertTrue(parental.isUnlocked(since: refused))
        XCTAssertFalse(SteamParentalLog(steamRoot: home).isUnlocked(since: refused), "no file")
    }

    func testSteps() {
        func step(alive: Bool = true, running: Bool = false, started: Bool = false, unlocked: Bool = false, waited: TimeInterval = 1) -> FamilyViewWait.Step {
            FamilyViewWait.step(clientAlive: alive, gameRunning: running, startedInSteam: started, unlocked: unlocked, waited: waited)
        }
        XCTAssertEqual(step(), .wait)
        XCTAssertEqual(step(unlocked: true), .start)
        XCTAssertEqual(step(alive: false, unlocked: true), .giveUp("Steam exited"))
        XCTAssertEqual(step(running: true, unlocked: true), .giveUp("a game already runs"))
        XCTAssertEqual(step(started: true, unlocked: true), .giveUp("the player started it in Steam"))
        XCTAssertEqual(step(waited: 299), .wait); XCTAssertEqual(step(waited: 300), .giveUp("time limit"))
        XCTAssertTrue(FamilyViewWait.isAlive([getpid()])); XCTAssertFalse(FamilyViewWait.isAlive([]))
    }

    func testTheGameStartsOnceUnderTheSameNumber() async throws {
        let events = await backend.ownLaunches()
        await RunLog.$action.withValue(7) { await backend.waitForFamilyView(wait()) }
        var s = await backend.currentSnapshot()
        XCTAssertEqual(s.problem, "Steam's Family View is locked. Enter your PIN in the Steam window and Lantern will start Counter-Strike 2.")
        XCTAssertEqual(starts(), 0)
        try unlock()
        var seen: [OwnLaunch] = []
        for await e in events { seen.append(e); if e == .ended { break } }
        XCTAssertEqual(seen, [.began(appID: 730, title: "Counter-Strike 2"), .ended])
        try unlock()
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(starts(), 1, "never a second time")
        XCTAssertTrue(text().contains("play.start  act=7 ") && text().contains("by_itself=true"))
        s = await backend.currentSnapshot()
        XCTAssertEqual(s.problem, Messages.finishSetup)
        for f in ["game-730.log", "problems.log", "app.log", "summary.json"] { XCTAssertFalse(text(f).contains("987654"), f) }
    }

    func testStopAndOtherActionsEndTheWait() async throws {
        await backend.waitForFamilyView(wait())
        await backend.stopEverything()
        var s = await backend.currentSnapshot()
        XCTAssertNil(s.problem, "the promise goes with the wait")
        try unlock(); try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(starts(), 0)

        for action in ["open", "install", "restart", "play"] {
            await backend.waitForFamilyView(wait())
            switch action {
            case "open": await backend.openSteam()
            case "install": await backend.install(appID: 730)
            case "restart": await backend.restartSteamWindow()
            default: await backend.play(appID: 1_422_450)
            }
            let waiting = await backend.familyViewWait
            XCTAssertNil(waiting, action)
        }
        try unlock(); try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(starts(), 0)
        s = await backend.currentSnapshot()
        XCTAssertFalse(s.problem?.contains("Family View") ?? false)
        XCTAssertTrue(text().contains(#"family_view.wait_over  act="#) && text().contains(#"reason="Stop pressed""#))
    }

    func testSteamExitingAndTheTimeLimitEndTheWait() async throws {
        await backend.waitForFamilyView(wait(clients: [999_999_9]))
        var ended = await over(); XCTAssertTrue(ended)
        var s = await backend.currentSnapshot(); XCTAssertNil(s.problem)
        XCTAssertTrue(text().contains(#"reason="Steam exited""#))

        await backend.waitForFamilyView(wait(limit: 0.3))
        ended = await over(); XCTAssertTrue(ended)
        s = await backend.currentSnapshot(); XCTAssertEqual(s.problem, FamilyViewWait.expired)
        XCTAssertEqual(starts(), 0)
    }

    func testAStartInSteamItselfCounts() async throws {
        let refused = Date().addingTimeInterval(-5)
        await backend.waitForFamilyView(wait(refusedAt: refused))
        try add(#"GameAction [AppID 730, ActionID 1] : LaunchApp changed task to Failed with """#, to: "console_log.txt")
        try await Task.sleep(for: .milliseconds(300))
        var waiting = await backend.familyViewWait; XCTAssertNotNil(waiting, "the refusal's own last line is no new start")
        try add(#"GameAction [AppID 730, ActionID 2] : LaunchApp changed task to UpdatingAppInfo with """#, to: "console_log.txt")
        try unlock()
        _ = await over()
        waiting = await backend.familyViewWait; XCTAssertNil(waiting)
        XCTAssertEqual(starts(), 0)
        XCTAssertTrue(text().contains("the player started it in Steam"))
    }

    func testADismissedMessageStaysAway() async throws {
        await backend.waitForFamilyView(wait(limit: 0.4))
        await backend.clearProblem()
        _ = await over()
        let s = await backend.currentSnapshot(); XCTAssertNil(s.problem)
    }
}
