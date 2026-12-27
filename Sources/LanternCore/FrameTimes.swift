import Foundation

/// The lines Apple's Metal HUD writes about twice a second when `MTL_HUD_LOG_ENABLED=1`:
///
///     metal-HUD: <frame number>,<graphics memory>,<process memory>,<present interval>,<GPU time>,...
///
/// in milliseconds. (Apple, "Monitoring your Metal app's graphics performance"; measured with a test program on
/// macOS 26.2.) An interval runs from one frame shown to the next one shown; a frame
/// that never reached the display has no pair. With the overlay on, macOS 26.2 writes every pair twice, see `once`.
/// The HUD writes with NSLog, so the lines reach two places, and only one of them is complete:
///
/// - the program's own error output, which Lantern keeps in Wine's file. Everything is there.
/// - the system log, where the pairs show up as `<private>` or are cut at about 1,000 characters.
///   The frame number survives, and that is enough for an average.
enum HUDText {
    struct Frame: Equatable, Sendable { let interval: Double; let gpu: Double }
    struct Line: Equatable, Sendable {
        var at: Date
        let pid: pid_t
        let firstFrame: Int
        let frames: [Frame]
        /// False when macOS hid or cut the pairs, or something else stopped them half way.
        let isWhole: Bool
        /// Milliseconds the listed frames cover.
        var covers: Double { frames.reduce(0) { $0 + $1.interval } }
    }
    struct Shader: Equatable, Sendable { let at: Date; let milliseconds: Double; let cached: Bool }

    /// Strict on purpose: a number that looks odd ends the line there, and nothing is filled in.
    static func line(_ message: Substring, at: Date, pid: pid_t) -> Line? {
        guard let start = message.range(of: "metal-HUD: ") else { return nil }
        let words = message[start.upperBound...].split(separator: ",", omittingEmptySubsequences: false)
        guard words.count >= 3, let first = Int(words[0]), first >= 0, number(words[1]) != nil else { return nil }
        guard number(words[2]) != nil else {
            // `2.00<private>`: the pairs are hidden, the frame number is not.
            guard let cut = words[2].firstIndex(of: "<"), number(words[2][..<cut]) != nil else { return nil }
            return Line(at: at, pid: pid, firstFrame: first, frames: [], isWhole: false)
        }
        var frames: [Frame] = [], i = 3, whole = true
        while i < words.count {
            guard i + 1 < words.count, let interval = number(words[i]), let gpu = number(words[i + 1]) else { whole = false; break }
            frames.append(Frame(interval: interval, gpu: gpu))
            i += 2
        }
        // A line cut inside its last number still reads as a number, with fewer decimals than the rest: 5.9 for 5.93.
        if whole, frames.count > 1, let last = words.last, decimals(last) < decimals(words[3]) { frames.removeLast(); whole = false }
        return Line(at: at, pid: pid, firstFrame: first, frames: frames, isWhole: whole)
    }

    /// The lines of one or more programs, in the order they were written, with every frame in them once.
    /// macOS 26.2's HUD writes each pair twice in a row, once before and once after it draws the overlay, and a line
    /// can end between the two. Taken as they are, a recording would hold 200% of the time.
    static func once(_ lines: [Line]) -> [Line] {
        struct Last { var at: Date; var doubled: Bool; var open: Frame? }
        var last: [pid_t: Last] = [:]
        // For lines with a few slow frames at the start: what the rest of the program's frames look like.
        let usual = Dictionary(grouping: lines, by: \.pid).mapValues { all in
            let inner = runs(all.flatMap(\.frames)).dropFirst().dropLast()
            return inner.count >= 2 && inner.lazy.filter { $0 % 2 == 0 }.count * 10 >= inner.count * 9
        }
        return lines.map { line in
            let before = last[line.pid], frames = line.frames
            let doubled = isDoubled(line, after: before?.at) ?? before?.doubled ?? usual[line.pid] ?? false
            guard doubled else { last[line.pid] = Last(at: line.at, doubled: false); return line }
            var kept: [Frame] = [], open = frames.isEmpty ? before?.open : nil
            var i = before?.open != nil && frames.first == before?.open ? 1 : 0
            while i < frames.count {
                kept.append(frames[i])
                if i + 1 < frames.count, frames[i + 1] == frames[i] { i += 2 } else { if i + 1 == frames.count { open = frames[i] }; i += 1 }
            }
            last[line.pid] = Last(at: line.at, doubled: true, open: open)
            return Line(at: line.at, pid: line.pid, firstFrame: line.firstFrame, frames: kept, isWhole: line.isWhole)
        }
    }

