import CoreGraphics
import Foundation

/// What is known about a game from the click on Play until its window is on screen. Texts are for the player.
public enum PlayStage: Equatable, Sendable {
    case preparing
    /// Lantern is entering the saved PIN.
    case unlocking
    /// The player has to enter it. Lantern goes on by itself afterwards. `canRetry`: Play would let Lantern try it again.
    case needsPIN(String, canRetry: Bool)
    case steamStarts(again: Bool)
    /// Steam was asked to start the game, and no process of it was seen yet.
    case steamWorks(updating: Bool)
    case steamAsks(String)
    /// The game's process runs, and no window of its own was seen yet.
    case opening, openingSlowly
    /// Its process ended and no window of it was seen. Steam may start it again: Deadlock's first start does that.
    case closedEarly
    case running
    /// Nothing was seen for a long time. It may still come.
    case notYet(String)
    case failed(String)

    /// Lantern is done with it, so Play may be pressed again.
    public var isOver: Bool { switch self { case .running, .notYet, .failed: true; default: false } }
    /// The next move is the player's, in Steam's window.
    public var needsSteamWindow: Bool { switch self { case .needsPIN, .steamAsks, .notYet: true; default: false } }
    public var isOpening: Bool { switch self { case .opening, .openingSlowly: true; default: false } }
    public var reason: String? { switch self { case let .needsPIN(text, _), let .steamAsks(text), let .notYet(text), let .failed(text): text; default: nil } }

    var word: String {
        switch self {
        case .preparing: "preparing"
        case .unlocking: "unlocking Steam"
        case .needsPIN: "waiting for the player's PIN"
        case let .steamStarts(again): again ? "Steam restarts" : "Steam starts"
        case let .steamWorks(updating): updating ? "Steam updates the game" : "Steam was asked to start it"
        case .steamAsks: "Steam waits for an answer"
        case .opening: "its process runs"
        case .openingSlowly: "its process runs, no window for long"
        case .closedEarly: "it closed, no window was seen"
        case .running: "its window is there"
        case .notYet: "not seen yet"
        case .failed: "didn't start"
        }
    }
}

/// The game that Play is about, and how far it is.
public struct GameLaunch: Equatable, Sendable {
    public let appID: Int
    public let title: String
    public let stage: PlayStage
    public init(appID: Int, title: String, stage: PlayStage) { self.appID = appID; self.title = title; self.stage = stage }
}

/// Decides the stage from what Lantern does and what was seen, and from nothing else: a request that was sent proves nothing.
struct PlayWatch: Sendable {
    /// What Lantern itself is doing or waiting for.
    enum Step: Equatable, Sendable { case preparing, steamStarts(again: Bool), entersPIN, needsPIN(String, canRetry: Bool = false), asked, steamAsks(String), notYet(String), failed(String) }
    struct Seen: Equatable, Sendable { var steam = true, updating = false, process = false, window = false
        /// It has a window that could be the game's, and it isn't on screen: the player is in another app or on another desktop.
        var hidden = false
    }

    /// How long a game may run without a window before Lantern says that it takes long.
    static let slowAfter: TimeInterval = 120
    /// On 2026-12-28 Deadlock ended after 10 seconds and Steam started it again 6 seconds later. Also covers Steam restarting itself.
    static let grace: TimeInterval = 30
    /// How long Steam gets to start the game's process, updates aside.
    static let steamLimit: TimeInterval = 360

    let appID: Int
    let title: String
    let began: TimeInterval
    /// The number of the click, for the log.
    let act: Int?
    private(set) var step = Step.preparing
    private(set) var stage = PlayStage.preparing
    private var seen = Seen()
    var windowIsHidden: Bool { seen.hidden && !seen.window }
    private var askedAt: TimeInterval = 0
    private var processSince: TimeInterval?, processGone: TimeInterval?, steamGone: TimeInterval?

    init(appID: Int, title: String, began: TimeInterval, act: Int? = nil) { (self.appID, self.title, self.began, self.act) = (appID, title, began, act) }

