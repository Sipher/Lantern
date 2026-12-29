import AppKit
import LanternCore
import Observation
import SwiftUI

/// The one source of truth for the interface. Views read it and call it directly.
@MainActor @Observable
final class LanternModel {
    private(set) var snapshot = BackendSnapshot()
    /// False until the backend has looked at the disk, so setup never flashes for a ready install.
    private(set) var hasLoaded = false
    private(set) var isSettingUp = false
    private(set) var isCancellingSetUp = false
    /// The one thing the backend is busy with. Its calls return when the work is over.
    private(set) var activity: Activity? { didSet { if activity != nil { openNote = nil } } }
    private var steamOpenedBefore: Bool
    @ObservationIgnored private var steamCallReturned = false
    var confirmingStop = false
    var confirmingSteamRestart = false
    var confirmingStopGame = false
    var showingNotices = false { didSet { if showingNotices { openNote = nil; read.formUnion(notices.map(\.id)) } } }
    var read: Set<String> = []
    /// Messages the player never wants to see again, and game notes that were shown.
    var silenced: Set<String>
    /// The game whose note is open.
    var openNote: Int?
    var noteTurn = GameNoteTurn()
    var addingPIN = false { didSet { if addingPIN { openNote = nil } } }
    private(set) var hasPIN = false
    private var canEnterPIN = false
    /// Nobody is asked for a code of Steam's before the sign-in. A PIN that was saved can always be removed.
    var offersPIN: Bool { canEnterPIN && (snapshot.isSignedIn || hasPIN) }
    var isSearching = false { didSet { if isSearching != oldValue { searchToggled() } } }
    var searchWords = "" { didSet { if searchWords != oldValue { searchStore(); updateResults() } } }
    private(set) var owned: [CatalogGame] = [] { didSet { updateResults() } }
    private(set) var isLibraryLoaded = false
    private(set) var storeGames: [CatalogGame] = [] { didSet { if storeGames != oldValue { updateResults() } } }
    /// Kept up to date only while the search is open.
    private(set) var results = SearchResults()
    @ObservationIgnored private var titles = SearchTitles()
    private(set) var storeSearch = StoreSearch.idle
    /// A search result the player opened. It isn't on this Mac, so the backend doesn't list it.
    private(set) var visited: CatalogGame?
    @ObservationIgnored private var storeTask: Task<Void, Never>?
    var selectedID: Int? { didSet { defaults?.set(selectedID ?? 0, forKey: "selectedGame") } }

    @ObservationIgnored let backend: any LanternBackend
    @ObservationIgnored let log: RunLog
    /// Nil from the moment Lantern uninstalls itself.
    @ObservationIgnored var defaults: UserDefaults?
    var isUninstalling = false
    var uninstallBytes: Int64?
    let updates: UpdateChecker
    var remembers: Bool { defaults != nil }
    @ObservationIgnored private var listener: Task<Void, Never>?
    @ObservationIgnored private var ownLaunchListener: Task<Void, Never>?
    @ObservationIgnored private var lastSettingsWrite: Task<Void, Never>?

    /// Pass nil defaults to remember nothing, for renders and checks.
    init(backend: any LanternBackend, defaults: UserDefaults? = .standard, log: RunLog = .disabled, updates: UpdateChecker? = nil) {
        self.updates = updates ?? .off
        self.backend = backend
        self.log = log
        self.defaults = defaults
        steamOpenedBefore = defaults?.bool(forKey: "steamOpenedBefore") ?? false
        silenced = Set(defaults?.stringArray(forKey: "silencedNotices") ?? [])
        let saved = defaults?.integer(forKey: "selectedGame") ?? 0
        selectedID = saved == 0 ? nil : saved
    }

    func start() {
        guard listener == nil else { return }
        checkPIN()
        watchForUpdates()
        listener = Task { [weak self, backend] in
            for await next in await backend.snapshots() { self?.receive(next) }
        }
        if let backend = backend as? any StartsGamesItself {
            ownLaunchListener = Task { [weak self] in
                for await event in await backend.ownLaunches() { self?.receive(event) }
            }
        }
        Task {
            try? await Task.sleep(for: .seconds(6))
            hasLoaded = true
        }
    }

