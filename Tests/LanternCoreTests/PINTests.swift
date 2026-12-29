import CryptoKit
import XCTest
@testable import HighballKit
@testable import LanternCore

/// The saved Family View PIN and stopping one game. Nothing here touches the player's Steam or their real PIN.
/// The last two tests run in a throwaway Windows environment without a screen, only when LANTERN_LAB names one.
final class PINTests: TempFolderTests {
    override var firstFolder: String { "steam/logs" }
    private var home: URL { temp }
    private var steam: URL { home.appending(path: "steam") }

    private let pin = FamilyViewPIN("4071")!

    // MARK: Fakes

    struct FakeStore: FamilyViewPINStore {
        let saved = Box<FamilyViewPIN?>(nil)
        func hasPIN() -> Bool { saved.value != nil }
        func pin() -> FamilyViewPIN? { saved.value }
        func save(_ pin: FamilyViewPIN) throws { saved.value = pin }
        func remove() throws { saved.value = nil }
    }
    struct FakeUnlocker: FamilyViewUnlocker {
        var isAvailable = true
        func type(_ pin: FamilyViewPIN, bottle: Bottle, engine: InstalledEngine, note: @Sendable (String) -> Void) async -> TypedPIN { .typed }
    }

    // MARK: The PIN and where it is kept

    func testOnlyFourDigitsAreAPIN() {
        for bad in ["", "123", "12345", "12a4", " 123", "１２３４", "-123"] { XCTAssertNil(FamilyViewPIN(bad), bad) }
        XCTAssertNotNil(FamilyViewPIN("0000"))
    }

    func testThePINNeverPrints() {
        var dumped = ""; dump(pin, to: &dumped)
        for text in ["\(pin)", String(reflecting: pin), "\([pin])", "\(Optional(pin) as Any)", dumped, LogError.describe(FamilyViewPINError.notSaved)] {
            XCTAssertFalse(text.contains("4071"), text)
        }
    }

