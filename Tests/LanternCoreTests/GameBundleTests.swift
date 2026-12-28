import XCTest
@testable import HighballKit
@testable import LanternCore

/// The small app around a game's loader that lets macOS switch Game Mode on, and reading that mode.
final class GameBundleTests: TempFolderTests {
    override var firstFolder: String { "engines/e/engine/bin" }
    private var bin: URL { temp.appending(path: firstFolder) }
    private var names: LoaderNames { LoaderNames(bin: bin) }
    private let fm = FileManager.default

    private func program(_ name: String, _ text: String = "#!/bin/sh\necho loader\n") {
        try? fm.removeItem(at: bin.appending(path: name))
        XCTAssertTrue(fm.createFile(atPath: bin.appending(path: name).path, contents: Data(text.utf8), attributes: [.posixPermissions: 0o755]))
    }
    @discardableResult
    private func engine() throws -> InstalledEngine {
        try fm.createDirectory(at: temp.appending(path: "engines/e/engine/lib/wine"), withIntermediateDirectories: true)
        program("wine"); program("wineserver", "server")
        return InstalledEngine(manifest: EngineManifest(id: "e", displayName: "", arch: "x86_64", minMacOS: "", components: [:]), root: temp.appending(path: "engines/e"))
    }
    private func run() throws -> String { try Shell.capture(bin.appending(path: "wine").path, []) }
    private var entries: Set<String> { Set((try? fm.contentsOfDirectory(atPath: bin.path)) ?? []) }
    private func plist(_ name: String) throws -> [String: Any] {
        let data = try Data(contentsOf: bin.appending(path: "\(name).app/Contents/Info.plist"))
        return try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    }

    func testAGameGetsItsBundleAndSteamDoesNot() throws {
        try engine()
        program("Old Game")   // as earlier versions left them
        try names.point(to: DockName.rest)
        try names.point(toGame: "Hollow Knight", appID: 367520)
        XCTAssertEqual(names.state, .game("Hollow Knight")); XCTAssertEqual(try run(), "loader\n")
        XCTAssertEqual(entries, ["wine", "wine.lantern", "wineserver", "Steam Lantern", "Hollow Knight.app"], "the old copy is gone, and no draft is left")
        let p = try plist("Hollow Knight")
        for (key, value) in ["CFBundleIdentifier": "local.lantern.game.367520", "CFBundleName": "Hollow Knight", "CFBundleDisplayName": "Hollow Knight", "CFBundleExecutable": "Hollow Knight",
                             "CFBundlePackageType": "APPL", "LSApplicationCategoryType": "public.app-category.games", "LSUIElement": "1"] { XCTAssertEqual(p[key] as? String, value, key) }
        XCTAssertTrue(p["LSSupportsGameMode"] as? Bool == true && p["GCSupportsGameMode"] as? Bool == true)
        XCTAssertEqual(GameBundle.signatureStatus(bin.appending(path: "Hollow Knight.app")), 0)

        func made() throws -> NSNumber? { try fm.attributesOfItem(atPath: bin.appending(path: "Hollow Knight.app").path)[.systemFileNumber] as? NSNumber }
        let first = try made()
        try names.point(to: DockName.rest); XCTAssertEqual(names.state, .named(DockName.rest)); XCTAssertEqual(try run(), "loader\n")
        try names.point(toGame: "Hollow Knight", appID: 367520); XCTAssertEqual(try made(), first, "a whole one is used again")

        // An app of somebody else stays, another game's goes.
        try fm.createDirectory(at: bin.appending(path: "Tool.app/Contents"), withIntermediateDirectories: true)
        try names.point(toGame: "Deadlock", appID: 1422450)
        XCTAssertEqual(entries, ["wine", "wine.lantern", "wineserver", "Steam Lantern", "Deadlock.app", "Tool.app"])
        try names.restorePlain()
        XCTAssertEqual(names.state, .plain); XCTAssertEqual(try run(), "loader\n")
        XCTAssertEqual(try String(contentsOf: bin.appending(path: "wineserver"), encoding: .utf8), "server")
    }

    func testStrangeTitlesStillStart() throws {
        try engine()
        let titles = ["原神", "Baba 🐑 Is You", "Tom Clancy's Rainbow Six® Siege X™", "../../x", "50% \"Off\" $HOME `x`; & <b>", "Foo.app", "S.T.A.L.K.E.R.", "-force", "Cafe\u{301}",
                      String(repeating: "很", count: 300), String(repeating: "👩‍🚀", count: 90)]
        for (id, title) in titles.enumerated() {
            let name = try XCTUnwrap(DockName.clean(title), title)
            try names.point(toGame: name, appID: id)
            XCTAssertEqual(names.state, .game(name)); XCTAssertEqual(try run(), "loader\n", title)
            XCTAssertEqual(try plist(name)["CFBundleName"] as? String, name)
        }
        for name in ["../x", "wine", "WINESERVER", ""] { XCTAssertThrowsError(try names.point(toGame: name, appID: 1), name) { XCTAssertEqual($0 as? LoaderNames.Failure, .badName) } }
        XCTAssertEqual(GameBundle.name(ofLink: "A.app/Contents/MacOS/A"), "A")
        for link in ["A", "A.app/Contents/MacOS/B", "../A.app/Contents/MacOS/A", "/A.app/Contents/MacOS/A", "A.app", "../lib/wine/aarch64-unix/wine", ""] { XCTAssertNil(GameBundle.name(ofLink: link), link) }
    }

