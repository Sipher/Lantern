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

    func testWhichDXMTALaunchGets() {
        let folder = home.appending(path: "graphics/dxmt-0.81/dxmt/wine")
        func choice(_ wanted: Bool, _ state: NewerDXMT.State, downloading: Bool = false) -> DXMTChoice { .make(wanted: wanted, downloading: downloading, folder: folder) { state } }
        XCTAssertEqual(DXMTChoice.make(wanted: false, downloading: false, folder: folder) { XCTFail("off looks at nothing"); return .whole }, .engine)
        XCTAssertEqual(choice(true, .whole).folder, folder); XCTAssertEqual(choice(true, .whole).name, "0.81"); XCTAssertFalse(choice(true, .whole).tells)
        for state in [NewerDXMT.State.missing, .damaged("x86_64-windows/d3d11.dll")] {
            XCTAssertNil(choice(true, state).folder); XCTAssertTrue(choice(true, state).tells); XCTAssertNotNil(choice(true, state).trouble)
        }
        XCTAssertNil(choice(true, .missing, downloading: true).folder); XCTAssertFalse(choice(true, .missing, downloading: true).tells)
    }

    /// Against the engine on this Mac, when there is one. Builds environments, starts nothing.
    func testSteamAndGamesGetTheSameOneAndAChangeRestartsSteam() throws {
        let engine = try installedEngine(), settings = PlaySettings(), db = try shippedGames()
        var bottle = Bottle(url: home.appending(path: "Games"), settings: BottleSettings(name: "Games", engineID: engine.id))
        settings.apply(to: &bottle.settings)
        let folder = NewerDXMT(paths: paths).folder
        let newer = DXMTChoice(folder: folder, trouble: nil, tells: false), broken = DXMTChoice(folder: nil, trouble: "missing", tells: true)
        func plan(_ dxmt: DXMTChoice, _ s: PlaySettings = settings, id: Int = 730) throws -> LaunchPlan {
            try LaunchPlan.make(appID: id, title: "", entry: db[id], settings: s, bottle: bottle, engine: engine, dxmt: dxmt)
        }
        func window(_ dxmt: DXMTChoice, windowMode: Bool = false) throws -> [String: String] {   // as WineRunner hands it to steam.exe
            let start = try SteamWindowStart.make(signedIn: true, windowMode: windowMode, settings: settings, bottle: bottle, engine: engine, dxmt: dxmt)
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
        for id in [730, 1_422_450] {
            XCTAssertNil(reason(try window(newer), try plan(newer, id: id)), "Open Steam, then Play")
            XCTAssertNil(reason(try window(.engine), try plan(.engine, id: id)))
            XCTAssertNotNil(reason(try window(.engine), try plan(newer, id: id)), "turned on")
            XCTAssertNotNil(reason(try window(newer), try plan(.engine, id: id)), "turned off")
        }
        XCTAssertTrue(try window(newer, windowMode: true)["WINEDLLPATH_PREPEND"]?.contains(own) == true, "the way out has the engine's own")
        // Without usable files, and with it off, everything is as before.
        for same in [broken, .engine] {
            let p = try plan(same), usual = try LaunchPlan.make(appID: 730, title: "", entry: db[730], settings: settings, bottle: bottle, engine: engine)
            XCTAssertEqual(p.environment, usual.environment); XCTAssertEqual(p.launchEnvironment, usual.launchEnvironment)
            XCTAssertNil(p.launchEnvironment["WINEDLLPATH_PREPEND"])
        }
        var dxvk = settings; dxvk.graphics = .dxvk
        XCTAssertEqual(try plan(newer, dxvk).environment, try plan(.engine, dxvk).environment, "another graphics method is unaffected"); XCTAssertNil(try plan(newer, dxvk).dxmt)
    }

    // MARK: The switch

    private func wait(_ backend: LiveBackend, _ done: (BackendSnapshot) -> Bool) async -> BackendSnapshot {
        var s = await backend.snapshot
        for _ in 0..<500 where !done(s) { try? await Task.sleep(for: .milliseconds(10)); s = await backend.snapshot }
        return s
    }
    private var saved: PlaySettings { PlaySettings.load(from: home.appending(path: "settings.json")) }

    func testTheSwitchFetchesOnceAndIsSavedWhenTheFilesAreThere() async throws {
        let dxmt = try made(), backend = LiveBackend(home: home, resources: temp, log: .disabled, newerDXMT: dxmt)
        var settings = PlaySettings(); settings.newerDXMT = true
        await backend.update(settings: settings)
        XCTAssertFalse(saved.newerDXMT && dxmt.state() != .whole, "a quit in the middle leaves it off")
        var s = await wait(backend) { $0.newerDXMT == .done }
        XCTAssertEqual(s.newerDXMT, .done); XCTAssertTrue(s.settings.newerDXMT); XCTAssertTrue(saved.newerDXMT)
        var choice = await backend.chooseDXMT(); XCTAssertEqual(choice.folder, dxmt.folder)
        // Damaged later: the engine's own, and the player hears it once.
        try Data("bad".utf8).write(to: dxmt.folder.appending(path: "x86_64-windows/d3d11.dll"))
        choice = await backend.chooseDXMT(); s = await backend.snapshot
        XCTAssertNil(choice.folder); XCTAssertEqual(s.problem, Messages.newerDXMTUnusable)
        await backend.clearProblem(); _ = await backend.chooseDXMT(); s = await backend.snapshot; XCTAssertNil(s.problem)
        // Another setting doesn't fetch it; off and on does.
        settings.fpsCap = 60; await backend.update(settings: settings); XCTAssertNotEqual(dxmt.state(), .whole)
        settings.newerDXMT = false; await backend.update(settings: settings); XCTAssertFalse(saved.newerDXMT)
        choice = await backend.chooseDXMT(); XCTAssertEqual(choice, .engine)
        settings.newerDXMT = true; await backend.update(settings: settings)
        _ = await wait(backend) { $0.newerDXMT == .done }
        XCTAssertEqual(dxmt.state(), .whole); XCTAssertTrue(saved.newerDXMT); XCTAssertEqual(saved.fpsCap, 60)
    }

    func testAFailedDownloadTurnsItselfOffAndSaysWhy() async throws {
        var dxmt = try made(); dxmt.archive = .init(url: dxmt.archive.url, sha256: String(repeating: "0", count: 64), size: dxmt.archive.size)
        let backend = LiveBackend(home: home, resources: temp, log: .disabled, newerDXMT: dxmt)
        var settings = PlaySettings(); settings.newerDXMT = true; settings.retina = true
        await backend.update(settings: settings)
        let s = await wait(backend) { if case .failed = $0.newerDXMT { true } else { false } }
        guard case let .failed(message) = s.newerDXMT else { return XCTFail("\(s.newerDXMT)") }
        XCTAssertTrue(message.contains("not used")); XCTAssertFalse(s.settings.newerDXMT); XCTAssertFalse(saved.newerDXMT); XCTAssertTrue(saved.retina)
    }

    func testOffWhileItDownloadsStaysOff() async throws {
        let dxmt = try made(), backend = LiveBackend(home: home, resources: temp, log: .disabled, newerDXMT: dxmt)
        var on = PlaySettings(); on.newerDXMT = true
        for _ in 0..<5 { await backend.update(settings: on); await backend.update(settings: PlaySettings()) }
        try await Task.sleep(for: .milliseconds(300))
        let s = await backend.snapshot
        XCTAssertFalse(s.settings.newerDXMT); XCTAssertEqual(s.newerDXMT, .waiting); XCTAssertFalse(saved.newerDXMT)
    }

    func testItIsOffForEverybodyAndForOldSettings() throws {
        XCTAssertFalse(PlaySettings().newerDXMT)
        XCTAssertFalse(try JSONDecoder().decode(PlaySettings.self, from: Data(#"{"graphics":"dxmt"}"#.utf8)).newerDXMT)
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
