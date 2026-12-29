import XCTest
@testable import LanternCore

private final class Memory: UserDefaults {
    var values: [String: Any] = [:]
    override func object(forKey key: String) -> Any? { values[key] }
    override func set(_ value: Any?, forKey key: String) { values[key] = value }
    override func set(_ value: Bool, forKey key: String) { values[key] = value }
}

/// Stands in for GitHub: counts the questions and gives the next answer.
private final class FakeGitHub: @unchecked Sendable {
    var asked = 0, tags = ["v0.1.0-alpha"], failure: UpdateCheck.Failure?
    func answer() throws -> Data {
        asked += 1
        if let failure { throw failure }
        return Data("[\(tags.map { #"{"tag_name":"\#($0)","draft":false}"# }.joined(separator: ","))]".utf8)
    }
}

@MainActor final class UpdateTests: XCTestCase {
    private var time = Date(timeIntervalSince1970: 1_800_000_000)
    private let github = FakeGitHub()
    private let memory = Memory(suiteName: "lantern-update-tests")!

    private func checker(_ running: String = "0.1.1", log: RunLog = .disabled) -> UpdateChecker {
        UpdateChecker(running: running, defaults: memory, log: log, now: { self.time }, fetch: { [github] in try github.answer() })
    }

    func testVersionsCompareByNumber() throws {
        func v(_ s: String) throws -> ReleaseVersion { try XCTUnwrap(ReleaseVersion(s), s) }
        XCTAssertGreaterThan(try v("v0.1.10"), try v("0.1.9"))
        XCTAssertGreaterThan(try v("v1.0.0"), try v("v0.99.99"))
        XCTAssertEqual(try v("v0.1.0-alpha"), try v("0.1.0"))
        XCTAssertEqual(try v("v0.1.2-alpha.3").description, "0.1.2")
        for odd in ["", "dev", "0.1", "v0.1.2.3", "v0.1.2 ", "v0.1.2\n", " v0.1.2", "V0.1.2", "v0.1.٢", "v0.01.2", "v0.1.99999", "v-1.0.0", "v0.1.2-", "v0.1.2-<b>", "v0.1.2-alpha evil.example"] {
            XCTAssertNil(ReleaseVersion(odd), odd)
        }
    }

