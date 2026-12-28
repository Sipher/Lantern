import Darwin
import Foundation

/// The Dock labels a Wine program with the name of the file that started it, so that file gets the name of the game.
/// `LoaderNames` keeps the files, `DockNameChoice` decides which name comes next.
enum DockName {
    /// Steam's name, and the one for everything that has no better one.
    static let rest = "Steam Lantern"

    /// A game's title as a file name, or nil when nothing usable is left. Titles come from Steam, so they are not trusted.
    static func clean(_ title: String) -> String? {
        var text = String.UnicodeScalarView()
        for scalar in title.precomposedStringWithCanonicalMapping.unicodeScalars {
            switch scalar {
            case "/", ":", "\\": text.append(" ")
            case "™", "®", "©": continue
            default:
                switch scalar.properties.generalCategory {
                case .control, .format, .lineSeparator, .paragraphSeparator, .privateUse, .unassigned, .surrogate: continue
                default: text.append(scalar)
                }
            }
        }
        var name = trimmed(String(String(text).split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(60)))
        while name.utf8.count > 200 { name = trimmed(String(name.dropLast())) }
        return isUsable(name) ? name : nil
    }

    private static func trimmed(_ text: String) -> String { text.trimmingCharacters(in: CharacterSet(charactersIn: " .")) }

    /// Never one of Wine's own files in that folder, whatever the case: the disk doesn't tell `WINESERVER` from `wineserver`.
    static func isUsable(_ name: String) -> Bool {
        !name.isEmpty && name.utf8.count <= 200 && !name.contains("/") && !name.hasPrefix(".") && !name.lowercased().hasPrefix("wine")
    }
}

/// Which name the next Windows program gets.
enum DockNameChoice: Equatable {
    /// As it is now.
    case leave
    /// Wine's own file, without any naming.
    case plain
    case name(String)
    /// The name, and a bundle that makes macOS take the program for a game.
    case game(String, appID: Int)

    /// Between games. A game that runs or is being started keeps its name: its launcher may start it again.
    static func atRest(enabled: Bool, gameRuns: Bool, starting: Bool) -> DockNameChoice {
        if gameRuns || starting { return .leave }
        return enabled ? .name(DockName.rest) : .plain
    }

    /// Right before Steam is asked to start a game. A Steam that isn't ready may still start its own programs, and those must not get the game's name.
    /// With an `appID` macOS shall take it for a game.
    static func forGame(_ title: String, appID: Int? = nil, enabled: Bool, steamReady: Bool) -> DockNameChoice {
        guard enabled, steamReady, let name = DockName.clean(title) else { return .leave }
        return appID.map { .game(name, appID: $0) } ?? .name(name)
    }
}

/// The files behind it, in the engine's own `bin`. Wine starts every program through `bin/wine` there:
/// - `wine` is a link to a copy with the wanted name, or Wine's own file while nothing is named
/// - for a game that copy lies in a `GameBundle`
/// - `wine.lantern` is Wine's own file, the measure for every copy and the way back
///
/// `wine` is there at every moment, because files are finished under another name and then renamed over it. One gap is
/// macOS's: who follows the link in the very instant it is replaced can get an error (EINVAL, well under a microsecond,
/// measured on 2026-12-27). So it changes only when nothing is being started, and nothing changes when the name stays.
/// Programs that run keep the name they were started with.
struct LoaderNames: Sendable {
    enum State: Equatable {
        case plain, named(String)
        /// The link leads into this game's bundle.
        case game(String)
        /// A link Lantern didn't make, as the kit makes one for arm64 engines. Left alone.
        case foreign
        /// `wine` is gone, or its link leads nowhere.
        case broken
    }
    enum Failure: Error, Equatable { case foreign, noOriginal, badName, taken, busy, system(String, Int32) }

    let bin: URL
    private var wine: URL { bin.appending(path: "wine") }
    private var original: URL { bin.appending(path: "wine.lantern") }

    var state: State {
        if let target = try? FileManager.default.destinationOfSymbolicLink(atPath: wine.path) {
            if let game = GameBundle.name(ofLink: target) {
                return Self.isProgram(bin.appending(path: target)) && GameBundle.hasLibraries(game, in: bin) ? .game(game) : .broken
            }
            guard !target.contains("/") else { return .foreign }
            return Self.isProgram(bin.appending(path: target)) ? .named(target) : .broken
        }
        return Self.isProgram(wine) ? .plain : .broken
    }

    /// Gives the programs that start from now on this name. On any error `wine` is as it was.
    func point(to name: String) throws {
        guard DockName.isUsable(name) else { throw Failure.badName }
        let turn = try takeTurn()
        defer { close(turn) }
        switch state {
        case .named(name): return
        default: try beReady()
        }
        let target = bin.appending(path: name)
        if Self.exists(target) {
            guard Self.isProgram(target), same(target, original) else { throw Failure.taken }
        } else {
            try place(target) { try FileManager.default.copyItem(at: original, to: $0) }
        }
        try link(to: name)
    }