    func testTheFileKeepsAndRemovesIt() throws {
        try XCTSkipUnless(SecureEnclave.isAvailable, "this Mac has no security chip")
        let file = home.appending(path: "new folder/pin"), store = FilePINStore(file: file)
        XCTAssertFalse(store.hasPIN()); XCTAssertNil(store.pin())
        XCTAssertNoThrow(try store.remove(), "nothing to remove is fine")
        try store.save(pin)
        XCTAssertEqual(FilePINStore(file: file).pin(), pin)
        let first = try Data(contentsOf: file)
        XCTAssertNil(first.range(of: Data("4071".utf8)))
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int, 0o600)
        try store.save(XCTUnwrap(FamilyViewPIN("0000")))
        XCTAssertEqual(store.pin(), FamilyViewPIN("0000"))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: file.deletingLastPathComponent().path), ["pin"], "nothing left beside it")
        // Damaged, or from another Mac: no PIN, and the player can save it again.
        for bad in [Data(), Data("4071".utf8), first.dropLast(40), Data(first.map { $0 ^ 1 })] {
            try bad.write(to: file)
            XCTAssertNil(store.pin()); XCTAssertFalse(store.hasPIN())
        }
        try store.save(pin); XCTAssertTrue(store.hasPIN())
        try store.remove(); XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testBackendSavesOnlyWhatItCanUse() async throws {
        let log = RunLog(home: home), backend = LiveBackend(home: home, resources: home, log: log), store = FakeStore()
        await backend.use(store, FakeUnlocker(isAvailable: false))
        await assertThrows(.unavailable) { try await backend.setFamilyViewPIN("4071") }
        await assertThrows(.notFourDigits) { try await backend.setFamilyViewPIN("407") }
        XCTAssertNil(store.saved.value)
        await backend.use(store, FakeUnlocker())
        try await backend.setFamilyViewPIN("4071")
        var has = await backend.hasFamilyViewPIN(); XCTAssertTrue(has)
        try await backend.setFamilyViewPIN(nil)
        has = await backend.hasFamilyViewPIN(); XCTAssertFalse(has)
        log.flush()
        for name in FileManager.default.subpaths(atPath: home.path) ?? [] {
            let file = home.appending(path: name)
            XCTAssertFalse(String(decoding: (try? Data(contentsOf: file)) ?? Data(), as: UTF8.self).contains("4071"), file.lastPathComponent)
        }
    }
    private func assertThrows(_ wanted: FamilyViewPINError, _ body: () async throws -> Void) async {
        do { try await body(); XCTFail("no error") } catch { XCTAssertEqual(error as? FamilyViewPINError, wanted) }
    }

    /// Without it the interface hides the PIN.
    func testTheRepoShipsThePINHelper() {
        XCTAssertTrue(WineFamilyViewUnlocker(resources: ResourceLocator.locate(explicit: nil)).isAvailable)
    }

    func testASavedPINIsShownOnlyToTheOwner() async throws {
        let backend = LiveBackend(home: home, resources: home), store = FakeStore()
        await backend.use(store, FakeUnlocker())
        store.saved.value = pin
        await backend.gate { false }
        var seen = try await backend.revealFamilyViewPIN(); XCTAssertNil(seen, "the Mac's owner said no")
        await backend.gate { true }
        seen = try await backend.revealFamilyViewPIN(); XCTAssertEqual(seen, "4071")
        store.saved.value = nil
        await assertThrows(.notShown) { _ = try await backend.revealFamilyViewPIN() }
    }

    func testOneTryPerSteam() async throws {
        let backend = LiveBackend(home: home, resources: home), store = FakeStore()
        await backend.use(store, FakeUnlocker())
        var may = await backend.mayEnterPIN(clients: [1]); XCTAssertFalse(may, "no PIN")
        store.saved.value = pin
        may = await backend.mayEnterPIN(clients: [1]); XCTAssertTrue(may)
        may = await backend.mayEnterPIN(clients: []); XCTAssertFalse(may)
        await backend.tried([1, 2])
        may = await backend.mayEnterPIN(clients: [2, 3]); XCTAssertFalse(may)
        may = await backend.mayEnterPIN(clients: [4]); XCTAssertTrue(may, "a new Steam")
        await backend.pausePIN()
        XCTAssertNotNil(store.saved.value, "it stays saved")
        let again = LiveBackend(home: home, resources: home); await again.use(store, FakeUnlocker())
        may = await again.mayEnterPIN(clients: [5]); XCTAssertFalse(may, "nor after Lantern restarts")
        may = await backend.mayEnterPIN(clients: [5]); XCTAssertFalse(may, "a PIN that didn't work is not tried with the next Steam either")
        try await backend.setFamilyViewPIN("1234")
        may = await backend.mayEnterPIN(clients: [5]); XCTAssertTrue(may)
    }

    // MARK: Steam's logs

    func testLockIsReadFromSteamsLog() {
        func lock(_ text: String) -> SteamParentalLog.Lock? { SteamParentalLog.lock(in: text, since: .distantPast) }
        let on = "[2026-12-26 16:43:28] Enabling parental settings for 11, account flags are 0\r\n"
        XCTAssertNil(lock(""))
        XCTAssertEqual(lock(on), .locked)
        XCTAssertEqual(lock(on + "[2026-12-26 16:43:38] Unlocked account ID 11\r\n"), .open)
        XCTAssertEqual(lock(on + "[2026-12-26 16:43:38] Unlocked account ID 12\r\n"), .locked, "another account")
        XCTAssertEqual(lock(on + "[2026-12-26 16:43:38] Unlocked account ID 11\r\n[2026-12-26 16:44:38] Locked account ID 11\r\n"), .locked)
        XCTAssertEqual(lock(on + "[2026-12-26 16:43:38] Disabling parental settings for 11, account flags are 0\r\n"), .open)
    }

    private func lines(_ lines: (String, String)...) -> String {
        lines.map { "[2026-12-28 \($0)] \($1)" + ($1.hasSuffix("for 11") ? ", account flags are 0" : "") + "\r\n" }.joined()
    }
    private func time(_ clock: String) -> Date { SteamConsole.time(of: "[2026-12-28 \(clock)] x")! }

    /// Observed once, on 2026-12-28: after the two last lines a game still started, without an unlock and without a refusal.
    func testEnablingAgainAfterAnUnlockIsNoLock() {
        let day = lines(("13:54:57", "Enabling parental settings for 11"), ("13:55:15", "Unlocked account ID 11"), ("14:50:33", "Enabling parental settings for 11"), ("14:56:15", "Enabling parental settings for 11"))
        XCTAssertEqual(SteamParentalLog.lock(in: day, since: time("13:54:56").addingTimeInterval(0.4)), .unclear)
        XCTAssertEqual(SteamParentalLog.lock(in: day + lines(("15:00:00", "Unlocked account ID 11")), since: time("13:54:56")), .open)
        XCTAssertEqual(SteamParentalLog.lock(in: day + lines(("15:00:00", "Locked account ID 11")), since: time("13:54:56")), .locked, "Steam says so")
        XCTAssertEqual(SteamParentalLog.lock(in: day + lines(("15:00:00", "Locked account ID 11"), ("15:01:00", "Enabling parental settings for 11")), since: time("13:54:56")), .locked, "and it stays so")
        XCTAssertEqual(SteamParentalLog.lock(in: day + lines(("15:00:00", "Enabling parental settings for 12")), since: time("13:54:56")), .locked, "another account was not unlocked")
    }

    func testAnUnlockInAnEarlierSteamNeverCounts() {
        let day = lines(("13:54:57", "Enabling parental settings for 11"), ("13:55:15", "Unlocked account ID 11"), ("14:50:33", "Enabling parental settings for 11"))
        XCTAssertEqual(SteamParentalLog.lock(in: day, since: time("14:50:32")), .locked, "the last line is a new Steam's first")
        XCTAssertNil(SteamParentalLog.lock(in: day, since: time("15:00:00")), "a Steam that said nothing yet")
        XCTAssertEqual(SteamParentalLog.lock(in: day, since: time("13:55:15").addingTimeInterval(0.9)), .locked, "the unlock was in the second the new Steam started")
    }

    /// The log stays unclear, Steam refuses the game: from then on it is locked, and only a new unlock ends that.
    func testAnUnclearSteamThatRefusesGetsTheOneTry() async throws {
        let file = steam.appending(path: "logs/parental_log.txt"), refused = Date(), root = steam
        @Sendable func note(_ text: String, _ ago: TimeInterval = 0) throws { try append("[\(stamp(refused.addingTimeInterval(-ago)))] \(text)\r\n", to: file) }
        try note("Enabling parental settings for 11, account flags are 0", 600); try note("Unlocked account ID 11", 580); try note("Enabling parental settings for 11, account flags are 0", 60)
        XCTAssertEqual(SteamParentalLog.lock(steamRoot: steam, since: refused.addingTimeInterval(-601)), .unclear)
        XCTAssertTrue(SteamParentalLog.isLocked(steamRoot: steam, afterRefusal: refused))
        for unlocks in [false, true] {
            let parental = SteamParentalLog(steamRoot: steam), keys = Box(0)
            var a = FamilyViewAttempt(isLocked: { SteamParentalLog.isLocked(steamRoot: root, afterRefusal: refused) }, gameRuns: { false }, askForBox: {}, boxOpened: { _ in Date() },
                                      stopped: { false }, bringForward: { .came },
                                      type: { keys.value += 1; if unlocks { try? note("Unlocked account ID 11") }; return .typed }, isUnlocked: { _ in parental.isUnlocked(since: refused) })
            a.answerLimit = 0.1; a.interval = 0.02; a.settle = 0.02
            let result = await a.run()
            XCTAssertEqual(result, unlocks ? .unlocked : .noUnlock, "the unlock from before proves nothing"); XCTAssertEqual(keys.value, 1)
        }
        XCTAssertFalse(SteamParentalLog.isLocked(steamRoot: steam, afterRefusal: refused))
    }

    func testTheStartOfAProcessIsKnown() throws {
        let began = try XCTUnwrap(ProcessList.firstStart(of: [getpid(), getppid()])), own = try XCTUnwrap(ProcessList.firstStart(of: [getpid()]))
        XCTAssertLessThanOrEqual(began, own); XCTAssertLessThan(own, Date()); XCTAssertGreaterThan(own, Date().addingTimeInterval(-86_400))
        XCTAssertNil(ProcessList.firstStart(of: []))
    }

    func testLockStateCountsOnlySinceSteamStarted() throws {
        let old = "[2026-12-26 16:43:28] Enabling parental settings for 11, account flags are 0\r\n[2026-12-26 16:43:38] Unlocked account ID 11\r\n"
        let start = try XCTUnwrap(SteamConsole.time(of: "[2026-12-26 19:22:19] x")).addingTimeInterval(0.6)
        XCTAssertNil(SteamParentalLog.lock(in: old, since: start), "an earlier Steam says nothing about this one")
        XCTAssertNil(SteamParentalLog.lock(in: old + "[2026-12-26 19:22:25] Settings dump:\r\n", since: start))
        XCTAssertEqual(SteamParentalLog.lock(in: old + "[2026-12-26 19:22:25] Enabling parental settings for 11, account flags are 0\r\n", since: start), .locked)
        XCTAssertEqual(SteamParentalLog.lock(in: old + "[2026-12-26 19:22:25] Enabling parental settings for 11, account flags are 0\r\n[2026-12-26 19:22:50] Unlocked account ID 11\r\n", since: start), .open)
    }

    func testPINBoxIsReadFromSteamsLog() throws {
        let note = #"VERBOSE: https://steamloopback.host/index.html: [DOM] Input elements should have autocomplete attributes (suggested: "new-password"): (More info: https://goo.gl/9p2vKq) %o"#
        XCTAssertTrue(SteamPINBox.isOpening("[2026-12-26 16:43:36] SP Desktop_uid0-'Steam': " + note))
        XCTAssertFalse(SteamPINBox.isOpening("[2026-12-26 16:43:36] SP DesktopLoginWindow_uid0-'Sign in to Steam': " + note), "the sign-in")
        XCTAssertFalse(SteamPINBox.isOpening("[2026-12-26 16:43:36] SteamBrowser-'Steam': " + note), "a web page")
        let file = steam.appending(path: "logs/webhelper_js.txt")
        try Data("[2026-12-26 16:43:36] SP Desktop_uid0-'Steam': \(note)\r\n".utf8).write(to: file)
        let box = SteamPINBox(steamRoot: steam), asked = Date(timeIntervalSince1970: 1_798_314_216)
        XCTAssertNil(box.opened(since: .distantPast), "older lines don't count")
        let h = try FileHandle(forWritingTo: file); _ = try h.seekToEnd()
        try h.write(contentsOf: Data("[2020-01-01 00:00:00] SP Desktop_uid0-'Steam': \(note)\r\n".utf8)); try h.close()
        XCTAssertNil(box.opened(since: asked)); XCTAssertNotNil(box.opened(since: .distantPast))
    }

    // MARK: The one try

    private func attempt(locked: Bool = true, game: Bool = false, box: Bool = true, stops: Bool = false, typed: TypedPIN = .typed, unlocks: Bool = true,
                         stopsAfterTyping: Bool = false, gameAfterBox: Bool = false, front: SteamFront.Outcome = .came, askAgain: TimeInterval = 12, limit: TimeInterval = 0.1) async -> (FamilyViewAttempt.Result, asked: Int, typed: Int) {
        let asked = Box(0), keys = Box(0)
        var a = FamilyViewAttempt(
            isLocked: { locked }, gameRuns: { game || (gameAfterBox && asked.value > 0) }, askForBox: { asked.value += 1 },
            boxOpened: { _ in box ? Date() : nil }, stopped: { stops || (stopsAfterTyping && keys.value > 0) },
            bringForward: { front }, type: { keys.value += 1; return typed }, isUnlocked: { _ in unlocks && keys.value > 0 })
        a.boxLimit = limit; a.askAgainAfter = askAgain; a.answerLimit = 0.1; a.interval = 0.02; a.settle = 0.02
        return (await a.run(), asked.value, keys.value)
    }

    func testTheTryTypesOnceOrNotAtAll() async {
        var r = await attempt(); XCTAssertEqual(r.0, .unlocked); XCTAssertEqual(r.typed, 1)
        r = await attempt(unlocks: false); XCTAssertEqual(r.0, .noUnlock); XCTAssertEqual(r.typed, 1, "never again")
        r = await attempt(front: .keptBehind("Chess")); XCTAssertEqual(r.0, .keptBehind("Chess")); XCTAssertEqual(r.typed, 0)
        r = await attempt(front: .noWindow); XCTAssertEqual(r.0, .notTyped("Steam has no window to bring forward")); XCTAssertEqual(r.typed, 0)
        r = await attempt(locked: false); XCTAssertEqual(r.asked + r.typed, 0)
        r = await attempt(game: true); XCTAssertEqual(r.asked + r.typed, 0)
        r = await attempt(box: false); XCTAssertEqual(r.0, .notTyped("no sign of Steam's PIN box in its log")); XCTAssertEqual(r.typed, 0)
        r = await attempt(box: false, askAgain: 0.03, limit: 1); XCTAssertGreaterThan(r.asked, 1, "a Steam that wasn't ready is asked again"); XCTAssertEqual(r.typed, 0)
        r = await attempt(stops: true); XCTAssertEqual(r.typed, 0)
        r = await attempt(gameAfterBox: true); XCTAssertEqual(r.0, .notTyped("a game runs")); XCTAssertEqual(r.typed, 0)
        r = await attempt(typed: .refused("Steam's window was not in front"), unlocks: false); XCTAssertEqual(r.0, .notTyped("Steam's window was not in front"))
        r = await attempt(typed: .interrupted, unlocks: false); XCTAssertEqual(r.0, .interrupted)
        r = await attempt(unlocks: false, stopsAfterTyping: true); XCTAssertEqual(r.0, .interrupted, "Stop says nothing about the PIN")
    }

    func testAHelperWithoutAnAnswerIsUnclear() async {
        var r = await attempt(typed: .unknown("no answer"), unlocks: false); XCTAssertEqual(r.0, .unclear("no answer")); XCTAssertEqual(r.typed, 1, "never again")
        r = await attempt(typed: .unknown("no answer")); XCTAssertEqual(r.0, .unlocked, "Steam's log has the last word")
        r = await attempt(typed: .unknown("no answer"), unlocks: false, stopsAfterTyping: true); XCTAssertEqual(r.0, .interrupted)
    }

    /// From the helper's silence to the next Steam, through the rule that all callers share.
    func testAPINIsNotTypedAgainUnlessNoKeyWasSent() async {
        let store = FakeStore(); store.saved.value = pin
        func next(after typed: TypedPIN, front: SteamFront.Outcome = .came) async -> (sameSteam: Bool, newSteam: Bool, paused: Bool) {
            let backend = LiveBackend(home: home, resources: home)
            await backend.use(store, FakeUnlocker())
            await backend.resumePIN()
            await backend.tried([1])
            await backend.settle(attempt(typed: typed, unlocks: false, front: front).0)
            return (await backend.mayEnterPIN(clients: [1]), await backend.mayEnterPIN(clients: [2]), await backend.pinIsPaused)
        }
        var may = await next(after: .unknown("no answer")); XCTAssertTrue(may == (false, false, true), "nobody knows how far it came: \(may)")
        may = await next(after: .typed); XCTAssertTrue(may == (false, false, true), "\(may)")
        may = await next(after: .interrupted); XCTAssertTrue(may == (false, true, false), "\(may)")
        may = await next(after: .refused("no window")); XCTAssertTrue(may == (true, true, false), "\(may)")
        may = await next(after: .typed, front: .keptBehind(nil)); XCTAssertTrue(may == (true, true, false), "\(may)")
        XCTAssertNotNil(store.saved.value, "it stays saved")
    }

    /// The player may type it while Lantern still looks for the box.
    func testAnUnlockWithoutABoxCounts() async {
        let looks = Box(0)
        var a = FamilyViewAttempt(isLocked: { looks.value += 1; return looks.value < 2 }, gameRuns: { false }, askForBox: {}, boxOpened: { _ in nil }, stopped: { false },
                                  bringForward: { XCTFail("moved a window"); return .came }, type: { XCTFail("typed"); return .typed }, isUnlocked: { _ in true })
        a.boxLimit = 0.05; a.interval = 0.02
        let result = await a.run(); XCTAssertEqual(result, .unlocked)
    }

    func testAnAppInFrontIsNamedOnlyToThePlayer() throws {
        let named = Messages.keptBehind(by: "Chess"), unnamed = Messages.keptBehind(by: nil)
        XCTAssertTrue(named.hasPrefix("Chess stayed in front") && named.contains("Leave Chess, click Lantern"), named)
        for text in [named, unnamed] { XCTAssertTrue(text.contains("nothing was typed") && text.contains("still saved"), text) }
        let result = FamilyViewAttempt.Result.keptBehind("Chess")
        XCTAssertFalse("\(result.logged)\(SteamFront.Outcome.keptBehind("Chess").logged)".contains("Chess"))
        // Play's message is written to the log as it is shown.
        let wait = FamilyViewWait(appID: 730, title: "Counter-Strike 2", clients: [1], refusedAt: Date(), parental: SteamParentalLog(steamRoot: steam), console: SteamConsole(steamRoot: steam))
        let text = try XCTUnwrap(wait.text(after: result))
        XCTAssertFalse(text.contains("Chess"), text); XCTAssertTrue(text.contains("press Try Again"), text)
        var stays = wait; stays.text = text; XCTAssertTrue(stays.canRetry); XCTAssertFalse(wait.canRetry)
    }

    func testAnUnclearTryClaimsNothingAboutThePIN() throws {
        let wait = FamilyViewWait(appID: 730, title: "Counter-Strike 2", clients: [1], refusedAt: Date(), parental: SteamParentalLog(steamRoot: steam), console: SteamConsole(steamRoot: steam))
        let text = try XCTUnwrap(wait.text(after: .unclear("no answer")))
        XCTAssertNotEqual(text, wait.noUnlock)
        XCTAssertFalse(text.contains("entered") || text.contains("wrong"), text)
        XCTAssertTrue(text.contains("can't tell") && text.contains("Test PIN"), text)
    }

    /// The exit codes of helpers/steam-pin/main.go.
    func testTheHelpersExitCodes() {
        let meanings: [(Int32, TypedPIN)] = [(0, .typed), (2, .refused("no valid PIN")), (3, .refused("Steam's window was not found")),
                                             (4, .refused("Steam's window was not in front")), (5, .interrupted), (1, .unknown("exit 1")), (9, .unknown("exit 9"))]
        for (status, meaning) in meanings { XCTAssertEqual(WineFamilyViewUnlocker.meaning(of: status), meaning, "\(status)") }
    }

    // MARK: The start after the unlock

    /// 2026-12-26 16:43:55: no Steam was recognised, so nothing waited for the unlock.
    func testARefusalAlwaysHasAClientToWatch() {
        let running = [WindowsEnvironment.Running(pid: 7, arguments: ["C:\\Program Files (x86)\\Steam\\steam.exe", "-silent"]), .init(pid: 8, arguments: ["services.exe"])]
        XCTAssertEqual(LiveBackend.clients(running, server: 9), [7])
        XCTAssertEqual(LiveBackend.clients([], server: 9), [9])
        XCTAssertEqual(LiveBackend.clients([], server: nil), [])
    }

    // MARK: Stop one game

    func testOnlyTheGamesOwnProgramsCount() {
        func own(_ program: String, _ rest: [String] = [], cwd: String? = nil, folder: String = "Deadlock") -> Bool {
            WindowsEnvironment.isProgram([program] + rest, workingDirectory: cwd, ofGameFolder: folder)
        }
        let games = "C:\\Program Files (x86)\\Steam\\steamapps\\common\\"
        XCTAssertTrue(own(games + "Deadlock\\game\\bin\\win64\\deadlock.exe"))
        XCTAssertTrue(own("/x/drive_c/Steam/steamapps/common/deadlock/a.exe"))
        XCTAssertFalse(own(games + "Deadlock 2\\a.exe"), "a longer name")
        XCTAssertFalse(own(games + "Deadlock\\..\\Other\\a.exe"))
        XCTAssertFalse(own("C:\\Program Files (x86)\\Steam\\steam.exe", ["-applaunch"], cwd: "/x/steamapps/common/Deadlock"))
        XCTAssertFalse(own("C:\\windows\\system32\\cmd.exe", [games + "Deadlock\\run.bat"], cwd: "/x/steamapps/common/Deadlock"), "named only in its arguments")
        XCTAssertTrue(own("deadlock.exe", cwd: "/x/steamapps/common/Deadlock/game"))
        XCTAssertFalse(own("deadlock.exe", cwd: "/x/steamapps/common/Deadlock 2")); XCTAssertFalse(own("deadlock.exe"))
        XCTAssertFalse(own(games + "a.exe", folder: ""))
    }

    func testNamesSharedWithOtherProgramsAreNotAsked() {
        let game = [GameStop.Program(pid: 1, name: "game.exe"), .init(pid: 2, name: "Helper.exe")]
        let running = [WindowsEnvironment.Running(pid: 1, arguments: ["game.exe"]), .init(pid: 2, arguments: ["Helper.exe"]), .init(pid: 3, arguments: ["C:\\other\\helper.exe"])]
        XCTAssertEqual(WindowsEnvironment.namesToAsk(game, running: running), ["game.exe"])
    }

    func testStopAsksFirstAndEndsOnlyWhatStays() async {
        func stop(closesWhenAsked: Bool, endsOn: Int32?) async -> (GameStop.Result, [Int32]) {
            let alive = Box([GameStop.Program(pid: 41, name: "game.exe")]), signals = Box<[Int32]>([])
            var s = GameStop(programs: { alive.value }, ask: { _ in if closesWhenAsked { alive.value = [] } },
                             signal: { _, how in signals.value.append(how); if how == endsOn { alive.value = [] } })
            s.patience = 0.1; s.grace = 0.05; s.interval = 0.01
            return (await s.run(), signals.value)
        }
        var r = await stop(closesWhenAsked: true, endsOn: nil); XCTAssertEqual(r.0, .closed); XCTAssertEqual(r.1, [])
        r = await stop(closesWhenAsked: false, endsOn: SIGTERM); XCTAssertEqual(r.0, .ended(["game.exe"])); XCTAssertEqual(r.1, [SIGTERM])
        r = await stop(closesWhenAsked: false, endsOn: SIGKILL); XCTAssertEqual(r.0, .ended(["game.exe"])); XCTAssertEqual(r.1, [SIGTERM, SIGKILL])
        r = await stop(closesWhenAsked: false, endsOn: nil); XCTAssertEqual(r.0, .stillRuns(["game.exe"]))
        let asks = Box(0), open = Box([GameStop.Program(pid: 5, name: "game.exe")])
        var early = GameStop(programs: { open.value }, ask: { _ in asks.value += 1; if asks.value == 2 { open.value = [] } }, signal: { _, _ in XCTFail("signalled") })
        early.patience = 2; early.interval = 0.01
        let late = await early.run(); XCTAssertEqual(late, .closed, "a game without a window yet is asked again")
        let none = await GameStop(programs: { [] }, ask: { _ in XCTFail("asked") }, signal: { _, _ in XCTFail("signalled") }).run()
        XCTAssertEqual(none, .notRunning)
    }

    func testStoppingAGameThatIsNotInstalledSaysSo() async {
        let backend = LiveBackend(home: home, resources: home)
        await backend.stopGame(appID: 730)
        let s = await backend.currentSnapshot()
        XCTAssertTrue(s.problem?.contains("isn't installed") == true)
    }

    // MARK: In a throwaway Windows environment

    func testStopGameLeavesSteamOpen() async throws {
        let lab = try lab(), log = RunLog(home: lab.home), backend = LiveBackend(home: lab.home, resources: lab.home, log: log)
        let windows = WindowsEnvironment(paths: LanternHome.paths(home: lab.home)), files = #"C:\Program Files (x86)\Steam\"#
        if !windows.activity().steamRunning { try start(files + "steam.exe", ["Library", #"C:\library.txt"#], lab) }
        for stubborn in [false, true] {
            try start(files + #"steamapps\common\Lab Game\bin\labgame.exe"#, ["Game", #"C:\game.txt"#] + (stubborn ? ["stubborn"] : []), lab)
            for _ in 0..<60 where windows.programs(ofGameFolder: "Lab Game").isEmpty { try await Task.sleep(for: .milliseconds(250)) }
            try await Task.sleep(for: .seconds(2))
            var s = await backend.currentSnapshot()
            XCTAssertEqual(s.games.first { $0.appID == 999 }?.status, .running)
            let before = windows.look().running.filter { $0.gameFolder == nil }.map(\.pid).sorted()
            await backend.stopGame(appID: 999)
            s = await backend.currentSnapshot()
            XCTAssertEqual(s.games.first { $0.appID == 999 }?.status, .ready); XCTAssertTrue(s.steamRunning); XCTAssertNil(s.problem)
            XCTAssertTrue(Set(before).isSubset(of: windows.look().running.map(\.pid)), "everything else stays")
            XCTAssertTrue(try String(contentsOf: lab.driveC.appending(path: "game.txt"), encoding: .utf8).contains("<close>"), "it was asked first")
            try await Task.sleep(for: .seconds(2.5)); _ = await backend.currentSnapshot()   // the end is judged a moment later
        }
        log.flush()
        let text = try String(contentsOf: XCTUnwrap(log.currentFolder).appending(path: "game-999.log"), encoding: .utf8)
        XCTAssertTrue(text.contains("result=closed") && text.contains("result=ended"), text)
        XCTAssertFalse(text.contains("a crash"), text); XCTAssertTrue(text.contains("stopped_by_player=true"), text)
    }

    func testHelperTypesOnlyIntoSteamInFront() async throws {
        let lab = try lab(), unlocker = WineFamilyViewUnlocker(program: lab.home.appending(path: "steam-pin.exe")), out = lab.driveC.appending(path: "pinbox.txt")
        try start(#"C:\Program Files (x86)\Steam\bin\cef\cef.win64\steamwebhelper.exe"#, ["Steam", #"C:\pinbox.txt"#], lab)
        try await Task.sleep(for: .seconds(4))
        var r = await unlocker.type(pin, bottle: lab.bottle, engine: lab.engine) { print("NOTE", $0) }
        XCTAssertEqual(r, .typed)
        XCTAssertTrue(try String(contentsOf: out, encoding: .utf8).hasSuffix("4071\r"))
        try start(#"C:\Program Files (x86)\Steam\steamapps\common\Lab Game\bin\labgame.exe"#, ["Other", #"C:\other.txt"#], lab)
        try await Task.sleep(for: .seconds(4))
        r = await unlocker.type(pin, bottle: lab.bottle, engine: lab.engine) { print("NOTE", $0) }
        XCTAssertEqual(r, .refused("Steam's window was not in front"))
        XCTAssertTrue(try String(contentsOf: out, encoding: .utf8).hasSuffix("4071\r"), "nothing more")
        XCTAssertFalse(try String(contentsOf: lab.driveC.appending(path: "other.txt"), encoding: .utf8).contains("4"))
    }
}

private extension LiveBackend {
    func use(_ store: any FamilyViewPINStore, _ unlocker: any FamilyViewUnlocker) { pinStore = store; self.unlocker = unlocker }
    func tried(_ clients: Set<pid_t>) { pinTriedClients = clients }
    func gate(_ answer: @escaping @Sendable () async -> Bool) { pinGate = answer }
}