    /// Logs one click or key press under its own number, and runs the work it starts under it too.
    private func user(_ event: String, _ fields: LogFields = [:], _ work: () -> Void) {
        guard !isUninstalling else { return }
        guard log !== RunLog.disabled else { return work() }
        RunLog.$action.withValue(log.nextAction()) {
            log.info(.app, event, fields)
            work()
        }
    }

    private func receive(_ next: BackendSnapshot) {
        if let problem = next.problem, problem != snapshot.problem {
            AccessibilityNotification.Announcement(problem).post()
        }
        if next != snapshot {
            let gamesChanged = next.games != snapshot.games
            // The last game went, so the guide is back and not the page of a game picked long ago.
            if next.shelf.isEmpty, !snapshot.shelf.isEmpty { visited = nil }
            snapshot = next
            updateNotices()
            if gamesChanged { updateResults() }
            if openNote != selectedGame?.appID { openNote = nil }
        }
        rememberSteamOpened()
        if !hasLoaded, next.hasLooked { hasLoaded = true }
    }

    /// A game that starts after Family View was unlocked looks like one the player started.
    private var isOwnLaunch = false
    func receive(_ event: OwnLaunch) {
        switch event {
        case let .began(appID, title):
            guard activity == nil else { return }
            isOwnLaunch = true
            activity = .starting(appID: appID, title: title)
        case .ended:
            guard isOwnLaunch else { return }
            isOwnLaunch = false
            activity = nil
        }
    }

    // MARK: Library

    /// Nil while there is nothing to show but the guide.
    var selectedGame: GameInfo? {
        snapshot.games.first { $0.appID == selectedID }
            ?? visited.flatMap { $0.appID == selectedID ? GameInfo(visiting: $0) : nil }
            ?? shelf.first
    }
    /// Set while the game on screen isn't on the account, so it has to be bought or added first.
    var visitedOffer: StoreOffer? {
        guard let visited, visited.appID == selectedID, !visited.isOwned, !snapshot.games.contains(where: { $0.appID == visited.appID && $0.status != .notInstalled }) else { return nil }
        return StoreOffer(price: visited.price)
    }

    var shelf: [GameInfo] { snapshot.shelf }
    /// From a search result back to the guide. With games on the shelf, those lead back.
    var canLeavePage: Bool { shelf.isEmpty && selectedGame != nil }
    func leavePage() { visited = nil; select(nil) }

    func selectNeighbor(_ offset: Int) {
        let games = shelf
        guard !games.isEmpty else { return }
        guard let current = selectedGame, let index = games.firstIndex(of: current) else { return select(games[0].appID) }
        select(games[min(max(index + offset, 0), games.count - 1)].appID)
    }

    func select(_ id: Int?) {
        if id != selectedID { log.debug(.app, "ui.select", ["app": id]) }
        if id != selectedGame?.appID { openNote = nil; noteTurn.playerSelectedAnotherGame() }
        selectedID = id
    }

    func performPrimary() {
        guard let game = selectedGame else { return }
        switch PrimaryAction(game: game, activity: activity, offer: visitedOffer, launch: snapshot.launch).kind {
        case .store:
            user("ui.open_store", ["app": game.appID]) { run(.openingSteam) { [backend] in await backend.openStorePage(appID: game.appID) } }
        case .play: play(game)
        case .install:
            user("ui.install", ["app": game.appID, "title": game.title]) {
                run(.installing(appID: game.appID)) { [backend] in await backend.install(appID: game.appID) }
            }
        case .none: break
        }
    }

    func play(_ game: GameInfo) {
        user("ui.play", ["app": game.appID, "title": game.title]) {
            run(.starting(appID: game.appID, title: game.title)) { [backend] in await backend.play(appID: game.appID) }
        }
    }

    /// The start of `game` that is going on or didn't work out.
    func launch(of game: GameInfo) -> GameLaunch? { snapshot.launch.flatMap { $0.appID == game.appID ? $0 : nil } }
    /// Unlike opening Steam, this leaves the start that waits alone.
    func showSteam() { user("ui.show_steam", ["stage": snapshot.launch?.stage.label]) { Task { await backend.showSteam() } } }

    var steamButton: SteamButton { SteamButton(snapshot, activity: activity) }

