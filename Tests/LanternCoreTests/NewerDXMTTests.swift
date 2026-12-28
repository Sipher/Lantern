@testable import HighballKit
import XCTest
@testable import LanternCore

/// The newer DXMT: which one a launch gets, and what is refused. Uses small archives made here, never the network or a Steam.
final class NewerDXMTTests: TempFolderTests {
    override var firstFolder: String { "home" }
    private var home: URL { temp.appending(path: "home") }
    private var paths: HighballPaths { LanternHome.paths(home: home) }
    private let contents = ["x86_64-windows/d3d11.dll": "new 64", "i386-windows/d3d11.dll": "new 32", "x86_64-unix/winemetal.so": "new mac"]

    /// An archive with these files under v0.81, and a NewerDXMT that is locked to it.
    private func made(_ extra: [String: String] = [:], arguments: [String] = [], change: [String: String] = [:]) throws -> NewerDXMT {
        let fm = FileManager.default, tree = temp.appending(path: "tree-\(UUID().uuidString)")
        for (name, text) in contents.merging(change, uniquingKeysWith: { $1 }).merging(extra, uniquingKeysWith: { $1 }) {
            let file = tree.appending(path: "v0.81/\(name)")
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: file)
        }
        let file = temp.appending(path: "a-\(UUID().uuidString).tar.gz")
        try Shell.run("/usr/bin/tar", ["-czf", file.path, "-C", tree.path] + arguments + ["v0.81"])
        let store = EngineStore(paths: paths)
        let digests = try contents.mapValues { text in
            let one = temp.appending(path: "one"); try Data(text.utf8).write(to: one); return try store.sha256(of: one)
        }
        let size = try XCTUnwrap(fm.attributesOfItem(atPath: file.path)[.size] as? Int)
        return NewerDXMT(paths: paths, archive: .init(url: file, sha256: try store.sha256(of: file), size: size), files: digests)
    }
    private func fetch(_ dxmt: NewerDXMT) async -> Error? { do { try await dxmt.fetch { _, _ in }; return nil } catch { return error } }
    private var leftovers: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: home.appending(path: "graphics").path)) ?? []).filter { $0.hasPrefix(".unpack") } }

    // MARK: The archive

    func testOnlyTheLockedFilesAreTaken() async throws {
        let dxmt = try made(["aarch64-windows/d3d11.dll": "arm", "x86_64-windows/other.dll": "x"])
        XCTAssertEqual(dxmt.state(), .missing)
        let failed = await fetch(dxmt); XCTAssertNil(failed)
        XCTAssertEqual(dxmt.state(), .whole)
        let found = try FileManager.default.subpathsOfDirectory(atPath: dxmt.folder.path).filter { $0.contains("/") }
        XCTAssertEqual(Set(found), Set(contents.keys)); XCTAssertEqual(leftovers, [])
        XCTAssertFalse(dxmt.folder.path.contains("/engines/"), "a new engine must not take it away")
    }

    func testAnArchiveThatIsNotTheLockedOneIsNeverUnpacked() async throws {
        let good = try made()
        var other = good; other.archive = .init(url: good.archive.url, sha256: String(repeating: "0", count: 64), size: good.archive.size)
        XCTAssertThrowsError(try other.unpack(good.archive.url)); let first = await fetch(other); XCTAssertNotNil(first)
        other.archive = .init(url: good.archive.url, sha256: good.archive.sha256, size: good.archive.size + 1)
        let second = await fetch(other)
        guard case .checksumMismatch? = second as? HighballError else { return XCTFail("\(String(describing: second))") }
        XCTAssertEqual(good.state(), .missing); XCTAssertEqual(leftovers, [])
    }

    func testPathsThatLeadOutsideAreRefused() async throws {
        for (name, isBad) in [("v0.81/a.dll", false), ("v0.81/a..b/c", false), ("/v0.81/a", true), ("../a", true), ("v0.81/../../a", true), ("v0.81\\..\\a", true), ("..", true)] {
            XCTAssertEqual(NewerDXMT.unsafeEntry(in: ["v0.81/", name]) != nil, isBad, name)
        }
        // Real archives: bsdtar's -s renames one entry on the way in, -P keeps a leading slash.
        for name in ["../../escaped.dll", "/tmp/lantern-escaped.dll"] {
            let dxmt = try made(["x86_64-windows/evil.dll": "x"], arguments: ["-P", "-s", ",.*evil.dll,\(name),"])
            XCTAssertTrue(try Shell.capture("/usr/bin/tar", ["-tzf", dxmt.archive.url.path]).contains(name), "the archive is as bad as meant")
            let error = await fetch(dxmt)
            XCTAssertTrue("\(String(describing: error))".contains("leads outside"), "\(String(describing: error))")
            XCTAssertEqual(dxmt.state(), .missing); XCTAssertEqual(leftovers, [])
        }
    }

    func testAWrongOrMissingFileInTheArchiveIsRefusedAndTheOldOnesStay() async throws {
        let good = try made(), first = await fetch(good); XCTAssertNil(first)
        let wrong = try made(change: ["x86_64-windows/d3d11.dll": "something else"])
        XCTAssertThrowsError(try wrong.unpack(wrong.archive.url))
        XCTAssertEqual(good.state(), .whole); XCTAssertEqual(leftovers, [])
    }

    func testDamageIsSeenAndFetchedAgain() async throws {
        let dxmt = try made(), dll = dxmt.folder.appending(path: "x86_64-windows/d3d11.dll"), fm = FileManager.default
        func damage(_ how: () throws -> Void) async throws {
            let before = await fetch(dxmt); XCTAssertNil(before); XCTAssertEqual(dxmt.state(), .whole)
            try how()
            guard case .damaged = dxmt.state() else { return XCTFail("\(dxmt.state())") }
        }
        try await damage { try Data("bad".utf8).write(to: dll) }
        try await damage { try fm.removeItem(at: dll) }
        try await damage { try Data("x".utf8).write(to: dxmt.folder.appending(path: "x86_64-windows/d3d9.dll")) }
        try await damage {   // the right bytes behind a link can change later
            let away = temp.appending(path: "away"); try? fm.removeItem(at: away)
            try fm.moveItem(at: dll, to: away); try fm.createSymbolicLink(at: dll, withDestinationURL: away)
        }
        let last = await fetch(dxmt); XCTAssertNil(last); XCTAssertEqual(dxmt.state(), .whole)
    }

    func testTheLockedFilesAreIntelOnly() {
        XCTAssertEqual(NewerDXMT.lockedFiles.count, 11)
        XCTAssertTrue(NewerDXMT.lockedFiles.keys.allSatisfy { $0.hasPrefix("i386-windows/") || $0.hasPrefix("x86_64-") })
    }

    // MARK: The decision

    func testWhatALaunchCanHave() {
        let folder = home.appending(path: "graphics/dxmt-0.81/dxmt/wine")
        func choice(_ state: NewerDXMT.State, isChosen: Bool = false, downloading: Bool = false) -> DXMTChoice {
            .make(wanted: true, isChosen: isChosen, downloading: downloading, folder: folder) { state }
        }
        XCTAssertEqual(DXMTChoice.make(wanted: false, isChosen: false, downloading: false, folder: folder) { XCTFail("not wanted looks at nothing"); return .whole }, .engine)
        XCTAssertEqual(choice(.whole).folder, folder); XCTAssertEqual(choice(.whole).name, "0.81")
        XCTAssertEqual(choice(.whole, downloading: true).folder, folder, "the look after a start is no download")
        for state in [NewerDXMT.State.missing, .damaged("x86_64-windows/d3d11.dll")] {
            XCTAssertNil(choice(state).folder); XCTAssertNotNil(choice(state).trouble)
            XCTAssertFalse(choice(state).tells, "Automatic doesn't nag"); XCTAssertTrue(choice(state, isChosen: true).tells)
            XCTAssertNil(choice(state, isChosen: true, downloading: true).folder); XCTAssertFalse(choice(state, isChosen: true, downloading: true).tells)
        }
    }

    func testTheGamesThatNeedTheEnginesOwn() throws {
        let db = try shippedGames(), text = try String(contentsOf: shipped().appending(path: "db-games/gold-mining-simulator-2-demo.json"), encoding: .utf8)
        XCTAssertEqual(Set(NewerDXMT.unfit.keys), [2_698_780, 3_626_940, 2_885_380, 2_591_280, 460_920])
        for (id, slug) in [2_698_780: "contractville", 3_626_940: "gold-mining-simulator-2-demo", 2_591_280: "f1-manager-2024", 460_920: "steep"] { XCTAssertEqual(db[id]?.id, slug) }
        XCTAssertNil(db[2_885_380], "it has an entry now: read it"); XCTAssertTrue(text.contains("full game Steam 2885380"))
        func choice(_ setting: PlaySettings.Graphics, _ entry: GameDBEntry?) -> GameRules.GraphicsChoice { GameRules.graphics(setting: setting, entry: entry, osMajor: 26) { $0 == .dxmt || $0 == .dxvk } }
        for (id, why) in NewerDXMT.unfit where db[id] != nil {
            let found = choice(.automatic, db[id])
            XCTAssertEqual(found.renderer, .dxmt); XCTAssertFalse(found.newerDXMT); XCTAssertTrue(found.reason.contains(why), found.reason)
            XCTAssertTrue(choice(.newerDXMT, db[id]).newerDXMT, "a choice by name wins"); XCTAssertEqual(choice(.dxvk, db[id]).renderer, .dxvk)
        }
        for entry in [db[730], db[1_422_450], nil] {
            XCTAssertTrue(choice(.automatic, entry).newerDXMT); XCTAssertTrue(choice(.newerDXMT, entry).newerDXMT)
            XCTAssertEqual(choice(.engineDXMT, entry).renderer, .dxmt); XCTAssertFalse(choice(.engineDXMT, entry).newerDXMT)
        }
        let other = try XCTUnwrap(db.byAppID.values.first { $0.effectiveRenderer(osMajor: 26) == .dxvk })
        XCTAssertEqual(choice(.automatic, other).renderer, .dxvk, "Automatic follows the database"); XCTAssertFalse(choice(.automatic, other).newerDXMT)
    }

    func testAnUnfitGameIsFoundWithoutAnEntry() throws {
        // The full Gold Mining Simulator 2 has none, so the app id has to do.
        let engine = try installedEngine(), folder = NewerDXMT(paths: paths).folder
        let bottle = Bottle(url: home.appending(path: "Games"), settings: BottleSettings(name: "Games", engineID: engine.id))
        let plan = try LaunchPlan.make(appID: 2_885_380, title: "", entry: nil, settings: PlaySettings(), bottle: bottle, engine: engine, newer: .init(folder: folder, trouble: nil, tells: false))
        XCTAssertEqual(plan.dxmt, "engine"); XCTAssertTrue(plan.graphicsReason.contains("Gold Mining")); XCTAssertNil(plan.launchEnvironment["WINEDLLPATH_PREPEND"])
    }

    /// Against the engine on this Mac, when there is one. Builds environments, starts nothing.
    func testSteamAndGamesGetTheSameOneAndAChangeRestartsSteam() throws {
        let engine = try installedEngine(), settings = PlaySettings(), db = try shippedGames()
        var bottle = Bottle(url: home.appending(path: "Games"), settings: BottleSettings(name: "Games", engineID: engine.id))
        settings.apply(to: &bottle.settings)
        let folder = NewerDXMT(paths: paths).folder
        let newer = DXMTChoice(folder: folder, trouble: nil, tells: false), broken = DXMTChoice(folder: nil, trouble: "missing", tells: true)
        func plan(_ dxmt: DXMTChoice, _ s: PlaySettings = settings, id: Int = 730) throws -> LaunchPlan {
            try LaunchPlan.make(appID: id, title: "", entry: db[id], settings: s, bottle: bottle, engine: engine, newer: dxmt)
        }
        func window(_ dxmt: DXMTChoice, windowMode: Bool = false) throws -> [String: String] {   // as WineRunner hands it to steam.exe
            let start = try SteamWindowStart.make(signedIn: true, windowMode: windowMode, settings: settings, bottle: bottle, engine: engine, newer: dxmt)
            var env = try bottle.environment(engine: engine, renderer: start.renderer, extra: start.environment)
            env[SteamRestart.customEnvironmentKeysMarker] = SteamRestart.encodeCustomEnvironmentKeys(bottle.settings.customEnvironmentKeys + Array(start.environment.keys), in: env)
            return env
        }
        func reason(_ live: [String: String], _ p: LaunchPlan) -> String? {
            SteamRestart.reason(live: live, wanted: p.environment, wantedRenderer: p.graphics, custom: bottle.settings.customEnvironmentKeys + Array(p.launchEnvironment.keys))
        }
        let own = try XCTUnwrap(engine.rendererDir("dxmt")).appending(path: "wine").path
        let before = try XCTUnwrap(plan(.engine).environment["WINEDLLPATH_PREPEND"]), after = try XCTUnwrap(plan(newer).environment["WINEDLLPATH_PREPEND"])
        XCTAssertTrue(before.contains(own))
        XCTAssertEqual(after, before.replacingOccurrences(of: own, with: folder.path), "only DXMT's place changes")
        XCTAssertEqual(SteamRestart.rendererName(ofLive: try plan(newer).environment), "dxmt")
        XCTAssertEqual(try plan(newer).graphics, "dxmt"); XCTAssertEqual(try plan(newer).dxmt, "0.81"); XCTAssertEqual(try plan(.engine).dxmt, "engine")
        var older = settings; older.graphics = .engineDXMT
        XCTAssertEqual(try plan(newer, older).dxmt, "engine"); XCTAssertEqual(try plan(newer, older).environment, try plan(.engine).environment)
        XCTAssertEqual(try plan(newer, id: 460_920).dxmt, "engine"); XCTAssertNotNil(reason(try window(newer), try plan(newer, id: 460_920)), "Steep gets a Steam of its own")
        for id in [730, 1_422_450] {
            XCTAssertNil(reason(try window(newer), try plan(newer, id: id)), "Open Steam, then Play")
            XCTAssertNil(reason(try window(.engine), try plan(.engine, id: id)))
            XCTAssertNotNil(reason(try window(.engine), try plan(newer, id: id)), "0.81 has arrived")
            XCTAssertNotNil(reason(try window(newer), try plan(newer, older, id: id)), "the older one was chosen")
        }
        XCTAssertTrue(try window(newer, windowMode: true)["WINEDLLPATH_PREPEND"]?.contains(own) == true, "the way out has the engine's own")
        // Without usable files everything is as with the engine's own.
        for same in [broken, .engine] {
            let p = try plan(same), usual = try LaunchPlan.make(appID: 730, title: "", entry: db[730], settings: settings, bottle: bottle, engine: engine)
            XCTAssertEqual(p.environment, usual.environment); XCTAssertEqual(p.launchEnvironment, usual.launchEnvironment)
            XCTAssertNil(p.launchEnvironment["WINEDLLPATH_PREPEND"])
        }
        var dxvk = settings; dxvk.graphics = .dxvk
        XCTAssertEqual(try plan(newer, dxvk).environment, try plan(.engine, dxvk).environment, "another graphics method is unaffected"); XCTAssertNil(try plan(newer, dxvk).dxmt)
    }

    // MARK: The download

    private func wait(_ backend: LiveBackend, _ done: (BackendSnapshot) -> Bool) async -> BackendSnapshot {
        var s = await backend.snapshot
        for _ in 0..<500 where !done(s) { try? await Task.sleep(for: .milliseconds(10)); s = await backend.snapshot }
        return s
    }
    private func hasFailed(_ s: BackendSnapshot) -> Bool { if case .failed = s.newerDXMT { true } else { false } }
    private var saved: PlaySettings { PlaySettings.load(from: home.appending(path: "settings.json")) }
    private func broken(_ dxmt: NewerDXMT) -> NewerDXMT {   // nothing is at its address
        var out = dxmt; out.archive = .init(url: temp.appending(path: "nothing.tar.gz"), sha256: dxmt.archive.sha256, size: dxmt.archive.size); return out
    }
    /// A backend that takes its setup for done, without an engine.
    private func backend(_ dxmt: NewerDXMT, resources: URL? = nil) async -> LiveBackend {
        let b = LiveBackend(home: home, resources: resources ?? temp, log: .disabled, newerDXMT: dxmt)
        await b.pretendSetUp()
        return b
    }

    func testItComesByItselfAfterAStart() async throws {
        let dxmt = try made(), b = await backend(dxmt)
        var choice = await b.chooseDXMT(); XCTAssertNil(choice.folder)
        await b.keepNewerDXMT()
        var s = await wait(b) { $0.newerDXMT == .done }
        XCTAssertEqual(s.newerDXMT, .done); XCTAssertEqual(dxmt.state(), .whole); XCTAssertNil(s.problem)
        choice = await b.chooseDXMT(); XCTAssertEqual(choice.folder, dxmt.folder)
        // Damaged later: this launch has the engine's own, nobody is told, and it is fetched again.
        try Data("bad".utf8).write(to: dxmt.folder.appending(path: "x86_64-windows/d3d11.dll"))
        choice = await b.chooseDXMT(); s = await b.snapshot; XCTAssertNil(choice.folder); XCTAssertNil(s.problem)
        await b.keepNewerDXMT()
        for _ in 0..<500 where dxmt.state() != .whole { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(dxmt.state(), .whole)
    }

    func testItIsNotFetchedBesideAGameBeforeSetupOrUnwanted() async throws {
        let dxmt = try made(), fresh = LiveBackend(home: home, resources: temp, log: .disabled, newerDXMT: dxmt)
        await fresh.keepNewerDXMT(); var fetch = await fresh.dxmtFetch; XCTAssertNil(fetch, "setup brings it")
        let b = await backend(dxmt)
        await b.change { $0.games = [GameInfo(appID: 1, title: "", status: .running)] }
        await b.keepNewerDXMT(); fetch = await b.dxmtFetch; XCTAssertNil(fetch)
        await b.change { $0.games = [] }
        for graphics in [PlaySettings.Graphics.dxvk, .engineDXMT] {
            var s = PlaySettings(); s.graphics = graphics
            await b.update(settings: s); await b.keepNewerDXMT(); fetch = await b.dxmtFetch; XCTAssertNil(fetch)
            let choice = await b.chooseDXMT(); XCTAssertEqual(choice, .engine)
        }
        XCTAssertEqual(dxmt.state(), .missing)
    }

    func testAFailedDownloadKeepsTheSettingAndWaitsAnHour() async throws {
        let b = await backend(broken(try made()))
        await b.keepNewerDXMT()
        var s = await wait(b, hasFailed)
        XCTAssertTrue(hasFailed(s)); XCTAssertNil(s.problem, "no nagging")
        let next = await b.dxmtLookAt; XCTAssertEqual(next.timeIntervalSinceNow, 3600, accuracy: 60)
        var choice = await b.chooseDXMT(); XCTAssertNil(choice.folder)
        await b.keepNewerDXMT(); let fetch = await b.dxmtFetch; XCTAssertNil(fetch, "a Play doesn't shorten the hour")
        // Chosen by name: tried again at once, and the player hears once that it isn't there.
        var settings = PlaySettings(); settings.graphics = .newerDXMT; settings.retina = true
        await b.update(settings: settings)
        let again = await b.dxmtFetch; XCTAssertNotNil(again); await again?.value
        XCTAssertEqual(saved, settings)
        choice = await b.chooseDXMT(); s = await b.snapshot; XCTAssertNil(choice.folder); XCTAssertEqual(s.problem, Messages.newerDXMTUnusable)
        await b.clearProblem(); _ = await b.chooseDXMT(); s = await b.snapshot; XCTAssertNil(s.problem)
    }

    func testAnotherFileAtTheAddressIsNotFetchedEveryHour() async throws {
        var dxmt = try made(); dxmt.archive = .init(url: dxmt.archive.url, sha256: String(repeating: "0", count: 64), size: dxmt.archive.size)
        let b = await backend(dxmt)
        await b.keepNewerDXMT()
        let s = await wait(b, hasFailed), next = await b.dxmtLookAt
        guard case let .failed(message) = s.newerDXMT else { return XCTFail("\(s.newerDXMT)") }
        XCTAssertTrue(message.contains("not used")); XCTAssertEqual(next, .distantFuture); XCTAssertEqual(dxmt.state(), .missing)
    }

    func testChangingTheMethodWhileItDownloads() async throws {
        let dxmt = try made(), b = await backend(dxmt)
        var other = PlaySettings(); other.graphics = .dxvk
        for _ in 0..<5 { await b.update(settings: other); await b.update(settings: PlaySettings()) }
        await b.update(settings: other)
        try await Task.sleep(for: .milliseconds(300))
        let s = await b.snapshot; XCTAssertEqual(s.newerDXMT, .waiting); XCTAssertEqual(saved.graphics, .dxvk)
        await b.update(settings: PlaySettings())
        let done = await wait(b) { $0.newerDXMT == .done }; XCTAssertEqual(done.newerDXMT, .done); XCTAssertEqual(dxmt.state(), .whole)
    }

    // MARK: Setup

    /// Empty files where a whole engine has its own.
    private func fakeEngine(_ resources: URL) throws {
        let id = try EngineInstaller(paths: paths, resources: resources).manifest().id, root = paths.engine(id), fm = FileManager.default
        for file in InstalledEngine.requiredFiles + ["renderers/dxmt/wine/x", "renderers/dxvk/wine/x"] {
            let url = root.appending(path: file)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true); try Data().write(to: url)
        }
        try fm.copyItem(at: resources.appending(path: ResourceLocator.manifestName), to: root.appending(path: "manifest.json"))
    }

    func testSetupBringsIt() async throws {
        guard Rosetta.works() else { throw XCTSkip("no Rosetta") }
        let resources = try shipped(); try fakeEngine(resources)
        let dxmt = try made(), b = LiveBackend(home: home, resources: resources, log: .disabled, newerDXMT: dxmt)
        let ok = await b.setUp(through: .engine), s = await b.snapshot
        XCTAssertTrue(ok); XCTAssertEqual(s.steps[.engine], .done); XCTAssertEqual(s.newerDXMT, .done); XCTAssertEqual(dxmt.state(), .whole)
    }

    func testSetupFinishesWithoutIt() async throws {
        guard Rosetta.works() else { throw XCTSkip("no Rosetta") }
        let resources = try shipped(); try fakeEngine(resources)
        let b = LiveBackend(home: home, resources: resources, log: .disabled, newerDXMT: broken(try made()))
        let ok = await b.setUp(through: .engine), s = await b.snapshot, next = await b.dxmtLookAt
        XCTAssertTrue(ok); XCTAssertEqual(s.steps[.engine], .done); XCTAssertTrue(hasFailed(s)); XCTAssertNil(s.problem)
        XCTAssertEqual(next.timeIntervalSinceNow, 3600, accuracy: 60)
        let choice = await b.chooseDXMT(); XCTAssertNil(choice.folder); XCTAssertFalse(choice.tells)
    }

    func testSetupsBarCountsBothDownloads() throws {
        let manifest = try EngineInstaller(paths: paths, resources: try shipped()).manifest()
        let alone = DownloadTally(manifest: manifest), both = DownloadTally(manifest: manifest, more: 35_092_578)
        XCTAssertEqual(both.total, alone.total + 35_092_578)
        for c in manifest.components.values { both.finish(c.url) }
        XCTAssertLessThan(try XCTUnwrap(both.fraction), 0.9); XCTAssertEqual(both.detail, DownloadTally.detail(alone.total, of: both.total))
        XCTAssertEqual(both.total / 1_000_000, 316, "README.md and the pictures say so")
    }

    // MARK: Settings of older versions

    func testOldSettingsMoveOver() throws {
        func graphics(_ json: String) throws -> PlaySettings.Graphics { try JSONDecoder().decode(PlaySettings.self, from: Data(json.utf8)).graphics }
        for (json, wanted) in [("{}", .automatic), (#"{"graphics":"automatic"}"#, .automatic), (#"{"graphics":"automatic","newerDXMT":false}"#, .automatic),
                               (#"{"graphics":"automatic","newerDXMT":true}"#, .automatic), (#"{"newerDXMT":true}"#, .automatic),
                               (#"{"graphics":"dxmt","newerDXMT":true}"#, .newerDXMT), (#"{"graphics":"dxmt","newerDXMT":false}"#, .newerDXMT), (#"{"graphics":"dxmt"}"#, .newerDXMT),
                               (#"{"graphics":"dxvk"}"#, .dxvk), (#"{"graphics":"dxvk","newerDXMT":true}"#, .dxvk), (#"{"graphics":"dxvk","newerDXMT":false}"#, .dxvk),
                               (#"{"graphics":7}"#, .automatic)] as [(String, PlaySettings.Graphics)] {
            XCTAssertEqual(try graphics(json), wanted, json)
        }
        for choice in PlaySettings.Graphics.allCases {
            var s = PlaySettings(); s.graphics = choice
            XCTAssertEqual(try JSONDecoder().decode(PlaySettings.self, from: JSONEncoder().encode(s)), s)
            XCTAssertNotEqual(choice.rawValue, "dxmt", "that word is taken")
        }
        XCTAssertEqual(PlaySettings().graphics, .automatic)
    }

    /// The real archive, when somebody downloaded it: LANTERN_DXMT names it. Nothing is fetched.
    func testTheRealArchive() async throws {
        guard let path = ProcessInfo.processInfo.environment["LANTERN_DXMT"] else { throw XCTSkip("LANTERN_DXMT is not set") }
        let locked = NewerDXMT.locked
        let dxmt = NewerDXMT(paths: paths, archive: .init(url: URL(fileURLWithPath: path), sha256: locked.sha256, size: locked.size))
        let failed = await fetch(dxmt); XCTAssertNil(failed)
        let clock = ContinuousClock().measure { XCTAssertEqual(dxmt.state(), .whole) }
        print("checked 11 files in \(clock)")
    }
}

private extension LiveBackend {
    func pretendSetUp() { change { for step in SetupStep.allCases { $0.steps[step] = .done } } }
}
