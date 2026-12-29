import Foundation

/// The boundary between the UI and the engine work. The UI imports only LanternCore and
/// only talks to `LanternBackend`. Changing this file needs sign-off from the lead.

public enum SetupStep: String, CaseIterable, Sendable, Identifiable {
    case rosetta, engine, windows, steam
    public var id: String { rawValue }
}

public enum StepState: Equatable, Sendable {
    case waiting
    /// `fraction` is nil when the total is unknown. `detail` is short, human text.
    case running(fraction: Double?, detail: String)
    case done
    case failed(message: String)
}

public struct GameInfo: Identifiable, Equatable, Sendable {
    public enum Status: Equatable, Sendable {
        case notInstalled, installing(fraction: Double?), updateNeeded, ready, running
        public var isInstalling: Bool { if case .installing = self { true } else { false } }
    }
    public enum Rating: String, Sendable { case great, good, rough, blocked, unknown }
    public let appID: Int
    public var id: Int { appID }
    public var title: String
    public var status: Status
    public var rating: Rating
    /// One or two sentences from the compatibility database, or empty.
    public var advice: String
    /// For example "VAC". Empty when there is none.
    public var antiCheat: [String]
    public var sizeOnDisk: Int64?
    public var lastPlayed: Date?
    public var capsuleURL: URL?
    public var heroURL: URL?
    public init(appID: Int, title: String, status: Status, rating: Rating = .unknown, advice: String = "",
                antiCheat: [String] = [], sizeOnDisk: Int64? = nil, lastPlayed: Date? = nil,
                capsuleURL: URL? = nil, heroURL: URL? = nil) {
        self.appID = appID; self.title = title; self.status = status; self.rating = rating; self.advice = advice
        self.antiCheat = antiCheat; self.sizeOnDisk = sizeOnDisk; self.lastPlayed = lastPlayed
        self.capsuleURL = capsuleURL; self.heroURL = heroURL
    }
}

public struct PlaySettings: Equatable, Codable, Sendable {
    /// `dxmt` was an older version's word for either DXMT, so neither uses it. `init(from:)` still reads it.
    public enum Graphics: String, Codable, CaseIterable, Sendable {
        case automatic, newerDXMT = "dxmt-0.81", engineDXMT = "dxmt-engine", dxvk
        /// Whether the official DXMT 0.81 has to be here for it.
        public var wantsNewerDXMT: Bool { self == .automatic || self == .newerDXMT }
    }
    public var graphics: Graphics = .automatic
    public var showPerformanceHUD = false
    /// nil means no cap.
    public var fpsCap: Int?
    public var retina = false
    /// For a test session: Apple's Metal HUD writes every frame's time to the log. The HUD is see-through unless `showPerformanceHUD` is on too.
    public var recordFrameTimes = false
    /// Name the busiest other apps, once per game, when they take much of the processor.
    public var warnsAboutOtherApps = true
    /// Games and Steam show their own names in the Dock instead of "wine".
    public var gameNames = true
    /// macOS is told that a game is a game, so that it can switch its Game Mode on. Needs `gameNames`. Only in `settings.json`, like that one.
    public var macGameMode = true
    public init() {}

    /// Settings saved by an older Lantern lack the newer ones, and a newer one may know values this one doesn't.
    /// Each setting is read by itself, so one missing or unreadable value never resets the others.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ usual: T) -> T { ((try? c.decodeIfPresent(T.self, forKey: key)) ?? nil) ?? usual }
        // An older version wrote "dxmt" for DXMT rather than DXVK, and that is 0.81 now.
        graphics = read(.graphics, "") == "dxmt" ? .newerDXMT : read(.graphics, .automatic)
        showPerformanceHUD = read(.showPerformanceHUD, false)
        fpsCap = read(.fpsCap, nil)
        retina = read(.retina, false)
        recordFrameTimes = read(.recordFrameTimes, false)
        warnsAboutOtherApps = read(.warnsAboutOtherApps, true)
        gameNames = read(.gameNames, true)
        macGameMode = read(.macGameMode, true)
    }
}

public struct BackendSnapshot: Equatable, Sendable {
    /// False until the disk was looked at once. Before that nothing here means anything.
    public var hasLooked = false
    public var steps: [SetupStep: StepState]
    public var steamRunning: Bool
    /// It runs and can't show its window yet, whoever started it.
    public var steamOpening = false
    /// Whether somebody signed in to Lantern's Steam. All that is known is that Steam's file for it exists.
    public var isSignedIn = false
    public var macSteamRunning: Bool
    /// The games Steam keeps a record of on this Mac: installed, or a download that was begun.
    public var games: [GameInfo]
    public var settings: PlaySettings
    public var freeDiskBytes: Int64?
    /// The last user-facing problem, or nil.
    public var problem: String?
    /// Whether the message about it comes with a button that restarts Steam.
    public var suggestsSteamRestart: Bool { problem == Messages.steamSilent || problem == Messages.steamHidden }
    /// The download of DXMT 0.81.
    public var newerDXMT = StepState.waiting
    /// The game the player pressed Play for, until its window is on screen. Stays after a start that failed.
    public var launch: GameLaunch?
    public var isReady: Bool { SetupStep.allCases.allSatisfy { steps[$0] == .done } }
    public var isGameRunning: Bool { games.contains { $0.status == .running } }
    public init(steps: [SetupStep: StepState] = [:], steamRunning: Bool = false, macSteamRunning: Bool = false,
                games: [GameInfo] = [], settings: PlaySettings = .init(), freeDiskBytes: Int64? = nil, problem: String? = nil) {
        self.steps = steps; self.steamRunning = steamRunning; self.macSteamRunning = macSteamRunning
        self.games = games; self.settings = settings; self.freeDiskBytes = freeDiskBytes; self.problem = problem
    }
}

