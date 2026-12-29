import AppKit
import LanternCore
import SwiftUI

/// Work that must never show a window: `--render <folder>` writes every screen to PNG,
/// `--check` drives the model against scripted data.
enum Headless {
    static let usage = """
        \(AppVersion.name)
        Without an option it opens the app.

          --render <folder>   draw every screen to pictures, without a window
          --check             drive the app against made-up data, without a window
          --preview <scene>   open the app with made-up data; nothing real is touched
                              \(PreviewScene.allCases.map(\.rawValue).joined(separator: " "))
          --help              this text
        """

    static func value(after flag: String, in arguments: [String]) -> String? {
        guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }

    @MainActor static func render(to folder: URL) {
        run {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let sizes = [CGSize(width: 1100, height: 720), CGSize(width: 900, height: 600)]
            for scene in PreviewScene.allCases {
                for game in scene.snapshot.games {
                    if let url = game.heroURL { _ = await ArtStore.shared.load(url, maxPixel: 1920) }
                    if let url = game.capsuleURL { _ = await ArtStore.shared.load(url, maxPixel: 360) }
                }
                let model = await loaded(scene)
                model.selectedID = scene.selectedID
                if scene == .starting { model.performPrimary() }
                if scene == .firstStart { model.openSteam() }
                for size in sizes {
                    await write(RootView(model: model).overlay(alignment: .topLeading) { MockWindowButtons() },
                                size: size, to: folder.appending(path: "\(scene.rawValue)-\(Int(size.width)).png"))
                }
            }
            for (name, stage) in PreviewScene.stages {
                let model = await loaded(.deadlock, stage: stage)
                model.selectedID = PreviewScene.deadlock.selectedID
                for size in sizes {
                    await write(RootView(model: model).overlay(alignment: .topLeading) { MockWindowButtons() }, size: size, to: folder.appending(path: "stage-\(name)-\(Int(size.width)).png"))
                }
            }
            let outdated = await loaded(.library, updates: await newerVersion())
            for size in sizes {
                await write(RootView(model: outdated).overlay(alignment: .topLeading) { MockWindowButtons() }, size: size, to: folder.appending(path: "update-\(Int(size.width)).png"))
            }
            if let version = outdated.updates.offered { await write(UpdateSteps(version: version), size: CGSize(width: 320, height: 240), to: folder.appending(path: "update-steps.png")) }
            await write(HelpSettings(model: outdated).tint(Theme.ember), size: CGSize(width: SettingsView.size.width, height: 640), to: folder.appending(path: "settings-help-update.png"))
            for (name, words) in [("search", ""), ("search-store", "divine cyber")] {
                let model = await loaded(.library)
                model.isSearching = true; model.searchWords = words
                while !model.isLibraryLoaded || model.storeSearch == .searching { try? await Task.sleep(for: .milliseconds(5)) }
                for item in model.results.mine + model.results.store { if let url = item.game.capsuleURL { _ = await ArtStore.shared.load(url, maxPixel: 360) } }
                for size in sizes {
                    await write(RootView(model: model).overlay(alignment: .topLeading) { MockWindowButtons() }, size: size, to: folder.appending(path: "\(name)-\(Int(size.width)).png"))
                }
            }
            let samples = [PreviewScene.problem, .macSteam].flatMap { scene in
                [scene.snapshot.problem.map { Notice(kind: .problem, text: $0) }, scene == .macSteam ? Notice(kind: .macSteam, text: "Steam for Mac is open and can block sign-in here. Quit it before you open Steam in Lantern.") : nil].compactMap { $0 }
            }
            await write(NoticeList(notices: samples, dismiss: { _ in }, silence: { _ in }), size: CGSize(width: 340, height: 220), to: folder.appending(path: "messages.png"))
            for (id, height) in [(730, 280.0), (1_422_450, 110)] {
                guard let note = PreviewScene.library.snapshot.games.first(where: { $0.appID == id }).flatMap(GameNote.about) else { return false }
                await write(GameNoteView(note: note), size: CGSize(width: 340, height: height), to: folder.appending(path: "note-\(id).png"))
            }
            for (name, isSaved, pin) in [("family-view", false, nil), ("family-view-saved", true, nil), ("family-view-shown", true, "4071")] as [(String, Bool, String?)] {
                await write(FamilyViewSheet(isSaved: isSaved, reveal: { (nil, nil) }, save: { _ in nil }, startsWith: pin).background(Theme.raised).tint(Theme.ember), size: CGSize(width: 400, height: 310), to: folder.appending(path: "\(name).png"))
            }
            await write(PictureSettings(settings: .constant(.init())).tint(Theme.ember), size: SettingsView.size, to: folder.appending(path: "settings-picture.png"))
            for (name, state) in [("downloading", StepState.running(fraction: 0.4, detail: "Downloading, 14 of 35 MB")), ("failed", .failed(message: "DXMT 0.81 could not be downloaded. Lantern tries again by itself. Until then games use the older DXMT."))] {
                await write(PictureSettings(settings: .constant(.init()), newerDXMT: state).tint(Theme.ember), size: SettingsView.size, to: folder.appending(path: "settings-picture-\(name).png"))
            }
            var older = PlaySettings(); older.graphics = .engineDXMT
            await write(PictureSettings(settings: .constant(older)).tint(Theme.ember), size: SettingsView.size, to: folder.appending(path: "settings-picture-older.png"))
            await write(SpeedSettings(settings: .constant(.init())).tint(Theme.ember), size: SettingsView.size, to: folder.appending(path: "settings-speed.png"))
            await write(HelpSettings(model: await loaded(.installing)).tint(Theme.ember), size: SettingsView.size, to: folder.appending(path: "settings-help.png"))
            await drawUninstall(to: folder)
            await write(CreditsView().tint(Theme.ember), size: SettingsView.size, to: folder.appending(path: "credits.png"))
            return true
        }
    }

