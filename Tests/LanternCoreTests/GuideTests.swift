import XCTest
@testable import HighballKit
@testable import LanternCore

/// Which step a player is on, from what is there and nothing else.
final class GuideTests: TempFolderTests {
    private func snapshot(ready: Bool = true, signedIn: Bool = false, _ games: GameInfo.Status...) -> BackendSnapshot {
        var s = BackendSnapshot(steps: ready ? Dictionary(uniqueKeysWithValues: SetupStep.allCases.map { ($0, .done) }) : [.rosetta: .done],
                                games: games.enumerated().map { GameInfo(appID: $0 + 1, title: "\($0)", status: $1) })
        s.isSignedIn = signedIn
        return s
    }

    func testEachStateGivesOneStep() {
        XCTAssertEqual(BackendSnapshot().guideStep, .downloadSteam)
        XCTAssertEqual(snapshot(ready: false).guideStep, .downloadSteam)
        XCTAssertEqual(snapshot(ready: false, signedIn: true).guideStep, .downloadSteam, "a part is missing again")
        XCTAssertEqual(snapshot().guideStep, .signIn)
        XCTAssertEqual(snapshot(signedIn: true).guideStep, .firstGame)
        for status in [GameInfo.Status.ready, .running, .updateNeeded, .installing(fraction: nil), .notInstalled] {
            for (ready, signedIn) in [(true, true), (true, false), (false, true), (false, false)] {
                XCTAssertNil(snapshot(ready: ready, signedIn: signedIn, status).guideStep, "\(status): somebody with a game sees no steps")
            }
        }
    }

    func testARunningSteamIsNotASignIn() {
        var s = snapshot(); s.steamRunning = true
        XCTAssertEqual(s.guideStep, .signIn)
        s.steamOpening = true
        XCTAssertEqual(s.guideStep, .signIn)
    }

    func testTheShelfHoldsWhatIsHereAndAWaitingDownloadOnlyWhenAlone() {
        XCTAssertTrue(snapshot().shelf.isEmpty)
        XCTAssertEqual(snapshot(.notInstalled).shelf.count, 1)
        XCTAssertEqual(snapshot(.notInstalled, .ready).shelf.map(\.appID), [2])
    }

    /// The backend reads the sign-in and the games anew at every look, so another run of Lantern lands on the same step.
    func testTheStepFollowsTheDisk() async throws {
        let bottle = Bottle(url: LanternHome.paths(home: temp).bottle(LanternHome.bottleName), settings: BottleSettings(name: LanternHome.bottleName, engineID: "e"))
        let steam = bottle.driveC.appending(path: "Program Files (x86)/Steam"), fm = FileManager.default
        for folder in ["config", "steamapps"] { try fm.createDirectory(at: steam.appending(path: folder), withIntermediateDirectories: true) }
        try bottle.save()
        try Data("MZ".utf8).write(to: steam.appending(path: "steam.exe"))
        let backend = LiveBackend(home: temp, resources: temp)
        /// Setup can't be finished here without an engine, so its steps are taken as done.
        func step(_ backend: LiveBackend) async -> GuideStep? {
            var s = await backend.currentSnapshot()
            for step in SetupStep.allCases { s.steps[step] = .done }
            return s.guideStep
        }
        var now = await step(backend); XCTAssertEqual(now, .signIn)
        let signIn = steam.appending(path: "config/loginusers.vdf")
        try Data().write(to: signIn)   // empty: that it exists is all that counts
        try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: signIn.path)
        now = await step(backend); XCTAssertEqual(now, .firstGame)
        now = await step(LiveBackend(home: temp, resources: temp)); XCTAssertEqual(now, .firstGame, "opened again")

        let record = steam.appending(path: "steamapps/appmanifest_620.acf")
        try Data(#""AppState" { "appid" "620" "name" "Portal 2" "StateFlags" "4" "installdir" "Portal 2" "SizeOnDisk" "10" }"#.utf8).write(to: record)
        now = await step(backend); XCTAssertNil(now)
        now = await step(LiveBackend(home: temp, resources: temp)); XCTAssertNil(now)
        try fm.removeItem(at: record)
        now = await step(backend); XCTAssertEqual(now, .firstGame, "the last game was removed")
    }

    func testTheLogSaysWhichStepAndThatTheLibraryIsEmpty() async {
        let log = RunLog(home: temp), backend = LiveBackend(home: temp, resources: temp, log: log)
        _ = await backend.currentSnapshot(); _ = await backend.currentSnapshot()
        XCTAssertEqual(text(log, "steam.log").components(separatedBy: "library.loaded  games=0 installed=0 signed_in=false").count, 2, "once")
        XCTAssertEqual(text(log, "app.log").components(separatedBy: "guide.step  now=downloadSteam").count, 2, "once")
    }
}