    /// Two games with one name, or one that differs only in case: the disk has room for one bundle, and it is the right one.
    func testOneNameForTwoGames() throws {
        try engine()
        try names.point(toGame: "PREY", appID: 1); try names.point(toGame: "Prey", appID: 2)
        XCTAssertEqual(names.state, .game("Prey")); XCTAssertEqual(try run(), "loader\n")
        XCTAssertEqual(try plist("Prey")["CFBundleIdentifier"] as? String, "local.lantern.game.2")
    }

    func testABrokenBundleIsRepairedOrMadeAgain() throws {
        let engine = try engine()
        for part in ["MacOS/Deadlock", "lib"] {
            try names.point(toGame: "Deadlock", appID: 1)
            try fm.removeItem(at: bin.appending(path: "Deadlock.app/Contents/\(part)"))
            XCTAssertEqual(names.state, .broken, part)
            _ = EngineInstaller.isWhole(engine); names.repair()
            XCTAssertEqual(names.state, .plain, part); XCTAssertEqual(try run(), "loader\n")
        }
        try names.point(toGame: "Deadlock", appID: 1)
        let file = bin.appending(path: "Deadlock.app/Contents/MacOS/Deadlock")
        try Data("#!/bin/sh\necho changed\n".utf8).write(to: file); chmod(file.path, 0o755)
        try names.point(toGame: "Deadlock", appID: 1); XCTAssertEqual(try run(), "loader\n", "a changed file is not used")
        // Another engine's loader.
        try names.restorePlain(); program("wine", "#!/bin/sh\necho newer\n")
        try names.point(toGame: "Deadlock", appID: 1); XCTAssertEqual(try run(), "newer\n")
    }

    func testTroubleWithTheBundleLeavesTheNameAndTheLaunch() async throws {
        try engine()
        let log = RunLog(home: temp), backend = LiveBackend(home: temp, resources: temp, log: log)
        try fm.createDirectory(at: bin.appending(path: "Deadlock.app"), withIntermediateDirectories: true)
        try names.point(to: DockName.rest)
        XCTAssertThrowsError(try names.point(toGame: "Deadlock", appID: 1)) { XCTAssertEqual($0 as? GameBundle.Failure, .taken) }
        XCTAssertEqual(names.state, .named(DockName.rest))
        await backend.nameNextPrograms("Deadlock", appID: 1, steamReady: true, engineID: "e"); await backend.end()
        XCTAssertEqual(names.state, .named("Deadlock")); XCTAssertEqual(try run(), "loader\n")
        XCTAssertTrue(text(log, "app.log").contains("mac_game_mode.no_bundle"))
        try fm.removeItem(at: bin.appending(path: "Deadlock.app"))
        try fm.moveItem(at: temp.appending(path: "engines/e/engine/lib"), to: temp.appending(path: "lib"))
        XCTAssertThrowsError(try names.point(toGame: "Deadlock", appID: 1)) { XCTAssertEqual($0 as? GameBundle.Failure, .noLibraries) }
        XCTAssertFalse(entries.contains { $0.hasSuffix(".app") }, "no half-made one is left")
        try fm.moveItem(at: temp.appending(path: "lib"), to: temp.appending(path: "engines/e/engine/lib"))

        await backend.nameNextPrograms("Deadlock", appID: 1, steamReady: true, engineID: "e"); await backend.end()
        XCTAssertEqual(names.state, .game("Deadlock"))
        await backend.restDockName(engineID: "e"); XCTAssertEqual(names.state, .named(DockName.rest), "Steam is no game")
        var off = PlaySettings(); off.macGameMode = false
        await backend.update(settings: off)
        await backend.nameNextPrograms("Deadlock", appID: 1, steamReady: true, engineID: "e"); await backend.end()
        XCTAssertEqual(names.state, .named("Deadlock"))
        XCTAssertTrue(PlaySettings().macGameMode)
    }

    /// Lantern knows Wine's programs by their folder, and must never remove the file of one that runs: Stop would not find it.
    func testAProgramInABundleIsWinesAndKeepsItsFiles() throws {
        try engine()
        try fm.removeItem(at: bin.appending(path: "wine")); try fm.copyItem(at: URL(fileURLWithPath: "/bin/bash"), to: bin.appending(path: "wine"))
        try names.point(toGame: "Counter-Strike 2", appID: 730)
        let p = Process()
        p.executableURL = bin.appending(path: "wine"); p.arguments = ["-c", "read x"]; p.standardInput = Pipe()
        try p.run()
        defer { p.terminate() }
        XCTAssertEqual(WindowsEnvironment.engineProcesses(under: temp.appending(path: "engines")), [p.processIdentifier])
        let path = try XCTUnwrap(ProcessTable.executable(of: p.processIdentifier))
        XCTAssertTrue(path.hasSuffix("/engine/bin/Counter-Strike 2.app/Contents/MacOS/Counter-Strike 2"), path); XCTAssertTrue(ProcessTable.isWine(path))
        try names.point(toGame: "Deadlock", appID: 1)
        XCTAssertTrue(entries.isSuperset(of: ["Counter-Strike 2.app", "Deadlock.app"]))
        XCTAssertThrowsError(try names.point(toGame: "Counter-Strike 2", appID: 731)) { XCTAssertEqual($0 as? GameBundle.Failure, .inUse) }
        p.terminate(); p.waitUntilExit()
        try names.point(toGame: "Deadlock", appID: 1)
        XCTAssertFalse(entries.contains("Counter-Strike 2.app"))
    }