    /// How many equal frames follow each other, from the first to the last.
    private static func runs(_ frames: [Frame]) -> [Int] {
        var out: [Int] = []
        for (i, frame) in frames.enumerated() { if i > 0, frame == frames[i - 1] { out[out.count - 1] += 1 } else { out.append(1) } }
        return out
    }

    /// Nil when the line is too short to tell.
    private static func isDoubled(_ line: Line, after before: Date?) -> Bool? {
        let runs = runs(line.frames)
        // Real frame times differ, so equal neighbours all along the line are copies. The ends may be cut.
        if runs.count >= 4 { return runs.dropFirst().dropLast().allSatisfy { $0 % 2 == 0 } }
        // Frame times that are all the same say nothing; twice as much of them as there was time does.
        guard line.frames.count >= 8, let before, line.at > before else { return nil }
        return line.covers >= 1500 * line.at.timeIntervalSince(before)
    }

    private static func number(_ s: Substring) -> Double? {
        guard !s.isEmpty, s.utf8.allSatisfy({ (0x30...0x39).contains($0) || $0 == 0x2E }), s.utf8.last != 0x2E, s.utf8.first != 0x2E else { return nil }
        return Double(s)
    }
    private static func decimals(_ s: Substring) -> Int { s.firstIndex(of: ".").map { s.distance(from: $0, to: s.endIndex) - 1 } ?? 0 }

    // MARK: Where the lines come from

    /// What reading a source gave. `odd` counts HUD lines that could not be read at all.
    struct Found: Sendable { var lines: [Line] = []; var shaders: [Shader] = []; var odd = 0; var oddExample: String? }

    /// `2026-12-26 15:29:05.737 deadlock.exe[57749:7414918] metal-HUD: ...`, NSLog's form on the error output.
    static func output(_ text: String, pids: Set<pid_t>?) -> Found {
        var out = Found()
        let time = clock("yyyy-MM-dd HH:mm:ss.SSS")
        for raw in text.split(whereSeparator: \.isNewline) where raw.contains("metal-HUD:") {
            guard let m = raw.firstMatch(of: #/(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d\.\d{3}) [^\[]*\[(\d+):\w+\] metal-HUD: /#), let pid = pid_t(m.2), let at = time.date(from: String(m.1)) else {
                out.note(odd: raw); continue
            }
            if let pids, !pids.contains(pid) { continue }
            if let line = line(raw, at: at, pid: pid) { out.lines.append(line) } else { out.note(odd: raw) }
        }
        out.lines = once(out.lines)
        return out
    }

    /// `log stream` or `log show` with `--style ndjson`.
    static func systemLog(_ text: String, pids: Set<pid_t>?) -> Found {
        struct Entry: Decodable { let timestamp: String?, processID: pid_t?, subsystem: String?, signpostName: String?, eventMessage: String? }
        var out = Found()
        let time = clock("yyyy-MM-dd HH:mm:ss.SSSSSSZ"), decoder = JSONDecoder()
        for raw in text.split(whereSeparator: \.isNewline) where raw.hasPrefix("{") {
            let isFrame = raw.contains("metal-HUD:"), isShader = raw.contains("CompileShader")
            guard isFrame || isShader else { continue }
            guard let e = try? decoder.decode(Entry.self, from: Data(raw.utf8)), let message = e.eventMessage, let pid = e.processID,
                  let at = e.timestamp.flatMap(time.date) else { out.note(odd: raw); continue }
            if let pids, !pids.contains(pid) { continue }
            if message.hasPrefix("metal-HUD:") {
                if let line = line(message[...], at: at, pid: pid) { out.lines.append(line) } else { out.note(odd: message[...]) }
            } else if e.subsystem == "com.apple.metal.hud", e.signpostName == "CompileShader" || message.hasPrefix("CompileShader") {
                if let s = shader(message, at: at) { out.shaders.append(s) } else { out.note(odd: "a shader line without a time") }
            }
        }
        out.lines = once(out.lines)
        return out
    }

