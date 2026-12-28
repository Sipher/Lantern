import XCTest
@testable import HighballKit
@testable import LanternCore

/// Names in the Dock: the name itself, the files behind it, and when they change. The last test runs in the throwaway environment.
final class DockNamesTests: TempFolderTests {
    override var firstFolder: String { "engines/e/engine/bin" }
    private var bin: URL { temp.appending(path: firstFolder) }
    private var names: LoaderNames { LoaderNames(bin: bin) }
    private let fm = FileManager.default

    // MARK: The name

    func testATitleBecomesASafeFileName() {
        let good = ["Counter-Strike 2": "Counter-Strike 2", "Hollow Knight": "Hollow Knight", "Tom Clancy's Rainbow Six® Siege X™": "Tom Clancy's Rainbow Six Siege X",
                    "NieR:Automata™": "NieR Automata", "S.T.A.L.K.E.R.": "S.T.A.L.K.E.R", "../../x": "x", "a/../b": "a .. b", #"C:\x"#: "C x", "  .hidden. ": "hidden",
                    "a\u{202E}b\u{200B}c\n\u{0}d": "abcd", "Cafe\u{301}": "Café", "原神": "原神", "Baba 🐑 Is You": "Baba 🐑 Is You", "a \t  b": "a b"]
        for (title, name) in good { XCTAssertEqual(DockName.clean(title), name, title) }
        for title in ["", " ", "...", "/", "™", "\u{200B}\u{202E}", "wine", "WINESERVER", "Wine.lantern", "..wine", "\u{200B}wine", "a" + String(repeating: "\u{301}", count: 300)] {
            XCTAssertNil(DockName.clean(title), title)
        }
        XCTAssertEqual(DockName.clean(String(repeating: "x", count: 300))?.count, 60)
        let long = DockName.clean(String(repeating: "👩‍🚀", count: 90))
        XCTAssertTrue(long.map { !$0.isEmpty && $0.utf8.count <= 200 } == true)
        XCTAssertEqual(DockName.clean(DockName.rest), DockName.rest)
    }

    func testWhichNameComesNext() {
        for enabled in [true, false] {
            XCTAssertEqual(DockNameChoice.atRest(enabled: enabled, gameRuns: false, starting: false), enabled ? .name("Steam Lantern") : .plain)
            for (runs, starting) in [(true, false), (false, true), (true, true)] { XCTAssertEqual(DockNameChoice.atRest(enabled: enabled, gameRuns: runs, starting: starting), .leave) }
        }
        XCTAssertEqual(DockNameChoice.forGame("Hollow Knight", enabled: true, steamReady: true), .name("Hollow Knight"))
        XCTAssertEqual(DockNameChoice.forGame("Hollow Knight", enabled: false, steamReady: true), .leave)
        XCTAssertEqual(DockNameChoice.forGame("Hollow Knight", enabled: true, steamReady: false), .leave, "Steam's own programs may still start")
        XCTAssertEqual(DockNameChoice.forGame("...", enabled: true, steamReady: true), .leave)
        XCTAssertEqual(DockNameChoice.forGame("Hollow Knight", appID: 367520, enabled: true, steamReady: true), .game("Hollow Knight", appID: 367520))
        for (enabled, ready) in [(false, true), (true, false)] { XCTAssertEqual(DockNameChoice.forGame("Hollow Knight", appID: 1, enabled: enabled, steamReady: ready), .leave) }
    }

    // MARK: The files

