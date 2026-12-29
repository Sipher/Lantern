import Foundation
import LanternCore

/// Scripted states for `--preview <state>` and `--render`.
enum PreviewScene: String, CaseIterable {
    case welcome, repair, setup, setupSteam = "setup-steam", setupFailed = "setup-failed"
    case library, deadlock, fresh, signingIn = "signing-in", installing, running, blocked, offline, empty
    case longTitle = "long-title"
    case steamOpening = "steam-opening", steamOpen = "steam-open"
    case macSteam = "mac-steam", problem, starting, firstStart = "first-start"

    init?(arguments: [String]) {
        guard let name = Headless.value(after: "--preview", in: arguments) else { return nil }
        self = PreviewScene(rawValue: name) ?? .library
    }

    /// The game this scene is about.
    var selectedID: Int? {
        switch self {
        case .deadlock, .installing, .starting: 1_422_450
        case .blocked: 2_357_570
        case .longTitle: 620
        case .offline: 730
        default: nil
        }
    }

    var snapshot: BackendSnapshot {
        let ready = Dictionary(uniqueKeysWithValues: SetupStep.allCases.map { ($0, StepState.done) })
        var result = BackendSnapshot(steps: ready, games: Self.games, freeDiskBytes: 412_300_000_000)
        result.hasLooked = true; result.isSignedIn = true
        func change(_ id: Int, _ edit: (inout GameInfo) -> Void) {
            if let index = result.games.firstIndex(where: { $0.appID == id }) { edit(&result.games[index]) }
        }
        switch self {
        case .welcome:
            result.steps = [:]; result.games = []; result.isSignedIn = false
        case .repair:
            result.steps[.engine] = .waiting
        case .setup:
            result.steps = [.rosetta: .done, .engine: .running(fraction: 0.67, detail: "Downloading, 212 of 316 MB"), .windows: .waiting, .steam: .waiting]
            result.games = []; result.isSignedIn = false
        case .setupSteam:
            result.games = []; result.isSignedIn = false
            result.steps[.steam] = .running(fraction: nil, detail: "Installing Steam, about a minute")
        case .setupFailed:
            result.steps = [.rosetta: .done, .engine: .failed(message: "The download stopped at 212 MB because the connection dropped. Check your internet and try again."), .windows: .waiting, .steam: .waiting]
            result.games = []; result.isSignedIn = false
        case .library, .deadlock, .starting:
            break
        case .fresh, .firstStart:
            result.games = []; result.isSignedIn = false
        case .signingIn:
            result.games = []; result.isSignedIn = false; result.steamRunning = true
        case .steamOpening:
            result.steamRunning = true; result.steamOpening = true
        case .steamOpen:
            result.steamRunning = true
        case .installing:
            change(1_422_450) { $0.status = .installing(fraction: 0.42); $0.lastPlayed = nil; $0.sizeOnDisk = 12_400_000_000 }
            result.steamRunning = true
        case .running:
            change(730) { $0.status = .running; $0.lastPlayed = .now }
            result.steamRunning = true
        case .blocked:
            result.games.append(GameInfo(appID: 2_357_570, title: "Overwatch 2", status: .notInstalled, rating: .blocked,
                                         advice: "Its anti-cheat closes the game under Wine. No fix is known.", antiCheat: ["Blizzard anti-cheat"]))
        case .longTitle:
            change(620) {
                $0.title = "Marvel's Guardians of the Galaxy: Deluxe Edition"
                $0.advice = "Works with its usual settings, but the first start builds graphics for several minutes and looks stuck. Turn off the overlay in Steam if the picture stays black, and keep the game in a window on a second screen."
                $0.antiCheat = ["VAC"]
            }
        case .offline:
            result.games = result.games.map { var game = $0; game.heroURL = nil; game.capsuleURL = nil; return game }
        case .empty:
            result.games = []
        case .macSteam:
            result.macSteamRunning = true
        case .problem:
            result.problem = "Counter-Strike 2 closed right after it started. Open Steam and check that it finished updating, then try again."
        }
        return result
    }

    static func art(_ id: Int, _ file: String) -> URL? {
        URL(string: "https://shared.fastly.steamstatic.com/store_item_assets/steam/apps/\(id)/\(file).jpg")
    }

    private static func game(_ id: Int, _ title: String, _ status: GameInfo.Status, _ rating: GameInfo.Rating, _ advice: String,
                             antiCheat: [String] = [], gigabytes: Double? = nil, daysAgo: Int? = nil) -> GameInfo {
        GameInfo(appID: id, title: title, status: status, rating: rating, advice: advice, antiCheat: antiCheat,
                 sizeOnDisk: gigabytes.map { Int64($0 * 1e9) }, lastPlayed: daysAgo.map { Date.now.addingTimeInterval(Double($0) * -86400) },
                 capsuleURL: art(id, "library_600x900"), heroURL: art(id, "library_hero"))
    }

