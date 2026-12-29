import XCTest
@testable import HighballKit
@testable import LanternCore

/// Uninstalling, on a made-up Mac inside the test's folder: a user's home, a Trash, a disk and an app. `Uninstaller` has no default for any
/// of them, and a `LiveBackend` without one refuses, so no test can reach the real ones.
final class UninstallTests: TempFolderTests {
    private let fm = FileManager.default
    private var user: URL { temp.appending(path: "user") }
    private var home: URL { Uninstaller.usualHome(of: user) }
    private var trash: URL { temp.appending(path: "trash") }
    private var app: URL { temp.appending(path: "Applications/Lantern.app") }
    private var bottle: URL { home.appending(path: "bottles/Games") }

    private func write(_ text: String, _ url: URL) throws {
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }
    private func read(_ url: URL) -> String? { try? String(contentsOf: url, encoding: .utf8) }
    private func isThere(_ url: URL) -> Bool { LogFolder.kind(url) != .missing }
    private func inTrash(_ name: String) -> URL { trash.appending(path: name) }

    /// A rename, which is what macOS's Trash does on one disk.
    private func uninstaller(otherCopy: Bool = false, trash how: (@Sendable (URL) throws -> Void)? = nil) -> Uninstaller {
        let trash = self.trash
        return Uninstaller(userHome: user, bundle: app, otherCopyRuns: { otherCopy }, trash: how ?? { url in
            let taken = LogFolder.kind(trash.appending(path: url.lastPathComponent)) != .missing   // the data and the pictures are both called Lantern
            try FileManager.default.moveItem(at: url, to: trash.appending(path: url.lastPathComponent + (taken ? "-1" : "")))
        })
    }