    @MainActor static func check() {
        run {
            var passed = true
            @MainActor func expect(_ condition: Bool, _ what: String) {
                print(condition ? "ok   \(what)" : "FAIL \(what)")
                if !condition { passed = false }
            }
            @MainActor func wait(_ condition: @MainActor () -> Bool) async -> Bool {
                for _ in 0..<800 { if condition() { return true }; try? await Task.sleep(for: .milliseconds(10)) }
                return false
            }
            @MainActor func status(_ model: LanternModel) -> GameInfo.Status? { model.selectedGame?.status }

            var model = await loaded(.welcome)
            model.setUp()
            expect(model.isSettingUp, "setup shows as working at once")
            _ = await wait { model.snapshot.steps[.engine] != nil }
            model.cancelSetUp()
            expect(await wait { !model.isSettingUp } && !model.snapshot.isReady, "cancel stops setup")
            model.setUp()
            expect(await wait { model.snapshot.isReady && !model.isSettingUp }, "setup resumes and finishes")

            model = await loaded(.library)
            model.performPrimary()
            expect(model.activity == .starting(appID: 730, title: "Counter-Strike 2"), "play shows as starting at once")
            expect(await wait { status(model) == .running } && model.activity == nil, "play reaches running")
            model.stopEverything()
            expect(await wait { status(model) == .ready }, "stop everything")
            model.selectNeighbor(-1)
            expect(model.selectedGame?.appID == 730, "first game stays put")
            model.selectNeighbor(1)
            expect(model.selectedGame?.appID == 1_422_450, "next game")
            model.selectNeighbor(99)
            expect(model.selectedGame?.appID == 367_520, "last game stays put, and the row holds only downloaded games")
            model.select(413_150)
            model.performPrimary()
            expect(await wait { status(model)?.isInstalling == true }, "install starts")
            expect(await wait { status(model) == .ready }, "install finishes")

            _ = await wait { model.activity == nil }
            model.isSearching = true
            expect(await wait { model.isLibraryLoaded && model.results.mine.count >= 6 }, "search opens on the whole library")
            model.searchWords = "eye divine"
            expect(await wait { model.storeSearch == .done }, "the store answers")
            model.searchWords = "divine cyber"
            expect(await wait { model.storeSearch == .done && model.results.store.count == 2 }, "store results show")
            if let eye = model.results.store.first {
                model.open(eye)
                expect(!model.isSearching && model.selectedGame?.appID == 91_700 && model.visitedOffer?.price == "$4.99", "a store game opens as a page with its price")
                expect(PrimaryAction(game: model.selectedGame!, activity: nil, offer: model.visitedOffer).kind == .store, "and leads to Steam, never to a purchase")
            }
            expect(SearchTitle("E.Y.E: Divine Cybermancy").matches(SearchTitle("eye divine")) && !SearchTitle("Portal 2").matches(SearchTitle("eye")), "search ignores punctuation")
            expect(searchOrderHolds(), "search shows downloaded games first, then names that start with the words, then the rest by name")
            expect(model.searchWords.isEmpty, "closing the search clears it")
            _ = await model.savePIN("0000")
            expect(model.hasPIN, "a PIN can be saved")
            expect(await model.revealPIN().pin == "0000", "and looked at")
            expect(await model.testPIN() == .works && model.activity == nil, "and tested")
            expect(PINField.clean("12a345") == "1234" && PINField.clean("٣x") == "", "the PIN takes four digits and nothing else")
            _ = await model.savePIN(nil); expect(!model.hasPIN, "and removed")
            model.select(730); model.performPrimary()
            _ = await wait { status(model) == .running && model.activity == nil }
            model.stopGame()
            expect(await wait { status(model) == .ready } && model.snapshot.steamRunning, "Stop Game leaves Steam open")

            var settings = model.snapshot.settings
            for cap in [30, 60, 90, 120] { settings.fpsCap = cap; model.update(settings) }
            try? await Task.sleep(for: .milliseconds(100))
            expect(model.snapshot.settings.fpsCap == 120, "quick setting changes land in order")
            var chosen = PlaySettings()
            chosen.fpsCap = 60; chosen.retina = true; chosen.graphics = .dxvk; chosen.recordFrameTimes = true; chosen.warnsAboutOtherApps = false
            var usual = PlaySettings()
            usual.recordFrameTimes = true; usual.warnsAboutOtherApps = false
            expect(PictureSettings.recommended(chosen) == usual, "Use Recommended resets the picture and leaves the other tabs alone")

            model = await loaded(.problem)
            model.dismissProblem()
            expect(await wait { model.snapshot.problem == nil }, "problem can be dismissed")

            model = await loaded(.macSteam)
            expect(model.unread == 1 && !model.showingNotices, "a notice waits behind the bell")
            model.showingNotices = true
            expect(model.unread == 0 && model.notices.count == 1, "reading it clears the number and keeps the message")
            if let notice = model.notices.first { model.silence(notice) }
            expect(model.notices.isEmpty && !model.showingNotices, "never show again hides it for good")
            model.showSilencedAgain()
            expect(model.notices.count == 1, "and Settings can bring it back")
            model = await loaded(.problem)
            expect(model.showingNotices, "a problem opens the bell by itself")

            model = await loaded(.fresh)
            expect(model.isSteamNew, "Steam's first start is announced")
            model.openSteam()
            expect(await wait { !model.isSteamNew }, "and not again afterwards")

            func steam(_ running: Bool, _ opening: Bool, _ activity: Activity?) -> String { let b = SteamButton(.init(steamRunning: running, opening: opening), activity: activity); return b.label + (b.isEnabled ? "" : ", busy") }
            expect(steam(false, false, nil) == "Open Steam" && steam(false, false, .openingSteam) == "Opening Steam, busy", "a closed Steam can be opened, once")
            expect(steam(true, true, nil) == "Opening Steam, busy", "one that is opening is busy, whoever started it")
            expect(steam(true, false, nil) == "View Steam" && steam(true, false, .openingSteam) == "View Steam, busy", "an open one is viewed, and never said to open")
            expect(steam(false, false, .testingPIN) == "Open Steam, busy", "and nothing is pressed while Lantern is busy")
            model = await loaded(.library)
            model.openSteam()
            expect(model.steamButton.kind == .opening && !model.steamButton.isEnabled, "the click shows at once")
            expect(await wait { model.steamButton == SteamButton(.init(steamRunning: true), activity: nil) }, "and ends as View Steam")
            model.stopEverything()
            expect(await wait { model.steamButton.kind == .open }, "after Stop it is Open Steam again")

            model = await loaded(.library)
            expect(!model.isNoteDue, "no game note opens by itself in a check")
            for (what, open) in [("messages", { $0.showingNotices = true }), ("search", { $0.isSearching = true }), ("the PIN sheet", { $0.addingPIN = true }),
                                 ("another game", { $0.select(1_422_450) }), ("Play", { $0.performPrimary() })] as [(String, (LanternModel) -> Void)] {
                model = await loaded(.library)
                model.openNote = 730; open(model)
                expect(model.openNote == nil, "\(what) closes an open note")
            }
            await checkNoteIsRemembered(expect)

            expect(QuitQuestion(isSettingUp: false, activity: nil) == nil, "quitting with a game open asks nothing")
            expect(QuitQuestion(isSettingUp: true, activity: nil) != nil && QuitQuestion(isSettingUp: false, activity: .openingSteam) != nil, "quitting during Lantern's own work asks first")
            model = await loaded(.library)
            model.receive(.began(appID: 730, title: "Counter-Strike 2"))
            expect(model.activity == .starting(appID: 730, title: "Counter-Strike 2"), "a start after Family View shows as starting")
            model.receive(.ended)
            expect(model.activity == nil, "and is over when it is over")
            model.openSteam()
            model.receive(.began(appID: 730, title: "Counter-Strike 2")); model.receive(.ended)
            expect(model.activity == .openingSteam, "it never hides what the player asked for")

            for (name, stage) in PreviewScene.stages {
                model = await loaded(.deadlock, stage: stage)
                model.select(1_422_450)
                guard let game = model.selectedGame else { expect(false, name); continue }
                let action = PrimaryAction(game: game, activity: nil, launch: model.snapshot.launch)
                expect(action.kind == (stage.isOver || stage.canRetry ? .play : .none) && action.label != "Running" && action.note == stage.note, "\(name): the button says what is known, and only a start that is over can be tried again")
                model.dismissProblem()
                expect(model.launch(of: game)?.stage == stage && model.isStarting == !stage.isOver, "\(name): it stays without the message behind the bell")
                let other = model.snapshot.games.first { $0.appID == 730 }!
                expect(PrimaryAction(game: other, activity: nil, launch: model.snapshot.launch).label == "Play", "\(name): another game's button is its own")
                model.requestStop()
                if !stage.isOver, !stage.isOpening { expect(await wait { model.snapshot.launch == nil } && !model.confirmingStop, "\(name): Stop ends it at once") }
            }
            model = await loaded(.deadlock, stage: .needsPIN("Enter your PIN", canRetry: false))
            model.openSteam()
            expect(model.activity == nil && model.snapshot.launch != nil, "opening Steam while it waits for a PIN keeps the wait")

            await checkUninstall(expect)
            await checkUpdateButton(expect)
            expect(await clickIsLogged(), "a click has one number in the interface's and the game's log")

            for size in [CGSize(width: 1100, height: 720), CGSize(width: 900, height: 600), CGSize(width: 1728, height: 1050)] {
                if let ratio = worstContrast(size: size) {
                    expect(ratio >= 4.5, "text over pure white art at \(Int(size.width))x\(Int(size.height)): \(ratio.formatted(.number.precision(.fractionLength(1)))):1")
                } else { expect(false, "contrast could not be measured") }
            }
            return passed
        }
    }