    mutating func enter(_ next: Step, at now: TimeInterval) {
        guard next != step else { return }
        step = next
        if next == .asked { askedAt = now; steamGone = nil }
        stage = decide(now)
    }

    mutating func look(_ new: Seen, at now: TimeInterval) {
        if new.process {
            if !seen.process { processSince = now }
            processGone = nil
            step = .asked   // it came after all, whatever was said before
        } else if seen.process { processGone = now }
        steamGone = new.steam ? nil : steamGone ?? now
        if new.updating { askedAt = now }
        seen = new
        stage = decide(now)
    }

    private func decide(_ now: TimeInterval) -> PlayStage {
        if seen.process {
            if seen.window { return .running }
            guard now - (processSince ?? now) >= Self.slowAfter else { return .opening }
            // A full-screen game hides its window while the player is elsewhere, maybe for an hour. That is no slow start.
            return seen.hidden ? .running : .openingSlowly
        }
        switch step {
        case .preparing: return .preparing
        case let .steamStarts(again): return .steamStarts(again: again)
        case .entersPIN: return .unlocking
        case let .needsPIN(text, canRetry): return .needsPIN(text, canRetry: canRetry)
        case let .steamAsks(text): return .steamAsks(text)
        case let .notYet(text): return .notYet(text)
        case let .failed(text): return .failed(text)
        case .asked: break
        }
        if seen.updating { return .steamWorks(updating: true) }
        if let processGone {
            return now - processGone < Self.grace ? .closedEarly : .failed("\(title) closed, and Lantern saw no window of it. Try again. The logs folder has the details.")
        }
        if let steamGone, now - steamGone >= Self.grace { return .failed("Steam closed before \(title) started. Try again.") }
        if now - askedAt >= Self.steamLimit { return .notYet("\(title) is taking a long time. Steam may be updating it. Look in Steam's window to check.") }
        return .steamWorks(updating: false)
    }
}

/// Whether a game has a window on screen. Reads who owns each window, its layer and its size. macOS gives those without the
/// Screen Recording permission; titles would need it, so they are never read.
enum GameWindow {
    /// Smaller ones are helpers, not something to play in.
    static let smallest = CGSize(width: 200, height: 150)
    /// For one that isn't on screen, where nobody sees what it is. Counter-Strike 2 also keeps a hidden one of 500 by 500.
    static let smallestHidden = CGSize(width: 640, height: 480)

    enum State: Equatable, Sendable { case none, hidden, shown }

    static func look(of programs: Set<pid_t>) -> State {
        if isShown(of: programs) { return .shown }
        return !programs.isEmpty && isHidden(of: programs, in: list(.optionAll)) ? .hidden : .none
    }

    private static func list(_ option: CGWindowListOption) -> [[String: Any]] {
        CGWindowListCopyWindowInfo([option, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    }

    static func isShown(of programs: Set<pid_t>) -> Bool { !programs.isEmpty && isShown(of: programs, in: list(.optionOnScreenOnly)) }

    /// Any layer from the usual one up: Wine lifts a full-screen window above the menu bar.
    static func isShown(of programs: Set<pid_t>, in windows: [[String: Any]]) -> Bool { has(windows, of: programs, from: smallest) }
    /// `windows` are all there are, and none of the game's was on screen.
    static func isHidden(of programs: Set<pid_t>, in windows: [[String: Any]]) -> Bool { has(windows, of: programs, from: smallestHidden) }

    private static func has(_ windows: [[String: Any]], of programs: Set<pid_t>, from smallest: CGSize) -> Bool {
        windows.contains { window in
            guard let owner = window[kCGWindowOwnerPID as String] as? pid_t, programs.contains(owner), let layer = window[kCGWindowLayer as String] as? Int, layer >= 0,
                  let box = window[kCGWindowBounds as String] as? NSDictionary, let bounds = CGRect(dictionaryRepresentation: box) else { return false }
            return bounds.width >= smallest.width && bounds.height >= smallest.height
        }
    }
}