    /// `name: ParticleVs compilation-time: 5496250 cached: 0`, in nanoseconds: measured against the HUD's own words for the same shaders.
    static func shader(_ message: String, at: Date) -> Shader? {
        guard let m = message.firstMatch(of: #/compilation-time:\s*(\d+)\s+cached:\s*([01])(?!\d)/#), let time = Double(m.1) else { return nil }
        return Shader(at: at, milliseconds: time / 1e6, cached: m.2 == "1")
    }

    private static func clock(_ format: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = format
        return f
    }
}

extension HUDText.Found {
    mutating func note(odd text: Substring) { odd += 1; if oddExample == nil { oddExample = String(text.prefix(160)) } }
}

/// What one stretch of play looked like. A figure that the lines don't support is nil, never zero.
struct FrameStats: Codable, Equatable, Sendable {
    /// Length of the stretch, in seconds.
    var seconds: Double
    /// Frames with a known interval.
    var frames = 0
    /// Share of the stretch those frames cover. 1 is all of it.
    var coverage = 0.0
    var averageFPS: Double?
    /// The frame rate at the 99th and 99.9th percentile of the present interval.
    var low1FPS: Double?
    var low01FPS: Double?
    var medianMS: Double?
    var longestMS: Double?
    /// Present intervals over 25 and 50 ms, per minute.
    var over25PerMinute: Double?
    var over50PerMinute: Double?
    /// Percent of the frames within 4% of a display's or limit's interval, by its rate. A limit shows as most frames at one rate.
    var nearPercent: [Pace] = []
    /// Percent of the frames per range of milliseconds.
    var spread: [Range] = []
    var gpuMedianMS: Double?
    var shadersCompiled: Int?
    var shadersFromCache: Int?
    var shaderMS: Double?
    /// Why figures are missing or weak, for a person.
    var remarks: [String] = []

    struct Pace: Codable, Equatable, Sendable { var fps: Int; var percent: Double }
    struct Range: Codable, Equatable, Sendable { var fromMS: Double; var toMS: Double?; var percent: Double }
    /// Common displays, this Mac's 165 Hz one, and Deadlock's own `fps_max 181`.
    static let paces = [60, 120, 165, 181]
    static let edges: [Double] = [0, 5, 6, 7, 8, 9, 10, 12.5, 16, 17.5, 25, 50]

    /// Below this share of the time, lows and spikes would be about the wrong moments.
    static let enough = 0.9
    var isComplete: Bool { coverage >= Self.enough }