    /// Two runs of the app with the same memory. It lives in this process only, never in the player's settings.
    @MainActor private static func checkNoteIsRemembered(_ expect: @MainActor (Bool, String) -> Void) async {
        guard let memory = MemoryDefaults(suiteName: "lantern-check") else { return expect(false, "no memory for the check") }
        var model = await loaded(.library, defaults: memory)
        model.isSearching = true
        expect(!model.isNoteDue, "a note waits while the search is open")
        model.isSearching = false
        model.openNoteByItself()
        expect(model.openNote == 730 && model.silenced.isEmpty, "then it opens, and counts as shown only once it is on screen")
        model.noteAppeared(appID: 730); model.openNote = nil
        expect(!model.isNoteDue && !model.hidesNotices, "it doesn't open again, and isn't a hidden message")
        model.showSilencedAgain()
        model = await loaded(.library, defaults: memory)
        expect(!model.isNoteDue, "nor after a restart, even when hidden messages were brought back")
        model.select(1_422_450)
        expect(model.isNoteDue, "another game's note still has its turn")
    }

    /// A model on scripted data, once its first snapshot is in. Without `defaults` it remembers nothing.
    @MainActor static func loaded(_ scene: PreviewScene, stage: PlayStage? = nil, defaults: UserDefaults? = nil, updates: UpdateChecker? = nil) async -> LanternModel {
        let model = LanternModel(backend: PreviewBackend(scene: scene, stage: stage), defaults: defaults, updates: updates)
        model.start()
        while !model.hasLoaded { try? await Task.sleep(for: .milliseconds(5)) }
        return model
    }

