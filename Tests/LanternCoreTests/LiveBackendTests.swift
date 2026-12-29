import XCTest
@testable import HighballKit
@testable import LanternCore

/// What the backend reads at each look. Nothing here starts Wine: the folder has no engine.
final class LiveBackendTests: TempFolderTests {
    private var home: URL { temp }

    /// Signed in means that Steam's first start can no longer hang, so its logs are left alone for the rest of the run.
    func testSigningInEndsTheFirstStartCheck() async throws {
        let bottle = Bottle(url: LanternHome.paths(home: home).bottle(LanternHome.bottleName), settings: BottleSettings(name: LanternHome.bottleName, engineID: "e"))
        let steam = bottle.driveC.appending(path: "Program Files (x86)/Steam")
        for folder in ["config", "logs"] { try FileManager.default.createDirectory(at: steam.appending(path: folder), withIntermediateDirectories: true) }
        try bottle.save()
        try Data().write(to: steam.appending(path: "steam.exe"))

        let backend = LiveBackend(home: home, resources: home)
        await backend.restartSteamIfFirstStartHung()
        var settled = await backend.firstStartSettled; XCTAssertFalse(settled, "nobody signed in yet, so it is still watched")
        try Data().write(to: steam.appending(path: "config/loginusers.vdf"))
        await backend.restartSteamIfFirstStartHung()
        settled = await backend.firstStartSettled; XCTAssertTrue(settled)
        let s = await backend.currentSnapshot(); XCTAssertNil(s.problem, "nothing was restarted")
    }

    func testTheDatabaseIsReadOnceForManyLooks() async throws {
        let log = RunLog(home: home), backend = LiveBackend(home: home, resources: home, log: log)
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<8 {
                group.addTask { _ = await backend.currentSnapshot() }
                group.addTask { _ = try? await backend.launchPlan(appID: 730) }
            }
        }
        log.flush()
        let text = try String(contentsOf: XCTUnwrap(log.currentFolder).appending(path: "app.log"), encoding: .utf8)
        XCTAssertEqual(text.components(separatedBy: "database.loaded").count - 1, 1)
    }

    /// The kit hands over a program's output on a plain thread, which knows nothing of the click. The line still carries its number.
    func testAKitNoteKeepsTheNumberOfItsClick() async throws {
        let log = RunLog(home: home), backend = LiveBackend(home: home, resources: home, log: log)
        let outcome = await RunLog.$action.withValue(7) {
            await backend.launch(.steam) { output -> (result: LaunchResult, resumed: Bool) in
                await withCheckedContinuation { done in
                    DispatchQueue.global().async { output("note: said on a plain thread"); done.resume() }
                }
                throw CancellationError()
            }
        }
        for _ in 0..<300 where !outcome.isOver { try await Task.sleep(for: .milliseconds(10)) }
        let steam = text(log, "steam.log")
        XCTAssertTrue(steam.contains("kit.note  act=7 "), steam)
        XCTAssertTrue(steam.contains("launch.failed  act=7 "), steam)
    }

    /// The kit starts Steam a second time after a known crash. A launch that was ended must not do that beside a new Steam.
    func testTheLastLaunchIsOverBeforeANewSteamStarts() async {
        let backend = LiveBackend(home: home, resources: home)
        let outcome = await backend.launch(.steam) { _ -> (result: LaunchResult, resumed: Bool) in
            try await Task.sleep(for: .seconds(60))
            XCTFail("it went on")
            throw CancellationError()
        }
        await backend.endLastLaunch(why: "test")
        XCTAssertTrue(outcome.isOver)
        let left = await backend.steamProcess; XCTAssertNil(left)
    }

    /// The setup screen and `lantern-check status` show it.
    func testFreeSpaceIsKnownBeforeSetup() async {
        let s = await LiveBackend(home: home, resources: home).currentSnapshot()
        XCTAssertFalse(s.isReady); XCTAssertNotNil(s.freeDiskBytes)
    }
}