    /// `lines` are of one process, in any order. The whole recording goes in; `window` picks the stretch.
    static func make(lines all: [HUDText.Line], shaders: [HUDText.Shader]?, window: ClosedRange<Date>) -> FrameStats {
        let length = window.upperBound.timeIntervalSince(window.lowerBound)
        var out = FrameStats(seconds: length)
        if let shaders, !shaders.isEmpty {
            let here = shaders.filter { window.contains($0.at) }, fresh = here.filter { !$0.cached }
            out.shadersCompiled = fresh.count; out.shadersFromCache = here.count - fresh.count
            out.shaderMS = fresh.reduce(0) { $0 + $1.milliseconds }
        }
        guard length > 0 else { return out }
        let lines = all.sorted { $0.at < $1.at }
        // Half a millisecond, so rounding never drops the first or last frame.
        let edge = window.lowerBound.addingTimeInterval(-0.0005)...window.upperBound.addingTimeInterval(0.0005)
        var intervals: [Double] = [], gpu: [Double] = [], empty = 0
        for (i, line) in lines.enumerated() {
            // A line is written after its frames. A cut one lost its last frames, so it is counted from the line before.
            var end = line.isWhole || i == 0 ? line.at.addingTimeInterval(-line.covers / 1000) : lines[i - 1].at
            for frame in line.frames {
                let start = end
                end.addTimeInterval(frame.interval / 1000)
                // Both ends: the way back from another app, or the HUD's first interval (days long), is not this stretch.
                guard edge.contains(start), edge.contains(end) else { continue }
                if frame.interval > 0 { intervals.append(frame.interval) } else { empty += 1 }
                if frame.gpu > 0 { gpu.append(frame.gpu) }
            }
        }
        let total = intervals.reduce(0, +)
        out.frames = intervals.count
        out.coverage = total / 1000 / length
        if empty > 0 { out.remarks.append("\(empty) frames came without an interval and are not counted") }
        guard out.coverage <= 1.1 else {
            // More frame time than time: two pictures drawn at once, or not milliseconds after all.
            out.remarks.append("the frame times add up to \(Int(out.coverage * 100))% of the time, so no figures are given")
            return out
        }
        guard out.isComplete else {
            // The frame counter alone still gives an honest average.
            let inside = lines.filter { window.contains($0.at) }
            if let a = inside.first, let b = inside.last, b.at.timeIntervalSince(a.at) >= 0.8 * length,
               zip(inside, inside.dropFirst()).allSatisfy({ $0.firstFrame <= $1.firstFrame }), b.firstFrame > a.firstFrame {
                out.averageFPS = Double(b.firstFrame - a.firstFrame) / b.at.timeIntervalSince(a.at)
                out.remarks.append("average from the frame counter; only \(Int(out.coverage * 100))% of the frame times came through, too little for lows and spikes")
            } else { out.remarks.append(lines.isEmpty ? "no frame times" : "only \(Int(out.coverage * 100))% of the time has frame times, too little for figures") }
            return out
        }
        intervals.sort(); gpu.sort()
        out.averageFPS = Double(intervals.count) * 1000 / total
        out.medianMS = percentile(intervals, 0.5)
        out.longestMS = intervals.last
        // One frame in a hundred needs a hundred frames.
        if intervals.count >= 100 { out.low1FPS = percentile(intervals, 0.99).map { 1000 / $0 } }
        if intervals.count >= 1000 { out.low01FPS = percentile(intervals, 0.999).map { 1000 / $0 } }
        out.over25PerMinute = Double(intervals.lazy.filter { $0 > 25 }.count) * 60_000 / total
        out.over50PerMinute = Double(intervals.lazy.filter { $0 > 50 }.count) * 60_000 / total
        func percent(_ isIn: (Double) -> Bool) -> Double { Double(intervals.lazy.filter(isIn).count) * 100 / Double(intervals.count) }
        out.nearPercent = paces.map { rate in Pace(fps: rate, percent: percent { abs($0 * Double(rate) / 1000 - 1) <= 0.04 }) }
        out.spread = edges.indices.map { i in
            let from = edges[i], to = i + 1 < edges.count ? edges[i + 1] : nil
            return Range(fromMS: from, toMS: to, percent: percent { $0 > from && $0 <= to ?? .infinity })
        }
        out.gpuMedianMS = percentile(gpu, 0.5)
        return out
    }

    /// The slowest `length` seconds of a longer stretch: in a match, that is the fight. Looked for every five seconds.
    static func slowest(_ length: TimeInterval = 30, lines: [HUDText.Line], shaders: [HUDText.Shader]?, window: ClosedRange<Date>) -> FrameStats? {
        let room = window.upperBound.timeIntervalSince(window.lowerBound) - length
        guard room >= length else { return nil }
        return stride(from: 0, through: room, by: 5).compactMap { offset -> FrameStats? in
            let from = window.lowerBound.addingTimeInterval(offset), part = from...from.addingTimeInterval(length)
            let near = lines.filter { $0.at >= from.addingTimeInterval(-10) && $0.at <= part.upperBound.addingTimeInterval(10) }
            var stats = make(lines: near, shaders: shaders, window: part)
            guard stats.isComplete, stats.averageFPS != nil else { return nil }
            stats.remarks.append("from \(Int(offset)) to \(Int(offset + length)) s of this run")
            return stats
        }.min { $0.averageFPS! < $1.averageFPS! }
    }

    /// Nearest rank, so the answer is always a value that was measured.
    static func percentile(_ sorted: [Double], _ p: Double) -> Double? {
        guard !sorted.isEmpty else { return nil }
        // The small step back keeps 0.999 * 1000 from rounding up to rank 1000.
        return sorted[min(sorted.count, max(1, Int((p * Double(sorted.count) - 1e-9).rounded(.up)))) - 1]
    }
}