    private static func searchOrderHolds() -> Bool {
        func game(_ id: Int, _ title: String, isOwned: Bool = true) -> CatalogGame { CatalogGame(appID: id, title: title, isOwned: isOwned) }
        let owned = [game(1, "Left 4 Dead 2"), game(2, "Dead Cells"), game(3, "Déad Space"), game(4, "Red Dead"), game(5, "Deadlock"), game(6, "Portal 10"), game(7, "Portal 2")]
        let installed = [GameInfo(appID: 1, title: "Left 4 Dead 2", status: .ready), GameInfo(appID: 5, title: "Deadlock", status: .running),
                         GameInfo(appID: 2, title: "Dead Cells", status: .notInstalled), GameInfo(appID: 8, title: "Dead by Daylight", status: .ready)]
        let store = [game(9, "Dead Rising", isOwned: false), game(2, "Dead Cells", isOwned: false), game(8, "Dead by Daylight", isOwned: false)]
        var titles = SearchTitles()
        func order(_ words: String) -> [[Int]] {
            let found = SearchResults.make(words: words, owned: owned, installed: installed, store: store, titles: &titles)
            return [found.mine.map(\.id), found.store.map(\.id)]
        }
        return order(" dead ") == [[8, 5, 1, 2, 3, 4], [9]] && order("") == [[8, 5, 1, 2, 3, 7, 6, 4], []] && order("dead") == order(" DEAD! ")
            && order("zzz") == [[], [9, 8]]
    }