    /// The same through the game's bundle. On any error `wine` is as it was, and the plain name still works.
    func point(toGame name: String, appID: Int) throws {
        guard DockName.isUsable(name) else { throw Failure.badName }
        let turn = try takeTurn()
        defer { close(turn) }
        try beReady()
        try GameBundle(bin: bin, name: name, appID: appID).prepare(loader: original)
        if state != .game(name) { try link(to: GameBundle.program(name)) }
        removeOld(keeping: name)
    }

    private func beReady() throws {
        switch state {
        case .foreign: throw Failure.foreign
        case .broken: throw Failure.noOriginal
        case .named, .game: break
        case .plain: try keepOriginal()
        }
        guard Self.isProgram(original) else { throw Failure.noOriginal }
    }

    private func link(to target: String) throws {
        try place(wine) { try FileManager.default.createSymbolicLink(atPath: $0.path, withDestinationPath: target) }
    }

    /// Other games' bundles and copies, and drafts of a Lantern that was killed. Nothing that runs, and nothing Lantern didn't make.
    private func removeOld(keeping name: String) {
        let running = GameBundle.running(in: bin)
        for entry in (try? FileManager.default.contentsOfDirectory(atPath: bin.path)) ?? [] {
            let file = bin.appending(path: entry), lower = entry.lowercased()
            guard !lower.hasPrefix("wine"), lower != name.lowercased() + ".app", lower != DockName.rest.lowercased(),
                  !running.contains(where: { GameBundle.uses($0, entry) }) else { continue }
            let ours = entry.hasPrefix(".lantern-") || (entry.hasSuffix(".app") ? GameBundle.isOurs(file) : Self.isProgram(file) && same(file, original))
            if ours { try? FileManager.default.removeItem(at: file) }
        }
    }

    /// Makes `wine` a regular file again.
    func restorePlain() throws {
        let turn = try takeTurn()
        defer { close(turn) }
        switch state {
        case .plain, .foreign: return
        case .named, .game, .broken: try putBack()
        }
    }

    private func putBack() throws {
        guard Self.isProgram(original) else { throw Failure.noOriginal }
        try place(wine) { try FileManager.default.copyItem(at: original, to: $0) }
    }

    /// Brings back a `wine` that is gone. True when it had to.
    @discardableResult
    func repair() -> Bool {
        guard let turn = try? takeTurn() else { return false }
        defer { close(turn) }
        return state == .broken && (try? putBack()) != nil
    }

    /// Only ever called while `wine` is Wine's own regular file. Another `wine` than last time means other files were put
    /// into this folder, so the copies of the old one go too.
    private func keepOriginal() throws {
        if Self.exists(original) {
            if Self.isProgram(original), same(original, wine) { return }
            for name in (try? FileManager.default.contentsOfDirectory(atPath: bin.path)) ?? [] where DockName.isUsable(name) {
                let file = bin.appending(path: name)
                if Self.isProgram(file), same(file, original) { unlink(file.path) }
            }
        }
        try place(original) { try FileManager.default.copyItem(at: wine, to: $0) }
    }

    /// One Lantern at a time, lantern-check included. Two at once could take a link for Wine's own file. Closing it ends the turn.
    private func takeTurn() throws -> Int32 {
        let folder = open(bin.path, O_RDONLY | O_CLOEXEC)
        guard folder >= 0 else { throw Failure.system("open", errno) }
        for _ in 0..<50 {
            if flock(folder, LOCK_EX | LOCK_NB) == 0 { return folder }
            usleep(10_000)
        }
        close(folder)
        throw Failure.busy
    }

    private func place(_ file: URL, _ make: (URL) throws -> Void) throws {
        let draft = bin.appending(path: ".lantern-\(UUID().uuidString)")
        defer { unlink(draft.path) }
        try make(draft)
        guard rename(draft.path, file.path) == 0 else { throw Failure.system("rename", errno) }
    }

    private func same(_ a: URL, _ b: URL) -> Bool { FileManager.default.contentsEqual(atPath: a.path, andPath: b.path) }

    private static func exists(_ file: URL) -> Bool { var st = stat(); return lstat(file.path, &st) == 0 }
    /// A regular file, no link, that may be run and isn't empty.
    private static func isProgram(_ file: URL) -> Bool {
        var st = stat()
        return lstat(file.path, &st) == 0 && st.st_mode & S_IFMT == S_IFREG && st.st_size > 0 && access(file.path, X_OK) == 0
    }
}
