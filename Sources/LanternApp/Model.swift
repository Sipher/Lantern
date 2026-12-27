import AppKit
import LanternCore
import Observation
import SwiftUI

/// The one source of truth for the interface. Views get values and closures from here.
@MainActor @Observable
final class LanternModel {
    private(set) var snapshot = BackendSnapshot()
    /// False until the backend has looked at the disk, so setup never flashes for a ready install.
    private(set) var hasLoaded = false
    private(set) var isSettingUp = false
    private(set) var isCancellingSetUp = false
    /// The one thing the backend is busy with. Its calls return when the work is over.
    private(set) var activity: Activity?
    private var steamOpenedBefore: Bool
    @ObservationIgnored private var steamCallReturned = false
    var confirmingStop = false
    var confirmingSteamRestart = false
    var confirmingStopGame = false
    var showingNotices = false { didSet { if showingNotices { read.formUnion(notices.map(\.id)) } } }
    private var read: Set<String> = []
    private(set) var silenced: Set<String>
    var addingPIN = false
    private(set) var hasPIN = false
    private(set) var offersPIN = false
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
    var selectedID: Int? {
        didSet { defaults?.set(selectedID ?? 0, forKey: "selectedGame") }
    }

    @ObservationIgnored private let backend: any LanternBackend
    @ObservationIgnored let log: RunLog
    @ObservationIgnored private let defaults: UserDefaults?
    @ObservationIgnored private var listener: Task<Void, Never>?
    @ObservationIgnored private var ownLaunchListener: Task<Void, Never>?
    @ObservationIgnored private var lastSettingsWrite: Task<Void, Never>?

    /// Pass nil defaults to remember nothing, for renders and checks.
    init(backend: any LanternBackend, defaults: UserDefaults? = .standard, log: RunLog = .disabled) {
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
            snapshot = next
            updateNotices()
            if gamesChanged { updateResults() }
        }
        rememberSteamOpened()
        // The first snapshot can come before the backend knows anything: no games, nothing done.
        if !hasLoaded, !next.games.isEmpty || next.steps.values.contains(where: { $0 != .waiting }) { hasLoaded = true }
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

    /// The games on this Mac. Before the first one, the suggestions.
    var shelf: [GameInfo] {
        let here = snapshot.games.filter { $0.status != .notInstalled }
        return here.isEmpty ? snapshot.games : here
    }

    func selectNeighbor(_ offset: Int) {
        let games = shelf
        guard !games.isEmpty else { return }
        guard let current = selectedGame, let index = games.firstIndex(of: current) else { return select(games[0].appID) }
        select(games[min(max(index + offset, 0), games.count - 1)].appID)
    }

    func select(_ id: Int?) {
        if id != selectedID { log.debug(.app, "ui.select", ["app": id]) }
        selectedID = id
    }

