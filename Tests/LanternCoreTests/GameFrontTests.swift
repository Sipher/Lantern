import XCTest
@testable import HighballKit
@testable import LanternCore

/// The one time Lantern lets a game come to the front. Made-up programs and a made-up front: nothing here takes the focus.
final class GameFrontTests: TempFolderTests {
    /// Changes happen at a given number of looks at who is an app, so nothing depends on the clock.
    private final class Fake: @unchecked Sendable {
        var holder = GameFront.Holder.lantern, alive: Set<pid_t> = [7], apps: Set<pid_t> = [7], steamMayGive = false, isStopped = false
        /// How many tries macOS needs until the game comes. Nil for never.
        var comesAfter: Int? = 1
        var onLook: (Fake, Int) -> Void = { _, _ in }, onBring: (Fake) -> Void = { _ in }, onEnded: (Fake, pid_t) -> Void = { f, _ in f.isStopped = true }
        private(set) var brought: [pid_t] = [], told: [GameFront.Result] = [], looks = 0, programLooks = 0, waitedFor: [pid_t] = []

        func run(limit: TimeInterval = 5, patience: TimeInterval = 0.1) async {
            var front = GameFront(
                stopped: { self.isStopped },
                programs: { self.programLooks += 1; return self.alive },
                app: { known in self.looks += 1; self.onLook(self, self.looks); return known.intersection(self.apps).intersection(self.alive).min() },
                holder: { self.holder }, steamMayGive: { self.steamMayGive },
                bring: { self.brought.append($0); if let n = self.comesAfter, self.brought.count >= n { self.holder = .game }; self.onBring(self) },
                ended: { self.waitedFor.append($0); self.onEnded(self, $0) },
                tell: { _, result, _ in self.told.append(result) })
            (front.limit, front.patience, front.interval, front.programsEvery) = (limit, patience, 0.005, 0.01)
            await front.run()
        }
    }

    private func expect(_ told: [GameFront.Result], brought: [pid_t], _ why: String, limit: TimeInterval = 5, line: UInt = #line, _ edit: (Fake) -> Void) async {
        let mac = Fake(); edit(mac)
        await mac.run(limit: limit)
        XCTAssertEqual(mac.told, told, why, line: line); XCTAssertEqual(mac.brought, brought, why, line: line)
    }

    // MARK: Who may be moved aside

    func testLanternGivesTheFrontToTheGame() async {
        await expect([.came], brought: [7], "Counter-Strike 2 on 2026-12-29") { _ in }
        await expect([.came], brought: [7, 7, 7], "macOS may need more than one try") { $0.comesAfter = 3 }
        await expect([.came], brought: [], "it came by itself") { $0.holder = .game }
        await expect([.came], brought: [7], "not before its first window") { $0.apps = []; $0.onLook = { f, n in if n == 5 { XCTAssertEqual(f.brought, []); f.apps = [7] } } }
    }

    func testAPlayerWhoWentElsewhereIsLeftAlone() async {
        await expect([.playerElsewhere], brought: [], "") { $0.holder = .other }
        await expect([.playerElsewhere], brought: [7], "went away between two tries") { $0.comesAfter = nil; $0.onBring = { $0.holder = .other } }
        await expect([.playerElsewhere], brought: [], "nobody in front for long") { $0.holder = .nobody }
        await expect([.came], brought: [7], "nobody only for a moment") { $0.holder = .nobody; $0.onLook = { f, n in if n == 4 { f.holder = .lantern } } }
    }

    func testSteamGivesTheFrontOnlyWhenPlayPutItThere() async {
        await expect([.came], brought: [7], "after the PIN") { $0.holder = .steam; $0.steamMayGive = true }
        await expect([.playerElsewhere], brought: [], "the player looks at Steam") { $0.holder = .steam }
    }

    func testAMacThatRefusesIsSaidAndNotFought() async {
        for (holder, words) in [(GameFront.Holder.lantern, "macOS kept Lantern in front"), (.steam, "macOS kept Steam in front")] {
            let mac = Fake(); (mac.holder, mac.steamMayGive, mac.comesAfter) = (holder, true, nil)
            await mac.run()
            XCTAssertEqual(mac.told, [.keptBehind(holder)]); XCTAssertEqual(mac.told.first?.logged, words); XCTAssertGreaterThan(mac.brought.count, 1)
        }
    }

    // MARK: Once

    /// Nothing is looked at while the program that had its turn lives, whoever is in front by then.
    func testAPlayerWhoComesBackToLanternStaysThere() async {
        let mac = Fake()
        var looks = (0, 0)
        mac.onEnded = { f, _ in f.holder = .lantern; looks = (f.looks, f.programLooks); f.isStopped = true }
        await mac.run()
        XCTAssertEqual(mac.brought, [7]); XCTAssertEqual(mac.waitedFor, [7]); XCTAssertEqual(mac.looks, looks.0); XCTAssertEqual(mac.programLooks, looks.1)
    }

