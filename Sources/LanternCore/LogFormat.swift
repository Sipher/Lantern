import Foundation

public enum LogLevel: String, Sendable, Comparable {
    case debug = "DEBUG", info = "INFO", warn = "WARN", error = "ERROR"
    private var rank: Int { switch self { case .debug: 0; case .info: 1; case .warn: 2; case .error: 3 } }
    public static func < (a: LogLevel, b: LogLevel) -> Bool { a.rank < b.rank }
}

/// Which file a line goes to.
public enum LogArea: Hashable, Sendable {
    case app, setup, steam, health, game(Int)
    public var name: String {
        switch self {
        case .app: "app"
        case .setup: "setup"
        case .steam: "steam"
        case .health: "health"
        case let .game(id): "game-\(id)"
        }
    }
}

public typealias LogFields = KeyValuePairs<String, Any?>

/// `14:03:22.145 INFO  steam  open.start  first_start=true`
enum LogFormat {
    static let maxValue = 1500

    static func line(_ date: Date, _ level: LogLevel, _ area: String, _ event: String, _ fields: [(String, String)], redactor: LogRedactor) -> String {
        var out = "\(time(date)) \(level.rawValue.padding(toLength: 5, withPad: " ", startingAt: 0)) \(area)  \(event)"
        if !fields.isEmpty { out += " " }
        for (key, value) in fields { out += " \(key)=\(quoted(redactor.clean(key: key, value: value)))" }
        return out
    }

    private static func parts(_ date: Date) -> (tm, Int) {
        let t = date.timeIntervalSince1970
        var seconds = time_t(t.rounded(.down)), out = tm()
        localtime_r(&seconds, &out)
        return (out, min(999, Int((t - t.rounded(.down)) * 1000)))
    }
    private static func pad(_ n: some BinaryInteger, _ width: Int = 2) -> String {
        let s = String(n)
        return s.count >= width ? s : String(repeating: "0", count: width - s.count) + s
    }
    static func time(_ date: Date) -> String {
        let (t, ms) = parts(date)
        return "\(pad(t.tm_hour)):\(pad(t.tm_min)):\(pad(t.tm_sec)).\(pad(ms, 3))"
    }
    static func day(_ date: Date) -> String {
        let (t, _) = parts(date)
        return "\(t.tm_year + 1900)-\(pad(t.tm_mon + 1))-\(pad(t.tm_mday))"
    }
    /// The name of a run's folder.
    static func folderName(_ date: Date) -> String {
        let (t, _) = parts(date)
        return "\(day(date))_\(pad(t.tm_hour))-\(pad(t.tm_min))-\(pad(t.tm_sec))"
    }
    /// The kit names its files in UTC, so every file says how far local time is from it.
    static func utcOffset(_ date: Date) -> String {
        let s = TimeZone.current.secondsFromGMT(for: date)
        return "\(s < 0 ? "-" : "+")\(pad(abs(s) / 3600)):\(pad(abs(s) / 60 % 60))"
    }

    static func text(_ value: Any) -> String {
        switch value {
        case let v as String: return v
        case let v as Double:
            let s = String(format: "%.2f", v)
            return s.hasSuffix(".00") ? String(s.dropLast(3)) : s
        case let v as URL: return v.isFileURL ? v.path : v.absoluteString
        case let v as [String]: return v.joined(separator: ",")
        default: return "\(value)"
        }
    }

    /// Quotes only when needed, and never lets a value break out of its line.
    static func quoted(_ raw: String) -> String {
        var value = raw
        if value.count > maxValue { value = "\(value.prefix(maxValue))... [\(value.count - maxValue) more characters]" }
        let plain = !value.isEmpty && value.unicodeScalars.allSatisfy { $0.value > 32 && $0.value != 127 && !(0x80...0x9F).contains($0.value) && $0 != "\"" && $0 != "=" && $0 != "\\" }
        if plain { return value }
        var out = "\""
        for u in value.unicodeScalars {
            switch u {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": break
            case "\t": out += "\\t"
            default:
                if u.value < 32 || (0x7F...0x9F).contains(u.value) || (0x202A...0x202E).contains(u.value) { out += "\\u{\(String(u.value, radix: 16))}" }
                else { out.unicodeScalars.append(u) }
            }
        }
        return out + "\""
    }

    static func seconds(_ s: TimeInterval) -> String { String(format: s < 10 ? "%.2fs" : "%.1fs", s) }
    static func megabytes(_ bytes: Int64) -> Double { Double(bytes) / 1_000_000 }
}

/// An error as one short text for the log, without command lines.
enum LogError {
    static func describe(_ error: Error) -> String {
        if let e = error as? LanternError { return e.message }
        if let kit = kitText(error) { return kit }
        let ns = error as NSError
        if ns.domain == "LanternCore.LanternError" || ns.domain.hasPrefix("HighballKit.") { return String("\(error)".prefix(600)) }
        var out = "\(ns.domain) \(ns.code): \(ns.localizedDescription)"
        if let host = (ns.userInfo[NSURLErrorFailingURLErrorKey] as? URL)?.host() { out += " host \(host)" }
        if let under = ns.userInfo[NSUnderlyingErrorKey] as? NSError { out += " (\(under.domain) \(under.code))" }
        return String(out.prefix(600))
    }
}

/// When to write the next line about a wait: after 5, 10, 20, 40 and 60 seconds, then once a minute.
struct WaitTicker {
    private let began = ProcessInfo.processInfo.systemUptime
    private var next: TimeInterval = 5
    var elapsed: TimeInterval { ProcessInfo.processInfo.systemUptime - began }
    mutating func isDue() -> Bool {
        guard elapsed >= next else { return false }
        while next <= elapsed { next = next < 40 ? next * 2 : (next / 60).rounded(.down) * 60 + 60 }
        return true
    }
}
