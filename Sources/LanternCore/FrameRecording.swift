import Foundation

/// One measured session: a label, a few runs of the same routine, and what the Mac was doing. Saved as
/// `logs/fps/<date>_<time>-<label>.json`; the raw lines are not kept in it.
struct FrameRecording: Codable, Sendable {
    struct Mac: Codable, Equatable, Sendable { var thermal: String; var memoryPressure: String; var swapMB: Int }
    struct Block: Codable, Sendable { var name: String; var stats: FrameStats }
    struct Run: Codable, Sendable {
        var number: Int
        var started: Date
        var blocks: [Block]
        var macIdlePercent: Double?
        var otherApps: [OtherPrograms.Share] = []
        /// At the end of the run.
        var mac: Mac?
    }
    var format = 1
    var label: String
    var note: String?
    var game: String
    var started: Date
    var engine: String
    /// Lantern's settings that change how the game runs.
    var settings: PlaySettings
    /// "Wine's file" or "system log".
    var source = ""
    var lines = 0
    var oddLines = 0
    var oddExample: String?
    var runs: [Run] = []

    /// A run that says nothing about the change being tested. From the plan's rules.
    static func voids(_ run: Run) -> String? {
        guard let mac = run.mac else { return nil }
        if mac.thermal != "nominal" { return "the Mac was warm (\(mac.thermal))" }
        if mac.memoryPressure != "normal" { return "memory was short (\(mac.memoryPressure))" }
        if mac.swapMB > 0 { return "the Mac was swapping (\(mac.swapMB) MB)" }
        return nil
    }

    // MARK: Files

    static func folder(home: URL?) -> URL { LanternHome.paths(home: home).logs.appending(path: "fps", directoryHint: .isDirectory) }

    static func slug(_ label: String) -> String {
        let clean = label.lowercased().unicodeScalars.map { ("a"..."z").contains($0) || ("0"..."9").contains($0) ? Character($0) : "-" }
        let joined = String(clean).split(separator: "-").joined(separator: "-")
        return joined.isEmpty ? "run" : String(joined.prefix(40))
    }
    var fileName: String { "\(LogFormat.folderName(started))-\(Self.slug(label)).json" }

    private static let iso = Date.ISO8601FormatStyle(includingFractionalSeconds: true)

    func save(home: URL?) throws -> URL {
        let folder = Self.folder(home: home), url = folder.appending(path: fileName)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .custom { date, to in var c = to.singleValueContainer(); try c.encode(date.formatted(Self.iso)) }
        try encoder.encode(self).write(to: url, options: .atomic)
        return url
    }
    static func load(_ url: URL) throws -> FrameRecording {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { from in try Date(from.singleValueContainer().decode(String.self), strategy: Self.iso) }
        return try decoder.decode(FrameRecording.self, from: Data(contentsOf: url))
    }
    /// Every readable recording, oldest first.
    static func all(home: URL?) -> [(name: String, recording: FrameRecording)] {
        let folder = folder(home: home)
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasSuffix(".json") }
        return names.compactMap { name in (try? load(folder.appending(path: name))).map { (String(name.dropLast(5)), $0) } }
            .sorted { $0.1.started < $1.1.started }
    }

    // MARK: Text

    func report() -> String {
        var out = ["\(label): \(game), \(LogFormat.folderName(started)), \(engine)"]
        if let note { out.append("note: \(note)") }
        out.append("Lantern: graphics \(settings.graphics.rawValue), frame limit \(settings.fpsCap.map(String.init) ?? "none"), Retina \(settings.retina ? "on" : "off")")
        out.append("from \(source.isEmpty ? "nothing" : source), \(lines) lines\(oddLines > 0 ? ", \(oddLines) unreadable, such as: \(oddExample ?? "")" : "")")
        for run in runs {
            let apps = run.otherApps.prefix(5).map { "\($0.name) \(Int($0.percent))%" }.joined(separator: ", ")
            out.append("")
            out.append("run \(run.number)" + (run.macIdlePercent.map { ", Mac \(Int($0))% idle" } ?? "") + (apps.isEmpty ? "" : ", others: \(apps)")
                       + (Self.voids(run).map { ". DOES NOT COUNT: \($0)" } ?? ""))
            for block in run.blocks { out += Self.text(block) }
        }
        return out.joined(separator: "\n")
    }

    static func text(_ block: Block) -> [String] {
        let s = block.stats
        func f(_ v: Double?, _ digits: Int = 0) -> String { v.map { String(format: "%.\(digits)f", $0) } ?? "-" }
        func ms(_ v: Double) -> String { v == v.rounded() ? String(Int(v)) : String(v) }
        var out = ["  \(block.name): average \(f(s.averageFPS)) fps, 1% low \(f(s.low1FPS)), 0.1% low \(f(s.low01FPS)), median \(f(s.medianMS, 1)) ms, longest \(f(s.longestMS, 1)) ms",
                   "    over 25 ms \(f(s.over25PerMinute, 1)) a minute, over 50 ms \(f(s.over50PerMinute, 1)) a minute, GPU \(f(s.gpuMedianMS, 1)) ms, shaders compiled "
                       + (s.shadersCompiled.map { "\($0) (\(f(s.shaderMS)) ms), \(s.shadersFromCache ?? 0) from cache" } ?? "not known")]
        if !s.nearPercent.isEmpty {
            out.append("    frames near a limit: " + s.nearPercent.map { "\($0.fps) fps \(Int($0.percent.rounded()))%" }.joined(separator: ", "))
            let used = s.spread.filter { $0.percent >= 0.5 }
            out.append("    frame times: " + used.map { r in
                "\(r.toMS.map { "\(ms(r.fromMS)) to \(ms($0))" } ?? "over \(ms(r.fromMS))") ms \(Int(r.percent.rounded()))%"
            }.joined(separator: ", "))
        }
        out += s.remarks.map { "    note: \($0)" }
        return out
    }
}