    /// The button's click, whatever it says: the backend looks again and never starts a second Steam.
    func openSteam() {
        if let stage = snapshot.launch?.stage, stage.needsSteamWindow, snapshot.steamRunning { return showSteam() }
        user("ui.open_steam") { run(.openingSteam) { [backend] in await backend.openSteam() } }
    }

    /// Not during a game: it would be lost.
    var canRestartSteam: Bool { backend is any SteamWindowRestarting && snapshot.steamRunning && activity == nil && !snapshot.isGameRunning }
    var restartSteamMessage: String {
        let loading = snapshot.games.contains(where: \.status.isInstalling)
        return "Use this when Steam's window is frozen. Steam closes and opens again."
            + (loading ? " Downloads pause and carry on by themselves." : "") + " If you use Family View, you enter its PIN again."
    }
    func restartSteam() {
        guard let backend = backend as? any SteamWindowRestarting else { return }
        user("ui.restart_steam") { run(.openingSteam) { await backend.restartSteamWindow() } }
    }

    private func run(_ next: Activity, _ work: @escaping () async -> Void) {
        guard activity == nil else { return log.debug(.app, "ui.ignored", ["reason": "still busy"]) }
        activity = next
        Task {
            await work()
            activity = nil
            steamCallReturned = true
            rememberSteamOpened()
        }
    }

    /// The last snapshot can arrive just after the call returns, so both places check.
    private func rememberSteamOpened() {
        guard !steamOpenedBefore, steamCallReturned, activity == nil, snapshot.steamRunning, snapshot.problem == nil else { return }
        steamOpenedBefore = true
        defaults?.set(true, forKey: "steamOpenedBefore")
    }

    /// Steam unpacks itself the first time it opens, which looks like a hang.
    var isSteamNew: Bool { !steamOpenedBefore && !snapshot.isSignedIn && snapshot.games.allSatisfy { $0.status == .notInstalled } }

    /// Goes on after Play has returned: the player may have to unlock Steam, or the game has no window yet.
    var isStarting: Bool { snapshot.launch.map { !$0.stage.isOver } ?? false }

    /// Stop ends whatever hangs. A game that runs has its own button, which leaves Steam open.
    var offersStop: Bool { activity != nil || isStarting || snapshot.problem != nil && snapshot.steamRunning }

    /// Asks first when a game would be lost. Giving up on a start loses nothing.
    func requestStop() {
        if snapshot.isGameRunning || (activity == nil && !isStarting) { log.info(.app, "ui.stop_asked"); confirmingStop = true } else { stopEverything() }
    }

    func stopEverything() { user("ui.stop", ["during": activity?.name ?? "nothing"]) { Task { await backend.stopEverything() } } }
    /// Leaves Steam open, so Family View stays unlocked.
    func stopGame() {
        guard let game = snapshot.games.first(where: { $0.status == .running }) else { return }
        user("ui.stop_game", ["app": game.appID, "title": game.title]) { Task { await backend.stopGame(appID: game.appID) } }
    }

    // MARK: Search

    private func updateResults() {
        guard isSearching else { return }
        let next = SearchResults.make(words: searchWords, owned: owned, installed: snapshot.games, store: storeGames, titles: &titles)
        if next != results { results = next }
    }

    private func searchToggled() {
        log.debug(.app, isSearching ? "ui.search_open" : "ui.search_close")
        guard isSearching else { searchWords = ""; return }
        openNote = nil
        updateResults()
        Task {
            owned = await backend.ownedGames()
            isLibraryLoaded = true
        }
    }

    /// Waits for a pause in typing, so Steam gets one question and not one per letter.
    private func searchStore() {
        storeTask?.cancel()
        let words = searchWords.trimmingCharacters(in: .whitespaces)
        guard words.count >= 2 else { storeGames = []; storeSearch = .idle; return }
        storeSearch = .searching
        storeTask = Task { [backend] in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            do {
                let found = try await backend.searchStore(words)
                guard !Task.isCancelled else { return }
                (storeGames, storeSearch) = (found, .done)
            } catch {
                guard !Task.isCancelled else { return }
                (storeGames, storeSearch) = ([], .failed(error.localizedDescription))
            }
        }
    }

    func open(_ item: SearchResults.Item) {
        log.info(.app, "ui.search_pick", ["app": item.id, "owned": item.game.isOwned, "downloaded": item.isDownloaded])
        visited = item.isDownloaded ? nil : item.game
        select(item.id)
        isSearching = false
    }

