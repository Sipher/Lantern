import Foundation
import HighballKit

/// Reads the lines added to a file since it was made, each once. Not safe for two threads at once.
final class NewLines {
    private let file: URL
    private var inode: UInt64 = 0
    private var offset: UInt64 = 0
    private var partial = Data()
    private static let mostPerRead = 1 << 20

    init(file: URL) {
        self.file = file
        if let now = look() { (inode, offset) = now }
    }

    private func look() -> (UInt64, UInt64)? {
        var st = stat()
        guard stat(file.path, &st) == 0 else { return nil }
        return (st.st_ino, UInt64(max(0, st.st_size)))
    }

    func read() -> [String] {
        guard let (node, size) = look() else { return [] }
        // A new client may start a new file. Its older lines are told apart by their time.
        if node != inode || size < offset { inode = node; offset = 0; partial = Data() }
        guard size > offset, let handle = try? FileHandle(forReadingFrom: file) else { return [] }
        defer { try? handle.close() }
        guard (try? handle.seek(toOffset: offset)) != nil, let data = try? handle.read(upToCount: Self.mostPerRead), !data.isEmpty else { return [] }
        offset += UInt64(data.count)
        partial.append(data)
        guard let end = partial.lastIndex(of: 0x0A) else {
            if partial.count > Self.mostPerRead { partial = Data() }
            return []
        }
        let text = String(decoding: partial[...end], as: UTF8.self)
        partial = Data(partial[partial.index(after: end)...])
        // Steam's lines end in CRLF, which Swift takes for one character.
        return text.split(whereSeparator: \.isNewline).map(String.init)
    }
}

/// Follows Steam's `logs/console_log.txt` from the moment a launch begins, reading only what is new.
/// Used by one launch at a time; the lock is for hopping between threads.
final class SteamConsole: @unchecked Sendable {
    /// Steam's own answer that it won't start a game.
    struct Refusal: Equatable, Sendable {
        let appID: Int
        /// For example `AppError_45`.
        let code: String
        let at: Date

        /// Steam doesn't document its codes. In a session on 2026-12-26 it answered AppError_45 to every
        /// launch while the account's Family View was locked, and started the same game in the same
        /// client once it was unlocked. So the meaning is inferred, not known.
        var isProbablyFamilyView: Bool { code == "AppError_45" }

        func message(game: String, familyViewHint: Bool) -> String {
            guard isProbablyFamilyView else { return "Steam couldn't start \(game) (\(code)). The Steam window has the details." }
            return familyViewHint ? "Steam's Family View is locked. Enter your PIN in the Steam window, then press Play again."
                : "Steam refused to start \(game). If Family View is locked, enter your PIN in the Steam window, then press Play again."
        }
    }

    private let tail: NewLines
    private let lock = NSLock()
    /// This launch's GameAction lines; nothing else from the file is kept.
    private var actions: [String] = []

    init(steamRoot: URL) { tail = NewLines(file: steamRoot.appending(path: "logs/console_log.txt")) }

    func read() {
        lock.lock(); defer { lock.unlock() }
        actions += tail.read().filter { $0.contains("GameAction [AppID ") }
        if actions.count > 400 { actions.removeFirst(actions.count - 400) }
    }

    /// Whether Steam took up this game at all since this began to read.
    func hasHeard(of appID: Int) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return actions.contains { $0.contains("GameAction [AppID \(appID),") }
    }

    /// Whether Steam began to start this game again after it refused it, without Lantern asking.
    func startedAgain(_ appID: Int, after refusal: Date) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let last = actions.last(where: { $0.contains("GameAction [AppID \(appID),") }), let at = Self.time(of: last) else { return false }
        return at > refusal && !last.contains("LaunchApp failed") && !last.contains("task to Failed")
    }

    /// The newest refusal of this game. Steam's times have whole seconds, so one second of slack.
    func refusal(of appID: Int, since: Date) -> Refusal? {
        lock.lock(); defer { lock.unlock() }
        return actions.reversed().lazy.compactMap(Self.refusal(in:)).first { $0.appID == appID && $0.at >= since.addingTimeInterval(-1) }
    }

    /// `[2026-12-26 14:10:43] GameAction [AppID 1422450, ActionID 1] : LaunchApp failed with AppError_45 with "Steam"`
    static func refusal(in line: String) -> Refusal? {
        guard let m = line.firstMatch(of: #/GameAction \[AppID (\d+), ActionID \d+\] : LaunchApp failed with ([A-Za-z0-9_]{1,40})/#),
              let appID = Int(m.1), let at = time(of: line) else { return nil }
        return Refusal(appID: appID, code: String(m.2), at: at)
    }

    private static let clock: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"; f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()
    /// `[yyyy-MM-dd HH:mm:ss]`, local time.
    static func time(of line: String) -> Date? {
        guard line.first == "[", let close = line.firstIndex(of: "]") else { return nil }
        return clock.date(from: String(line[line.index(after: line.startIndex)..<close]))
    }

    /// Whether Steam noted `request` at `since` or later: `[…] ExecCommandLine: ""C:\…\steam.exe" steam://open/main"`. Without a log nobody can tell, so that counts as noted.
    static func noted(_ request: String, in text: String, since: Date) -> Bool {
        let from = Date(timeIntervalSince1970: since.timeIntervalSince1970.rounded(.down))
        return text.isEmpty || text.split(whereSeparator: \.isNewline).reversed().contains { line in
            line.contains("ExecCommandLine:") && line.contains(request) && (time(of: String(line)).map { $0 >= from } ?? false)
        }
    }
    static func noted(_ request: String, steamRoot: URL, since: Date) -> Bool {
        noted(request, in: FileTail.text(steamRoot.appending(path: "logs/console_log.txt"), last: 65_536), since: since)
    }

    /// Whether Steam waits for an answer from the player, by the kit's rules.
    func pending(now: Date = Date()) -> SteamGameAction.Pending? {
        lock.lock(); defer { lock.unlock() }
        return SteamGameAction.pending(lines: actions, now: now)
    }
}
