import XCTest
@testable import HighballKit
@testable import LanternCore

/// Nothing here starts Wine, opens a window or uses the network.
final class CoreTests: TempFolderTests {

    func entry(_ json: String) throws -> GameDBEntry { try JSONDecoder().decode(GameDBEntry.self, from: Data(json.utf8)) }
    func recipe(_ json: String) throws -> Recipe { try JSONDecoder.highball.decode(Recipe.self, from: Data(json.utf8)) }

    func testNotReadyByDefault() { XCTAssertFalse(BackendSnapshot().isReady) }

    // MARK: Rating

    func testRatingIsConservative() throws {
        func rate(_ status: String, _ provenance: String = "", supported: Bool = true, verdict: String? = nil) throws -> GameInfo.Rating {
            let ac = verdict.map { #","anticheat":{"names":["X"],"macVerdict":"\#($0)"}"# } ?? ""
            return GameRules.rating(entry: try entry(#"{"id":"g","title":"G","status":"\#(status)","provenance":"\#(provenance)"\#(ac)}"#), supported: supported)
        }
        XCTAssertEqual(GameRules.rating(entry: nil, supported: true), .unknown)
        XCTAssertEqual(try rate("blocked-anticheat", "rated 5 of 5, rated 5, rated 5"), .blocked)
        XCTAssertEqual(try rate("blocked-publisher"), .blocked)
        XCTAssertEqual(try rate("community", "rated 5 rated 5", verdict: "blocked"), .blocked)
        XCTAssertEqual(try rate("verified-local", "rated 5 of 5, rated 5, rated 4"), .great)
        XCTAssertEqual(try rate("verified-local"), .good)
        XCTAssertEqual(try rate("verified-local", "rated 5 rated 5 rated 5", supported: false), .rough)
        XCTAssertEqual(try rate("community", "rated 5 of 5"), .unknown, "one report proves nothing")
        XCTAssertEqual(try rate("community", "rated 5 of 5, rated 4"), .good, "never great without a hands-on check")
        XCTAssertEqual(try rate("community", "rated 2 of 5"), .rough)
        XCTAssertEqual(try rate("made-up-status"), .unknown)
    }

    private func record(_ id: Int, _ name: String, flags: Int = 4, folder: String = "") -> SteamGame {
        SteamGame(appid: id, name: name, installdir: folder, sizeOnDisk: 10, stateFlags: flags, lastPlayed: nil)
    }

    /// Nobody is offered a game they don't have. Those who have the two we tried see what they always saw.
    func testTheGamesWeTriedShowOnlyWhenInstalledAndKeepTheirAdvice() throws {
        let res = try shipped(), db = try shippedGames(), engine = "x64-sikarugir10.0_6-r30"
        func list(_ games: [SteamGame], _ activity: WindowsEnvironment.Activity = .init()) -> [GameInfo] {
            LiveBackend.gameList(installed: games, activity: activity, database: db, engineID: engine, recipe: { ResourceLocator.recipe($0, in: res) })
        }
        XCTAssertEqual(list([]), [])
        XCTAssertEqual(list([record(620, "Portal 2")]).map(\.appID), [620])
        let games = list([record(105_600, "Abc"), record(1_422_450, "Deadlock"), record(730, "Counter-Strike 2")])
        XCTAssertEqual(games.map(\.appID), [730, 1_422_450, 105_600], "they still lead the shelf")
        XCTAssertEqual(games.prefix(2).map(\.rating), [.great, .good])
        XCTAssertTrue(games.prefix(2).allSatisfy { $0.status == .ready && $0.antiCheat == ["VAC"] })
        XCTAssertEqual(games.prefix(2).map(\.advice), GameRules.tried.map(\.advice))
        let shelf = CatalogShelf(contents: .init(), database: db, resources: res, engineID: engine)
        for game in games.prefix(2) {
            let found = shelf.game(game.appID, game.title, isOwned: false)
            XCTAssertEqual(found.advice, game.advice, "the search says the same"); XCTAssertEqual(found.rating, game.rating); XCTAssertEqual(found.antiCheat, ["VAC"])
        }
        for id in [730, 1_422_450] { XCTAssertEqual(GameRules.graphics(setting: .automatic, entry: db[id], osMajor: 26) { _ in true }.renderer, .dxmt) }
        XCTAssertEqual(GameRules.graphics(setting: .automatic, entry: db[730], osMajor: 14) { _ in true }.renderer, .dxvk)
    }

    /// Steam keeps a game's record for a moment after it was removed.
    func testAGameThatIsBeingRemovedIsGone() {
        func list(_ flags: Int, _ activity: WindowsEnvironment.Activity = .init(steamRunning: true)) -> [GameInfo.Status] {
            LiveBackend.gameList(installed: [record(730, "Counter-Strike 2", flags: flags, folder: "CSGO")], activity: activity, database: nil, engineID: "e", recipe: { _ in nil }).map(\.status)
        }
        XCTAssertEqual(list(1), []); XCTAssertEqual(list(2048 | 4), [])
        XCTAssertEqual(list(2048 | 4, .init(steamRunning: true, gameFolders: ["csgo"])), [.running])
        XCTAssertEqual(list(1026), [.installing(fraction: nil)])
        XCTAssertEqual(list(1026, .init()), [.notInstalled], "a download that waits for Steam stays")
    }

    func testAdviceIsShortAndUnsupportedGamesSaySo() throws {
        let e = try entry(#"{"id":"g","title":"G","status":"community","renderer":"d3dmetal","notes":"Runs fine (highball-db#12). Second one. Third one."}"#)
        XCTAssertEqual(GameRules.advice(appID: 1, entry: e, supported: true), "Runs fine. Second one.")
        XCTAssertFalse(GameRules.isSupported(entry: e, recipe: nil, engineID: "a-r1"))
        XCTAssertTrue(GameRules.advice(appID: 1, entry: e, supported: false).contains("Lantern doesn't include"))
    }

    // MARK: Graphics and recipes

    func testGraphicsChoice() throws {
        let gated = try entry(#"{"id":"g","title":"G","status":"community","renderer":"dxmt","rendererMinMacOS":"15.0","rendererBelow":"dxvk"}"#)
        let apple = try entry(#"{"id":"g","title":"G","status":"community","renderer":"d3dmetal"}"#)
        func pick(_ s: PlaySettings.Graphics, _ e: GameDBEntry?, os: Int = 26, have: Set<Renderer> = [.dxmt, .dxvk, .wined3d]) -> Renderer {
            GameRules.graphics(setting: s, entry: e, osMajor: os) { have.contains($0) }.renderer
        }
        XCTAssertEqual(pick(.automatic, nil), .dxmt)
        XCTAssertEqual(pick(.automatic, gated, os: 15), .dxmt)
        XCTAssertEqual(pick(.automatic, gated, os: 14), .dxvk)
        XCTAssertEqual(pick(.dxvk, gated), .dxvk, "the player's choice wins")
        XCTAssertEqual(pick(.newerDXMT, gated, have: [.dxvk, .wined3d]), .dxvk)
        XCTAssertEqual(pick(.automatic, apple, have: Set(Renderer.allCases)), .dxmt, "never D3DMetal, even if present")
    }

    func testRecipesThatNeedMoreAreNotAppliedByPlay() throws {
        func fits(_ fields: String, _ steps: String = "[]") throws -> Bool {
            GameRules.recipeFits(try recipe(#"{"id":"g","kind":"game","title":"G"\#(fields),"steps":\#(steps)}"#), engineID: "x-r30")
        }
        XCTAssertTrue(try fits(#","requires":["steam"]"#, #"[{"type":"environment","name":"A","value":"1"}]"#))
        XCTAssertTrue(try fits(#","engine":"x-r5""#))
        XCTAssertFalse(try fits(#","engine":"y-r5""#))
        XCTAssertFalse(try fits(#","requires":["steam","dotnet48"]"#))
        XCTAssertFalse(try fits("", #"[{"type":"winetricks","verbs":["corefonts"]}]"#))
        XCTAssertFalse(try fits("", #"[{"type":"renderer","renderer":"d3dmetal"}]"#))
    }

    // MARK: Status and progress

    func testStatusFromSteamFlags() {
        func s(_ f: Int, running: Bool = false, steam: Bool = true) -> GameInfo.Status {
            GameRules.status(stateFlags: f, isRunning: running, steamRunning: steam, fraction: 0.5)
        }
        XCTAssertEqual(s(4), .ready)
        XCTAssertEqual(s(4, running: true), .running)
        XCTAssertEqual(s(6), .updateNeeded)
        XCTAssertEqual(s(1026), .installing(fraction: 0.5))
        XCTAssertEqual(s(1030), .installing(fraction: 0.5))
        XCTAssertEqual(s(1030, steam: false), .updateNeeded)
        XCTAssertEqual(s(1026, steam: false), .notInstalled, "nothing downloads while Steam is closed")
        XCTAssertEqual(s(2048 | 4), .notInstalled)
        XCTAssertEqual(s(0), .notInstalled)
    }

    func testDownloadFraction() {
        XCTAssertEqual(GameRules.downloadFraction(manifest: "\"BytesToDownload\"\t\t\"200\"\n\"BytesDownloaded\"\t\t\"50\"\n"), 0.25)
        XCTAssertNil(GameRules.downloadFraction(manifest: "\"BytesToDownload\"\t\t\"0\"\n\"BytesDownloaded\"\t\t\"0\"\n"))
        XCTAssertNil(GameRules.downloadFraction(manifest: "junk"))
    }

    func testInstalledGameIsReadFromSteamsRecords() throws {
        let paths = HighballPaths(home: temp)
        let steam = paths.bottle("Games").appending(path: "drive_c/Program Files (x86)/Steam")
        try FileManager.default.createDirectory(at: steam.appending(path: "steamapps"), withIntermediateDirectories: true)
        try Data("MZ".utf8).write(to: steam.appending(path: "steam.exe"))
        let acf = #""AppState" { "appid" "730" "name" "Counter-Strike 2" "StateFlags" "1026" "installdir" "CSGO" "SizeOnDisk" "10" "BytesToDownload" "100" "BytesDownloaded" "40" }"#
        try Data(acf.utf8).write(to: steam.appending(path: "steamapps/appmanifest_730.acf"))
        let games = SteamLibrary.games(in: Bottle(url: paths.bottle("Games"), settings: BottleSettings(name: "Games", engineID: "e")))
        func status(_ a: WindowsEnvironment.Activity) -> GameInfo.Status? {
            LiveBackend.gameList(installed: games, activity: a, database: nil, engineID: "e", recipe: { _ in nil }).first { $0.appID == 730 }?.status
        }
        XCTAssertEqual(status(.init(steamRunning: true)), .installing(fraction: 0.4))
        XCTAssertEqual(status(.init(steamRunning: true, gameFolders: ["csgo"])), .running)
    }

    func testActivityFromCommandLines() {
        var a = WindowsEnvironment.Activity()
        for arguments in [
            [#"C:\Program Files (x86)\Steam\steam.exe"#, "-silent"],
            [#"C:\Program Files (x86)\Steam\bin\cef\cef.win7x64\steamwebhelper.exe"#],
            [#"C:\Program Files (x86)\Steam\steamapps\common\Deadlock\game\bin\win64\deadlock.exe"#, "-steam"],
            [#"C:\Program Files (x86)\Steam\steamapps\common\Steamworks Shared\_CommonRedist\vc.exe"#],
            [#"C:\windows\system32\services.exe"#],
        ] { a.add(.init(arguments: arguments)) }
        XCTAssertEqual(a, .init(steamRunning: true, gameFolders: ["deadlock"]))
    }

    func testDownloadTally() throws {
        let json = #"{"id":"e","displayName":"E","arch":"x86_64","minMacOS":"14.0","components":{"a":{"kind":"w","url":"https://x.test/a","sha256":"0","size":3000000},"b":{"kind":"w","url":"https://x.test/b","sha256":"0","size":1000000},"b2":{"kind":"w","url":"https://x.test/b","sha256":"0","size":1000000}}}"#
        let t = DownloadTally(manifest: try JSONDecoder().decode(EngineManifest.self, from: Data(json.utf8)))
        let a = URL(string: "https://x.test/a")!, now = Date()
        XCTAssertEqual(t.total, 4_000_000, "an archive used twice counts once")
        XCTAssertTrue(t.update(url: a, received: 1_000_000, now: now))
        XCTAssertEqual(t.fraction, 0.25)
        XCTAssertFalse(t.update(url: a, received: 2_000_000, now: now.addingTimeInterval(0.1)), "too soon to show")
        XCTAssertEqual(t.fraction, 0.5)
        _ = t.update(url: a, received: 9_000_000)
        XCTAssertEqual(t.detail, "Downloading, 3 of 4 MB")
        t.finish(URL(string: "https://x.test/b")!)
        XCTAssertEqual(t.fraction, 1)
    }

    // MARK: Setup

    actor World {
        var done: Set<SetupStep> = [], performed: [SetupStep] = [], states: [SetupStep: StepState] = [:], failing: SetupStep?
        func fail(at s: SetupStep?) { failing = s }
        func reset() { performed = [] }
        func perform(_ s: SetupStep) throws { performed.append(s); if s == failing { throw HighballError.missing("x") }; done.insert(s) }
        func note(_ s: SetupStep, _ st: StepState) { states[s] = st }
    }

    func testStepsRunInOrderAndResume() async {
        let w = World()
        let p = SetupPipeline(isDone: { await w.done.contains($0) }, perform: { try await w.perform($0) }, report: { await w.note($0, $1) })
        await w.fail(at: .windows)
        let first = await p.run { Messages.friendly($0, during: $1) }
        XCTAssertFalse(first)
        var performed = await w.performed, states = await w.states
        XCTAssertEqual(performed, [.rosetta, .engine, .windows])
        XCTAssertEqual(states[.engine], .done)
        XCTAssertEqual(states[.windows], .failed(message: Messages.friendly(HighballError.missing("x"), during: .windows)))
        XCTAssertNil(states[.steam])

        await w.fail(at: nil); await w.reset()
        let second = await p.run { _, _ in "" }
        XCTAssertTrue(second)
        performed = await w.performed; states = await w.states
        XCTAssertEqual(performed, [.windows, .steam], "finished steps are not repeated")
        XCTAssertTrue(SetupStep.allCases.allSatisfy { states[$0] == .done })
        await w.reset()
        _ = await p.run { _, _ in "" }
        performed = await w.performed
        XCTAssertEqual(performed, [])
    }

    func testStopsAtTheAskedStepAndCancelLeavesItWaiting() async {
        let w = World()
        let p = SetupPipeline(isDone: { await w.done.contains($0) }, perform: { try await w.perform($0) }, report: { await w.note($0, $1) })
        _ = await p.run(through: .engine) { _, _ in "" }
        let performed = await w.performed
        XCTAssertEqual(performed, [.rosetta, .engine])

        let slow = SetupPipeline(isDone: { $0 != .windows }, perform: { _ in try await Task.sleep(for: .seconds(30)) }, report: { await w.note($0, $1) })
        let task = Task { await slow.run { _, _ in "" } }
        try? await Task.sleep(for: .milliseconds(100))
        task.cancel()
        let finished = await task.value
        let state = await w.states[.windows]
        XCTAssertFalse(finished)
        XCTAssertEqual(state, .waiting)
    }

    func testSetupLockIsExclusive() {
        let a = SetupLock(home: temp)
        XCTAssertNotNil(a)
        XCTAssertNil(SetupLock(home: temp))
        withExtendedLifetime(a) {}
    }

    func testNoAppleComponentIsEverInstalled() throws {
        let m = EngineInstaller.trimmed(try EngineManifest.load(from: shipped().appending(path: "engine-manifest.json")))
        try m.validate()
        XCTAssertFalse(m.components.keys.contains { $0.contains("d3dmetal") })
        XCTAssertTrue(m.components.values.allSatisfy { $0.acceptance == nil })
        XCTAssertNil(m.components["winetricks"], "it downloads files that nobody has pinned")
        XCTAssertTrue(["wine", "runtime", "dxmt"].allSatisfy { m.components[$0] != nil })
        XCTAssertNil(m.acceptedLicenses)
    }

    // MARK: Isolation and settings

    func testPathsNeverFallBackToHighball() async {
        setenv("HIGHBALL_HOME", "/tmp/should-not-be-used", 1); defer { unsetenv("HIGHBALL_HOME") }
        XCTAssertTrue(LanternHome.paths(home: nil).home.path.hasSuffix("Application Support/Lantern"))
        let backend = LiveBackend(home: temp, resources: temp)
        XCTAssertEqual(backend.paths.home.path, temp.standardizedFileURL.path)
        let logs = await backend.logsFolder(), data = await backend.dataFolder()
        XCTAssertTrue(logs.path.hasPrefix(temp.standardizedFileURL.path) && data == backend.paths.home)
    }

    func testEveryKitTypeIsGivenItsPaths() throws {
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appending(path: "Sources/LanternCore")
        for file in try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) where file.pathExtension == "swift" {
            let text = try String(contentsOf: file, encoding: .utf8)
            for type in ["EngineStore", "BottleStore", "WineRunner", "RecipeRunner"] {
                for m in text.matches(of: try Regex("\\b\(type)\\((?!paths:)")) { XCTFail("\(file.lastPathComponent): \(text[m.range]) without paths") }
            }
            XCTAssertFalse(text.contains("HighballPaths()"), file.lastPathComponent)
        }
    }

    func testSettingsPersistAndReachTheEnvironment() async {
        let backend = LiveBackend(home: temp, resources: temp)
        var s = PlaySettings(); s.graphics = .dxvk; s.fpsCap = 60; s.showPerformanceHUD = true; s.retina = true
        await backend.update(settings: s)
        let again = await LiveBackend(home: temp, resources: temp).currentSnapshot()
        XCTAssertEqual(again.settings, s)
        var b = BottleSettings(name: "Games", engineID: "e")
        s.apply(to: &b)
        XCTAssertTrue(b.metalHUD && b.fpsCap == 60 && b.renderer == .dxvk && b.rendererExplicit)
        PlaySettings().apply(to: &b)
        XCTAssertTrue(!b.metalHUD && b.fpsCap == 0 && b.renderer == .dxmt && !b.rendererExplicit)
        s.fpsCap = 0
        XCTAssertNil(s.normalized.fpsCap)
    }

    func testActionsBeforeSetupExplainThemselves() async {
        let backend = LiveBackend(home: temp, resources: temp)
        await backend.play(appID: 730)
        var s = await backend.currentSnapshot()
        XCTAssertEqual(s.problem, Messages.finishSetup)
        await backend.clearProblem()
        await backend.stopEverything()
        s = await backend.currentSnapshot()
        XCTAssertNil(s.problem)
        XCTAssertFalse(s.isReady || s.steamRunning)
        XCTAssertTrue(s.games.isEmpty && s.hasLooked && !s.isSignedIn)
        XCTAssertEqual(s.guideStep, .downloadSteam)
    }

    func testStreamStartsWithTheCurrentSnapshot() async {
        let backend = LiveBackend(home: temp, resources: temp)
        for await s in await backend.snapshots() { XCTAssertEqual(s.steps.count, 4); break }
    }

    /// Against the engine installed on this Mac, when there is one. Builds the plan, starts nothing.
    func testLaunchPlanWithTheRealEngine() throws {
        let engine = try installedEngine()
        var settings = PlaySettings(); settings.fpsCap = 60
        var bottle = Bottle(url: temp.appending(path: "Games"), settings: BottleSettings(name: "Games", engineID: engine.id))
        settings.apply(to: &bottle.settings)
        let plan = try LaunchPlan.make(appID: 730, title: "CS2", entry: nil, settings: settings, bottle: bottle, engine: engine)
        XCTAssertEqual(plan.arguments, ["-silent", "-applaunch", "730"])
        XCTAssertEqual(plan.environment["WINEMSYNC"], "1")
        XCTAssertEqual(plan.launchEnvironment["DXMT_CONFIG"], "d3d11.preferredMaxFrameRate=60;")
        XCTAssertTrue(plan.environment["WINEDLLPATH_PREPEND"]?.contains("dxmt") == true)
        XCTAssertFalse(plan.environment.values.contains { $0.contains("/Highball/") || $0.lowercased().contains("d3dmetal") })
    }
}