    /// Deadlock's first start ends after ten seconds, and a launcher ends when its game starts. Lantern is in front again then.
    func testAProgramThatTakesItsPlaceGetsATurnToo() async {
        await expect([.came, .came], brought: [7, 8], "") {
            $0.onEnded = { f, pid in
                if pid == 8 { f.isStopped = true } else { (f.alive, f.apps, f.holder) = ([8], [8], .lantern) }
            }
        }
        await expect([.came, .playerElsewhere], brought: [7], "the player went elsewhere meanwhile") {
            $0.onEnded = { f, pid in
                if pid == 8 { f.isStopped = true } else { (f.alive, f.apps, f.holder) = ([8], [8], .other) }
            }
        }
        await expect([.ended, .came], brought: [7, 8], "it ended before it came") {
            $0.comesAfter = 2
            $0.onBring = { f in if f.brought == [7] { f.alive = [8]; f.apps = [8] } }
            $0.onEnded = { f, pid in if pid == 8 { f.isStopped = true } }
        }
    }

    func testStopAndTheLimitEndIt() async {
        await expect([], brought: [], "stopped before a window") { $0.apps = []; $0.onLook = { f, n in if n == 3 { f.isStopped = true } } }
        await expect([], brought: [7], "stopped between two tries") { $0.comesAfter = nil; $0.onBring = { $0.isStopped = true } }
        await expect([], brought: [], "no window in time", limit: 0.05) { $0.apps = [] }
        await expect([.came], brought: [7], "a game that ends hours later is not followed by another look", limit: 0.05) {
            $0.onEnded = { f, _ in Thread.sleep(forTimeInterval: 0.1); (f.alive, f.apps, f.holder) = ([8], [8], .lantern) }
        }
    }

    // MARK: Against macOS

    /// A game is no child of Lantern's, so neither is this one.
    func testTheKernelSaysWhenAProgramIsOver() async throws {
        let shell = Process(), out = Pipe()
        shell.executableURL = URL(fileURLWithPath: "/bin/sh"); shell.arguments = ["-c", "/bin/sleep 60 >/dev/null 2>&1 & echo $!"]
        shell.standardOutput = out
        try shell.run(); shell.waitUntilExit()
        let pid = try XCTUnwrap(pid_t(String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)))
        let isOver = Box(false), wait = Task { await GameFront.end(of: pid); isOver.value = true }
        try await Task.sleep(for: .milliseconds(100)); XCTAssertFalse(isOver.value)
        let given = Task { await GameFront.end(of: pid) }
        given.cancel(); await given.value   // Stop ends the wait and not the program
        XCTAssertEqual(kill(pid, 0), 0)
        kill(pid, SIGKILL)
        await wait.value
        await GameFront.end(of: pid)   // over already
    }

    func testAnAppOutsideTheEnvironmentIsNeverTheGame() async {
        let windows = WindowsEnvironment(paths: LanternHome.paths(home: temp))
        XCTAssertNil(windows.arguments(of: getpid()))
        XCTAssertNil(GameFront.app(of: [getpid()], folder: "game", in: windows))
        let holder = await GameFront.holder(folder: "game", in: windows)
        XCTAssertTrue([.other, .nobody].contains(holder), "only read: \(holder)")
    }

    // MARK: In the backend

    func testItBeginsWithTheProcessAndEndsWithStop() async throws {
        let bottle = Bottle(url: LanternHome.paths(home: temp).bottle(LanternHome.bottleName), settings: BottleSettings(name: LanternHome.bottleName, engineID: "e"))
        let steam = bottle.driveC.appending(path: "Program Files (x86)/Steam")
        try FileManager.default.createDirectory(at: steam.appending(path: "steamapps/common/Game"), withIntermediateDirectories: true)
        try bottle.save()
        try Data().write(to: steam.appending(path: "steam.exe"))
        try Data(#""AppState" { "appid" "730" "name" "Game" "StateFlags" "4" "installdir" "Game" }"#.utf8).write(to: steam.appending(path: "steamapps/appmanifest_730.acf"))
        let backend = LiveBackend(home: temp, resources: temp)
        let s = await backend.currentSnapshot(); XCTAssertEqual(s.games.map(\.appID), [730])

        func opens() async -> Task<Void, Never>? {
            await backend.watchLaunch(appID: 730, title: "Game")
            let before = await backend.handover; XCTAssertNil(before, "nothing to hand over yet")
            await backend.follow { $0.look(.init(process: true), at: ProcessInfo.processInfo.systemUptime) }
            return await backend.handover
        }
        let first = await opens(); XCTAssertNotNil(first)
        let second = await opens(); XCTAssertNotNil(second); XCTAssertEqual(first?.isCancelled, true, "a new Play ends the old one")
        await backend.stopGame(appID: 730)
        XCTAssertEqual(second?.isCancelled, true, "Stop Game")
        let third = await opens(); XCTAssertNotNil(third)
        await backend.stopEverything()
        XCTAssertEqual(third?.isCancelled, true, "Stop Everything")
        let left = await backend.handover; XCTAssertNil(left)
        for task in [first, second, third] { await task?.value }   // each really ends
    }
}
