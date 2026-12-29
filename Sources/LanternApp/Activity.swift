import Foundation
import LanternCore

/// The one thing the model is busy with.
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

/// The one Steam button: it opens a Steam that is closed and views one that is open. The words follow what runs, not what was clicked.
struct SteamButton: Equatable {
    enum Kind { case open, opening, view }
    let kind: Kind
    let isEnabled: Bool
    var label: String { switch kind { case .open: "Open Steam"; case .opening: "Opening Steam"; case .view: "View Steam" } }

    init(_ snapshot: BackendSnapshot, activity: Activity?) {
        let isAsked = switch activity { case .openingSteam, .installing: true; default: false }
        kind = snapshot.steamOpening ? .opening : snapshot.steamRunning ? .view : isAsked ? .opening : .open
        isEnabled = kind != .opening && activity == nil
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

    init(game: GameInfo, activity: Activity?, offer: StoreOffer? = nil, launch: GameLaunch? = nil) {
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
        if let stage = launch?.stage, launch?.appID == game.appID {
            if !stage.isOver {
                // An update has its own words and a bar.
                if !(stage == .steamWorks(updating: true) && game.status.isInstalling) { (kind, label, note, isWorking) = (stage.canRetry ? .play : .none, stage.label, stage.note, !stage.canRetry) }
                if activity == nil || !stage.canRetry { return }
            }
            if kind == .play { label = stage.label }
            note = stage.note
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
            if id == game.appID { (label, note, isWorking) = (PlayStage.preparing.label, PlayStage.preparing.note, true) }
            else { note = "Available once \(title) has started" }
        }
    }
}

/// What the player reads while a game starts. Only what is known.
extension PlayStage {
    var canRetry: Bool { if case .needsPIN(_, true) = self { true } else { false } }

    var label: String {
        switch self {
        case .preparing: "Starting"
        case .unlocking: "Unlocking Steam"
        case .needsPIN: canRetry ? "Try Again" : "Waiting for your PIN"
        case .steamStarts, .steamWorks, .steamAsks: "Waiting for Steam"
        case .opening, .openingSlowly, .closedEarly: "Opening"
        case .running: "Running"
        case .notYet, .failed: "Try Again"
        }
    }

    var note: String {
        switch self {
        case .preparing: "Getting everything ready"
        case .unlocking: "Lantern is entering your PIN. Don't type for a moment"
        case .needsPIN: canRetry ? "Waiting for your PIN in Steam" : "Steam is locked by Family View"
        case let .steamStarts(again): again ? "Steam is restarting" : "Steam is starting"
        case let .steamWorks(updating): updating ? "Steam is updating the game" : "Steam was asked to start the game"
        case .steamAsks: "Steam has a question in its window"
        case .opening: "Its window isn't there yet"
        case .openingSlowly: "Still no window. This is taking long"
        case .closedEarly: "It closed, and no window was seen"
        case .running: "Its window is open"
        case .notYet: "Not started yet"
        case .failed: "Didn't start"
        }
    }

    /// Shown beside the buttons, so it stays when the message behind the bell is dismissed.
    var detail: String? {
        switch self {
        case .openingSlowly: "The game runs, but Lantern sees no window of it. You can keep waiting, or press Stop Game and try again."
        case .closedEarly: "Steam may start it again by itself. Lantern waits half a minute for that."
        default: reason
        }
    }
}
