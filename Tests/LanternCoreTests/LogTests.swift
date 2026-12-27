import XCTest
@testable import HighballKit
@testable import LanternCore

/// Nothing here starts Wine, opens a window or uses the network.
final class LogTests: XCTestCase {
    var home: URL!
    var folder: LogFolder { LogFolder(logs: home.appending(path: "logs")) }
    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appending(path: "lantern-log-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: home) }

    func text(_ log: RunLog, _ file: String) -> String {
        log.flush()
        return (try? String(contentsOf: log.currentFolder!.appending(path: file), encoding: .utf8)) ?? ""
    }
    func lines(_ log: RunLog, _ file: String) -> [String] { text(log, file).split(separator: "\n").map(String.init) }

    // MARK: Format

    func testLineFormat() {
        let r = LogRedactor()
        let date = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 14, minute: 3, second: 22, nanosecond: 145_400_000))!
        XCTAssertEqual(LogFormat.line(date, .info, "steam", "open.start", [("first_start", "true")], redactor: r), "14:03:22.145 INFO  steam  open.start  first_start=true")
        XCTAssertEqual(LogFormat.line(date, .error, "game-730", "x", [], redactor: r), "14:03:22.145 ERROR game-730  x")
        XCTAssertEqual(LogFormat.quoted("two words"), #""two words""#)
        XCTAssertEqual(LogFormat.quoted(""), #""""#)
        XCTAssertEqual(LogFormat.quoted("a=b \"c\"\\\nnext\u{1B}[31m"), #""a=b \"c\"\\\nnext\u{1b}[31m""#, "a value can't start a line or colour a terminal")
        XCTAssertTrue(LogFormat.quoted(String(repeating: "a b", count: 2000)).count < 1700)
        XCTAssertEqual([LogFormat.text(1.5), LogFormat.text(2.0), LogFormat.text(true), LogFormat.text(["a", "b"])], ["1.50", "2", "true", "a,b"])
        XCTAssertEqual(LogFormat.folderName(date), "2026-12-26_14-03-22")
        XCTAssertTrue(LogFolder.isRunName("2026-12-26_14-03-22") && LogFolder.isRunName("2026-12-26_14-03-22-check-2"))
        XCTAssertFalse(LogFolder.isRunName("..") || LogFolder.isRunName("2026-12-26_14-03-22/x") || LogFolder.isRunName("notes"))
    }

    // MARK: Redaction

    func testRedaction() {
        let r = LogRedactor(home: "/Users/jane")
        func gone(_ raw: String, _ secret: String, line: UInt = #line) { XCTAssertFalse(r.clean(raw).contains(secret), r.clean(raw), line: line) }
        XCTAssertEqual(r.clean("/Users/jane/Library/Logs"), "~/Library/Logs")
        gone("can't read /Users/bob/x", "bob")
        gone(#"C:\users\jane\AppData"#, "jane"); gone("drive_c/users/jane/Temp", "jane")
        gone("steam.exe -login janedoe hunter2 -silent", "janedoe"); gone("steam.exe -login janedoe hunter2 -silent", "hunter2")
        gone("user 76561198012345678 joined", "76561198012345678"); gone("STEAM_0:1:12345", "12345"); gone("[U:1:123456]", "123456")
        gone("steam/userdata/123456/config", "123456"); gone("ssfn1234567890123", "1234567890123")
        gone("Cookie: a=1; steamLoginSecure=abc", "abc"); gone("Authorization: Bearer abc.def", "abc")
        gone("token=abc123", "abc123"); gone(#""AccountName" "janedoe""#, "janedoe"); gone(#""refresh_token": "abc""#, "abc")
        gone("jwt eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxIn0.abc-def", "eyJhbG")
        gone("https://me:pw@x.test/a?key=1#z", "pw"); gone("https://x.test/a?key=1", "key=1")
        gone("mail jane@example.com now", "jane@"); gone("key " + String(repeating: "aB3", count: 20), "aB3aB3")
        XCTAssertEqual(r.clean(key: "token", value: "x"), "[redacted]")
        for fine in ["steam://install/730", "2026-12-26T165249Z-Games-wineboot.log", "x64-sikarugir10.0_6-r30", "Counter-Strike 2", "d3d11.preferredMaxFrameRate=60;", "steamwebhelper.exe",
                     "https://cdn.akamai.steamstatic.com/steam/apps/730/library_hero.jpg", "it runs with sync none and the game wants msync", "logs/2026-12-26T171035Z-Games-steam.exe.log"] {
            XCTAssertEqual(r.clean(fine), fine)
        }
        XCTAssertEqual(LogRedactor.environment(["WINEMSYNC": "1", "HOME": "/Users/jane", "STEAM_TOKEN": "x", "DXMT_CONFIG": "a=1;"]), "DXMT_CONFIG=a=1; WINEMSYNC=1")
        let e = HighballError.processFailed(command: "/usr/bin/tar -xf /Users/jane/secret.tar", status: 2, output: "bad")
        XCTAssertEqual(LogError.describe(e), "tar exited with 2: bad")
    }

    func testRedactionReachesEveryFile() {
        let log = RunLog(home: home)
        log.warn(.steam, "x", ["text": "\(NSHomeDirectory())/a 76561198012345678"])
        log.change { $0.wineLogs = ["76561198012345678"] }
        for f in ["steam.log", "problems.log", "summary.json"] {
            let t = text(log, f)
            XCTAssertFalse(t.isEmpty || t.contains(NSHomeDirectory()) || t.contains("76561198012345678"), f)
        }
    }

    // MARK: Files

    func testFilesProblemsAndSummary() throws {
        let log = RunLog(home: home, version: "9.9")
        log.info(.steam, "one"); log.info(.game(730), "two", ["none": nil as String?, "n": 3]); log.error(.steam, "bad", ["why": "it broke"])
        XCTAssertTrue(lines(log, "game-730.log").last!.hasSuffix("INFO  game-730  two  n=3"))
        let problem = try XCTUnwrap(lines(log, "problems.log").last)
        XCTAssertTrue(problem.hasSuffix(#"ERROR steam  bad  why="it broke" at=steam.log:3"#), problem)
        XCTAssertTrue(lines(log, "steam.log")[2].contains("bad"), "the pointer names the right line")
        XCTAssertEqual(folder.latestName(), log.currentFolder?.lastPathComponent)
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.logs.appending(path: "README.txt").path))
        log.close(reason: "test")
        let s = try JSONDecoder().decode(LogSummary.self, from: Data(contentsOf: log.currentFolder!.appending(path: "summary.json")))
        XCTAssertEqual([s.errors, s.warnings, s.dropped], [1, 0, 0])
        XCTAssertEqual(s.version, "9.9"); XCTAssertEqual(s.endReason, "test"); XCTAssertNotNil(s.ended)
        XCTAssertEqual(Set(s.files.map(\.name)), ["app.log", "steam.log", "game-730.log", "problems.log"])
        let mode = try FileManager.default.attributesOfItem(atPath: log.currentFolder!.appending(path: "steam.log").path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600)
    }

    func testAWarningIsOnDiskWithoutAFlush() async throws {
        let log = RunLog(home: home)
        log.warn(.app, "now")
        let file = try XCTUnwrap(log.currentFolder).appending(path: "problems.log")   // waits for the queue, flushes nothing
        XCTAssertTrue(try String(contentsOf: file, encoding: .utf8).contains("now"))
    }

    func testRollover() {
        var limits = LogLimits(); limits.fileBytes = 4000
        let log = RunLog(home: home, limits: limits)
        for i in 0..<200 { log.info(.steam, "n", ["i": i]) }
        log.flush()
        let names = try! FileManager.default.contentsOfDirectory(atPath: log.currentFolder!.path).filter { $0.hasPrefix("steam") }.sorted()
        XCTAssertEqual(names, ["steam.1.log", "steam.log"], "one file before the current one, no more")
        for n in names { XCTAssertLessThanOrEqual(text(log, n).utf8.count, 4000) }
        XCTAssertTrue(lines(log, "steam.log").last!.hasSuffix("i=199"))
        XCTAssertTrue(lines(log, "steam.log")[0].contains("log.rollover"))
        let kept = LogReader(home: home)!.lines(area: "steam").filter { $0.event == "n" }.map(\.text)
        XCTAssertEqual(kept.count, Set(kept).count); XCTAssertTrue(kept.last!.hasSuffix("i=199"))
    }

    func testPruning() throws {
        let fm = FileManager.default
        for i in 10..<30 {
            let run = folder.runs.appending(path: "2026-01-01_00-00-\(i)")
            try fm.createDirectory(at: run, withIntermediateDirectories: true)
            try Data(count: 1000).write(to: run.appending(path: "app.log"))
        }
        // Traps: a link among the runs, a link inside an old run, and things that are not runs.
        let outside = home.appending(path: "outside"), treasure = outside.appending(path: "save.dat")
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        try Data("keep".utf8).write(to: treasure)
        try fm.createSymbolicLink(at: folder.runs.appending(path: "2025-01-01_00-00-00"), withDestinationURL: outside)
        try fm.createSymbolicLink(at: folder.runs.appending(path: "2026-01-01_00-00-10/link"), withDestinationURL: outside)
        try fm.createDirectory(at: folder.runs.appending(path: "my notes"), withIntermediateDirectories: true)

        XCTAssertEqual(folder.prune(limits: LogLimits(), keeping: "2026-01-01_00-00-12").count, 4)
        XCTAssertEqual(folder.runNames().count, 16, "15 and the protected one")
        XCTAssertTrue(folder.runNames().contains("2026-01-01_00-00-12"))
        XCTAssertFalse(fm.fileExists(atPath: folder.runs.appending(path: "2026-01-01_00-00-10").path))
        XCTAssertTrue(fm.fileExists(atPath: treasure.path), "links are never followed")
        XCTAssertTrue(fm.fileExists(atPath: folder.runs.appending(path: "my notes").path))

        var small = LogLimits(); small.totalBytes = 3500
        folder.prune(limits: small, keeping: nil)
        XCTAssertEqual(folder.runNames(), ["2026-01-01_00-00-29", "2026-01-01_00-00-28", "2026-01-01_00-00-27"])

        // The whole folder swapped for a link: nothing is deleted through it.
        try fm.moveItem(at: folder.runs, to: home.appending(path: "moved"))
        try fm.createSymbolicLink(at: folder.runs, withDestinationURL: home.appending(path: "moved"))
        var none = LogLimits(); none.runs = 0
        XCTAssertEqual(folder.prune(limits: none, keeping: nil), [])
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: home.appending(path: "moved").path).filter { $0.hasPrefix("2026") }.count, 3)
    }

    func testLatestIsOnlyEverALink() throws {
        let real = folder.latest
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        let log = RunLog(home: home); log.flush()
        XCTAssertEqual(LogFolder.kind(real), .folder, "a real folder there is left alone")
        try FileManager.default.removeItem(at: real)
        let app = RunLog(home: home); app.flush()
        let check = RunLog(home: home, kind: .check); check.flush()
        XCTAssertEqual(folder.latestName(), app.currentFolder?.lastPathComponent, "a command-line run does not take it from the app")
        try FileManager.default.removeItem(at: real)
        let one = RunLog(home: home, kind: .check); one.flush()
        let two = RunLog(home: home, kind: .check); two.flush()
        XCTAssertNotEqual(one.currentFolder, two.currentFolder)
        XCTAssertEqual(folder.latestName(), two.currentFolder?.lastPathComponent, "without an app run, the newest command")
        XCTAssertNotEqual(log.currentFolder, app.currentFolder)
        XCTAssertTrue(check.currentFolder!.lastPathComponent.contains("-check"))
    }

    func testAnEarlyEndIsNoticed() {
        let first = RunLog(home: home); first.change { $0.steamRunning = true }; first.flush()   // never closed; this process is still alive
        let second = RunLog(home: home)
        XCTAssertTrue(text(second, "app.log").contains("run.previous_ended_early"))
        XCTAssertTrue(text(second, "app.log").contains("steam_was_running=true"))
        second.close(reason: "quit")
        XCTAssertTrue(text(RunLog(home: home), "app.log").contains("run.previous  "))
    }

    // MARK: Trouble

    func testManyThreads() {
        let log = RunLog(home: home)
        DispatchQueue.concurrentPerform(iterations: 8) { t in for i in 0..<500 { log.info(i % 2 == 0 ? .steam : .app, "t", ["id": "\(t)-\(i)"]) } }
        let all = lines(log, "steam.log") + lines(log, "app.log")
        let ids = all.compactMap { l in l.firstMatch(of: #/  t  id=(\S+)$/#).map { String($0.1) } }
        XCTAssertEqual(ids.count, 4000); XCTAssertEqual(Set(ids).count, 4000)
    }

    func testAFailingDiskLosesLinesAndNothingElse() throws {
        // A file where the data folder should be: nothing can be made there.
        let blocked = home.appending(path: "blocked")
        try Data().write(to: blocked)
        let log = RunLog(home: blocked)
        for i in 0..<6000 { log.error(.steam, "n", ["i": i, "text": "some words to fill the buffer"]) }
        log.flush(); log.close(reason: "test")
        XCTAssertNil(log.currentFolder)

        // The folder comes back later: logging goes on and says what is missing.
        try FileManager.default.removeItem(at: blocked)
        let deadline = Date().addingTimeInterval(9)
        while log.currentFolder == nil, Date() < deadline { usleep(200_000); log.info(.steam, "again"); log.flush() }
        XCTAssertNotNil(log.currentFolder)
        XCTAssertTrue(text(log, "problems.log").contains("log.lines_lost"))
        XCTAssertTrue(lines(log, "steam.log").allSatisfy { $0.wholeMatch(of: #/\d\d:\d\d:\d\d\.\d{3} .*/#) != nil }, "no half lines")
    }

    func testADeletedFolderIsMadeAgain() throws {
        let log = RunLog(home: home); log.info(.steam, "one"); log.flush()
        try FileManager.default.removeItem(at: folder.logs)
        log.info(.steam, "two")
        XCTAssertTrue(text(log, "steam.log").contains("two"))
    }

    // MARK: Actions

    func testActionIds() async {
        let log = RunLog(home: home)
        XCTAssertNil(RunLog.action)
        await log.asAction {
            XCTAssertEqual(RunLog.action, 1)
            await log.asAction { XCTAssertEqual(RunLog.action, 1, "work inside an action belongs to it") }
            let span = log.span(.steam, "open", ["a": 1])
            await Task { log.info(.setup, "child") }.value
            span.end("ok")
        }
        await log.asAction { log.info(.steam, "second") }
        log.info(.steam, "none")
        XCTAssertTrue(text(log, "setup.log").contains("child  act=1\n"))
        let steam = text(log, "steam.log")
        XCTAssertTrue(steam.contains("open.start  act=1 a=1") && steam.contains("open.end  act=1 result=ok dur=") && steam.contains("second  act=2"))
        XCTAssertTrue(steam.hasSuffix("steam  none\n"))
        let r = LogReader(home: home)!
        XCTAssertTrue(r.report(act: 1).contains("child")); XCTAssertFalse(r.report(act: 1).contains("second"))
        XCTAssertTrue(r.report(area: "steam").contains("second")); XCTAssertFalse(r.report(area: "steam").contains("child"))
    }

    func testABackendActionIsFollowedAcrossFiles() async {
        let log = RunLog(home: home), backend = LiveBackend(home: home, resources: home, log: log)
        await RunLog.$action.withValue(7) { await backend.play(appID: 730) }
        await backend.stopEverything()
        XCTAssertTrue(text(log, "game-730.log").contains("play.start  act=7 "))
        XCTAssertTrue(text(log, "game-730.log").contains("play.end  act=7 result=failed"))
        XCTAssertTrue(text(log, "problems.log").contains("play.failed  act=7 "))
        XCTAssertTrue(text(log, "steam.log").contains("stop.end  act=1 result=ok"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.logs.appending(path: "lantern.log").path))
        let shown = await backend.logsFolder()
        XCTAssertEqual(shown.lastPathComponent, "runs")
    }

    // MARK: Wine's own files, health

    func testWineFilesAreNamedAndTheirEndIsRead() throws {
        let logs = folder.logs, log = RunLog(home: home); log.flush()
        var kit = KitLogs()
        try "old".write(to: logs.appending(path: "2026-12-26T160000Z-Games-reg.log"), atomically: true, encoding: .utf8)
        kit.apply(KitLogs.look(in: logs, known: kit.known), area: .steam, act: 1, log: log)
        let file = logs.appending(path: "2026-12-26T170243Z-Games-steam.exe.log")
        try "# gin\nhello\n".write(to: file, atomically: true, encoding: .utf8)
        kit.apply(KitLogs.look(in: logs, known: kit.known), area: .steam, act: 2, log: log)
        kit.apply(KitLogs.look(in: logs, known: kit.known), area: .app, act: nil, log: log)
        try "# gin\nhello\n# exit=15 after 44s\n".write(to: file, atomically: true, encoding: .utf8)
        kit.apply(KitLogs.look(in: logs, known: kit.known), area: .app, act: nil, log: log)
        kit.apply(KitLogs.look(in: logs, known: kit.known), area: .app, act: nil, log: log)
        let mine = lines(log, "steam.log").filter { $0.contains("wine.") }
        XCTAssertEqual(mine.count, 2)
        XCTAssertTrue(mine[0].contains("wine.log  act=2 file=logs/2026-12-26T170243Z-Games-steam.exe.log program=steam.exe"))
        XCTAssertTrue(mine[1].contains("wine.exit  act=2 program=steam.exe code=15 dur=44s"))
    }

    func testHealthSample() throws {
        let log = RunLog(home: home)
        let me = WindowsEnvironment.Running(pid: getpid(), arguments: [#"C:\Steam\steamapps\common\Deadlock\deadlock.exe"#, "-secret"])
        XCTAssertEqual(me.name, "deadlock.exe"); XCTAssertEqual(me.gameFolder, "deadlock")
        var health = HealthLog()
        XCTAssertTrue(health.claim(now: 100)); XCTAssertFalse(health.claim(now: 105)); XCTAssertTrue(health.claim(now: 115))
        health.write(HealthReading.take(running: [me], home: home), games: [], to: log)
        let until = Date().addingTimeInterval(1.2); while Date() < until {}   // busy, so there is processor time to see
        health.write(HealthReading.take(running: [me], home: home), games: ["Deadlock"], to: log)
        log.flush()
        let last = try XCTUnwrap(lines(log, "health.log").last)
        let cpu = try XCTUnwrap(last.firstMatch(of: #/win_cpu_pct=(\d+)/#).flatMap { Int($0.1) })
        XCTAssertTrue((40...800).contains(cpu), last)
        XCTAssertTrue(last.contains("win_procs=1") && last.contains("thermal=") && last.contains("game=Deadlock") && !last.contains("secret"), last)
    }

    /// What logging costs. Printed, with generous limits so a busy Mac does not fail it.
    func testOverhead() {
        let log = RunLog(home: home); log.flush()
        func own() -> Double { let box = Box(); let done = DispatchSemaphore(value: 0); log.ownMilliseconds { box.value = $0; done.signal() }; done.wait(); return box.value }
        let before = own(), n = 5000, t0 = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        for i in 0..<n { log.info(.steam, "proc.start", ["pid": i, "program": "steamwebhelper.exe", "text": "it runs with sync none and the game wants msync"]) }
        let caller = Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - t0) / 1000 / Double(n)
        log.flush()
        let writer = (own() - before) * 1000 / Double(n)
        let everything = ProcessTable.allPIDs().filter { HealthReading.use(of: $0) != nil }.prefix(60).map { WindowsEnvironment.Running(pid: $0, arguments: ["x.exe"]) }
        let t1 = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        for _ in 0..<200 { _ = HealthReading.take(running: Array(everything), home: home) }
        let sample = Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - t1) / 1000 / 200
        let logs = folder.logs; var kit = KitLogs()
        kit.apply(KitLogs.look(in: logs, known: kit.known), area: .app, act: nil, log: log)
        let t2 = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        for _ in 0..<200 { _ = KitLogs.look(in: logs, known: kit.known) }
        let look = Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - t2) / 1000 / 200
        // One session: a sample every 15 s, a look every 3 s, a summary rewrite and ten other lines a minute.
        let perSecond = (sample + writer) / 15 + look / 3 + writer * 10 / 60
        print(String(format: "OVERHEAD line: caller %.1f us, writer %.1f us; health reading of %d processes %.0f us; look for Wine files %.1f us; steady %.4f%% of a core",
                     caller, writer, everything.count, sample, look, perSecond / 10_000))
        XCTAssertLessThan(perSecond / 10_000, 0.1)
    }
    final class Box: @unchecked Sendable { var value = 0.0 }

    func testSteamsOwnRate() throws {
        let f = home.appending(path: "content_log.txt")
        try "[2026-12-26 14:23:24] Current download rate: 8.000 Mbps\r\n[2026-12-26 14:24:31] Current download rate: 418.834 Mbps\r\nother\r\n".write(to: f, atomically: true, encoding: .utf8)
        XCTAssertEqual(LiveBackend.lastRate(in: f)?.megabits, 418.834)
        XCTAssertNil(LiveBackend.lastRate(in: home))
    }

    func testDownloadLog() {
        let log = RunLog(home: home)
        let d = DownloadLog(log: log, name: "wine", size: 100_000_000)
        d.update(30_000_000); d.update(40_000_000); d.update(1_000); d.finished(); d.end()
        let t = text(log, "setup.log")
        for e in ["download.start  file=wine total_mb=100", "download.resumed  file=wine have_mb=30", "download.restarted", "download.end  file=wine result=ok"] { XCTAssertTrue(t.contains(e), e) }
    }
}