    /// Presses Play on a throwaway, empty data folder. The backend refuses at once: nothing is set up.
    @MainActor private static func clickIsLogged() async -> Bool {
        let home = FileManager.default.temporaryDirectory.appending(path: "lantern-check-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: home) }
        let log = RunLog(home: home)
        let model = LanternModel(backend: LiveBackend(home: home, log: log), defaults: nil, log: log)
        model.start()
        for _ in 0..<600 where model.snapshot.games.isEmpty { try? await Task.sleep(for: .milliseconds(10)) }
        let ready = GameInfo(appID: 730, title: "Counter-Strike 2", status: .ready)
        model.play(ready)
        for _ in 0..<600 where model.activity != nil { try? await Task.sleep(for: .milliseconds(10)) }
        log.close(reason: "check over")
        guard let run = log.currentFolder else { return false }
        func text(_ file: String) -> String { (try? String(contentsOf: run.appending(path: file), encoding: .utf8)) ?? "" }
        return text("app.log").contains("ui.play  act=1 ") && text("game-730.log").contains("play.start  act=1 ") && text("problems.log").contains("play.failed  act=1 ")
    }

    /// The lowest text contrast in the details block with an all-white hero behind it.
    @MainActor private static func worstContrast(size: CGSize) -> Double? {
        guard let context = CGContext(data: nil, width: 192, height: 62, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 192, height: 62))
        guard let white = context.makeImage(), let bitmap = bitmap(of: LitArt(art: Art(image: white), size: size), size: size) else { return nil }
        guard let text = luminance(NSColor(Theme.text)), let secondary = luminance(NSColor(Theme.secondary)) else { return nil }
        // Distances from the window's bottom edge to the top of the title and advice, then the facts line.
        var worst = Double.infinity
        for (color, top) in [(text, 352.0), (secondary, 278.0)] {
            for row in stride(from: size.height - top, to: size.height, by: 4) {
                guard let behind = luminance(bitmap.colorAt(x: Int(size.width), y: Int(row * 2))) else { return nil }
                worst = min(worst, (color + 0.05) / (behind + 0.05))
            }
        }
        return worst
    }

