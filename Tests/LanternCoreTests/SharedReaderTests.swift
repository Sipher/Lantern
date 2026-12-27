import XCTest
@testable import LanternCore

/// The readers that several parts of the log share.
final class SharedReaderTests: XCTestCase {
    var temp: URL!
    override func setUpWithError() throws {
        temp = FileManager.default.temporaryDirectory.appending(path: "lantern-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: temp) }

    func testTheEndOfAFile() throws {
        let file = temp.appending(path: "a.log")
        try Data("0123456789".utf8).write(to: file)
        func read(_ last: Int, notBefore start: UInt64 = 0) -> String { FileTail.read(file, last: last, notBefore: start).map { String(decoding: $0, as: UTF8.self) } ?? "" }
        XCTAssertEqual(read(4), "6789")
        XCTAssertEqual(read(10), "0123456789")
        XCTAssertEqual(read(99), "0123456789")
        XCTAssertEqual(read(99, notBefore: 7), "789", "what was there before a game does not count")
        XCTAssertEqual(read(2, notBefore: 7), "89", "the limit still holds")
        XCTAssertEqual(read(4, notBefore: 50), "", "the file was made again, shorter")
        XCTAssertNil(FileTail.read(temp.appending(path: "none"), last: 4))
    }

    func testHowWineEndedIsReadFromTheLastLines() throws {
        let file = temp.appending(path: "a.log")
        try Data((String(repeating: "x\n", count: 9000) + "# exit=-3 after 12s\n").utf8).write(to: file)
        let end = try XCTUnwrap(KitLogs.ending(of: file))
        XCTAssertEqual(end.status, -3); XCTAssertEqual(end.seconds, 12)
        try Data("# exit=0 after 1s\n\(String(repeating: "x\n", count: 9000))".utf8).write(to: file)
        XCTAssertNil(KitLogs.ending(of: file), "an old line far up is not the end")
    }

    func testProcessesAndTheirFiles() throws {
        let me = getpid(), path = try XCTUnwrap(ProcessList.path(of: me))
        let folder = (path as NSString).deletingLastPathComponent
        XCTAssertTrue(ProcessList.all().contains(me))
        XCTAssertFalse(ProcessList.all().contains(0))
        XCTAssertTrue(ProcessList.inside(folder + "/").contains(me))
        XCTAssertFalse(ProcessList.inside(temp.path + "/").contains(me))
        XCTAssertNil(ProcessList.path(of: -1))
    }

    /// Family View: the end of Steam's file decides, and a missing file means no lock.
    func testFamilyViewIsReadFromTheEndOfALongFile() throws {
        try FileManager.default.createDirectory(at: temp.appending(path: "logs"), withIntermediateDirectories: true)
        let file = temp.appending(path: "logs/parental_log.txt")
        let on = "[2026-12-26 16:40:00] Enabling parental settings for 11, account flags are 0\r\n", off = "[2026-12-26 16:43:38] Unlocked account ID 11\r\n"
        let filler = String(repeating: "[2026-12-26 16:41:00] Settings dump:\r\n", count: 8000)   // more than is read
        XCTAssertGreaterThan(filler.utf8.count, 262_144)
        func check(_ text: String?, locked: Bool, used: Bool, _ why: String) throws {
            if let text { try Data(text.utf8).write(to: file) }
            XCTAssertEqual(SteamParentalLog.isLocked(steamRoot: temp), locked, why)
            XCTAssertEqual(SteamParentalLog.isUsed(steamRoot: temp), used, why)
            XCTAssertEqual(SteamConsole.mentionsFamilyView(steamRoot: temp), used, why)
        }
        try check(nil, locked: false, used: false, "no file")
        try check("", locked: false, used: false, "empty")
        try check(filler + on, locked: true, used: true, "locked at the end")
        try check(filler + on + off, locked: false, used: true, "unlocked again")
        try check(on + filler, locked: false, used: false, "too far up to be seen")
    }

    /// Only the kit's own old files may go. Everything else in the folder belongs to somebody else.
    func testPruningTouchesOnlyTheKitsFiles() throws {
        let fm = FileManager.default, old = Date(timeIntervalSinceNow: -30 * 86_400)
        func make(_ name: String, _ date: Date) throws {
            let url = temp.appending(path: name)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("x".utf8).write(to: url)
            try fm.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        }
        // The kit's rule spares the newest 50 whatever their age.
        let recent = (0..<50).map { "2026-12-26T1702\($0 + 10)Z-Games-steam.exe.log" }
        for name in recent { try make(name, Date()) }
        let doomed = ["2026-01-01T000000Z-Games-steam.exe.log", "2026-01-02T000000Z-Games-deadlock.exe.log"]
        for name in doomed { try make(name, old) }
        let kit = "2026-01-03T000000Z-Games-x.exe.log"
        let others = ["lantern.log", "side-button.log", "README.txt", "2026-01-03T000000Z-Other-x.exe.log", "runs/2026-01-01_00-00-00/steam.log", "runs/\(kit)", "fps/2026-01-01.json", "fps/\(kit)"]
        for name in others { try make(name, old) }
        // A folder and a link that are only named like the kit's files.
        try make("2026-01-04T000000Z-Games-folder.log/inside.txt", old)
        try fm.setAttributes([.modificationDate: old], ofItemAtPath: temp.appending(path: "2026-01-04T000000Z-Games-folder.log").path)
        let link = temp.appending(path: "2026-01-05T000000Z-Games-link.log")
        try fm.createSymbolicLink(at: link, withDestinationURL: temp.appending(path: "lantern.log"))

        XCTAssertEqual(LiveBackend.pruneKitLogs(in: temp), doomed.count)
        for name in doomed { XCTAssertFalse(fm.fileExists(atPath: temp.appending(path: name).path), name) }
        for name in recent + others + ["2026-01-04T000000Z-Games-folder.log/inside.txt"] { XCTAssertTrue(fm.fileExists(atPath: temp.appending(path: name).path), name) }
        XCTAssertNotNil(try? fm.destinationOfSymbolicLink(atPath: link.path))
        XCTAssertEqual(LiveBackend.pruneKitLogs(in: temp.appending(path: "none")), 0)
    }
}