/// The plan's rule for a real difference: baseline, change, baseline again, and no overlap.
struct FrameComparison {
    enum Verdict: Equatable { case better, worse, noDifference, drifted, unproven(String) }
    struct Row: Equatable { let block: String, what: String; let first: [Double], change: [Double], again: [Double]; let verdict: Verdict }
    let rows: [Row]
    let remarks: [String]

    private static let figures: [(what: String, margin: Double, higherIsBetter: Bool, value: @Sendable (FrameStats) -> Double?)] = [
        ("average fps", 0.05, true, { $0.averageFPS }),
        ("1% low fps", 0.10, true, { $0.low1FPS }),
        ("over 25 ms a minute", 0, false, { $0.over25PerMinute }),
    ]

    init(_ a: FrameRecording, _ b: FrameRecording, again: FrameRecording?) {
        var remarks: [String] = [], rows: [Row] = []
        func counted(_ r: FrameRecording) -> [FrameRecording.Run] {
            r.runs.filter { run in
                guard let why = FrameRecording.voids(run) else { return true }
                remarks.append("\(r.label), run \(run.number) does not count: \(why)")
                return false
            }
        }
        let first = counted(a), second = counted(again ?? a), baseline = again == nil ? first : first + second, base = baseline.compactMap(\.macIdlePercent)
        var change = counted(b)
        if !base.isEmpty {
            let usual = base.reduce(0, +) / Double(base.count)
            change.removeAll { run in
                guard let idle = run.macIdlePercent, abs(idle - usual) > 15 else { return false }
                remarks.append("\(b.label), run \(run.number) does not count: the Mac was \(Int(idle))% idle, against \(Int(usual))% in the baseline")
                return true
            }
        }
        if again == nil { remarks.append("the baseline was not run again after the change, so nothing here is proven") }
        // Any run can lack a block, such as the slowest part of a run with gaps.
        let names = (first + change + second).flatMap(\.blocks).map(\.name).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        for name in names {
            func blocks(_ runs: [FrameRecording.Run]) -> [FrameStats] { runs.compactMap { $0.blocks.first { $0.name == name }?.stats } }
            // An average from the frame counter also counts frames that were never shown, so the two kinds don't mix.
            let anyComplete = blocks(first + change + second).contains(where: \.isComplete)
            for figure in Self.figures {
                func values(_ runs: [FrameRecording.Run]) -> [Double] { blocks(runs).filter { $0.isComplete || !anyComplete }.compactMap(figure.value) }
                let x = values(first), y = values(change), z = again == nil ? [] : values(second)
                rows.append(Row(block: name, what: figure.what, first: x, change: y, again: z,
                                verdict: Self.judge(x, y, z, margin: figure.margin, higherIsBetter: figure.higherIsBetter)))
            }
        }
        self.rows = rows
        self.remarks = remarks.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    static func judge(_ a: [Double], _ b: [Double], _ again: [Double], margin: Double, higherIsBetter: Bool) -> Verdict {
        guard a.count >= 3, b.count >= 3, again.count >= 3 else { return .unproven("needs three good runs each of baseline, change and baseline again") }
        func mean(_ v: [Double]) -> Double { v.reduce(0, +) / Double(v.count) }
        let base = a + again, was = mean(base), now = mean(b)
        // Spikes have no margin of their own; the two baselines have to overlap instead.
        if margin > 0 ? abs(mean(again) - mean(a)) > margin * mean(a) : a.max()! < again.min()! || again.max()! < a.min()! { return .drifted }
        guard abs(now - was) >= margin * was else { return .noDifference }
        if b.min()! > base.max()! { return higherIsBetter ? .better : .worse }
        if b.max()! < base.min()! { return higherIsBetter ? .worse : .better }
        return .noDifference
    }

    func report() -> String {
        func list(_ v: [Double]) -> String { v.isEmpty ? "-" : v.map { String(format: "%.1f", $0) }.joined(separator: " ") }
        var out: [String] = [], block = ""
        for row in rows {
            if row.block != block { block = row.block; out.append("\(block):") }
            let verdict = switch row.verdict {
            case .better: "BETTER"
            case .worse: "WORSE"
            case .noDifference: "no real difference"
            case .drifted: "void, the two baselines differ too much; repeat the session"
            case let .unproven(why): "not proven, \(why)"
            }
            out.append("  \(row.what): \(list(row.first)) | \(list(row.change)) | \(list(row.again))  \(verdict)")
        }
        return (["baseline | change | baseline again, one figure per run"] + out + remarks.map { "note: \($0)" }).joined(separator: "\n")
    }
}

/// When each run and block happens. The player goes by a phone timer started with the command.
struct FrameSchedule: Equatable, Sendable {
    static let routine = ["still", "flicks", "route", "menu"]
    /// Cut from both ends of a named block, so timing by eye is enough.
    static let trim: TimeInterval = 5
    var delay: TimeInterval, seconds: TimeInterval, runs: Int, blocks: [String]