/// A game in the search: one on the player's account, or one from Steam's store.
public struct CatalogGame: Identifiable, Equatable, Sendable {
    public let appID: Int
    public var id: Int { appID }
    public var title: String
    /// On the signed-in account, so it can be installed. False for a store result.
    public var isOwned: Bool
    /// "Free", "$4.99", or nil when unknown or owned.
    public var price: String?
    public var rating: GameInfo.Rating
    /// One or two sentences from the compatibility database, or empty.
    public var advice: String
    public var antiCheat: [String]
    public var capsuleURL: URL?
    public init(appID: Int, title: String, isOwned: Bool, price: String? = nil, rating: GameInfo.Rating = .unknown, advice: String = "",
                antiCheat: [String] = [], capsuleURL: URL? = nil) {
        self.appID = appID; self.title = title; self.isOwned = isOwned; self.price = price; self.rating = rating
        self.advice = advice; self.antiCheat = antiCheat; self.capsuleURL = capsuleURL
    }
}

public enum PINTestResult: Equatable, Sendable {
    case works
    /// The keys were sent and Steam stayed locked: a wrong PIN, or keys that didn't arrive. The PIN stays saved, but Play won't use it until a test works.
    case stayedLocked
    /// The PIN was not judged. The text says why, in one or two sentences.
    case couldNot(String)
}

/// What uninstalling would take, and what it leaves.
public struct UninstallOverview: Equatable, Sendable {
    /// Everything that goes. Nil until it was measured, which takes a while.
    public var bytes: Int64?
    public var games = 0
    public var gameBytes: Int64 = 0
    /// Folders that stay, such as Steam libraries on other disks.
    public var stays: [String] = []
    /// Why the app itself can't go, or nil.
    public var appStays: String?
    /// Why it can't be done now, or nil.
    public var refusal: String?
    public init(bytes: Int64? = nil, games: Int = 0, gameBytes: Int64 = 0, refusal: String? = nil) {
        self.bytes = bytes; self.games = games; self.gameBytes = gameBytes; self.refusal = refusal
    }
}

public struct UninstallReport: Equatable, Sendable {
    /// What the Trash now holds of Lantern.
    public var bytes: Int64
    /// What could not be moved: its path, and why.
    public var left: [String]
    public var appStays: String?
    public init(bytes: Int64, left: [String] = [], appStays: String? = nil) { self.bytes = bytes; self.left = left; self.appStays = appStays }
}

public enum UninstallResult: Equatable, Sendable {
    /// Nothing was moved, and Lantern goes on as before. The text says why.
    case refused(String)
    /// The data is in the Trash. Nothing may be written any more, so Lantern has to quit.
    case moved(UninstallReport)
}

public protocol LanternBackend: Sendable {
    /// Emits the current snapshot at once, then every change.
    func snapshots() async -> AsyncStream<BackendSnapshot>
    /// Runs all missing setup steps in order. Safe to call again after a failure or cancel.
    func setUp() async
    func cancelSetUp() async
    func openSteam() async
    /// Brings the running Steam to the front while a start waits for the player there. The start goes on. Never beside a game.
    func showSteam() async
    /// Opens Steam's install page for a game; the user confirms inside Steam.
    func install(appID: Int) async
    func play(appID: Int) async
    /// Stops only processes in Lantern's own Windows environment.
    func stopEverything() async
    /// Closes one game and leaves Steam open. Asks the game to close first and ends it only if it doesn't.
    func stopGame(appID: Int) async
    /// The games on the signed-in account, by title, read from what Steam keeps on this Mac. Empty before the first sign-in.
    func ownedGames() async -> [CatalogGame]
    /// Steam's public store search. Sends the words typed and nothing else.
    func searchStore(_ words: String) async throws -> [CatalogGame]
    /// Shows a game's store page in Lantern's Steam. Buying stays with the player.
    func openStorePage(appID: Int) async
    /// Whether this Lantern can enter a saved PIN at all. Without that the interface doesn't offer it.
    func canEnterFamilyViewPIN() async -> Bool
    /// Whether a Family View PIN is saved on this Mac. It is never logged.
    func hasFamilyViewPIN() async -> Bool
    /// The saved PIN, for the player to look at. macOS asks for Touch ID or the Mac's password first; nil when that is cancelled.
    func revealFamilyViewPIN() async throws -> String?
    /// Restarts Steam, which locks it, and unlocks it with the saved PIN. Never during a game.
    func testFamilyViewPIN() async -> PINTestResult
    /// Saves the PIN the player typed, or removes it with nil.
    func setFamilyViewPIN(_ pin: String?) async throws
    func update(settings: PlaySettings) async
    func clearProblem() async
    func logsFolder() async -> URL
    func dataFolder() async -> URL
    /// `measuring` reads the size of every file, in the background.
    func uninstallOverview(measuring: Bool) async -> UninstallOverview
    /// Stops Lantern's Windows programs and moves everything of Lantern to the Trash. It never deletes.
    func uninstall() async -> UninstallResult
}
