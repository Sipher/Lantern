import AppKit
import Foundation
import HighballKit

/// Types a PIN into Steam's own unlock box. The one part that touches Steam, so it can be replaced.
protocol FamilyViewUnlocker: Sendable {
    /// False until there is a way that works. Lantern then neither offers to save a PIN nor types one.
    var isAvailable: Bool { get }
    func type(_ pin: FamilyViewPIN, bottle: Bottle, engine: InstalledEngine, note: @Sendable (String) -> Void) async -> TypedPIN
}

enum TypedPIN: Equatable, Sendable {
    /// All four digits and Enter reached the window.
    case typed
    /// Nothing was typed.
    case refused(String)
    /// Steam's window lost the front halfway. Enter was not pressed.
    case interrupted
    /// The helper gave no answer, so nobody knows how far it came.
    case unknown(String)
}

/// Runs `helpers/steam-pin` in the same Windows environment. The PIN goes over standard input. The helper
/// checks before every key that Steam's main window is the one in front.
///
/// Without the program in Resources the feature is off. The player agreed on 2026-12-26 to the first try on a locked Steam.
struct WineFamilyViewUnlocker: FamilyViewUnlocker {
    let program: URL
    var limit: TimeInterval = 10

    init(resources: URL) { program = resources.appending(path: "tools/steam-pin.exe") }
    init(program: URL) { self.program = program }

    var isAvailable: Bool { FileManager.default.fileExists(atPath: program.path) }

    func type(_ pin: FamilyViewPIN, bottle: Bottle, engine: InstalledEngine, note: @Sendable (String) -> Void) async -> TypedPIN {
        // Joins the running server only. Without one there is no Steam, and this would start Windows.
        guard ProcessTable.liveServer(forPrefix: bottle.url) != nil, var environment = try? bottle.environment(engine: engine) else { return .refused("Windows does not run") }
        environment = WineRunner.joiningLiveServer(environment, prefix: bottle.url)
        environment["WINEDEBUG"] = "-all"   // a key trace would hold the PIN
        environment["MTL_HUD_ENABLED"] = "0"
        for key in ["HOME", "USER", "LOGNAME", "PATH", "TMPDIR", "LANG"] where environment[key] == nil { environment[key] = ProcessInfo.processInfo.environment[key] }

        let process = Process(), input = Pipe(), output = Pipe(), outcome = LaunchOutcome()
        process.executableURL = engine.wineBinary
        process.arguments = [program.path]
        process.environment = environment
        process.currentDirectoryURL = bottle.driveC
        process.standardInput = input
        process.standardOutput = output; process.standardError = FileHandle.nullDevice
        process.terminationHandler = { _ in outcome.end() }
        // Four bytes fit in the pipe, and it is closed before anything could hang on it.
        guard (try? input.fileHandleForWriting.write(contentsOf: pin.secretBytes)) != nil else { return .refused("no input") }
        do { try process.run() } catch { try? input.fileHandleForWriting.close(); return .refused("the helper didn't start") }
        try? input.fileHandleForWriting.close()
        let deadline = Date().addingTimeInterval(limit)
        while !outcome.isOver, Date() < deadline { try? await Task.sleep(for: .milliseconds(50)) }
        guard outcome.isOver else { process.terminate(); return .unknown("no answer") }
        // One short line about which window had the keyboard. Digits are dropped, so it could never carry a PIN.
        let said = String(decoding: output.fileHandleForReading.availableData.prefix(200), as: UTF8.self).filter { !$0.isNumber && !$0.isNewline }
        if !said.isEmpty { note(said) }
        return Self.meaning(of: process.terminationStatus)
    }

    static func meaning(of status: Int32) -> TypedPIN {
        switch status {
        case 0: .typed
        case 2: .refused("no valid PIN")
        case 3: .refused("Steam's window was not found")
        case 4: .refused("Steam's window was not in front")
        case 5: .interrupted
        default: .unknown("exit \(status)")
        }
    }
}