    func performPrimary() {
        guard let game = selectedGame else { return }
        switch PrimaryAction(game: game, activity: activity, offer: visitedOffer).kind {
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

    func openSteam() { user("ui.open_steam") { run(.openingSteam) { [backend] in await backend.openSteam() } } }

    /// Not during a game: it would be lost.
    var canRestartSteam: Bool {
        backend is any SteamWindowRestarting && snapshot.steamRunning && activity == nil && !snapshot.games.contains { $0.status == .running }
    }
    var restartSteamMessage: String {
        let loading = snapshot.games.contains { if case .installing = $0.status { true } else { false } }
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
    var isSteamNew: Bool { !steamOpenedBefore && snapshot.games.allSatisfy { $0.status == .notInstalled } }

    /// Asks first when a game would be lost. Giving up on a start loses nothing.
    func requestStop() {
        if snapshot.games.contains(where: { $0.status == .running }) || activity == nil { log.info(.app, "ui.stop_asked"); confirmingStop = true } else { stopEverything() }
    }

    func stopEverything() { user("ui.stop", ["during": activity?.name ?? "nothing"]) { Task { await backend.stopEverything() } } }
    /// Leaves Steam open, so Family View stays unlocked.
    func stopGame() {
        guard let game = snapshot.games.first(where: { $0.status == .running }) else { return }
        user("ui.stop_game", ["app": game.appID, "title": game.title]) { Task { await backend.stopGame(appID: game.appID) } }
    }

    // MARK: Messages

    var notices: [Notice] {
        var all: [Notice] = []
        if let problem = snapshot.problem { all.append(Notice(kind: .problem, text: problem)) }
        if snapshot.isReady, isSteamNew {
            all.append(Notice(kind: .steamNew, text: activity == nil && !snapshot.steamRunning
                              ? "Next, open Steam and sign in. Its first start can look frozen for 15 to 25 minutes."
                              : "Steam is starting for the first time. It can look frozen for 15 to 25 minutes, but it's still working, so leave it open."))
        }
        if snapshot.macSteamRunning {
            all.append(Notice(kind: .macSteam, text: "Steam for Mac is open and can block sign-in here. Quit it before you open Steam in Lantern."))
        }
        return all.filter { !silenced.contains($0.id) }
    }
    var unread: Int { notices.count { !read.contains($0.id) } }

    /// After every change: what is over counts as new when it comes back, and an urgent message opens the bell once.
    private func updateNotices() {
        guard snapshot.isReady else { return }
        let now = notices
        read.formIntersection(now.map(\.id))
        if showingNotices { read.formUnion(now.map(\.id)); if now.isEmpty { showingNotices = false } }
        else if now.contains(where: { $0.isUrgent && !read.contains($0.id) }) { showingNotices = true }
    }

    func dismiss(_ notice: Notice) { if notice.kind == .problem { dismissProblem() } }
    func silence(_ notice: Notice) {
        log.info(.app, "ui.silence_notice", ["notice": notice.kind.rawValue])
        silenced.insert(notice.id)
        saveSilenced()
    }
    func showSilencedAgain() { log.info(.app, "ui.unsilence_notices"); silenced = []; saveSilenced() }
    private func saveSilenced() {
        defaults?.set(silenced.sorted(), forKey: "silencedNotices")
        updateNotices()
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

    func checkPIN() { Task { offersPIN = await backend.canEnterFamilyViewPIN(); hasPIN = await backend.hasFamilyViewPIN() } }

    /// The digits to show, or one sentence about what went wrong. Neither when the player cancelled.
    func revealPIN() async -> (pin: String?, problem: String?) {
        log.info(.app, "ui.pin_show")
        do { return (try await backend.revealFamilyViewPIN(), nil) } catch { return (nil, error.localizedDescription) }
    }

    /// Not while Lantern or a game is busy: the test restarts Steam.
    var canTestPIN: Bool { activity == nil && !snapshot.games.contains { $0.status == .running } }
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
        guard !isSettingUp else { return }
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
        let downloads = snapshot.games.filter { if case .installing = $0.status { true } else { false } }.map(\.title)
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

    var libraryActions: LibraryActions {
        LibraryActions(
            select: { [weak self] in self?.select($0) },
            move: { [weak self] in self?.selectNeighbor($0) },
            primary: { [weak self] in self?.performPrimary() },
            openSteam: { [weak self] in self?.openSteam() },
            stop: { [weak self] in self?.requestStop() },
            stopGame: { [weak self] in self?.confirmingStopGame = true },
            find: { [weak self] in self?.isSearching = true },
            familyView: { [weak self] in self?.addingPIN = true },
            dismissProblem: { [weak self] in self?.dismissProblem() }
        )
    }

    var setupActions: SetupActions {
        SetupActions(
            start: { [weak self] in self?.setUp() },
            cancel: { [weak self] in self?.cancelSetUp() },
            dismissProblem: { [weak self] in self?.dismissProblem() }
        )
    }

    var settingsActions: SettingsActions {
        SettingsActions(
            openLogs: { [weak self] in self?.openLogs() },
            openData: { [weak self] in self?.openData() },
            stopEverything: { [weak self] in self?.stopEverything() },
            restartSteam: { [weak self] in self?.restartSteam() },
            canRestartSteam: canRestartSteam,
            restartSteamMessage: restartSteamMessage,
            hasSilencedNotices: !silenced.isEmpty,
            showSilencedNotices: { [weak self] in self?.showSilencedAgain() }
        )
    }
}

enum Activity: Equatable {
    case openingSteam
    case testingPIN
    case installing(appID: Int)
    case starting(appID: Int, title: String)

    /// For the log.
    var name: String {
        switch self { case .openingSteam: "opening Steam"; case .testingPIN: "testing the PIN"; case .installing(let id): "installing \(id)"; case .starting(let id, _): "starting \(id)" }
    }
}

/// Asked only when quitting would interrupt Lantern's own work.
struct QuitQuestion: Equatable {
    let title: String, text: String, stay: String

    init?(isSettingUp: Bool, activity: Activity?) {
        if isSettingUp {
            (title, text, stay) = ("Quit during setup?", "Setup stops here and carries on from this step next time.", "Keep Setting Up")
            return
        }
        guard let activity else { return nil }
        let what: String
        switch activity {
        case .openingSteam, .installing, .testingPIN: what = "Steam"
        case .starting(_, let name): what = name
        }
        (title, text, stay) = ("Quit while \(what) is starting?", "\(what) may not open. Anything already running in Windows keeps running.", "Keep Waiting")
    }
}

/// A game that isn't on the account yet.
struct StoreOffer: Equatable { let price: String? }

extension GameInfo {
    /// A search result, shown like any game that isn't installed.
    init(visiting game: CatalogGame) {
        self.init(appID: game.appID, title: game.title, status: .notInstalled, rating: game.rating, advice: game.advice, antiCheat: game.antiCheat,
                  capsuleURL: game.capsuleURL, heroURL: URL(string: "https://shared.fastly.steamstatic.com/store_item_assets/steam/apps/\(game.appID)/library_hero.jpg"))
    }
}

/// What the main button says and does for a game's current state.
struct PrimaryAction: Equatable {
    enum Kind { case play, install, store, none }
    private(set) var kind: Kind
    private(set) var label: String
    /// Short text under the title about what is happening or happens next.
    private(set) var note: String?
    private(set) var fraction: Double?
    /// True while the backend works on this very button.
    private(set) var isWorking = false
    var isEnabled: Bool { kind != .none }

    init(game: GameInfo, activity: Activity?, offer: StoreOffer? = nil) {
        switch game.status {
        case .notInstalled where offer != nil:
            (kind, label, note) = (.store, "See in Steam", offer?.price ?? "You get it from Steam's store")
        case .notInstalled:
            (kind, label, note) = (.install, "Install", game.rating == .blocked ? nil : "You confirm the download in Steam")
        case .installing(let value):
            fraction = value
            // Steam reports installs and updates alike. A game that was played before is updating.
            (kind, label) = (.none, game.lastPlayed == nil ? "Installing" : "Updating")
            isWorking = value == nil
            note = value.map { "\(Int(($0 * 100).rounded(.down)))% done in Steam" } ?? "Steam is working on it"
        case .updateNeeded:
            (kind, label, note) = (.install, "Update", "Steam has an update for this game")
        case .ready:
            (kind, label) = (.play, "Play")
        case .running:
            (kind, label) = (.none, "Running")
        }
        guard let activity, kind != .none else { return }
        kind = .none
        switch activity {
        case .openingSteam:
            (label, note, isWorking) = ("Opening Steam", nil, true)
        case .testingPIN:
            (label, note, isWorking) = ("Testing your PIN", nil, true)
        case .installing(let id):
            (label, note, isWorking) = ("Opening Steam", id == game.appID ? "Confirm the download there once it opens" : nil, true)
        case .starting(let id, let title):
            if id == game.appID { (label, note, isWorking) = ("Starting", "This can take a few minutes", true) }
            else { note = "Available once \(title) has started" }
        }
    }
}
