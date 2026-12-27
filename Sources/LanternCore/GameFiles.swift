import Foundation

/// A setting inside a game's own files that stops it from working the way Lantern runs it.
struct GameFileRule: Sendable {
    let appID: Int
    /// Inside the game's folder.
    let path: String
    let key: String
    let bad: String
    let good: String
    /// Applies only when the game is about to use one of these.
    let graphics: Set<String>
    /// Shown to the player the first time the file is changed.
    let told: String

    /// Add a line here for the next game that needs one.
    static let all = [
        // Seen on 2026-12-26: Deadlock's file said -vulkan after a DirectX 11 session, and the next start
        // died after 35 seconds in winevulkan (vkQueueSubmit). Who wrote it, the player or the game, is unknown.
        GameFileRule(appID: 1_422_450, path: "game/citadel/cfg/boot.vcfg", key: "DefaultRenderSystemOption", bad: "-vulkan", good: "-dx11", graphics: ["dxmt"],
                     told: "Deadlock was set to Vulkan, which crashes here. Lantern switched it back to DirectX 11."),
    ]

    enum Outcome: Equatable, Sendable {
        case fine, missing
        /// `first` is false when Lantern has changed this file before.
        case changed(first: Bool)
        case failed(String)
    }

    static let backupSuffix = ".lantern-backup"
    private static let largest = 256 * 1024

    /// Changes only the value. Every other byte, line endings included, stays as it was.
    static func corrected(_ data: Data, key: String, bad: String, good: String) -> Data? {
        // One character per byte, so nothing is lost on the way through text.
        guard let text = String(data: data, encoding: .isoLatin1) else { return nil }
        let quoted = NSRegularExpression.escapedPattern(for:)
        guard let regex = try? NSRegularExpression(pattern: #"(?mi)^([ \t]*""# + quoted(key) + #""[ \t]+")"# + quoted(bad) + #"(")"#) else { return nil }
        let all = NSRange(text.startIndex..., in: text)
        guard regex.firstMatch(in: text, range: all) != nil else { return nil }
        return regex.stringByReplacingMatches(in: text, range: all, withTemplate: "$1" + NSRegularExpression.escapedTemplate(for: good) + "$2").data(using: .isoLatin1)
    }

    /// Call only while the game does not run. Keeps one backup beside the file.
    func apply(in gameFolder: URL) -> Outcome {
        let file = gameFolder.appending(path: path), backup = URL(fileURLWithPath: file.path + Self.backupSuffix)
        var st = stat()
        guard lstat(file.path, &st) == 0 else { return .missing }
        guard st.st_mode & S_IFMT == S_IFREG, st.st_size <= Self.largest else { return .failed("not a small regular file") }
        do {
            let old = try Data(contentsOf: file)
            guard let new = Self.corrected(old, key: key, bad: bad, good: good) else { return .fine }
            let first = LogFolder.kind(backup) == .missing
            try old.write(to: backup, options: .atomic)
            try new.write(to: file, options: .atomic)
            chmod(file.path, st.st_mode & 0o777)
            return .changed(first: first)
        } catch { return .failed(LogError.describe(error)) }
    }
}
