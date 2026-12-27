import XCTest
@testable import HighballKit
@testable import LanternCore

final class SafetyTests: XCTestCase {
    private var temp: URL!
    override func setUpWithError() throws {
        temp = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appending(path: "lantern-safety-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: temp) }

    private func environment() throws -> (WindowsEnvironment, user: URL, mac: URL) {
        let windows = WindowsEnvironment(paths: HighballPaths(home: temp.appending(path: "home")))
        let user = windows.url.appending(path: "drive_c/users/player")
        try FileManager.default.createDirectory(at: user, withIntermediateDirectories: true)
        try Bottle(url: windows.url, settings: BottleSettings(name: "Games", engineID: "e")).save()
        let mac = temp.appending(path: "MacDocuments")
        try FileManager.default.createDirectory(at: mac, withIntermediateDirectories: true)
        try Data("mine".utf8).write(to: mac.appending(path: "letter.txt"))
        return (windows, user, mac)
    }

    func testMacFoldersAreCutOffAndKeepTheirFiles() throws {
        let (windows, user, mac) = try environment()
        let fm = FileManager.default
        try fm.createSymbolicLink(at: user.appending(path: "Documents"), withDestinationURL: mac)
        let own = user.appending(path: "Music")
        try fm.createDirectory(at: own, withIntermediateDirectories: true)
        try Data("save".utf8).write(to: own.appending(path: "save.dat"))
        for _ in 0..<2 { windows.separateUserFolders() }
        XCTAssertNil(try? fm.destinationOfSymbolicLink(atPath: user.appending(path: "Documents").path))
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: user.appending(path: "Documents").path), [])
        XCTAssertEqual(try String(contentsOf: mac.appending(path: "letter.txt"), encoding: .utf8), "mine")
        XCTAssertEqual(try String(contentsOf: own.appending(path: "save.dat"), encoding: .utf8), "save")
    }

    func testOnlyAShortListOfVariablesReachesWindows() {
        let out = WineRunner.inheritedEnvironment(["HOME": "/h", "LC_ALL": "C", "SSH_AUTH_SOCK": "/s", "GITHUB_TOKEN": "t", "DYLD_INSERT_LIBRARIES": "/x", "LSFGM_X": "1"])
        XCTAssertEqual(out, ["HOME": "/h", "LC_ALL": "C"])
    }

    /// A Mac program that happens to work inside the environment is not Wine's, so Stop leaves it.
    func testStopDoesNotMatchAMacProgramInTheFolder() throws {
        let (windows, user, _) = try environment()
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sleep"); p.arguments = ["30"]; p.currentDirectoryURL = user
        try p.run()
        defer { p.terminate() }
        XCTAssertFalse(ProcessTable.processes(ofPrefix: windows.url).contains(p.processIdentifier))
        XCTAssertTrue(ProcessTable.isWine("/x/Lantern/engines/e/wine/bin/wineserver"))
        XCTAssertFalse(ProcessTable.isWine("/bin/zsh"))
        XCTAssertFalse(ProcessTable.isWine(nil))
    }

    /// The quick scan finds a program from the engines folder and leaves others out.
    func testQuickScanFindsOnlyEnginePrograms() throws {
        let engines = temp.appending(path: "engines")
        try FileManager.default.createDirectory(at: engines.appending(path: "e"), withIntermediateDirectories: true)
        let tool = engines.appending(path: "e/sleeper")
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/bin/sleep"), to: tool)
        let sign = Process()
        sign.executableURL = URL(fileURLWithPath: "/usr/bin/codesign"); sign.arguments = ["-f", "-s", "-", tool.path]
        sign.standardError = FileHandle.nullDevice
        try sign.run(); sign.waitUntilExit()
        let p = Process()
        p.executableURL = tool; p.arguments = ["30"]
        try p.run()
        defer { p.terminate() }
        XCTAssertEqual(WindowsEnvironment.engineProcesses(under: engines), [p.processIdentifier])
    }

    /// Wine shortens a program's arguments and the kernel keeps the old count, so the first variable reads as the last
    /// argument. It was WINEPREFIX once, and Lantern saw neither Steam nor the game.
    func testAVariableReadAsTheLastArgumentIsKept() throws {
        func variables(_ arguments: [String]) throws -> [String: String] {
            let copy = temp.appending(path: "sleeper-\(UUID().uuidString)")
            try FileManager.default.copyItem(at: URL(fileURLWithPath: "/bin/bash"), to: copy)
            let p = Process()
            p.executableURL = copy; p.arguments = ["-c", "read x"] + arguments
            p.standardInput = Pipe()
            try p.run()
            defer { p.terminate() }
            return try XCTUnwrap(ProcessTable.commandLineAndEnvironment(of: p.processIdentifier)).environment
        }
        XCTAssertEqual(try variables(["-silent", "WINEPREFIX=/a b/Games"])["WINEPREFIX"], "/a b/Games")
        XCTAssertNil(try variables(["WINEPREFIX=/a", "-silent"])["WINEPREFIX"], "only the last one can be a variable")
        XCTAssertNil(try variables(["--name=x"])["--name"])
    }

    func testSteamsInstallerIsPinned() throws {
        let resources = ResourceLocator.locate(explicit: nil)
        let recipe = try XCTUnwrap(ResourceLocator.recipe("steam", in: resources))
        let sums = recipe.steps.compactMap { step -> String? in if case let .installer(_, sha256, _, _, _, _) = step { return sha256 ?? "" } else { return nil } }
        XCTAssertEqual(sums.map(\.count), [64])
    }
}