    /// Everything Lantern leaves, neighbours with nearly the same names, and the player's own folders with links to them from Windows.
    private func furnish() throws {
        let library = user.appending(path: "Library")
        try fm.createDirectory(at: trash, withIntermediateDirectories: true)
        for folder in ["Desktop", "Documents", "Downloads"] { try write("mine", user.appending(path: "\(folder)/letter.txt")) }
        try write("disk", temp.appending(path: "Disk/SteamLibrary/steamapps/common/Other/game.exe"))
        try write(manifest(20, "Other", 5_000), temp.appending(path: "Disk/SteamLibrary/steamapps/appmanifest_20.acf"))

        try write("", bottle.appending(path: ".lantern-ready"))
        try Bottle(url: bottle, settings: BottleSettings(name: "Games", engineID: "e")).save()
        try write("pin", home.appending(path: "family-view-pin"))
        try write("{}", home.appending(path: "settings.json"))
        let steam = bottle.appending(path: "drive_c/Program Files (x86)/Steam")
        try write("exe", steam.appending(path: "steam.exe"))
        try write(manifest(10, "Inside", 1_000), steam.appending(path: "steamapps/appmanifest_10.acf"))
        try write(#""libraryfolders" { "1" { "path" "D:\\SteamLibrary" } }"#, steam.appending(path: "steamapps/libraryfolders.vdf"))
        let drives = bottle.appending(path: "dosdevices"), windowsUser = bottle.appending(path: "drive_c/users/player")
        for folder in [drives, windowsUser] { try fm.createDirectory(at: folder, withIntermediateDirectories: true) }
        try fm.createSymbolicLink(atPath: drives.appending(path: "c:").path, withDestinationPath: "../drive_c")
        try fm.createSymbolicLink(atPath: drives.appending(path: "z:").path, withDestinationPath: "/")
        try fm.createSymbolicLink(atPath: drives.appending(path: "d:").path, withDestinationPath: temp.appending(path: "Disk").path)
        for folder in ["Desktop", "Documents", "Downloads"] { try fm.createSymbolicLink(at: windowsUser.appending(path: folder), withDestinationURL: user.appending(path: folder)) }

        try write("art", library.appending(path: "Caches/Lantern/Art/a"))
        try write("db", library.appending(path: "HTTPStorages/local.lantern.app/httpstorages.sqlite"))
        try write("plist", library.appending(path: "Preferences/local.lantern.app.plist"))
        for other in ["Caches/Lantern2/x", "Caches/LanternOther", "HTTPStorages/local.lantern.apple/x", "Preferences/local.lantern.app.other.plist", "Application Support/Lantern Backup/x"] { try write("other", library.appending(path: other)) }
        try makeApp()
    }
    private func manifest(_ id: Int, _ name: String, _ size: Int) -> String { #""AppState" { "appid" "\#(id)" "name" "\#(name)" "installdir" "\#(name)" "StateFlags" "4" "SizeOnDisk" "\#(size)" }"# }
    private func makeApp(id: String = Uninstaller.appID) throws {
        try fm.createDirectory(at: app.appending(path: "Contents"), withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": id], format: .xml, options: 0).write(to: app.appending(path: "Contents/Info.plist"))
    }
    private func problem(_ home: URL, volumes: [URL] = []) -> String? { Uninstaller.problem(home: home, userHome: user, volumes: volumes) }

    // MARK: The list

    func testTheListIsExact() {
        let u = URL(fileURLWithPath: "/Users/someone"), a = URL(fileURLWithPath: "/Applications/Lantern.app")
        XCTAssertEqual(Uninstaller.paths(home: Uninstaller.usualHome(of: u), userHome: u, app: a).map(\.path), [
            "/Users/someone/Library/Application Support/Lantern", "/Users/someone/Library/Caches/Lantern", "/Users/someone/Library/HTTPStorages/local.lantern.app",
            "/Users/someone/Library/Preferences/local.lantern.app.plist", "/Applications/Lantern.app"])
        XCTAssertEqual(Uninstaller.paths(home: URL(fileURLWithPath: "/x/home"), userHome: u, app: nil).map(\.path).first, "/x/home")
        XCTAssertEqual(Uninstaller.paths(home: u, userHome: u, app: nil).count, 4)
    }

    func testOnlyAnInstalledLanternMoves() throws {
        try makeApp()
        XCTAssertEqual(Uninstaller.place(of: app), .movable(app))
        for (bundle, readOnly) in [(app, true), (temp.appending(path: "no.app"), false), (temp!, false)] {
            guard case .stays = Uninstaller.place(of: bundle, isReadOnly: readOnly) else { return XCTFail(bundle.path) }
        }
        try makeApp(id: "local.lantern.apple")
        guard case .stays = Uninstaller.place(of: app) else { return XCTFail("another app") }
        try makeApp()
        for folder in [".build-pack/app", "AppTranslocation/X/d"] {
            let copy = temp.appending(path: "\(folder)/Lantern.app")
            try fm.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.copyItem(at: app, to: copy)
            guard case .stays = Uninstaller.place(of: copy) else { return XCTFail(folder) }
        }
    }

    // MARK: The folder

    func testAFolderThatIsNotSurelyLanternsIsRefused() throws {
        try furnish()
        XCTAssertNil(problem(home))
        for place in [user, user.appending(path: "Documents"), user.appending(path: "Library"), user.appending(path: "Library/Application Support"), temp!, URL(fileURLWithPath: "/"),
                      URL(fileURLWithPath: "/Users"), URL(fileURLWithPath: "/System/Volumes/Data"), temp.appending(path: "Disk"), home.appending(path: "settings.json")] {
            XCTAssertNotNil(problem(place), place.path)
        }
        // Even one that looks like a Lantern home in every other way.
        for place in [user, user.appending(path: "Documents")] {
            try write("", place.appending(path: "bottles/Games/.lantern-ready"))
            if place != user { try fm.removeItem(at: place.appending(path: "letter.txt")) }
            XCTAssertNotNil(problem(place), place.path)
        }
        XCTAssertNotNil(problem(home, volumes: [home.appending(path: "bottles")]), "a disk is mounted in it")
        XCTAssertNotNil(problem(user.appending(path: "Library/../Documents/../../user")), "another way to write the same folder")
    }

    func testAChosenFolderMustBeAHomeAndNothingElse() throws {
        try furnish()
        let chosen = temp.appending(path: "Elsewhere")
        try write("{}", chosen.appending(path: "settings.json"))
        XCTAssertNotNil(problem(chosen), "no Windows environment made by Lantern")
        try write("", chosen.appending(path: "bottles/Games/.lantern-ready"))
        XCTAssertNil(problem(chosen))
        try write("mine", chosen.appending(path: "thesis.txt"))
        XCTAssertNotNil(problem(chosen), "it is shared with other files")
    }

    // MARK: Links

    func testMovingTheFolderNeverTouchesWhatItsLinksLeadTo() throws {
        try furnish()
        let (moved, left) = uninstaller().move(Uninstaller.paths(home: home, userHome: user, app: app))
        XCTAssertEqual(moved.count, 5); XCTAssertEqual(left, [])
        for folder in ["Desktop", "Documents", "Downloads"] {
            XCTAssertEqual(read(user.appending(path: "\(folder)/letter.txt")), "mine")
            XCTAssertEqual(LogFolder.kind(inTrash("Lantern/bottles/Games/drive_c/users/player/\(folder)")), .link, "the link went, as a link")
        }
        XCTAssertEqual(read(temp.appending(path: "Disk/SteamLibrary/steamapps/common/Other/game.exe")), "disk")
        for letter in ["c:", "d:", "z:"] { XCTAssertEqual(LogFolder.kind(inTrash("Lantern/bottles/Games/dosdevices/\(letter)")), .link) }
    }

    func testALinkOnTheListGoesAloneAndItsTargetStays() throws {
        try furnish()
        let real = temp.appending(path: "BigDisk/LanternData")
        try fm.createDirectory(at: real.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.moveItem(at: home, to: real)
        try fm.createSymbolicLink(at: home, withDestinationURL: real)
        XCTAssertNil(problem(home))
        XCTAssertEqual(Uninstaller.size(of: home), 0)
        XCTAssertTrue(Uninstaller.stays(home: home, userHome: user, bottle: nil).contains { $0.path == real.resolvingSymlinksInPath().path }, "the player is told")
        XCTAssertEqual(uninstaller().move([home]).moved, [home])
        XCTAssertFalse(isThere(home))
        XCTAssertEqual(read(real.appending(path: "family-view-pin")), "pin")
    }

    // MARK: Failures

    func testWhenTheDataCantGoNothingElseIsTouched() throws {
        try furnish()
        let list = Uninstaller.paths(home: home, userHome: user, app: app), home = self.home
        let asked = Box<[URL]>([])
        let result = uninstaller { asked.value.append($0); throw CocoaError(.fileWriteNoPermission) }.move(list)
        XCTAssertEqual(asked.value, [home]); XCTAssertEqual(result.moved, []); XCTAssertEqual(result.left.map(\.url), [home])
        for url in list { XCTAssertTrue(isThere(url)) }
    }

    func testWhatIsStillThereWasNotMoved() throws {
        try furnish()
        let list = Uninstaller.paths(home: home, userHome: user, app: app), app = self.app, move = uninstaller().trash
        let result = uninstaller { if $0 != app { try move($0) } }.move(list)   // says yes and does nothing
        XCTAssertEqual(result.left.map(\.url), [app]); XCTAssertEqual(result.moved.count, 4)
        XCTAssertTrue(isThere(app))
    }

    // MARK: The whole way

    private func backend(_ uninstaller: Uninstaller?, log: RunLog = .disabled) -> LiveBackend { LiveBackend(home: home, resources: home.appending(path: "none"), log: log, uninstaller: uninstaller) }

    func testEverythingGoesAndNothingComesBack() async throws {
        try furnish()
        let log = RunLog(home: home), backend = backend(uninstaller(), log: log)
        let looks = Task { for await _ in await backend.snapshots() {} }
        defer { looks.cancel() }
        let overview = await backend.uninstallOverview(measuring: true)
        XCTAssertEqual(overview.games, 1, "only the one that goes"); XCTAssertEqual(overview.gameBytes, 1_000)
        XCTAssertEqual(overview.stays.map { URL(fileURLWithPath: $0).pathComponents.suffix(3).joined(separator: "/") }, ["Disk/SteamLibrary/steamapps"])
        XCTAssertNil(overview.refusal); XCTAssertNil(overview.appStays); XCTAssertGreaterThan(overview.bytes ?? 0, 0)

        guard case let .moved(report) = await backend.uninstall() else { return XCTFail("refused") }
        XCTAssertEqual(report.left, []); XCTAssertNil(report.appStays); XCTAssertGreaterThan(report.bytes, 0)
        XCTAssertEqual(Set(try fm.contentsOfDirectory(atPath: trash.path)), ["Lantern", "Lantern-1", "local.lantern.app", "local.lantern.app.plist", "Lantern.app"])

        // All that could write on the way out.
        var settings = PlaySettings(); settings.retina = true
        await backend.update(settings: settings)
        do { try await backend.setFamilyViewPIN("1234"); XCTFail("saved a PIN") } catch {}
        _ = await backend.logsFolder(); _ = await backend.currentSnapshot()
        await backend.setUp(); await backend.openSteam(); await backend.play(appID: 10)
        log.error(.steam, "too.late")
        try await Task.sleep(for: .seconds(1.5))
        log.close(reason: "quit")
        for url in Uninstaller.paths(home: home, userHome: user, app: app) { XCTAssertFalse(isThere(url), url.path) }
        XCTAssertNil(try? fm.contentsOfDirectory(atPath: home.path))
    }

    func testAFailureLeavesAUsableLantern() async throws {
        try furnish()
        let log = RunLog(home: home), backend = backend(uninstaller { _ in throw CocoaError(.featureUnsupported) }, log: log)
        guard case let .refused(why) = await backend.uninstall() else { return XCTFail("claimed success") }
        XCTAssertTrue(why.contains(home.path), why)
        var settings = PlaySettings(); settings.fpsCap = 60
        await backend.update(settings: settings)
        XCTAssertEqual(PlaySettings.load(from: home.appending(path: "settings.json")).fpsCap, 60)
        let busy = await backend.operation; XCTAssertNil(busy)
        XCTAssertTrue(text(log, "app.log").contains("uninstall.failed"), "the log goes on")
        XCTAssertEqual(read(home.appending(path: "family-view-pin")), "pin")
    }

    func testABackendWithoutAnUninstallerRefuses() async throws {
        try furnish()
        guard case .refused = await backend(nil).uninstall() else { return XCTFail() }
        let overview = await backend(nil).uninstallOverview(measuring: true)
        XCTAssertNotNil(overview.refusal); XCTAssertTrue(isThere(home))
    }

    func testNothingMovesWhileAnythingGoesOn() async throws {
        try furnish()
        func refusal(_ uninstaller: Uninstaller, _ prepare: (isolated LiveBackend) -> Void = { _ in }) async -> String? {
            let backend = backend(uninstaller)
            await prepare(backend)
            if case let .refused(why) = await backend.uninstall() { return why } else { return nil }
        }
        var why = await refusal(uninstaller(otherCopy: true)); XCTAssertEqual(why?.contains("Another copy"), true)
        why = await refusal(uninstaller()) { $0.operation = "starting Deadlock" }; XCTAssertEqual(why?.contains("still starting Deadlock"), true)
        let lock = SetupLock(home: home)
        why = await refusal(uninstaller()); XCTAssertEqual(why?.contains("setting up"), true)
        withExtendedLifetime(lock) {}
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: trash.path), []); XCTAssertTrue(isThere(home))
    }

    /// Something from Lantern's engine that doesn't belong to its environment isn't stopped, so it has to hold everything up.
    func testAProgramThatStaysHoldsEverythingUp() async throws {
        try furnish()
        // Made here, because macOS soon kills a copy of one of its own programs.
        let tool = home.appending(path: "engines/e/waiter"), source = temp.appending(path: "waiter.c")
        try write("#include <unistd.h>\nint main(void) { return (int)sleep(60); }\n", source)
        try fm.createDirectory(at: tool.deletingLastPathComponent(), withIntermediateDirectories: true)
        let compile = Process()
        compile.executableURL = URL(fileURLWithPath: "/usr/bin/cc"); compile.arguments = ["-o", tool.path, source.path]
        try compile.run(); compile.waitUntilExit()
        let p = Process()
        p.executableURL = tool
        try p.run()
        defer { p.terminate() }
        guard case let .refused(why) = await backend(uninstaller()).uninstall() else { return XCTFail("moved under a running program") }
        XCTAssertTrue(why.contains("didn't stop"), why); XCTAssertTrue(isThere(home)); XCTAssertTrue(p.isRunning)
    }

    func testTheReasonsToWait() {
        func game(_ status: GameInfo.Status) -> BackendSnapshot { BackendSnapshot(games: [GameInfo(appID: 1, title: "Deadlock", status: status)]) }
        XCTAssertNil(game(.ready).uninstallRefusal()); XCTAssertNil(game(.updateNeeded).uninstallRefusal()); XCTAssertNil(game(.notInstalled).uninstallRefusal())
        XCTAssertEqual(game(.running).uninstallRefusal()?.contains("is running"), true)
        XCTAssertEqual(game(.installing(fraction: nil)).uninstallRefusal()?.contains("downloading"), true)
        var starting = game(.ready); starting.launch = GameLaunch(appID: 1, title: "Deadlock", stage: .preparing)
        XCTAssertEqual(starting.uninstallRefusal()?.contains("is starting"), true)
        starting.launch = GameLaunch(appID: 1, title: "Deadlock", stage: .failed("no")); XCTAssertNil(starting.uninstallRefusal())
        XCTAssertNotNil(BackendSnapshot(steps: [.engine: .running(fraction: nil, detail: "")]).uninstallRefusal())
    }
}
