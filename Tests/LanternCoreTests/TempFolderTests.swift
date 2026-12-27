import Foundation
import HighballKit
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
