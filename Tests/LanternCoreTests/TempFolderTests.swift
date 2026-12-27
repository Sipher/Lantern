import Foundation
@testable import HighballKit
import XCTest
@testable import LanternCore

/// A test case with a folder of its own, and what several of them need.
class TempFolderTests: XCTestCase {
    /// Made inside `temp` before each test.
    var firstFolder: String { "" }
    private(set) var temp: URL!

    override func setUpWithError() throws {
        temp = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appending(path: "lantern-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: temp.appending(path: firstFolder), withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: temp) }

    /// The repo's shipped files, read only.
    func shipped() throws -> URL {
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appending(path: "Resources")
        guard ResourceLocator.isValid(dir) else { throw XCTSkip("Resources are not copied in yet") }
        return dir
    }
    /// The engine on this Mac, only to build environments with. Skips the test when there is none.
    func installedEngine() throws -> InstalledEngine {
        guard let engine = EngineInstaller(paths: LanternHome.paths(home: nil), resources: try shipped()).installed() else { throw XCTSkip("engine not installed") }
        return engine
    }
    func shippedGames() throws -> GameDB { GameDB(directories: [try shipped().appending(path: "db-games")]) }

    /// A time as Steam's logs write it.
    static let clock = { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm:ss"; f.locale = Locale(identifier: "en_US_POSIX"); return f }()
    func stamp(_ date: Date) -> String { Self.clock.string(from: date) }

    func append(_ text: String, to file: URL) throws {
        if !FileManager.default.fileExists(atPath: file.path) { try Data().write(to: file) }
        let h = try FileHandle(forWritingTo: file); defer { try? h.close() }
        _ = try h.seekToEnd(); try h.write(contentsOf: Data(text.utf8))
    }
    /// A home with a copied engine, a "Games" environment that draws nothing, stand-ins for Steam and a game, and `steam-pin.exe`.
    func lab() throws -> (home: URL, driveC: URL, bottle: Bottle, engine: InstalledEngine) {
        guard let path = ProcessInfo.processInfo.environment["LANTERN_LAB"] else { throw XCTSkip("LANTERN_LAB is not set") }
        let lab = URL(fileURLWithPath: path, isDirectory: true), paths = LanternHome.paths(home: lab)
        let bottle = try Bottle.load(paths.bottle(LanternHome.bottleName))
        XCTAssertTrue(try String(contentsOf: bottle.url.appending(path: "user.reg"), encoding: .utf8).contains(#""Graphics"="null""#), "it must not open windows")
        return (lab, bottle.driveC, bottle, try EngineStore(paths: paths).engine(bottle.settings.engineID))
    }
    func start(_ program: String, _ arguments: [String], _ lab: (home: URL, driveC: URL, bottle: Bottle, engine: InstalledEngine)) throws {
        let p = Process()
        p.executableURL = lab.engine.wineBinary; p.arguments = [program] + arguments
        p.environment = try WineRunner.joiningLiveServer(lab.bottle.environment(engine: lab.engine), prefix: lab.bottle.url)
        p.currentDirectoryURL = lab.driveC
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        try p.run()
    }

    /// One file of the run's log.
    func text(_ log: RunLog, _ file: String) -> String {
        log.flush()
        return (try? String(contentsOf: log.currentFolder!.appending(path: file), encoding: .utf8)) ?? ""
    }
}

/// A value that closures on other threads may change.
final class Box<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: T
    init(_ v: T) { stored = v }
    var value: T {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }
}