    func testOnlyVersionsAreTakenFromTheAnswer() throws {
        func newest(_ json: String) throws -> String { try UpdateCheck.newest(in: Data(json.utf8)).description }
        XCTAssertEqual(try newest(#"[{"tag_name":"v0.1.9","draft":false,"body":"x"},{"tag_name":"v0.1.10-alpha","draft":false,"prerelease":true},{"tag_name":"v9.0.0","draft":true},{"tag_name":"nightly","draft":false}]"#), "0.1.10")
        for odd in ["", "[]", "{}", "<html>", #"{"message":"rate limit"}"#, #"[{"tag_name":"nightly","draft":false}]"#, #"[{"tag_name":"v0.1.2"}]"#, #"[{"tag_name":12,"draft":false}]"#, #"[{"tag_name":"v0.1.2","draft":true}]"#] {
            XCTAssertThrowsError(try newest(odd), odd)
        }
    }

    func testTheRequestSaysNothingAboutThePlayer() {
        let settings = UpdateCheck.configuration
        XCTAssertEqual(settings.httpAdditionalHeaders as? [String: String], ["User-Agent": "Lantern", "Accept-Language": "en", "Accept": "application/vnd.github+json"])
        XCTAssertFalse(settings.httpShouldSetCookies)
        XCTAssertEqual(settings.httpCookieAcceptPolicy, .never)
        XCTAssertNil(settings.urlCache)
        XCTAssertNil(settings.urlCredentialStorage)
        XCTAssertLessThanOrEqual(settings.timeoutIntervalForResource, 12)
        XCTAssertEqual(UpdateCheck.address.absoluteString, "https://api.github.com/repos/Sipher/Lantern/releases")
    }

    func testRedirectsStayAtGitHub() {
        XCTAssertTrue(UpdateCheck.follows(URL(string: "https://api.github.com/repositories/1/releases")))
        for other in ["http://api.github.com/x", "https://github.com/x", "https://api.github.com.evil.example/x", "https://api.github.com@evil.example/x", "https://api.github.com:8443/x"] {
            XCTAssertFalse(UpdateCheck.follows(URL(string: other)), other)
        }
    }

    func testItAsksOnceADayAndOnlyInAQuietMoment() async {
        let updates = checker()
        await updates.checkIfDue(isQuiet: false)
        XCTAssertEqual(github.asked, 0)
        await updates.checkIfDue(isQuiet: true)
        await updates.checkIfDue(isQuiet: true)
        await checker().checkIfDue(isQuiet: true)   // Lantern was opened again
        XCTAssertEqual(github.asked, 1)
        time += 86_399
        await updates.checkIfDue(isQuiet: true)
        XCTAssertEqual(github.asked, 1)
        time += 1
        await updates.checkIfDue(isQuiet: true)
        XCTAssertEqual(github.asked, 2)
        time -= 400 * 86_400   // the clock was wrong before
        await updates.checkIfDue(isQuiet: true)
        XCTAssertEqual(github.asked, 3)
    }

    func testANewerVersionIsOfferedUntilItIsInstalled() async {
        github.tags = ["v0.1.0-alpha", "v0.1.2-alpha"]
        let updates = checker()
        await updates.checkIfDue(isQuiet: true)
        XCTAssertEqual(updates.offered?.description, "0.1.2")
        XCTAssertNil(updates.answer, "only the player's own check is answered in Settings")
        XCTAssertEqual(checker().offered?.description, "0.1.2", "after a restart too, without asking again")
        XCTAssertNil(checker("0.1.2").offered)
        XCTAssertNil(checker("0.2.0").offered)
        github.failure = .init(reason: "status 403")
        time += 86_400
        await updates.checkIfDue(isQuiet: true)
        XCTAssertEqual(updates.offered?.description, "0.1.2", "a failed check takes nothing back")
    }

    func testNothingIsAskedWhileLanternUninstallsItself() async {
        let updates = checker()
        updates.isPaused = true
        await updates.checkIfDue(isQuiet: true)
        await updates.check()
        XCTAssertEqual(github.asked, 0)
        XCTAssertNil(memory.object(forKey: "updatesAskedAt"), "and nothing is written")
        updates.isPaused = false
        await updates.checkIfDue(isQuiet: true)
        XCTAssertEqual(github.asked, 1)
    }

    func testNothingNewerIsNoOffer() async {
        for tags in [["v0.1.0-alpha"], ["v0.1.1"]] {
            github.tags = tags
            let updates = checker()
            await updates.check()
            XCTAssertNil(updates.offered)
            XCTAssertEqual(updates.answer, .newest)
        }
    }

    func testTheSwitchStopsTheCheckAndHidesTheOffer() async {
        github.tags = ["v0.1.2"]
        var updates = checker()
        await updates.check()
        updates.isOn = false
        XCTAssertNil(updates.offered)
        updates = checker()
        XCTAssertFalse(updates.isOn, "it is remembered")
        time += 7 * 86_400
        await updates.checkIfDue(isQuiet: true)
        XCTAssertEqual(github.asked, 1)
        await updates.check()
        XCTAssertEqual(updates.answer, ReleaseVersion("0.1.2").map { .newer($0) }, "Check Now still works")
        XCTAssertNil(updates.offered)
    }

    func testADevelopmentBuildAndPicturesNeverAsk() async {
        let updates = checker("dev")
        await updates.checkIfDue(isQuiet: true)
        await updates.check()
        XCTAssertEqual(github.asked, 0)
        await UpdateChecker.off.checkIfDue(isQuiet: true)
        XCTAssertNil(UpdateChecker.off.running)
    }

    func testAFailureIsLoggedOnceAndShownOnlyWhenAsked() async throws {
        let home = FileManager.default.temporaryDirectory.appending(path: "lantern-update-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: home) }
        let log = RunLog(home: home)
        github.failure = .init(reason: "status 429")
        let updates = checker(log: log)
        for _ in 0..<3 { await updates.checkIfDue(isQuiet: true) }
        XCTAssertNil(updates.answer)
        log.close(reason: "test")
        let run = try XCTUnwrap(log.currentFolder)
        let lines = try String(contentsOf: run.appending(path: "app.log"), encoding: .utf8).split(separator: "\n").filter { $0.contains("update.") }
        XCTAssertEqual(lines.count, 1)
        XCTAssertTrue(lines[0].contains(#"update.check_failed  by=itself reason="status 429""#), String(lines[0]))
        await updates.check()
        XCTAssertEqual(updates.answer, .failed)
    }
}
