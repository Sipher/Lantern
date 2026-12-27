import XCTest
@testable import HighballKit
@testable import LanternCore

/// The bug of 2026-12-26: Steam refused a game because Family View was locked, and Lantern kept waiting.
final class SteamConsoleTests: XCTestCase {
    var root: URL!
    var file: URL { root.appending(path: "logs/console_log.txt") }
    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "lantern-console-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root.appending(path: "logs"), withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    func stamp(_ date: Date) -> String {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm:ss"; f.locale = Locale(identifier: "en_US_POSIX")
        return f.string(from: date)
    }
    func failed(_ id: Int, _ code: String = "AppError_45", at: Date = Date()) -> String {
        "[\(stamp(at))] GameAction [AppID \(id), ActionID 1] : LaunchApp failed with \(code) with \"Steam\"\r\n[\(stamp(at))] GameAction [AppID \(id), ActionID 1] : LaunchApp changed task to Failed with \"\"\r\n"
    }
    func append(_ text: String) throws {
        if !FileManager.default.fileExists(atPath: file.path) { try Data().write(to: file) }
        let h = try FileHandle(forWritingTo: file); defer { try? h.close() }
        _ = try h.seekToEnd(); try h.write(contentsOf: Data(text.utf8))
    }

    func testARefusalSinceTheLaunchIsSeenOnce() throws {
        try append(failed(1_422_450))   // the launch before this one, in the same second
        let console = SteamConsole(steamRoot: root), began = Date()
        console.read()
        XCTAssertNil(console.refusal(of: 1_422_450, since: began), "an older refusal is not this launch's")
        try append("[\(stamp(Date()))] something else\r\n" + failed(730))
        console.read()
        XCTAssertNil(console.refusal(of: 1_422_450, since: began), "another game's refusal")
        let line = failed(1_422_450)
        try append(String(line.prefix(60))); console.read()
        XCTAssertNil(console.refusal(of: 1_422_450, since: began), "half a line says nothing yet")
        try append(String(line.dropFirst(60))); console.read()
        XCTAssertEqual(console.refusal(of: 1_422_450, since: began)?.code, "AppError_45")
    }

    func testANewFileFromANewClient() throws {
        try append(String(repeating: "x", count: 5000) + "\r\n")
        let console = SteamConsole(steamRoot: root), began = Date()
        try FileManager.default.removeItem(at: file)
        try append(failed(730, at: began.addingTimeInterval(-60)))
        console.read()
        XCTAssertNil(console.refusal(of: 730, since: began), "old lines in the new file don't count")
        try append(failed(730, "AppError_53")); console.read()
        XCTAssertEqual(console.refusal(of: 730, since: began)?.code, "AppError_53")
        XCTAssertNil(SteamConsole(steamRoot: root.appending(path: "nowhere")).refusal(of: 730, since: began))
    }

    func testAPendingQuestionIsStillSeen() throws {
        let console = SteamConsole(steamRoot: root), at = Date().addingTimeInterval(-20)
        try append("[\(stamp(at))] GameAction [AppID 730, ActionID 1] : LaunchApp waiting for user response to ShowEula \"\"\r\n")
        console.read()
        XCTAssertEqual(console.pending()?.task, "ShowEula")
    }

    func testMessages() {
        let locked = SteamConsole.Refusal(appID: 1, code: "AppError_45", at: Date()), other = SteamConsole.Refusal(appID: 1, code: "AppError_53", at: Date())
        XCTAssertEqual(locked.message(game: "Deadlock", familyViewHint: true), "Steam's Family View is locked. Enter your PIN in the Steam window, then press Play again.")
        XCTAssertTrue(locked.message(game: "Deadlock", familyViewHint: false).contains("If Family View is locked"))
        XCTAssertTrue(other.message(game: "Deadlock", familyViewHint: true).contains("AppError_53") && !other.isProbablyFamilyView)
        XCTAssertNil(SteamConsole.refusal(in: "[2026-12-26 14:10:43] GameAction [AppID 1, ActionID 1] : LaunchApp changed task to Failed with \"\""))
    }

    func testFamilyViewHintIsAYesOrNo() throws {
        XCTAssertFalse(SteamConsole.mentionsFamilyView(steamRoot: root))
        try "nothing\r\n".write(to: root.appending(path: "logs/parental_log.txt"), atomically: true, encoding: .utf8)
        XCTAssertFalse(SteamConsole.mentionsFamilyView(steamRoot: root))
        try "[x] Enabling parental settings for 123\r\n".write(to: root.appending(path: "logs/parental_log.txt"), atomically: true, encoding: .utf8)
        XCTAssertTrue(SteamConsole.mentionsFamilyView(steamRoot: root))
    }

    // MARK: Keeping the client

    func testARunningClientIsKept() {
        func keeps(_ live: SyncMode?, signedIn: Bool = true, clients: Set<pid_t> = [5], refused: Set<pid_t> = []) -> Bool {
            SteamWindowChoice.make(live: live, signedIn: signedIn, clients: clients, refusedClients: refused).keepsClient
        }
        XCTAssertFalse(keeps(nil, clients: [], refused: [5]))
        XCTAssertTrue(keeps(SyncMode.none)); XCTAssertTrue(keeps(SyncMode.none, signedIn: false))
        XCTAssertTrue(keeps(.msync), "Open Steam and Install never take a signed-in client out of game mode")
        XCTAssertFalse(keeps(.msync, signedIn: false), "the sign-in window gets the safe mode")
        XCTAssertTrue(keeps(.msync, signedIn: false, clients: [5, 6], refused: [5]))
    }

    func testARestartDuringADownloadIsSaid() {
        XCTAssertNil(Messages.restarting(toPlay: "Deadlock", downloads: []))
        XCTAssertTrue(Messages.restarting(toPlay: "Deadlock", downloads: ["Counter-Strike 2"])!.contains("The download of Counter-Strike 2 pauses"))
    }

    func testServerIsLeftAloneWhenItMatches() {
        XCTAssertFalse(LiveBackend.needsNewServer(live: .msync, wanted: .msync))
        XCTAssertFalse(LiveBackend.needsNewServer(live: nil, wanted: .msync))
        XCTAssertTrue(LiveBackend.needsNewServer(live: SyncMode.none, wanted: .msync))
    }

    /// The environment a first Play gives the client, against what a second Play asks for. Reads the
    /// engine on this Mac when there is one; starts nothing.
    func testSecondPlayKeepsTheClientOfTheFirst() throws {
        let resources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appending(path: "Resources")
        guard let engine = EngineInstaller(paths: LanternHome.paths(home: nil), resources: resources).installed() else { throw XCTSkip("engine not installed") }
        let db = GameDB(directories: [resources.appending(path: "db-games")])
        for cap in [nil, 60] {
            var settings = PlaySettings(); settings.fpsCap = cap
            var bottle = Bottle(url: root.appending(path: "Games"), settings: BottleSettings(name: "Games", engineID: engine.id))
            settings.apply(to: &bottle.settings)
            func plan() throws -> LaunchPlan {
                try LaunchPlan.make(appID: 1_422_450, title: "Deadlock", entry: db[1_422_450], settings: settings, bottle: bottle, engine: engine)
            }
            let first = try plan(), second = try plan()
            let custom = bottle.settings.customEnvironmentKeys + Array(second.launchEnvironment.keys)
            var live = first.environment   // as WineRunner.run hands it to steam.exe
            live[SteamRestart.customEnvironmentKeysMarker] = SteamRestart.encodeCustomEnvironmentKeys(custom, in: live)
            XCTAssertEqual(SyncMode(environment: live), .msync)
            XCTAssertNil(SteamRestart.reason(live: live, wanted: second.environment, wantedRenderer: second.graphics, custom: custom))
            let window = live.merging(SyncMode.none.environment) { $1 }
            XCTAssertNotNil(SteamRestart.reason(live: window, wanted: second.environment, wantedRenderer: second.graphics, custom: custom), "one opened for its window is replaced")
        }
    }

    /// Steam opened for its window by a signed-in player must already be what Play asks for.
    func testAWindowInGameModeServesTheFirstPlay() throws {
        let resources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appending(path: "Resources")
        guard let engine = EngineInstaller(paths: LanternHome.paths(home: nil), resources: resources).installed() else { throw XCTSkip("engine not installed") }
        let db = GameDB(directories: [resources.appending(path: "db-games")])
        var tried = [PlaySettings()]
        tried.append(PlaySettings()); tried[1].fpsCap = 60; tried[1].showPerformanceHUD = true
        tried.append(PlaySettings()); tried[2].graphics = .dxvk
        tried.append(PlaySettings()); tried[3].recordFrameTimes = true   // also what the start after Family View needs
        for settings in tried {
            var bottle = Bottle(url: root.appending(path: "Games"), settings: BottleSettings(name: "Games", engineID: engine.id))
            settings.apply(to: &bottle.settings)
            func live(signedIn: Bool, windowMode: Bool = false) throws -> [String: String] {
                let start = try SteamWindowStart.make(signedIn: signedIn, windowMode: windowMode, settings: settings, bottle: bottle, engine: engine)
                // As WineRunner.start(pin:) and run do it; the shortcut's own variables are the ones steam.json gives it.
                let extra = ["WINEMSYNC": "0", "WINEESYNC": "0"].merging(start.environment) { $1 }
                var env = try bottle.environment(engine: engine, renderer: start.renderer, extra: extra)
                env[SteamRestart.customEnvironmentKeysMarker] = SteamRestart.encodeCustomEnvironmentKeys(bottle.settings.customEnvironmentKeys + Array(extra.keys), in: env)
                return env
            }
            func reason(_ live: [String: String], _ id: Int) throws -> String? {
                let plan = try LaunchPlan.make(appID: id, title: "", entry: db[id], settings: settings, bottle: bottle, engine: engine)
                return SteamRestart.reason(live: live, wanted: plan.environment, wantedRenderer: plan.graphics, custom: bottle.settings.customEnvironmentKeys + Array(plan.launchEnvironment.keys))
            }
            for id in [730, 1_422_450] {
                let game = try live(signedIn: true)
                XCTAssertEqual(SyncMode(environment: game), .msync)
                XCTAssertNil(try reason(game, id), "\(id)")
                XCTAssertNotNil(try reason(try live(signedIn: false), id))
                let window = try live(signedIn: true, windowMode: true)
                XCTAssertEqual(SyncMode(environment: window), SyncMode.none)
                XCTAssertTrue(SteamWindowChoice.make(live: SyncMode(environment: window), signedIn: true, clients: [5], refusedClients: []).keepsClient, "Open Steam keeps it")
            }
        }
    }
}