    static func luminance(_ color: NSColor?) -> Double? {
        guard let c = color?.usingColorSpace(.sRGB) else { return nil }
        func linear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(c.redComponent) + 0.7152 * linear(c.greenComponent) + 0.0722 * linear(c.blueComponent)
    }

    @MainActor private static func run(_ work: @escaping @MainActor () async -> Bool) {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        app.appearance = NSAppearance(named: .darkAqua)
        Task { @MainActor in exit(await work() ? 0 : 1) }
        RunLoop.main.run()
    }

    @MainActor static func write(_ view: some View, size: CGSize, to url: URL) async {
        let host = host(view, size: size)
        try? await Task.sleep(for: .milliseconds(60))
        host.layoutSubtreeIfNeeded()
        do {
            try capture(host)?.representation(using: .png, properties: [:])?.write(to: url)
            print(url.path)
        } catch { print("FAIL \(url.path): \(error.localizedDescription)") }
    }

    @MainActor static func bitmap(of view: some View, size: CGSize) -> NSBitmapImageRep? { capture(host(view, size: size)) }

    /// A view that belongs to no window.
    @MainActor private static func host(_ view: some View, size: CGSize) -> NSView {
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height).environment(\.colorScheme, .dark))
        host.appearance = NSAppearance(named: .darkAqua)
        host.frame = CGRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        return host
    }

    @MainActor static func capture(_ host: NSView) -> NSBitmapImageRep? {
        let size = host.bounds.size
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
                                            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        bitmap.size = size
        host.cacheDisplay(in: host.bounds, to: bitmap)
        return bitmap
    }
}

private extension BackendSnapshot {
    init(steamRunning: Bool, opening: Bool) { self.init(steamRunning: steamRunning); steamOpening = opening }
}

/// Settings that are never written to disk.
final class MemoryDefaults: UserDefaults {
    private var values: [String: Any] = [:]
    override func object(forKey key: String) -> Any? { values[key] }
    override func stringArray(forKey key: String) -> [String]? { values[key] as? [String] }
    override func bool(forKey key: String) -> Bool { values[key] as? Bool ?? false }
    override func integer(forKey key: String) -> Int { values[key] as? Int ?? 0 }
    override func set(_ value: Any?, forKey key: String) { values[key] = value }
    override func set(_ value: Int, forKey key: String) { values[key] = value }
    override func set(_ value: Bool, forKey key: String) { values[key] = value }
}

/// Stands in for the real window buttons, so renders show what the art has to share space with.
private struct MockWindowButtons: View {
    var body: some View {
        HStack(spacing: 8) {
            ForEach([0xFF5F57, 0xFEBC2E, 0x28C840] as [UInt32], id: \.self) { Circle().fill(Color(hex: $0)).frame(width: 12, height: 12) }
        }
        .padding(.leading, 20)
        .padding(.top, 14)
    }
}