    init(delay: TimeInterval, seconds: TimeInterval, runs: Int, blocks: [String]) throws {
        guard (0...1800).contains(delay), (5...1800).contains(seconds), (1...10).contains(runs) else { throw LanternError("Use --seconds 5 to 1800, --runs 1 to 10 and --delay up to 1800.") }
        guard Set(blocks).count == blocks.count, blocks.isEmpty || seconds / Double(blocks.count) >= 15 else { throw LanternError("Each block needs its own name and at least 15 seconds.") }
        self.delay = delay; self.seconds = seconds; self.runs = runs; self.blocks = blocks
    }

    var length: TimeInterval { delay + seconds * Double(runs) }
    func start(ofRun i: Int, from began: Date) -> Date { began.addingTimeInterval(delay + seconds * Double(i)) }

    func windows(ofRun i: Int, from began: Date) -> [(name: String, window: ClosedRange<Date>)] {
        let start = start(ofRun: i, from: began)
        guard !blocks.isEmpty else { return [("all", start...start.addingTimeInterval(seconds))] }
        let each = seconds / Double(blocks.count)
        return blocks.enumerated().map { n, name in
            let from = start.addingTimeInterval(each * Double(n))
            return (name, from.addingTimeInterval(Self.trim)...from.addingTimeInterval(each - Self.trim))
        }
    }

    /// What to do when, for the Terminal.
    func plan() -> [String] {
        func clock(_ t: TimeInterval) -> String { "\(Int(t) / 60):\(String(format: "%02d", Int(t) % 60))" }
        var out = ["0:00 to \(clock(delay))  go to the game\(delay >= 60 ? " and warm up" : "")"]
        for i in 0..<runs {
            let start = delay + seconds * Double(i), each = seconds / Double(max(1, blocks.count))
            for (n, name) in (blocks.isEmpty ? ["play"] : blocks).enumerated() {
                out.append("\(clock(start + each * Double(n))) to \(clock(start + each * Double(n + 1)))  run \(i + 1), \(name)")
            }
        }
        return out + ["\(clock(length))  done"]
    }
}
