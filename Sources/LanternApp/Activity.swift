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