/// Notices Steam's unlock box. It is drawn inside Steam's main window and is no window of its own, so Windows
/// can't tell whether it is there. Steam's browser notes in `logs/webhelper_js.txt` when a password field appears
/// in that window. All eleven unlocks in the session of 2026-12-26 had that line two to four seconds before.
final class SteamPINBox: @unchecked Sendable {
    private let tail: NewLines
    private let lock = NSLock()
    private var opened: Date?

    init(steamRoot: URL) { tail = NewLines(file: steamRoot.appending(path: "logs/webhelper_js.txt")) }

    /// When it opened, if that was at `since` or later. Steam's times have whole seconds.
    func opened(since: Date) -> Date? {
        lock.lock(); defer { lock.unlock() }
        for line in tail.read() where Self.isOpening(line) { if let at = SteamConsole.time(of: line) { opened = at } }
        return opened.flatMap { $0 >= Date(timeIntervalSince1970: since.timeIntervalSince1970.rounded(.down)) ? $0 : nil }
    }

    static func isOpening(_ line: String) -> Bool {
        line.range(of: #"^\[[^\]]*\] SP Desktop_uid\d+-'Steam': .*Input elements should have autocomplete attributes \(suggested: "(new|current)-password"\)"#, options: .regularExpression) != nil
    }
}

/// One try at unlocking Family View with the saved PIN. The rules live here, apart from Steam, so they are tested without it.
struct FamilyViewAttempt: Sendable {
    enum Result: Equatable, Sendable {
        case unlocked, interrupted
        /// The keys were sent and Steam stayed locked. That can be a wrong PIN, or keys that never reached the box: Steam's log doesn't tell.
        case noUnlock
        /// The helper gave no answer and Steam stayed locked, so nobody knows whether any key arrived. The text is for the log.
        case unclear(String)
        /// Nothing was typed, so the player enters the PIN as before.
        case notTyped(String)
        /// Nothing was typed because Steam's log had no sign of its PIN box. The box may be there all the same.
        case noBox
        /// Nothing was typed because macOS kept another app in front. Its name, if known, is for the player and never for a log.
        case keptBehind(String?)
    }

    var isLocked: @Sendable () async -> Bool
    var gameRuns: @Sendable () async -> Bool
    /// Asks Steam for a page that Family View blocks, which makes it show its box.
    var askForBox: @Sendable () async -> Void
    var boxOpened: @Sendable (_ since: Date) async -> Date?
    var stopped: @Sendable () async -> Bool
    /// Makes Steam the Mac's front app. Nothing is typed unless it came.
    var bringForward: @Sendable () async -> SteamFront.Outcome
    var type: @Sendable () async -> TypedPIN
    var isUnlocked: @Sendable (_ since: Date) async -> Bool
    /// A Steam that just started draws its window late: on 2026-12-26 the box came 11 seconds after the question.
    var boxLimit = Self.freshBoxLimit
    static let freshBoxLimit: TimeInterval = 45
    /// For a Steam that already ran when Play was pressed. Its box came within four seconds, or there was no sign of it at all (2026-12-28, after six hours).
    static let runningBoxLimit: TimeInterval = 15
    /// The first question can come before Steam's window is there to answer it.
    var askAgainAfter: TimeInterval = 12
    var answerLimit: TimeInterval = 8
    var interval: TimeInterval = 0.2
    /// From the box's line in Steam's log, or Steam coming to the front, until the box takes keys.
    var settle: TimeInterval = 1
    /// A box that opened longer ago may have been closed or typed in by the player.
    static let freshness: TimeInterval = 7