    // MARK: In a throwaway Windows environment

    /// The real loader finds its libraries from inside the bundle, and Windows programs run in it.
    func testWinesLoaderWorksInTheBundle() async throws {
        let lab = try lab(), windows = WindowsEnvironment(paths: LanternHome.paths(home: lab.home)), names = LoaderNames(bin: lab.engine.wineBinary.deletingLastPathComponent())
        await windows.stop(engine: lab.engine)   // the other tests leave their Steam open
        let plain = try lab.engine.wineVersion()
        let environment = try WineRunner.joiningLiveServer(lab.bottle.environment(engine: lab.engine), prefix: lab.bottle.url)
        var said = "", version = ""
        do {
            try names.point(toGame: "Lab Game", appID: 999)
            version = try lab.engine.wineVersion()
            said = try Shell.capture(lab.engine.wineBinary.path, ["cmd", "/c", "echo loaded %PROCESSOR_ARCHITECTURE%"], env: environment, cwd: lab.driveC)
        } catch { await windows.stop(engine: lab.engine); try names.restorePlain(); throw error }
        await windows.stop(engine: lab.engine)
        try names.restorePlain()
        try fm.removeItem(at: names.bin.appending(path: "Lab Game.app")); try fm.removeItem(at: names.bin.appending(path: "wine.lantern"))
        XCTAssertTrue(plain.hasPrefix("wine-")); XCTAssertEqual(version, plain)
        XCTAssertTrue(said.contains("loaded AMD64"), said)
    }

    // MARK: Reading the mode

    func testWordsForTheState() {
        func word(_ n: UInt64?) -> String { MacGameMode(status: n, fullScreenSession: 0).word }
        XCTAssertEqual([0, 1, 2, 3, 77, nil].map(word), ["off", "on", "paused", "3", "77", "unknown"])
        XCTAssertEqual([0, 16934905679051740174, nil].map { MacGameMode(status: 0, fullScreenSession: $0).hasFullScreenGame }, [false, true, nil])
        XCTAssertNotNil(MacGameMode.now().status)
    }

    func testAChangeIsLoggedOnceAndEverySampleHasIt() async throws {
        let log = RunLog(home: temp), backend = LiveBackend(home: temp, resources: temp, log: log)
        for (status, session) in [(2, 0), (2, 0), (1, 5), (1, 5), (2, 0)] as [(UInt64, UInt64)] {
            await backend.note(running: [], kit: .init(), health: nil, engineID: "", macGameMode: .init(status: status, fullScreenSession: session))
        }
        await backend.note(running: [], kit: .init(), health: .take(running: [], home: temp), engineID: "")
        log.flush()   // a sample is written in two steps
        let lines = text(log, "health.log").split(separator: "\n").map(String.init)
        XCTAssertEqual(lines.filter { $0.contains(" mac_game_mode ") }.count, 3, lines.joined(separator: "\n"))
        XCTAssertTrue(lines.contains { $0.contains("status=on was=paused full_screen_game=true") }, lines.joined(separator: "\n"))
        XCTAssertTrue(lines.contains { $0.contains(" sample ") && $0.contains("mac_game_mode=") && $0.contains("full_screen_game=") }, lines.joined(separator: "\n"))
    }

    func testMacOSsNotesAreCutDown() {
        let output = """
        Timestamp               Ty Process[PID:TID]
        2026-12-28 13:41:01.022 Df gamepolicyd[718:1] [com.apple.gamepolicyd:Common] Found game GameProcess(Optional("Deadlock"), pid=7, euid=501, labelReason=infoPlist)
        2026-12-28 13:41:02.022 Df gamepolicyd[718:1] [com.apple.gamepolicyd:Common] Game mode status is now on.
        2026-12-28 13:41:03.022 I  gamepolicyd[718:1] [com.apple.gamepolicyd:Common] Game exited via exit event. Games is now [a long list]
        2026-12-28 13:41:04.022 Df gamepolicyd[718:1] [com.apple.gamepolicyd:Common] Something else
        """
        XCTAssertEqual(MacGameMode.remarks(in: output), [
            #"2026-12-28 13:41:01  Found game GameProcess(Optional("Deadlock"), pid=7, euid=501, labelReason=infoPlist)"#,
            "2026-12-28 13:41:02  Game mode status is now on.", "2026-12-28 13:41:03  Game exited via exit event."])
    }
}