    private static let games = [
        game(730, "Counter-Strike 2", .ready, .great, "Small stutters in the first few minutes while shaders build, then smooth.", antiCheat: ["VAC"], gigabytes: 58.4, daysAgo: 1),
        game(1_422_450, "Deadlock", .ready, .good, "Expect stutter for about ten minutes the first time. Close browsers and other heavy apps before you play.", antiCheat: ["VAC"], gigabytes: 31.7, daysAgo: 4),
        game(620, "Portal 2", .ready, .great, "Works with its usual settings.", gigabytes: 12.9, daysAgo: 12),
        game(1_145_360, "Hades", .ready, .good, "", gigabytes: 15.3, daysAgo: 40),
        game(367_520, "Hollow Knight", .updateNeeded, .great, "", gigabytes: 7.6),
        game(413_150, "Stardew Valley", .notInstalled, .unknown, ""),
    ]
}

extension PreviewScene {
    /// Every stage of a start, for the pictures. Deadlock is the game.
    static let stages: [(name: String, stage: PlayStage)] = [
        ("preparing", .preparing), ("steam-starts", .steamStarts(again: false)), ("steam-restarts", .steamStarts(again: true)), ("unlocking", .unlocking),
        ("needs-pin", .needsPIN("Steam's Family View is locked. Enter your PIN in the Steam window and Lantern will start Deadlock.", canRetry: false)),
        ("needs-pin-retry", .needsPIN("Another app stayed in front of Steam, so Lantern typed nothing. Your PIN is still saved. Leave the other app, a full-screen game for example, click Lantern and press Try Again. Or enter your PIN in the Steam window to start Deadlock.", canRetry: true)),
        ("steam-works", .steamWorks(updating: false)),
        ("steam-asks", .steamAsks("Steam is waiting for you to accept the licence agreement for Deadlock. It is in the Steam window.")),
        ("opening", .opening), ("opening-slowly", .openingSlowly), ("closed-early", .closedEarly),
        ("not-yet", .notYet("Deadlock is taking a long time. Steam may be updating it. Look in Steam's window to check.")),
        ("failed", .failed("Deadlock closed, and Lantern saw no window of it. Try again. The logs folder has the details.")),
    ]
}