    func run() async -> Result {
        guard await isLocked() else { return .notTyped("Steam's log doesn't show a lock") }
        guard await !gameRuns() else { return .notTyped("a game runs") }
        let asked = Date()
        var lastAsked = asked
        await askForBox()
        var box: Date?
        repeat {
            if await stopped() { return .notTyped("stopped") }
            box = await boxOpened(asked)
            if box == nil, Date().timeIntervalSince(lastAsked) >= askAgainAfter {
                guard await isLocked() else { return await isUnlocked(asked) ? .unlocked : .notTyped("no longer locked") }
                lastAsked = Date()
                await askForBox()
            }
            if box == nil { try? await Task.sleep(for: .seconds(interval)) }
        } while box == nil && Date().timeIntervalSince(asked) < boxLimit
        guard let box else {
            guard await isLocked() else { return await isUnlocked(asked) ? .unlocked : .notTyped("no longer locked") }
            return .noBox
        }
        // On 2026-12-26 the keys went out while Lantern was still the Mac's front app, and Steam stayed locked.
        switch await bringForward() {
        case .came: break
        case let .keptBehind(app): return .keptBehind(app)
        case .noWindow: return .notTyped("Steam has no window to bring forward")
        }
        try? await Task.sleep(for: .seconds(settle))
        // Everything once more, right before the keys.
        guard await isLocked() else { return await isUnlocked(asked) ? .unlocked : .notTyped("no longer locked") }
        guard await !gameRuns() else { return .notTyped("a game runs") }
        guard await !stopped() else { return .notTyped("stopped") }
        guard Date().timeIntervalSince(box) <= Self.freshness else { return .notTyped("Steam's PIN box is not fresh") }
        switch await type() {
        case let .refused(why): return .notTyped(why)
        case .interrupted: return await waitForUnlock(asked, 1) ? .unlocked : .interrupted
        case let .unknown(why):
            // All four digits and Enter may have gone out, so this may have been a wrong PIN.
            if await waitForUnlock(asked, answerLimit) { return .unlocked }
            return await stopped() ? .interrupted : .unclear(why)
        case .typed:
            if await waitForUnlock(asked, answerLimit) { return .unlocked }
            return await stopped() ? .interrupted : .noUnlock   // Stop closes Steam, which says nothing about the PIN
        }
    }

    /// Why Steam must not be restarted for a second look at its box, or nil when it may: once per Play, for a Steam that already ran.
    static func reasonToKeepSteam(after result: Result, alreadyRan: Bool, stillLocked: Bool, gameRuns: Bool, downloads: Bool, stopped: Bool) -> String? {
        if result != .noBox { return "Steam's PIN box was there, or Steam is no longer locked" }   // a key may have been sent
        if !alreadyRan { return "this Steam is a fresh one" }
        if stopped { return "Stop was pressed" }
        if !stillLocked { return "Steam is no longer locked" }
        if gameRuns { return "a game runs" }
        return downloads ? "Steam downloads or updates a game" : nil
    }

    private func waitForUnlock(_ since: Date, _ limit: TimeInterval) async -> Bool {
        let from = Date()
        while true {
            if await isUnlocked(since) { return true }
            guard Date().timeIntervalSince(from) < limit, await !stopped() else { return false }
            try? await Task.sleep(for: .seconds(interval))
        }
    }
}

/// Steam's window belongs to one of its helper programs, which macOS lists as an app of its own.
enum SteamFront {
    enum Outcome: Equatable, Sendable {
        case came, noWindow
        /// The app that macOS left in front, if it has a name.
        case keptBehind(String?)

        var logged: String {
            switch self {
            case .came: "ok"
            case .noWindow: "Steam has no window"
            case .keptBehind: "macOS kept another app in front"
            }
        }
    }

    /// Wine makes a program a Dock app when it shows its first window.
    @MainActor private static func app(of programs: Set<pid_t>) -> NSRunningApplication? {
        programs.compactMap { NSRunningApplication(processIdentifier: $0) }.first { $0.activationPolicy == .regular }
    }
    @MainActor static func hasWindow(_ programs: Set<pid_t>) -> Bool { app(of: programs) != nil }

    @MainActor static func bring(_ programs: Set<pid_t>, limit: TimeInterval = 3) async -> Outcome {
        guard let app = app(of: programs) else { return .noWindow }
        let deadline = Date().addingTimeInterval(limit)
        repeat {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier { return .came }
            NSApplication.shared.yieldActivation(to: app)   // macOS lets another app forward only when the front one agrees
            app.activate()
            try? await Task.sleep(for: .milliseconds(250))
        } while Date() < deadline
        let front = NSWorkspace.shared.frontmostApplication
        if front?.processIdentifier == app.processIdentifier { return .came }
        return .keptBehind(front?.processIdentifier == getpid() ? nil : front?.localizedName)
    }
}