    // MARK: Family View

    func checkPIN() { Task { canEnterPIN = await backend.canEnterFamilyViewPIN(); hasPIN = await backend.hasFamilyViewPIN() } }

    /// The digits to show, or one sentence about what went wrong. Neither when the player cancelled.
    func revealPIN() async -> (pin: String?, problem: String?) {
        log.info(.app, "ui.pin_show")
        do { return (try await backend.revealFamilyViewPIN(), nil) } catch { return (nil, error.localizedDescription) }
    }

    /// Not while Lantern or a game is busy: the test restarts Steam.
    var canTestPIN: Bool { activity == nil && !snapshot.isGameRunning }
    func testPIN() async -> PINTestResult {
        guard canTestPIN else { return .couldNot("Quit your game first. The test restarts Steam.") }
        log.info(.app, "ui.pin_test")
        activity = .testingPIN
        let result = await backend.testFamilyViewPIN()
        activity = nil
        hasPIN = await backend.hasFamilyViewPIN()
        return result
    }

    /// Nil when it worked, or one sentence about what went wrong.
    func savePIN(_ pin: String?) async -> String? {
        log.info(.app, pin == nil ? "ui.pin_remove" : "ui.pin_save")
        var problem: String?
        do { try await backend.setFamilyViewPIN(pin) } catch { problem = error.localizedDescription }
        hasPIN = await backend.hasFamilyViewPIN()
        return problem
    }

    func dismissProblem() { user("ui.dismiss_problem") { Task { await backend.clearProblem() } } }

    // MARK: Setup

    func setUp() {
        guard !isSettingUp, !isUninstalling else { return }
        isSettingUp = true
        user("ui.setup") {
            Task {
                await backend.setUp()
                isSettingUp = false
            }
        }
    }

    func cancelSetUp() {
        guard !isCancellingSetUp else { return }
        isCancellingSetUp = true
        user("ui.cancel_setup") {
            Task {
                await backend.cancelSetUp()
                isCancellingSetUp = false
            }
        }
    }

    // MARK: Settings

    func update(_ settings: PlaySettings) {
        snapshot.settings = settings
        // Chained so quick changes reach the backend in order.
        user("ui.settings") {
            lastSettingsWrite = Task { [previous = lastSettingsWrite, backend] in
                await previous?.value
                await backend.update(settings: settings)
            }
        }
    }

    func settingsAreWritten() async { await lastSettingsWrite?.value }

    func openLogs() { user("ui.open_logs") { Task { reveal(await backend.logsFolder()) } } }
    func openData() { user("ui.open_data") { Task { reveal(await backend.dataFolder()) } } }

    // MARK: Quitting

    /// What quitting now would interrupt. Steam and games are not on the list: they run on their own.
    var quitQuestion: QuitQuestion? { QuitQuestion(isSettingUp: isSettingUp, activity: activity) }

    /// Ends a setup the way Cancel does, so nothing of it is left half running. Fifteen seconds at most.
    func endSetUpForQuit() async {
        guard isSettingUp else { return }
        let cancel = Task { [backend] in await backend.cancelSetUp() }
        for _ in 0..<150 where isSettingUp { try? await Task.sleep(for: .milliseconds(100)) }
        cancel.cancel()
    }

    /// The last lines of a run: what goes on without Lantern.
    func logQuit() {
        let games = snapshot.games.filter { $0.status == .running }.map(\.title)
        let downloads = snapshot.games.filter(\.status.isInstalling).map(\.title)
        log.info(.app, "app.quit", ["steam_left_running": snapshot.steamRunning, "games_left_running": games, "downloads_left_running": downloads, "during": activity?.name ?? (isSettingUp ? "setup" : "nothing"),
                                    "note": snapshot.steamRunning ? "Windows programs go on without Lantern; Wine's own files end here; the next start finds them" : nil])
        log.close(reason: "quit")
    }

    /// Opens the folder, or its nearest existing parent when nothing has been written yet.
    private func reveal(_ url: URL) {
        var folder = url
        while !FileManager.default.fileExists(atPath: folder.path), folder.path != "/" { folder.deleteLastPathComponent() }
        NSWorkspace.shared.open(folder)
    }
}