actor PreviewBackend: LanternBackend, SteamWindowRestarting {
    private var current: BackendSnapshot
    private var listeners: [UUID: AsyncStream<BackendSnapshot>.Continuation] = [:]
    private var setupCancelled = false
    /// Scenes about waiting never finish.
    private let hangs: Bool

    init(scene: PreviewScene, stage: PlayStage? = nil) {
        current = scene.snapshot
        if let stage {
            current.launch = GameLaunch(appID: 1_422_450, title: "Deadlock", stage: stage)
            current.steamRunning = true
            if stage.isOpening, let index = current.games.firstIndex(where: { $0.appID == 1_422_450 }) { current.games[index].status = .running }
        }
        hangs = scene == .starting || scene == .firstStart
    }

    private func work(_ milliseconds: Int) async { try? await Task.sleep(for: hangs ? .seconds(3600) : .milliseconds(milliseconds)) }

    func snapshots() -> AsyncStream<BackendSnapshot> {
        let (stream, continuation) = AsyncStream.makeStream(of: BackendSnapshot.self)
        let id = UUID()
        listeners[id] = continuation
        continuation.onTermination = { [weak self] _ in Task { await self?.drop(id) } }
        continuation.yield(current)
        return stream
    }

    private func drop(_ id: UUID) { listeners[id] = nil }

    /// Checks use it to play what happens in Steam's own window.
    func change(_ edit: @Sendable (inout BackendSnapshot) -> Void) {
        edit(&current)
        for listener in listeners.values { listener.yield(current) }
    }

    private func setStatus(_ appID: Int, _ status: GameInfo.Status) {
        change { snapshot in
            guard let index = snapshot.games.firstIndex(where: { $0.appID == appID }) else { return }
            snapshot.games[index].status = status
        }
    }

    func setUp() async {
        setupCancelled = false
        for step in SetupStep.allCases where current.steps[step] != .done {
            for tick in 0...10 {
                if setupCancelled { return change { $0.steps[step] = .waiting } }
                let fraction = step == .steam || step == .windows ? nil : Double(tick) / 10
                change { $0.steps[step] = .running(fraction: fraction, detail: "Working") }
                try? await Task.sleep(for: .milliseconds(120))
            }
            change { $0.steps[step] = .done }
        }
    }

    func cancelSetUp() { setupCancelled = true }
    func openSteam() async {
        if !current.steamRunning { change { $0.steamRunning = true; $0.steamOpening = true } }
        await work(300)
        change { $0.steamOpening = false }
    }
    func showSteam() {}
    func restartSteamWindow() async { await openSteam() }
    func install(appID: Int) async {
        change { snapshot in
            if snapshot.games.contains(where: { $0.appID == appID }) { return }
            snapshot.games.append(GameInfo(appID: appID, title: Self.owned.first { $0.appID == appID }?.title ?? "", status: .installing(fraction: 0)))
        }
        for tick in 0...10 {
            setStatus(appID, .installing(fraction: Double(tick) / 10))
            try? await Task.sleep(for: .milliseconds(120))
        }
        setStatus(appID, .ready)
    }
    func play(appID: Int) async {
        await work(300)
        change { $0.steamRunning = true }
        setStatus(appID, .running)
    }
    func stopEverything() {
        change { snapshot in
            snapshot.steamRunning = false; snapshot.steamOpening = false
            snapshot.launch = nil
            for index in snapshot.games.indices where snapshot.games[index].status == .running { snapshot.games[index].status = .ready }
        }
    }
    func stopGame(appID: Int) { setStatus(appID, .ready) }

    static let owned = [
        CatalogGame(appID: 730, title: "Counter-Strike 2", isOwned: true, rating: .great, capsuleURL: PreviewScene.art(730, "library_600x900")),
        CatalogGame(appID: 1_422_450, title: "Deadlock", isOwned: true, rating: .good, capsuleURL: PreviewScene.art(1_422_450, "library_600x900")),
        CatalogGame(appID: 105_600, title: "Terraria", isOwned: true, rating: .great, capsuleURL: PreviewScene.art(105_600, "library_600x900")),
        CatalogGame(appID: 413_150, title: "Stardew Valley", isOwned: true, capsuleURL: PreviewScene.art(413_150, "library_600x900")),
        CatalogGame(appID: 814_380, title: "Sekiro: Shadows Die Twice", isOwned: true, rating: .good, capsuleURL: PreviewScene.art(814_380, "library_600x900")),
        CatalogGame(appID: 2_357_570, title: "Overwatch 2", isOwned: true, rating: .blocked, advice: "Its anti-cheat closes the game under Wine.", capsuleURL: PreviewScene.art(2_357_570, "library_600x900")),
    ]
    func ownedGames() -> [CatalogGame] { Self.owned }
    func searchStore(_ words: String) async throws -> [CatalogGame] {
        await work(150)
        return [CatalogGame(appID: 91_700, title: "E.Y.E: Divine Cybermancy", isOwned: false, price: "$4.99", capsuleURL: PreviewScene.art(91_700, "library_600x900")),
                CatalogGame(appID: 214_820, title: "E.Y.E: Divine Cybermancy Demo", isOwned: false, price: "Free", capsuleURL: PreviewScene.art(214_820, "library_600x900"))]
            .filter { $0.title.localizedStandardContains(words) }
    }
    func openStorePage(appID: Int) async { await openSteam() }
    private var pin: String?
    func canEnterFamilyViewPIN() -> Bool { true }
    func hasFamilyViewPIN() -> Bool { pin != nil }
    func revealFamilyViewPIN() -> String? { pin }
    func testFamilyViewPIN() async -> PINTestResult { await work(200); return pin == "0000" ? .works : .stayedLocked }
    func setFamilyViewPIN(_ pin: String?) { self.pin = pin }
    func update(settings: PlaySettings) { change { $0.settings = settings } }
    func clearProblem() { change { $0.problem = nil } }
    func logsFolder() -> URL { FileManager.default.temporaryDirectory }
    func dataFolder() -> URL { FileManager.default.temporaryDirectory }
    /// Moves nothing.
    func uninstallOverview(measuring: Bool) -> UninstallOverview {
        let here = current.games.filter { $0.sizeOnDisk != nil }, bytes = here.reduce(0) { $0 + ($1.sizeOnDisk ?? 0) }
        return UninstallOverview(bytes: measuring ? bytes + 6_300_000_000 : nil, games: here.count, gameBytes: bytes, refusal: current.uninstallRefusal())
    }
    func uninstall() async -> UninstallResult {
        if let refusal = current.uninstallRefusal() { return .refused(refusal) }
        stopEverything()
        return .moved(UninstallReport(bytes: uninstallOverview(measuring: true).bytes ?? 0))
    }
}
