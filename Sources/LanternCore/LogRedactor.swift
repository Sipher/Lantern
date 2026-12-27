import Foundation
import HighballKit

/// Takes personal and secret text out of every value before it reaches a file.
struct LogRedactor: Sendable {
    let home: String
    /// The home folder as macOS may also spell it, once links are followed.
    private let realHome: String

    init(home: String = NSHomeDirectory()) {
        self.home = home
        realHome = URL(fileURLWithPath: home).resolvingSymlinksInPath().path
    }

    static let hidden = "[redacted]"

    /// The only environment variables that may be logged: switches, never paths or anything personal.
    static let environmentKeys: Set<String> = [
        "WINEMSYNC", "WINEESYNC", "WINEDLLOVERRIDES", "ROSETTA_ADVERTISE_AVX", "MTL_HUD_ENABLED", "MTL_HUD_LOG_ENABLED", "MTL_HUD_LOG_SHADER_ENABLED", "MTL_HUD_OPACITY", "DXMT_CONFIG", "DXMT_LOG_LEVEL",
        "DXVK_FRAME_RATE", "DXVK_ASYNC", "DXVK_LOG_LEVEL", "HB_PRESENT_PACE_FPS", "MVK_CONFIG_LOG_LEVEL",
    ]
    static func environment(_ env: [String: String]) -> String {
        env.filter { environmentKeys.contains($0.key) }.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " ")
    }

    private static let secretKeys: Set<String> = [
        "token", "access_token", "refresh_token", "password", "passwd", "secret", "cookie", "ticket", "auth", "steamid", "account", "accountname",
        "account_name", "persona", "personaname", "login", "username", "user", "email", "authorization",
    ]

    private struct Rule: @unchecked Sendable { let regex: NSRegularExpression; let with: String }
    private static let rules: [Rule] = [
        // Addresses: a name and password in front of the host, then everything after "?" or "#".
        (#"(?i)\b([a-z][a-z0-9+.-]*://)[^/\s@"']+@"#, "$1"),
        (#"(?i)\b([a-z][a-z0-9+.-]*://[^\s?#"']+)[?#][^\s"']+"#, "$1?[redacted]"),
        (#"(?i)\bbearer\s+\S+"#, "Bearer [redacted]"),
        // Whole header lines, since a cookie holds several values.
        (#"(?i)\b((?:set-)?cookie|authorization)\s*:\s*[^\n]+"#, "$1: [redacted]"),
        // Steam's own sign-in arguments: -login <name> <password>.
        (#"(?i)([-+/]login)\s+(?:"[^"]*"|\S+)(?:\s+(?![-+/])(?:"[^"]*"|\S+))?"#, "$1 [redacted]"),
        // name=value, name: value, "name" "value" for anything secret or personal.
        (#"(?i)(["']?[-\w]*(?:password|passwd|token|secret|cookie|ticket|api_?key|auth_?code|authorization|session_?id|steam_?id(?:64)?|account_?(?:name|id)|persona_?name|user_?name|steamguard|machine_?auth\w*)["']?)(\s*[=:]\s*|\s+(?="))(?:"[^"]*"|'[^']*'|[^\s,;&"']+)"#, "$1$2[redacted]"),
        (#"\beyJ[A-Za-z0-9_-]{8,}(?:\.[A-Za-z0-9_-]+)*"#, "[redacted]"),
        (#"(?<!\d)7656119\d{10}(?!\d)"#, "[steamid]"),
        (#"(?i)\bSTEAM_\d:\d:\d+"#, "[steamid]"),
        (#"\[[A-Za-z]:\d:\d+(?::\d+)?\]"#, "[steamid]"),
        (#"(?i)(userdata[/\\]+)\d+"#, "$1[id]"),
        (#"(?i)\bssfn\d+"#, "ssfn[id]"),
        (#"[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}"#, "[email]"),
        // Home folders of anyone, on the Mac and inside Windows.
        (#"/Users/(?!Shared\b)[^/\s"':]+"#, "~"),
        (#"(?i)(\bc:(?:\\+|/)users(?:\\+|/))(?!public\b)[^\\/\s"']+"#, "$1~"),
        (#"(?i)(drive_c/users/)(?!public\b)[^/\s"']+"#, "$1~"),
        // Long unbroken strings are keys or hashes, never something to read.
        (#"[A-Za-z0-9_+=]{40,}"#, "[redacted]"),
    ].map { Rule(regex: try! NSRegularExpression(pattern: $0.0), with: $0.1) }

    func clean(key: String, value: String) -> String {
        Self.secretKeys.contains(key.lowercased()) ? Self.hidden : clean(value)
    }

    func clean(_ raw: String) -> String {
        if Self.isHarmless(raw) { return raw }
        // A value is cut before it is searched, so one huge error text can't hold up the writer.
        var text = raw.count > 8000 ? String(raw.prefix(8000)) : raw
        for h in Set([home, realHome]) where h.count > 1 { text = text.replacingOccurrences(of: h, with: "~") }
        for rule in Self.rules {
            text = rule.regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: rule.with)
        }
        return text
    }

    /// Short plain words and numbers, most of what is logged, need no search.
    private static func isHarmless(_ s: String) -> Bool {
        var digits = 0, count = 0
        for b in s.utf8 {
            count += 1
            if count > 30 { return false }
            switch b {
            case 0x30...0x39: digits += 1; if digits >= 10 { return false }
            case 0x41...0x5A, 0x61...0x7A, 0x2E, 0x5F, 0x2D, 0x25: digits = 0   // letters . _ - %
            default: return false
            }
        }
        return !s.lowercased().hasPrefix("ssfn")
    }
}

extension LogError {
    /// The kit's errors can carry a whole command line and everything a tool printed.
    static func kitText(_ error: Error) -> String? {
        guard case let .processFailed(command, status, output)? = error as? HighballError else { return nil }
        let first = command.hasPrefix("/") ? (command.components(separatedBy: " -").first ?? command) : String(command.prefix { $0 != " " })
        let tool = first.split(separator: "/").last.map(String.init) ?? "a tool"
        return "\(tool) exited with \(status): \(output.suffix(400))"
    }
}
