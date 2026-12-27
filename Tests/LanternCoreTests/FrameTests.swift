import os
import XCTest
@testable import HighballKit
@testable import LanternCore

/// Made-up lines only. Nothing here starts a game, Wine or Steam.
final class FrameTests: XCTestCase {
    typealias Frame = HUDText.Frame
    typealias Line = HUDText.Line
    var home: URL!
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appending(path: "lantern-frame-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: home) }

    func parse(_ s: String) -> Line? { HUDText.line(s[...], at: t0, pid: 7) }

    // MARK: Parser

    func testApplesFormat() {
        let line = parse("metal-HUD: 1200,2900.12,4100.55,5.52,3.25,16.67,8.00")
        XCTAssertEqual(line, Line(at: t0, pid: 7, firstFrame: 1200, frames: [Frame(interval: 5.52, gpu: 3.25), Frame(interval: 16.67, gpu: 8)], isWhole: true))
        XCTAssertEqual(parse("metal-HUD: 1200,2900.12,4100.55")?.frames, [], "a second without a frame")
    }

    func testCutLinesLoseOnlyTheirLastFrame() {
        let one = [Frame(interval: 5.52, gpu: 3.25)]
        for end in ["5.61", "5.61,", "5.61,3", "5.61,3.", "5.61,3.2", "5.61,3.2<…>", "5.61,<private>", "5.6"] {
            let line = parse("metal-HUD: 1,2.00,3.00,5.52,3.25,\(end)")
            XCTAssertEqual(line?.frames, one, end); XCTAssertEqual(line?.isWhole, false, end)
        }
    }

    func testHiddenPairsKeepTheFrameNumber() {
        // What macOS 26.2 shows in the system log.
        let line = parse("metal-HUD: 1180,1.00,2.00<private>")
        XCTAssertEqual(line, Line(at: t0, pid: 7, firstFrame: 1180, frames: [], isWhole: false))
    }

    func testNonsenseIsRefused() {
        for bad in ["", "metal-HUD: ", "metal-HUD: x,1.00,2.00", "metal-HUD: 1,2.00", "metal-HUD: -5,1.00,2.00,5.00,1.00", "metal-HUD: 1.5,1.00,2.00", "metal-HUD: 1,nan,2.00", "metal-HUD: 1,1.00,<private>", "HUD 1,2,3"] {
            XCTAssertNil(parse(bad), bad)
        }
        for odd in ["-4.00", "nan", "inf", "1e3", "0x10", " 5.00", ""] {
            XCTAssertEqual(parse("metal-HUD: 1,2.00,3.00,5.00,1.00,\(odd),1.00,5.00,1.00")?.frames.count, 1, "stops at \(odd)")
        }
    }

    func testOnlyTheGamesOwnLinesAreRead() {
        let text = """
        0114:warn:something else 2900.12
        2026-12-26 15:29:05.737 deadlock.exe[57749:7414918] metal-HUD: 1000,1.00,2.00,5.50,3.25
        2026-12-26 15:29:05.800 steamwebhelper.exe[99:7414918] metal-HUD: 4,1.00,2.00,5.50,3.25
        half a line 2026-12-26 15:29:06.737 deadlock.exe[57749:7414918] metal-HUD: 1001,1.00,2.00,5.60,3.25\r
        metal-HUD: 1,2
        2026-12-26 15:29:07.737 deadlock.exe[57749:7414918] metal-HUD: broken
        """
        let found = HUDText.output(text, pids: [57749])
        XCTAssertEqual(found.lines.map(\.firstFrame), [1000, 1001])
        XCTAssertEqual(found.lines[1].at.timeIntervalSince(found.lines[0].at), 1, accuracy: 0.001)
        XCTAssertEqual(found.odd, 2); XCTAssertEqual(found.oddExample, "metal-HUD: 1,2")
        XCTAssertEqual(HUDText.output(text, pids: nil).lines.count, 3)
    }

    func testSystemLog() {
        func entry(_ pid: Int, _ message: String, _ more: String = "") -> String {
            #"{"timestamp":"2026-12-26 15:28:03.983440-0300","processID":\#(pid),"eventMessage":"\#(message)"\#(more)}"#
        }
        let hud = #","subsystem":"com.apple.metal.hud","signpostName":"CompileShader""#
        let text = [#"Filtering the log data using "metal-HUD:""#, entry(7, "metal-HUD: 5,1.00,2.00<private>"), entry(8, "metal-HUD: 6,1.00,2.00<private>"), entry(7, "no metal-HUD: 9,1.00,2.00"),
                    entry(7, #"name: Particle Vs\ncompilation-time: 5496250\ncached: 0"#, hud), entry(7, "name: B compilation-time: 1000000 cached: 1", hud), entry(8, "name: C compilation-time: 1 cached: 0", hud),
                    entry(7, "CompileShader: name: ParticlePs compilation-time: 6335000 cached: 0", #","subsystem":"com.apple.metal.hud""#),
                    entry(7, "name: D cached: 0", hud), #"{"eventMessage":"metal-HUD: cut"#, #"{"count":1,"finished":1}"#].joined(separator: "\n")
        let found = HUDText.systemLog(text, pids: [7])
        XCTAssertEqual(found.lines.map(\.firstFrame), [5])
        XCTAssertEqual(found.shaders.map(\.milliseconds), [5.49625, 1, 6.335])
        XCTAssertEqual(found.shaders.map(\.cached), [false, true, false])
        XCTAssertEqual(found.odd, 2)
    }

    // MARK: What macOS 26.2 really writes

    /// Written by Apple's HUD on this Mac for a small test program at 60 frames a second with a two-second pause.
    /// Every pair is there twice, and lines end between the two.
    static let real = """
    2026-12-26 15:45:44.087 hud3[62382:7439440] metal-HUD: 127,6.41,230.36,18.15,0.01,18.15,0.01,13.56,0.01,13.56,0.01,18.28,0.31,18.28,0.31,15.68,0.01,15.68,0.01,17.75,0.03,17.75,0.03,16.44,0.36,16.44,0.36,15.62,0.14,15.62,0.14,19.45,0.07,19.45,0.07,16.79,0.08,16.79,0.08,16.40,0.01,16.40,0.01,16.36,0.01,16.36,0.01,17.80,0.29,17.80,0.29,12.61,0.05,12.61,0.05,18.90,0.01,18.90,0.01,17.53,0.29,17.53,0.29,16.71,0.02,16.71,0.02,32.29,0.03,32.29,0.03,14.17,0.01,14.17,0.01,18.32,0.06,18.32,0.06,18.32,0.01,18.32,0.01,16.02,0.01,16.02,0.01,14.62,0.01,14.62,0.01,19.18,0.22,19.18,0.22,16.77,0.01,16.77,0.01,16.32,0.02,16.32,0.02,16.55,0.05,16.55,0.05,16.98,0.01,16.98,0.01,15.28,0.02,15.28,0.02,15.82,0.18,15.82,0.18,17.98,0.01
    2026-12-26 15:45:46.393 hud3[62382:7439436] metal-HUD: 145,8.84,30.34,17.98,0.01,17.93,0.11,17.93,0.11,13.79,0.01,13.79,0.01,15.95,0.02,15.95,0.02,17.86,0.01,17.86,0.01,18.83,0.15,18.83,0.15,15.44,0.01,15.44,0.01,18.08,0.39,18.08,0.39,15.10,0.01,15.10,0.01,16.43,0.01,16.43,0.01,17.16,0.02,17.16,0.02,14.77,0.03,14.77,0.03,18.47,0.11,18.47,0.11,18.01,0.38,18.01,0.38,15.05,0.01,15.05,0.01,18.23,0.26,18.23,0.26,15.91,0.01,15.91,0.01,2022.17,0.01,2022.17,0.01,16.55,0.01,16.55,0.01
    2026-12-26 15:45:46.409 hud3[62382:7439437] metal-HUD: 146,8.84,30.34,16.21,0.03
    2026-12-26 15:45:46.908 hud3[62382:7439437] metal-HUD: 176,8.84,30.34,16.21,0.03,15.82,0.03,15.82,0.03,18.04,0.05,18.04,0.05,14.18,0.02,14.18,0.02,18.32,0.01,18.32,0.01,14.40,0.05,14.40,0.05,16.73,0.01,16.73,0.01,18.84,0.01,18.84,0.01,17.33,0.07,17.33,0.07,16.73,0.07,16.73,0.07,14.66,0.21,14.66,0.21,16.19,0.03,16.19,0.03,16.26,0.02,16.26,0.02,19.57,0.01,19.57,0.01,15.56,0.03,15.56,0.03,15.73,0.08,15.73,0.08,18.62,0.47,18.62,0.47,16.23,0.04,16.23,0.04,14.85,0.02,14.85,0.02,17.81,0.01,17.81,0.01,16.23,0.02,16.23,0.02,18.75,0.11,18.75,0.11,15.64,0.02,15.64,0.02,14.71,0.04,14.71,0.04,16.20,0.01,16.20,0.01,18.85,0.02,18.85,0.02,16.69,0.01,16.69,0.01,17.63,0.01,17.63,0.01,15.97,0.05,15.97,0.05,15.98,0.29,15.98,0.29,15.97,0.01,15.97,0.01
    """

    func testEachFrameOfARealHUDCountsOnce() throws {
        let found = HUDText.output(Self.real, pids: nil)
        XCTAssertEqual(found.odd, 0); XCTAssertEqual(found.lines.map(\.firstFrame), [127, 145, 146, 176])
        // By the frame numbers: 18, 1 and 30 more frames.
        for (line, more) in zip(found.lines.dropFirst(), [18, 1, 30]) { XCTAssertEqual(Double(line.frames.count), Double(more), accuracy: 1) }
        let window = found.lines[0].at...found.lines[3].at, s = FrameStats.make(lines: found.lines, shaders: nil, window: window)
        XCTAssertEqual(s.coverage, 1, accuracy: 0.03, "it was 200%")
        XCTAssertEqual(try XCTUnwrap(s.longestMS), 2022.17); XCTAssertEqual(try XCTUnwrap(s.averageFPS), 49 / window.upperBound.timeIntervalSince(window.lowerBound), accuracy: 0.6)
    }

    func testDoubledPairsInOtherShapes() {
        func ones(_ all: [[(Double, Double)]], every: Double = 1) -> [[Double]] {
            HUDText.once(all.enumerated().map { i, f in Line(at: t0.addingTimeInterval(Double(i) * every), pid: 7, firstFrame: i, frames: f.map { Frame(interval: $0.0, gpu: $0.1) }, isWhole: true) }).map { $0.frames.map(\.interval) }
        }
        let a = (8.0, 1.0), b = (9.0, 1.0), c = (7.0, 1.0), d = (8.5, 1.0)
        XCTAssertEqual(ones([[a, a, b, b, c, c, d], [d, a, a, b, b, c, c, a], [a], [b, b, c, c, d, d, a, a]]), [[8, 9, 7, 8.5], [8, 9, 7, 8], [], [9, 7, 8.5, 8]], "a frame split over two lines")
        XCTAssertEqual(ones([[a, b, c, d, a, a, b]]), [[8, 9, 7, 8.5, 8, 8, 9]], "an overlay that is off writes them once")
        XCTAssertEqual(ones([[a, a, a, a, b, b, c, c, d, d]]), [[8, 8, 9, 7, 8.5]], "two equal frames stay two")
        XCTAssertEqual(ones([[a, a, b], [b, c, c], [d, d], [b, b, a, a]]), [[8, 9], [7], [8.5], [9, 8]], "a few frames a second")
        // At a fixed rate all pairs look the same; the time that passed tells.
        let steady = Array(repeating: (10.0, 1.0), count: 100)
        XCTAssertEqual(ones([steady, steady, steady], every: 0.5).map(\.count), [100, 50, 50]); XCTAssertEqual(ones([steady, steady], every: 1).map(\.count), [100, 100])
    }

    func testOnlyWholeIntervalsOfTheStretchCount() throws {
        // Three seconds in another app, back one second into the stretch, then 100 frames a second.
        let lines = [line(1, end: 1, [3000]), line(2, end: 2, Array(repeating: 10, count: 100)), line(102, end: 20, Array(repeating: 10, count: 1800))]
        let s = FrameStats.make(lines: lines, shaders: nil, window: window(0, 20))
        XCTAssertEqual(s.coverage, 0.95, accuracy: 0.001); XCTAssertEqual(try XCTUnwrap(s.averageFPS), 100, accuracy: 0.0001); XCTAssertEqual(s.longestMS, 10)
        // The HUD's first interval is the time since the Mac started.
        let first = FrameStats.make(lines: [line(1, end: 1, [352_743_584.64] + Array(repeating: 10, count: 100))], shaders: nil, window: window(0, 1))
        XCTAssertEqual(first.frames, 100); XCTAssertEqual(try XCTUnwrap(first.averageFPS), 100, accuracy: 0.0001)
    }

    // MARK: Statistics

    /// `frames` in one line that ends at `end` seconds.
    func line(_ first: Int, end: Double, _ intervals: [Double], gpu: Double = 4, whole: Bool = true) -> Line {
        Line(at: t0.addingTimeInterval(end), pid: 7, firstFrame: first, frames: intervals.map { Frame(interval: $0, gpu: gpu) }, isWhole: whole)
    }
    func window(_ a: Double, _ b: Double) -> ClosedRange<Date> { t0.addingTimeInterval(a)...t0.addingTimeInterval(b) }

    /// By hand: 98 frames of 10 ms, one of 30 and one of 60 are 1070 ms. 100 / 1.07 = 93.458 fps. The 99th of 100
    /// sorted intervals is 30 ms, so the 1% low is 33.333 fps. Two are over 25 ms: 2 * 60000 / 1070 = 112.150 a minute.
    func testFiguresAgainstAHandCalculation() throws {
        let s = FrameStats.make(lines: [line(1, end: 1.07, [30] + Array(repeating: 10, count: 98) + [60])], shaders: nil, window: window(0, 1.07))
        XCTAssertEqual(s.frames, 100)
        XCTAssertEqual(s.coverage, 1, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(s.averageFPS), 93.4579, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(s.low1FPS), 33.3333, accuracy: 0.0001)
        XCTAssertNil(s.low01FPS, "one in a thousand needs a thousand frames")
        XCTAssertEqual(s.medianMS, 10); XCTAssertEqual(s.longestMS, 60); XCTAssertEqual(s.gpuMedianMS, 4)
        XCTAssertEqual(try XCTUnwrap(s.over25PerMinute), 112.1495, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(s.over50PerMinute), 56.0748, accuracy: 0.0001)
        XCTAssertNil(s.shadersCompiled)
        XCTAssertEqual(s.remarks, [])
    }

    /// 120 fps is 8.333 ms and 4% of it is 8.00 to 8.67. 60 of 100 frames at 8.33, 20 at 8.60, 10 at 6.06, 10 at 16.90.
    func testALimitShowsInTheFrameTimes() {
        let times = Array(repeating: 8.33, count: 60) + Array(repeating: 8.6, count: 20) + Array(repeating: 6.06, count: 10) + Array(repeating: 16.9, count: 10)
        let length = 0.9014   // 499.8 + 172 + 60.6 + 169 ms
        let s = FrameStats.make(lines: [line(1, end: length, times)], shaders: nil, window: window(0, length))
        XCTAssertEqual(s.nearPercent, [.init(fps: 60, percent: 10), .init(fps: 120, percent: 80), .init(fps: 165, percent: 10), .init(fps: 181, percent: 0)])
        XCTAssertEqual(s.spread.filter { $0.percent > 0 }, [.init(fromMS: 6, toMS: 7, percent: 10), .init(fromMS: 8, toMS: 9, percent: 80), .init(fromMS: 16, toMS: 17.5, percent: 10)])
        XCTAssertEqual(s.spread.reduce(0) { $0 + $1.percent }, 100, accuracy: 0.0001)
        let text = FrameRecording.text(.init(name: "x", stats: s)).joined(separator: "\n")
        XCTAssertTrue(text.contains("120 fps 80%") && text.contains("8 to 9 ms 80%") && text.contains("16 to 17.5 ms 10%"), text)
    }

    func testPercentileIsNearestRank() {
        let v = (1...1000).map(Double.init)
        XCTAssertEqual(FrameStats.percentile(v, 0.999), 999); XCTAssertEqual(FrameStats.percentile(v, 0.99), 990); XCTAssertEqual(FrameStats.percentile(v, 0.5), 500)
        XCTAssertEqual(FrameStats.percentile([3], 0.99), 3); XCTAssertNil(FrameStats.percentile([], 0.5))
        XCTAssertEqual(FrameStats.percentile((1...101).map(Double.init), 0.99), 100)
    }

    func testAWindowTakesOnlyItsFrames() throws {
        // Three seconds at 100, 50 and 200 fps.
        let lines = [line(0, end: 1, Array(repeating: 10, count: 100)), line(100, end: 2, Array(repeating: 20, count: 50)), line(150, end: 3, Array(repeating: 5, count: 200))]
        XCTAssertEqual(try XCTUnwrap(FrameStats.make(lines: lines, shaders: nil, window: window(0, 3)).averageFPS), 350.0 / 3, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(FrameStats.make(lines: lines.reversed(), shaders: nil, window: window(1.001, 2)).averageFPS), 50, accuracy: 0.0001)
        XCTAssertEqual(Double(FrameStats.make(lines: lines, shaders: nil, window: window(0.5, 1.5)).frames), 75, accuracy: 1)
    }

    func testTheSlowestPartOfAMatch() throws {
        // Two minutes at 100 fps with 50 fps from second 60 to 90.
        let lines = (1...120).map { s in line(s, end: Double(s), (61...90).contains(s) ? Array(repeating: 20, count: 50) : Array(repeating: 10, count: 100)) }
        let slow = try XCTUnwrap(FrameStats.slowest(lines: lines, shaders: nil, window: window(0, 120)))
        XCTAssertEqual(try XCTUnwrap(slow.averageFPS), 50, accuracy: 0.1); XCTAssertEqual(slow.remarks, ["from 60 to 90 s of this run"])
        XCTAssertNil(FrameStats.slowest(lines: lines, shaders: nil, window: window(0, 40)), "too short to tell apart")
        XCTAssertNil(FrameStats.slowest(lines: [], shaders: nil, window: window(0, 120)))
    }

    func testMissingFramesGiveOnlyAnAverage() throws {
        // As in the system log: lines a second apart, 120 frames each, pairs hidden.
        let hidden = (0...10).map { line($0 * 120, end: Double($0), [], whole: false) }
        let s = FrameStats.make(lines: hidden, shaders: nil, window: window(0, 10))
        XCTAssertEqual(s.averageFPS, 120)
        XCTAssertNil(s.low1FPS); XCTAssertNil(s.longestMS); XCTAssertNil(s.over25PerMinute); XCTAssertNil(s.gpuMedianMS); XCTAssertEqual(s.nearPercent, []); XCTAssertFalse(s.isComplete)
        XCTAssertEqual(s.remarks.count, 1)
        // A counter that starts over, or lines that stop early, give nothing at all.
        XCTAssertNil(FrameStats.make(lines: hidden + [line(3, end: 10.5, [], whole: false)], shaders: nil, window: window(0, 11)).averageFPS)
        XCTAssertNil(FrameStats.make(lines: Array(hidden.prefix(4)), shaders: nil, window: window(0, 10)).averageFPS)
        let none = FrameStats.make(lines: [], shaders: nil, window: window(0, 10))
        XCTAssertNil(none.averageFPS); XCTAssertEqual(none.remarks, ["no frame times"])
    }

    func testTooMuchFrameTimeGivesNoFigures() {
        // Two pictures drawn at once, or a unit that isn't milliseconds.
        let s = FrameStats.make(lines: [line(0, end: 1, Array(repeating: 10, count: 100)), line(0, end: 1, Array(repeating: 10, count: 100))], shaders: nil, window: window(0, 1))
        XCTAssertNil(s.averageFPS); XCTAssertNil(s.low1FPS); XCTAssertEqual(s.remarks.count, 1)
    }

    func testFramesWithoutAnIntervalAreNotCounted() throws {
        let s = FrameStats.make(lines: [line(0, end: 1, Array(repeating: 10, count: 100) + [0, 0], gpu: 0)], shaders: nil, window: window(0, 1))
        XCTAssertEqual(s.frames, 100); XCTAssertEqual(try XCTUnwrap(s.averageFPS), 100, accuracy: 0.0001); XCTAssertNil(s.gpuMedianMS); XCTAssertEqual(s.remarks.count, 1)
    }

    func testShadersInTheWindow() {
        let shaders = [HUDText.Shader(at: t0.addingTimeInterval(0.5), milliseconds: 5.5, cached: false), .init(at: t0.addingTimeInterval(0.6), milliseconds: 2, cached: false),
                       .init(at: t0.addingTimeInterval(0.7), milliseconds: 9, cached: true), .init(at: t0.addingTimeInterval(5), milliseconds: 9, cached: false)]
        let s = FrameStats.make(lines: [], shaders: shaders, window: window(0, 1))
        XCTAssertEqual(s.shadersCompiled, 2); XCTAssertEqual(s.shadersFromCache, 1); XCTAssertEqual(s.shaderMS, 7.5)
        XCTAssertNil(FrameStats.make(lines: [], shaders: [], window: window(0, 1)).shadersCompiled, "none logged is not the same as none compiled")
    }

    // MARK: Schedule

    func testRoutine() throws {
        let s = try FrameSchedule(delay: 150, seconds: 120, runs: 3, blocks: FrameSchedule.routine)
        let second = s.windows(ofRun: 1, from: t0)
        XCTAssertEqual(second.map(\.name), ["still", "flicks", "route", "menu"])
        XCTAssertEqual(second[1].window, window(305, 325), "2:30 + 2:00 + 0:30, five seconds cut from both ends")
        XCTAssertEqual(s.length, 510)
        XCTAssertEqual(s.plan().first, "0:00 to 2:30  go to the game and warm up"); XCTAssertEqual(s.plan()[2], "3:00 to 3:30  run 1, flicks"); XCTAssertEqual(s.plan().last, "8:30  done")
        XCTAssertEqual(try FrameSchedule(delay: 0, seconds: 30, runs: 1, blocks: []).windows(ofRun: 0, from: t0).map(\.window), [window(0, 30)])
        XCTAssertThrowsError(try FrameSchedule(delay: 0, seconds: 30, runs: 1, blocks: ["a", "b", "c"]))
        XCTAssertThrowsError(try FrameSchedule(delay: 0, seconds: 60, runs: 1, blocks: ["a", "a"]))
        XCTAssertThrowsError(try FrameSchedule(delay: 0, seconds: 0, runs: 1, blocks: []))
    }

    // MARK: Comparison

    func recording(_ label: String, at offset: Double, fps: [Double], idle: Double? = 45, thermal: String = "nominal", swap: Int = 0) -> FrameRecording {
        var r = FrameRecording(label: label, game: "Deadlock", started: t0.addingTimeInterval(offset), engine: "e", settings: PlaySettings())
        r.runs = fps.enumerated().map { i, v in
            var s = FrameStats(seconds: 20); s.averageFPS = v; s.low1FPS = v / 2; s.over25PerMinute = 0; s.coverage = 1
            return .init(number: i + 1, started: t0, blocks: [.init(name: "still", stats: s)], macIdlePercent: idle, mac: .init(thermal: thermal, memoryPressure: "normal", swapMB: swap))
        }
        return r
    }

    func testVerdicts() {
        func judge(_ a: [Double], _ b: [Double], _ c: [Double], margin: Double = 0.05, up: Bool = true) -> FrameComparison.Verdict { FrameComparison.judge(a, b, c, margin: margin, higherIsBetter: up) }
        XCTAssertEqual(judge([100, 101, 102], [110, 111, 112], [100, 101, 99]), .better)
        XCTAssertEqual(judge([100, 101, 102], [90, 91, 92], [100, 101, 99]), .worse)
        XCTAssertEqual(judge([100, 101, 102], [101, 120, 121], [100, 101, 99]), .noDifference, "one run overlaps")
        XCTAssertEqual(judge([100, 101, 102], [103, 104, 104], [100, 101, 99]), .noDifference, "under 5%")
        XCTAssertEqual(judge([100, 101, 102], [130, 131, 132], [110, 111, 112]), .drifted)
        XCTAssertEqual(judge([5, 6, 7], [1, 0, 2], [6, 5, 8], margin: 0, up: false), .better)
        XCTAssertEqual(judge([5, 6, 7], [9, 10, 11], [6, 5, 8], margin: 0, up: false), .worse)
        XCTAssertEqual(judge([0, 0, 0], [0, 0, 0], [0, 0, 0], margin: 0, up: false), .noDifference)
        if case .unproven = judge([100, 101], [110, 111, 112], [100, 101, 99]) {} else { XCTFail("two runs prove nothing") }
        if case .unproven = judge([100, 101, 102], [110, 111, 112], []) {} else { XCTFail("no second baseline") }
    }

    func testRunsThatDoNotCount() {
        let a = recording("a", at: 0, fps: [100, 101, 102]), again = recording("a", at: 200, fps: [100, 101, 99])
        XCTAssertEqual(FrameComparison(a, recording("b", at: 100, fps: [110, 111, 112]), again: again).rows.map(\.verdict), [.better, .better, .noDifference])
        for b in [recording("b", at: 100, fps: [110, 111, 112], idle: 70), recording("b", at: 100, fps: [110, 111, 112], thermal: "fair"), recording("b", at: 100, fps: [110, 111, 112], swap: 5)] {
            let c = FrameComparison(a, b, again: again)
            XCTAssertEqual(c.rows.first?.change, []); XCTAssertEqual(c.remarks.count, 3)
        }
        XCTAssertTrue(FrameComparison(a, recording("b", at: 100, fps: [110, 111, 112]), again: nil).report().contains("not proven"))
    }

    func testAveragesOfTwoKindsAreNotCompared() {
        let a = recording("a", at: 0, fps: [100, 101, 102]), again = recording("a", at: 200, fps: [100, 101, 99])
        var b = recording("b", at: 100, fps: [110, 111, 112])
        b.runs[1].blocks[0].stats.coverage = 0.5   // its average came from the frame counter
        XCTAssertEqual(FrameComparison(a, b, again: again).rows.first?.change, [110, 112])
        var c = a, d = b, e = again
        for i in 0..<3 { c.runs[i].blocks[0].stats.coverage = 0; d.runs[i].blocks[0].stats.coverage = 0; e.runs[i].blocks[0].stats.coverage = 0 }
        XCTAssertEqual(FrameComparison(c, d, again: e).rows.first?.verdict, .better, "all of one kind still compare")
        c = a; c.runs[0].blocks = []
        XCTAssertEqual(FrameComparison(c, b, again: again).rows.first?.first, [101, 102], "a block missing in the first run is still compared")
    }

    func testRecordingsAreSavedFoundAndOrdered() throws {
        for r in [recording("borderless", at: 0, fps: [100]), recording("Full screen!", at: 100, fps: [110]), recording("borderless", at: 200, fps: [101]), recording("borderless", at: 90_000, fps: [50])] { _ = try r.save(home: home) }
        let all = FrameRecording.all(home: home)
        XCTAssertEqual(all.map(\.recording.label), ["borderless", "Full screen!", "borderless", "borderless"])
        XCTAssertTrue(all[1].name.hasSuffix("-full-screen"))
        let (a, b, again) = try FrameCommand.pick(["borderless", "Full screen!"], in: all)
        XCTAssertEqual([a.started, b.started, again?.started], [t0, t0.addingTimeInterval(100), t0.addingTimeInterval(200)], "the first one after the change")
        XCTAssertThrowsError(try FrameCommand.pick(["Full screen!", "missing"], in: all)); XCTAssertThrowsError(try FrameCommand.pick(["borderless"], in: all))
        XCTAssertTrue(a.report().contains("average 100 fps"))
        XCTAssertEqual(FrameRecording.slug("../../x"), "x"); XCTAssertEqual(FrameRecording.slug("é"), "run")
    }

    // MARK: Files

    func testWinesFileIsReadFromTheMark() throws {
        let logs = home.appending(path: "logs"), name = "2026-12-26T170243Z-Games-steam.exe.log"
        try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        let hud = { (n: Int) in "2026-12-26 15:29:0\(n).000 deadlock.exe[7:1] metal-HUD: \(n),1.00,2.00,5.50,3.25\n" }
        try hud(1).write(to: logs.appending(path: name), atomically: true, encoding: .utf8)
        let marks = GameEnd.marks(in: logs)
        try (hud(1) + "secret\n" + hud(2)).write(to: logs.appending(path: name), atomically: true, encoding: .utf8)
        try hud(3).write(to: logs.appending(path: "2026-12-26T170300Z-Games-steam.exe.log"), atomically: true, encoding: .utf8)
        try hud(4).write(to: logs.appending(path: "side-button.log"), atomically: true, encoding: .utf8)
        let found = FrameCommand.output(in: logs, since: marks, pids: [7])
        XCTAssertEqual(found.lines.map(\.firstFrame), [2, 3])
        let system = HUDText.Found(lines: [line(9, end: 0, [], whole: false)])
        XCTAssertEqual(FrameCommand.choose(found, system).source, "Wine's file")
        XCTAssertEqual(FrameCommand.choose(.init(), system).source, "the system log")
        XCTAssertEqual(FrameCommand.choose(.init(), .init()).source, "")
    }

    func testRecordRefusesWithoutAGame() async {
        do { _ = try await FrameCommand.run(["record"], options: ["--label": "x"], home: home, log: .disabled) { _ in }; XCTFail("nothing is set up here") }
        catch { XCTAssertEqual((error as? FrameCommand.Failure)?.text, Messages.finishSetup) }
        do { _ = try await FrameCommand.run(["record"], options: [:], home: home, log: .disabled) { _ in }; XCTFail("no label") } catch {}
    }

    /// The real `log` tool with lines this test writes itself. By hand: LANTERN_LOG_TOOL=1 swift test --filter testRealLogTool
    func testRealLogTool() async throws {
        guard ProcessInfo.processInfo.environment["LANTERN_LOG_TOOL"] != nil else { throw XCTSkip("asks macOS's log, slow") }
        let began = Date(), log = SystemLog(pids: [getpid()], seconds: 10)
        try await Task.sleep(for: .seconds(2))
        let pairs = String(repeating: ",5.50,3.25", count: 180)
        pairs.withCString { p in withVaList([1000, 1.0, 2.0, p]) { NSLogv("metal-HUD: %ld,%.2f,%.2f%s", $0) } }
        let post = OSSignposter(subsystem: "com.apple.metal.hud", category: "Logging")
        post.emitEvent("CompileShader", "name: \("ParticleVs", privacy: .public)\ncompilation-time: \(5_496_250)\ncached: \(0)")
        try await Task.sleep(for: .seconds(2))
        let found = log.finish()
        XCTAssertEqual(found.lines.map(\.firstFrame), [1000])
        print("LOG TOOL: the system log kept \(found.lines.first?.frames.count ?? -1) of 180 pairs")
        XCTAssertEqual(SystemLog.shaders(pids: [getpid()], from: began, to: Date())?.map(\.milliseconds), [5.49625])
    }

    func testReadingAFileFromTheStartOfAGame() throws {
        let file = home.appending(path: "x.txt")
        let first = "2026-12-26 15:45:43.579 hud3[62382:7439441] metal-HUD: 37,6.41,230.36,352852004.21,0.00,352852004.21,0.00,8.75,0.10,8.75,0.10,7.90,0.10,7.90,0.10,9.06,0.10,9.06,0.10\n"
        let rest = Self.real.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: "\n")
        try (first + rest).write(to: file, atomically: true, encoding: .utf8)
        let text = try FrameCommand.read(file)
        XCTAssertTrue(text.contains("longest 2022.2 ms"), text); XCTAssertFalse(text.contains("average 0 fps"), text)
    }

    // MARK: The switch

    func testOldSettingsKeepTheirValues() throws {
        let old = #"{"fpsCap":60,"graphics":"dxvk","retina":true,"showPerformanceHUD":true}"#
        let s = try JSONDecoder().decode(PlaySettings.self, from: Data(old.utf8))
        XCTAssertTrue(s.fpsCap == 60 && s.graphics == .dxvk && s.retina && s.showPerformanceHUD)
        XCTAssertFalse(s.recordFrameTimes); XCTAssertTrue(s.warnsAboutOtherApps)
        var new = s; new.recordFrameTimes = true; new.warnsAboutOtherApps = false
        XCTAssertEqual(try JSONDecoder().decode(PlaySettings.self, from: JSONEncoder().encode(new)), new)
        XCTAssertFalse(PlaySettings().recordFrameTimes)
    }

    func testOneBrokenValueLeavesTheOthersAlone() throws {
        let url = home.appending(path: "settings.json")
        func load(_ text: String) throws -> PlaySettings { try text.write(to: url, atomically: true, encoding: .utf8); return PlaySettings.load(from: url) }
        var s = try load(#"{"fpsCap":60,"graphics":"from the future","retina":true,"showPerformanceHUD":"yes","recordFrameTimes":1,"warnsAboutOtherApps":false,"later":{"x":1}}"#)
        XCTAssertTrue(s.fpsCap == 60 && s.graphics == .automatic && s.retina && !s.showPerformanceHUD && !s.recordFrameTimes && !s.warnsAboutOtherApps)
        s = try load(#"{"fpsCap":"sixty","graphics":"dxvk","retina":null}"#)
        XCTAssertTrue(s.fpsCap == nil && s.graphics == .dxvk && !s.retina && s.warnsAboutOtherApps)
        XCTAssertEqual(try load(#"{"fpsCap":5}"#), PlaySettings()); XCTAssertEqual(try load("not json"), PlaySettings()); XCTAssertEqual(try load("{}"), PlaySettings())
    }

    /// Against the engine on this Mac, when there is one. Builds environments, starts nothing.
    func testTheSwitchAndTheLaunch() throws {
        let resources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appending(path: "Resources")
        guard let engine = EngineInstaller(paths: LanternHome.paths(home: nil), resources: resources).installed() else { throw XCTSkip("engine not installed") }
        let entry = GameDB(directories: [resources.appending(path: "db-games")])[1_422_450]
        var bottle = Bottle(url: home.appending(path: "Games"), settings: BottleSettings(name: "Games", engineID: engine.id))
        func plan(_ s: PlaySettings) throws -> (LaunchPlan, [String]) {
            s.apply(to: &bottle.settings)
            let p = try LaunchPlan.make(appID: 1_422_450, title: "Deadlock", entry: entry, settings: s, bottle: bottle, engine: engine)
            return (p, bottle.settings.customEnvironmentKeys + Array(p.launchEnvironment.keys))
        }
        func live(_ p: (LaunchPlan, [String])) -> [String: String] {   // as WineRunner.run hands it to steam.exe
            var env = p.0.environment
            env[SteamRestart.customEnvironmentKeysMarker] = SteamRestart.encodeCustomEnvironmentKeys(p.1, in: env)
            return env
        }
        func reason(_ live: [String: String], _ p: (LaunchPlan, [String])) -> String? { SteamRestart.reason(live: live, wanted: p.0.environment, wantedRenderer: p.0.graphics, custom: p.1) }
        var recording = PlaySettings(); recording.recordFrameTimes = true
        var overlay = PlaySettings(); overlay.showPerformanceHUD = true

        let off = try plan(PlaySettings()), on = try plan(recording), hud = try plan(overlay), offAgain = try plan(PlaySettings())
        for key in ["MTL_HUD_ENABLED", "MTL_HUD_LOG_ENABLED", "MTL_HUD_LOG_SHADER_ENABLED"] { XCTAssertEqual(on.0.environment[key], "1"); XCTAssertNil(off.0.environment[key]) }
        XCTAssertEqual(on.0.environment.filter { !$0.key.hasPrefix("MTL_HUD_") }, off.0.environment, "nothing else changes")
        XCTAssertEqual(on.0.arguments, off.0.arguments)
        XCTAssertEqual(offAgain.0.environment, off.0.environment, "off is the normal launch again")
        XCTAssertEqual(hud.0.environment.keys.filter { $0.hasPrefix("MTL_HUD_") }, ["MTL_HUD_ENABLED"], "the overlay alone logs nothing")

        XCTAssertNotNil(reason(live(off), on), "on: one restart"); XCTAssertNil(reason(live(on), on), "and no second one")
        XCTAssertNotNil(reason(live(on), offAgain), "off: one restart"); XCTAssertNil(reason(live(offAgain), off))
        XCTAssertNotNil(reason(live(on), hud), "back to the overlay alone stops the log too")
        var both = recording; both.showPerformanceHUD = true
        let shown = try plan(both)
        XCTAssertEqual(on.0.environment["MTL_HUD_OPACITY"], "0.0", "a recording stays out of sight")
        XCTAssertNil(shown.0.environment["MTL_HUD_OPACITY"], "unless the player wants the frame rate"); XCTAssertNil(hud.0.environment["MTL_HUD_OPACITY"])
        XCTAssertEqual(shown.0.environment["MTL_HUD_LOG_ENABLED"], "1")
        XCTAssertNotNil(reason(live(on), shown), "showing it needs a restart"); XCTAssertNotNil(reason(live(shown), on), "and so does hiding it")
        let env = LogRedactor.environment(on.0.environment)
        XCTAssertTrue(env.contains("MTL_HUD_LOG_ENABLED=1") && env.contains("MTL_HUD_LOG_SHADER_ENABLED=1"))
    }
}
