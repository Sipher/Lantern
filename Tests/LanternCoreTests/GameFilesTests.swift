import XCTest
@testable import HighballKit
@testable import LanternCore

final class GameFilesTests: XCTestCase {
    var temp: URL!
    override func setUpWithError() throws {
        temp = FileManager.default.temporaryDirectory.appending(path: "lantern-files-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: temp.appending(path: "game/citadel/cfg"), withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: temp) }
    let rule = GameFileRule.all.first { $0.appID == 1_422_450 }!
    var file: URL { temp.appending(path: rule.path) }
    var backup: URL { URL(fileURLWithPath: file.path + GameFileRule.backupSuffix) }

    func testOnlyTheValueChanges() throws {
        let before = "\"boot\"\r\n{\r\n\t\"Other\"\t\t\"-vulkan\"\r\n\t\"DefaultRenderSystemOption\"\t\t\"-vulkan\"\r\n\t\"Name\"\t\"caf\u{e9}\"\r\n}\r\n"
        let after = before.replacingOccurrences(of: "Option\"\t\t\"-vulkan", with: "Option\"\t\t\"-dx11")
        try before.data(using: .isoLatin1)!.write(to: file)
        chmod(file.path, 0o640)
        XCTAssertEqual(rule.apply(in: temp), .changed(first: true))
        XCTAssertEqual(try Data(contentsOf: file), after.data(using: .isoLatin1), "line endings and every other byte stay")
        XCTAssertEqual(try Data(contentsOf: backup), before.data(using: .isoLatin1))
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int, 0o640)
        XCTAssertEqual(rule.apply(in: temp), .fine)
        try before.data(using: .isoLatin1)!.write(to: file)
        XCTAssertEqual(rule.apply(in: temp), .changed(first: false), "the player is told once")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: file.deletingLastPathComponent().path).count, 2, "one backup")
    }

    func testOtherFilesAreLeftAlone() throws {
        XCTAssertEqual(rule.apply(in: temp), .missing)
        for text in ["\"DefaultRenderSystemOption\" \"-dx11\"", "// \"DefaultRenderSystemOption\" \"-vulkan\"", "", "\"DefaultRenderSystemOption\" \"-vulkan2\""] {
            try Data(text.utf8).write(to: file)
            XCTAssertEqual(rule.apply(in: temp), .fine, text)
            XCTAssertEqual(try Data(contentsOf: file), Data(text.utf8))
        }
        try FileManager.default.removeItem(at: file)
        let target = temp.appending(path: "elsewhere"); try Data("\"DefaultRenderSystemOption\" \"-vulkan\"".utf8).write(to: target)
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: target)
        guard case .failed = rule.apply(in: temp) else { return XCTFail("a link is not followed") }
        XCTAssertFalse(FileManager.default.fileExists(atPath: backup.path))
        XCTAssertEqual(rule.graphics, ["dxmt"])
    }

    func testHowAGameEnded() throws {
        let logs = temp.appending(path: "logs"), steam = temp.appending(path: "steam")
        for d in [logs, steam.appending(path: "logs")] { try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true) }
        let wine = logs.appending(path: "2026-12-26T172141Z-Games-steam.exe.log")
        try "# gin\nfatal: an older one\n".write(to: wine, atomically: true, encoding: .utf8)
        let marks = GameEnd.marks(in: logs), h = try FileHandle(forWritingTo: wine)
        _ = try h.seekToEnd()
        let crash = #"0940:err:msvcrt:_wassert (L"!status && \"vkQueueSubmit\"",L"/Users/someone/wine/loader_thunks.c",6190)"#
        try h.write(contentsOf: Data("0940:fixme:x\n\(crash)\n\(crash)\n".utf8)); try h.close()
        try (#"[2026-12-26 14:23:00] AppID 1422450 adding PID 2192 as a tracked process ""C:\Steam\steamapps\common\Deadlock\deadlock.exe" -steam""# + "\r\n"
            + #"[2026-12-26 14:23:13] AppID 1422450 adding PID 2544 as a tracked process "C:\Steam\steamerrorreporter64.exe -pid=2192""# + "\r\n"
            + "[2026-12-26 14:23:37] AppID 1422450 no longer tracking PID 2192, exit code 3\r\n[2026-12-26 14:23:37] AppID 1422450 no longer tracking PID 2544, exit code 0\r\n")
            .write(to: steam.appending(path: "logs/gameprocess_log.txt"), atomically: true, encoding: .utf8)
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm:ss"; f.locale = Locale(identifier: "en_US_POSIX")
        let began = try XCTUnwrap(f.date(from: "2026-12-26 14:23:05"))
        let end = GameEnd(appID: 1_422_450, title: "Deadlock", ran: 33, marks: marks, startedAt: began, stopped: false, endedAt: 0)
        let t = end.traces(logs: logs, steamRoot: steam)
        XCTAssertTrue(end.isShort)
        XCTAssertEqual(t.exitCode, 3); XCTAssertEqual(t.crashLines.map(\.text), [crash], "only what came after the start, each line once")
        XCTAssertFalse(LogRedactor().clean(t.crashLines[0].text).contains("someone"))
        XCTAssertNil(GameEnd.exitCode(of: 730, since: began, in: "")); XCTAssertNil(GameEnd.exitCode(of: 1_422_450, since: began.addingTimeInterval(3600), in: try String(contentsOf: steam.appending(path: "logs/gameprocess_log.txt"), encoding: .utf8)))
    }

    func testAnEndedGameReachesTheProblems() async throws {
        let log = RunLog(home: temp), backend = LiveBackend(home: temp, resources: temp, log: log)
        try FileManager.default.createDirectory(at: temp.appending(path: "logs"), withIntermediateDirectories: true)
        await backend.pretendEnded(GameEnd(appID: 1_422_450, title: "Deadlock", ran: 33, marks: [:], startedAt: Date(), stopped: false, endedAt: 0))
        try "err:msvcrt:_wassert vkQueueSubmit\n".write(to: temp.appending(path: "logs/2026-12-26T172141Z-Games-steam.exe.log"), atomically: true, encoding: .utf8)
        await backend.noteEnded()
        log.flush()
        let text = try String(contentsOf: log.currentFolder!.appending(path: "problems.log"), encoding: .utf8)
        XCTAssertTrue(text.contains("game.ended") && text.contains("under_2_min=true") && text.contains("game.crash_line") && text.contains("vkQueueSubmit"), text)
        print("SAMPLE\n" + text)
    }
}
extension LiveBackend { func pretendEnded(_ end: GameEnd) { watch.ended.append(end) } }