    private static let loader = "#!/bin/sh\necho loader\n"
    private func program(_ name: String, _ text: String = loader) throws {
        let file = bin.appending(path: name)
        try? fm.removeItem(at: file)
        XCTAssertTrue(fm.createFile(atPath: file.path, contents: Data(text.utf8), attributes: [.posixPermissions: 0o755]))
    }
    /// An engine in which `missingFiles` finds everything.
    private func engine() throws -> InstalledEngine {
        let manifest = EngineManifest(id: "e", displayName: "", arch: "x86_64", minMacOS: "", components: [:])
        let engine = InstalledEngine(manifest: manifest, root: temp.appending(path: "engines/e"))
        for name in InstalledEngine.requiredFiles(for: manifest) {
            let file = engine.root.appending(path: name)
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            fm.createFile(atPath: file.path, contents: Data("x".utf8))
        }
        try program("wine"); try program("wineserver", "server")
        return engine
    }
    /// `wine` starts and gives what Wine's own file gives.
    private func assertWineRuns(_ engine: InstalledEngine, line: UInt = #line) throws {
        XCTAssertEqual(engine.missingFiles, [], line: line)
        XCTAssertEqual(try Shell.capture(engine.wineBinary.path, []), "loader\n", line: line)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: bin.path).filter { $0.hasPrefix(".lantern") }, [], "no drafts are left", line: line)
    }

    func testEveryStepLeavesAWineThatRuns() throws {
        let engine = try engine()
        XCTAssertEqual(names.state, .plain)
        try names.restorePlain(); XCTAssertEqual(names.state, .plain); XCTAssertFalse(names.repair())
        for name in ["Steam Lantern", "Hollow Knight", "Hollow Knight", "原神", "Steam Lantern"] {
            try names.point(to: name)
            XCTAssertEqual(names.state, .named(name)); try assertWineRuns(engine)
            XCTAssertEqual(try fm.destinationOfSymbolicLink(atPath: bin.appending(path: "wine").path), name, "relative, so the folder can move")
        }
        try names.restorePlain()
        XCTAssertEqual(names.state, .plain); try assertWineRuns(engine)
        XCTAssertEqual(try fm.attributesOfItem(atPath: bin.appending(path: "wine").path)[.type] as? FileAttributeType, .typeRegular)
        XCTAssertEqual(try String(contentsOf: bin.appending(path: "wineserver"), encoding: .utf8), "server")
    }

    func testAnythingUnexpectedIsRefusedAndChangesNothing() throws {
        let engine = try engine()
        try names.point(to: DockName.rest)
        try program("Tool", "another program")
        try fm.createSymbolicLink(atPath: bin.appending(path: "Link").path, withDestinationPath: "wine.lantern")
        try fm.createDirectory(at: bin.appending(path: "Folder"), withIntermediateDirectories: true)
        let refused: [(String, LoaderNames.Failure)] = [("Tool", .taken), ("Link", .taken), ("Folder", .taken), ("../x", .badName), ("WINESERVER", .badName), ("wine", .badName), ("", .badName)]
        for (name, why) in refused {
            XCTAssertThrowsError(try names.point(to: name), name) { XCTAssertEqual($0 as? LoaderNames.Failure, why, name) }
            XCTAssertEqual(names.state, .named(DockName.rest)); try assertWineRuns(engine)
        }
        XCTAssertEqual(try String(contentsOf: bin.appending(path: "Tool"), encoding: .utf8), "another program")
        try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: bin.path)   // stands in for a disk that takes nothing
        defer { try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: bin.path) }
        XCTAssertThrowsError(try names.point(to: "New")); XCTAssertThrowsError(try names.restorePlain())
        XCTAssertEqual(names.state, .named(DockName.rest)); try assertWineRuns(engine)
    }

    func testALinkOfSomebodyElseIsLeftAlone() throws {
        _ = try engine()
        let wine = bin.appending(path: "wine")
        try fm.removeItem(at: wine)
        try fm.createSymbolicLink(atPath: wine.path, withDestinationPath: "../lib/wine/aarch64-unix/wine")
        XCTAssertEqual(names.state, .foreign)
        XCTAssertThrowsError(try names.point(to: "Hollow Knight")) { XCTAssertEqual($0 as? LoaderNames.Failure, .foreign) }
        try names.restorePlain(); XCTAssertFalse(names.repair())
        XCTAssertEqual(try fm.destinationOfSymbolicLink(atPath: wine.path), "../lib/wine/aarch64-unix/wine")
        XCTAssertFalse(fm.fileExists(atPath: bin.appending(path: "wine.lantern").path))
    }

    func testALostWineComesBack() throws {
        let engine = try engine(), wine = bin.appending(path: "wine")
        try names.point(to: "Hollow Knight")
        try fm.removeItem(at: bin.appending(path: "Hollow Knight"))
        XCTAssertEqual(names.state, .broken); XCTAssertEqual(engine.missingFiles, ["engine/bin/wine"])
        XCTAssertTrue(EngineInstaller.isWhole(engine), "it is not downloaded again for that")
        XCTAssertEqual(names.state, .plain); try assertWineRuns(engine)
        try fm.removeItem(at: wine)
        XCTAssertTrue(names.repair()); try assertWineRuns(engine)
        try fm.removeItem(at: wine); try fm.removeItem(at: bin.appending(path: "wine.lantern"))
        XCTAssertFalse(names.repair()); XCTAssertFalse(EngineInstaller.isWhole(engine), "without the original only a new engine helps")
    }

    /// Setup replaces the whole folder. This is for a `wine` that somebody put in by hand.
    func testAnotherWineReplacesTheOldCopies() throws {
        _ = try engine()
        try names.point(to: "Hollow Knight"); try names.point(to: DockName.rest)
        try program("wine", "#!/bin/sh\necho newer\n"); try program("Tool", "another program")
        try names.point(to: "Hollow Knight")
        XCTAssertEqual(try Shell.capture(bin.appending(path: "wine").path, []), "newer\n")
        XCTAssertFalse(fm.fileExists(atPath: bin.appending(path: DockName.rest).path)); XCTAssertTrue(fm.fileExists(atPath: bin.appending(path: "Tool").path))
        try names.restorePlain()
        XCTAssertEqual(try Shell.capture(bin.appending(path: "wine").path, []), "newer\n")
    }

    /// The disk takes them for one file. It keeps the first spelling, and the game starts.
    func testTitlesThatDifferOnlyInCase() throws {
        let engine = try engine()
        try names.point(to: "HOLLOW KNIGHT"); try names.point(to: "Hollow Knight")
        try assertWineRuns(engine)
    }

    /// Two Lanterns, or one and lantern-check. Without taking turns, one saved the other's link as Wine's own file.
    func testTwoAtOnceNeverLoseWine() throws {
        let engine = try engine(), missing = Box(0), failed = Box<[String]>([]), names = self.names
        DispatchQueue.concurrentPerform(iterations: 4) { worker in
            for i in 0..<60 {
                if worker == 3 {   // following the link would sometimes fail in the instant it is replaced, which is macOS's doing
                    var st = stat(); if lstat(engine.wineBinary.path, &st) != 0 { missing.value += 1 }
                    continue
                }
                do { if i % 7 == 6 { try names.restorePlain() } else { try names.point(to: "Game \((i + worker) % 5)") } } catch { failed.value.append("\(error)") }
            }
        }
        XCTAssertEqual(missing.value, 0); XCTAssertEqual(failed.value.filter { $0 != "busy" }, [])
        try names.point(to: DockName.rest); try assertWineRuns(engine)
    }

    // MARK: When they change

    func testAStartKeepsItsNameUntilItIsOver() async throws {
        let engine = try engine(), log = RunLog(home: temp), backend = LiveBackend(home: temp, resources: temp, log: log), names = self.names
        await backend.restDockName(engineID: "e"); XCTAssertEqual(names.state, .named("Steam Lantern"))
        await backend.nameNextPrograms("Hollow Knight™", appID: 367520, steamReady: true, engineID: "e")
        await backend.restDockName(engineID: "e"); XCTAssertEqual(names.state, .game("Hollow Knight"), "a look in between changes nothing")
        await backend.end()
        await backend.restDockName(engineID: "e"); XCTAssertEqual(names.state, .named("Steam Lantern"))
        await backend.nameNextPrograms("Hollow Knight", appID: 367520, steamReady: false, engineID: "e"); XCTAssertEqual(names.state, .named("Steam Lantern"))
        await backend.end()
        // Trouble is logged once, and Wine's own file takes over.
        try names.restorePlain(); try program("Steam Lantern", "another program")
        for _ in 0..<3 { await backend.restDockName(engineID: "e") }
        XCTAssertEqual(names.state, .plain); try assertWineRuns(engine)
        XCTAssertEqual(text(log, "app.log").components(separatedBy: "dock_name.failed").count, 2)
        try fm.removeItem(at: bin.appending(path: "Steam Lantern"))
        await backend.restDockName(engineID: "e"); XCTAssertEqual(names.state, .named("Steam Lantern"))
        var off = PlaySettings(); off.gameNames = false
        await backend.update(settings: off)
        await backend.nameNextPrograms("Hollow Knight", appID: 367520, steamReady: true, engineID: "e"); await backend.end()
        await backend.restDockName(engineID: "e"); XCTAssertEqual(names.state, .plain)
        await backend.restDockName(engineID: "gone")
    }

    /// Lantern and the kit know Wine's programs by their folder, not by the name `wine`.
    func testANamedProgramIsStillWines() throws {
        _ = try engine()
        try fm.removeItem(at: bin.appending(path: "wine"))
        try fm.copyItem(at: URL(fileURLWithPath: "/bin/bash"), to: bin.appending(path: "wine"))
        try names.point(to: "Counter-Strike 2")
        let p = Process()
        p.executableURL = bin.appending(path: "wine"); p.arguments = ["-c", "read x"]; p.standardInput = Pipe()
        try p.run()
        defer { p.terminate() }
        XCTAssertEqual(WindowsEnvironment.engineProcesses(under: temp.appending(path: "engines")), [p.processIdentifier])
        let path = try XCTUnwrap(ProcessTable.executable(of: p.processIdentifier))
        XCTAssertTrue(path.hasSuffix("/engine/bin/Counter-Strike 2"), path); XCTAssertTrue(ProcessTable.isWine(path))
    }

    // MARK: In a throwaway Windows environment

    func testWindowsProgramsGetTheirNames() async throws {
        let lab = try lab(), backend = LiveBackend(home: lab.home, resources: lab.home), folder = lab.engine.wineBinary.deletingLastPathComponent()
        let windows = WindowsEnvironment(paths: LanternHome.paths(home: lab.home)), names = LoaderNames(bin: folder)
        await windows.stop(engine: lab.engine)   // the other tests leave their Steam open
        XCTAssertEqual(names.state, .plain)
        let before = try fm.contentsOfDirectory(atPath: folder.path).sorted(), sum = try Data(contentsOf: lab.engine.wineBinary)
        func restore() throws {
            try names.restorePlain()
            for name in try fm.contentsOfDirectory(atPath: folder.path) where !before.contains(name) { try fm.removeItem(at: folder.appending(path: name)) }
        }
        func path(_ program: String) async throws -> String {
            for _ in 0..<80 {
                if let p = windows.look().running.first(where: { $0.name.lowercased() == program }) { return try XCTUnwrap(ProcessTable.executable(of: p.pid)) }
                try await Task.sleep(for: .milliseconds(250))
            }
            throw LanternError("\(program) did not start")
        }
        let steam = #"C:\Program Files (x86)\Steam\"#
        do {
            try names.point(to: DockName.rest)
            try start(steam + "steam.exe", ["Library", #"C:\library.txt"#], lab)
            var seen = try await path("steam.exe"); XCTAssertTrue(seen.hasSuffix("/engine/bin/Steam Lantern"), seen)
            try names.point(toGame: "Lab Game", appID: 999)
            try start(steam + #"steamapps\common\Lab Game\bin\labgame.exe"#, ["Game", #"C:\game.txt"#], lab)
            seen = try await path("labgame.exe"); XCTAssertTrue(seen.hasSuffix("/engine/bin/Lab Game.app/Contents/MacOS/Lab Game") && seen.contains("/engines/"), seen)
            XCTAssertEqual(windows.activity(), .init(steamRunning: true, gameFolders: ["lab game"]))
            try names.point(to: DockName.rest)
            try start(steam + #"bin\cef\cef.win64\steamwebhelper.exe"#, ["Steam", #"C:\pinbox.txt"#], lab)
            seen = try await path("steamwebhelper.exe"); XCTAssertTrue(seen.hasSuffix("/engine/bin/Steam Lantern"), seen)
            seen = try await path("labgame.exe"); XCTAssertTrue(seen.hasSuffix("/engine/bin/Lab Game.app/Contents/MacOS/Lab Game"), "a running one keeps its name")
            try await Task.sleep(for: .seconds(2))
            _ = await backend.currentSnapshot()
            await backend.stopGame(appID: 999)
            XCTAssertEqual(windows.activity(), .init(steamRunning: true, gameFolders: []), "Stop finds the game under its name")
            await windows.stop(engine: lab.engine)
            XCTAssertEqual(windows.look().running, [])
        } catch { await windows.stop(engine: lab.engine); try restore(); throw error }
        try restore()
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: folder.path).sorted(), before); XCTAssertEqual(try Data(contentsOf: lab.engine.wineBinary), sum); XCTAssertEqual(names.state, .plain)
    }
}
