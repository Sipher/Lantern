import Foundation
import LanternCore

let usage = """
usage: lantern-check <command> [--home <folder>] [--resources <folder>]
  status                                  show setup, Steam and games
  setup [--through engine|windows|steam]  install what is missing
  env <appid>                             print how a game would start, without starting it
  games                                   list the games on the account signed in to Lantern's Steam
  search <words>                          search Steam's store; sends the words and the Mac's region
  stop                                    stop everything in Lantern's Windows environment
  logs [--run latest|<name>] [--area app|setup|steam|health|game-<appid>] [--act <n>] [--problems] [--lines 60]
                                          show a run's log, problems first; "logs runs" lists the runs
  gamemode [--minutes 60]                 macOS's Game Mode now, and what macOS noted about games in that time
  fps record --label <name> [--routine] [--seconds 60] [--runs 1] [--delay 20] [--blocks a,b] [--note <text>]
                                          measure the running game, started with Record frame times on;
                                          --routine: 2:30 to warm up, then 3 runs of still, flicks, route, menu
  fps compare <baseline> <change> [<baseline again>]
                                          whether a change is real; labels or names from "fps list"
  fps list | fps report [<name>] | fps read <file with metal-HUD lines>
"""

func die(_ message: String, code: Int32 = 1) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(code)
}

let flags: Set<String> = ["--problems", "--routine"]
var words: [String] = [], options: [String: String] = [:]
var rest = Array(CommandLine.arguments.dropFirst())
while !rest.isEmpty {
    let word = rest.removeFirst()
    if word == "--help" || word == "-h" { print(usage); exit(0) }
    guard word.hasPrefix("--") else { words.append(word); continue }
    guard ["--home", "--resources", "--through", "--run", "--area", "--act", "--lines",
           "--label", "--note", "--seconds", "--runs", "--delay", "--blocks", "--minutes"].contains(word) || flags.contains(word) else { die("unknown option \(word)\n\(usage)", code: 2) }
    if flags.contains(word) { options[word] = ""; continue }
    guard !rest.isEmpty else { die("\(word) needs a value", code: 2) }
    options[word] = rest.removeFirst()
}
func folder(_ key: String) -> URL? {
    options[key].map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath, isDirectory: true).standardizedFileURL }
}
func text(_ state: StepState?) -> String {
    switch state {
    case .done: return "done"
    case let .running(fraction, detail): return (fraction.map { "\(Int($0 * 100))% " } ?? "") + detail
    case let .failed(message): return "FAILED: \(message)"
    case .waiting, nil: return "waiting"
    }
}

if words.first == "logs" {
    let home = folder("--home")
    if words.dropFirst().first == "runs" { print(LogReader.runs(home: home).joined(separator: "\n")); exit(0) }
    func number(_ key: String) -> Int? {
        guard let raw = options[key] else { return nil }
        guard let n = Int(raw), n > 0 else { die("\(key) needs a number", code: 2) }
        return n
    }
    guard let reader = LogReader(home: home, run: options["--run"] ?? "latest") else { die("no such run. Try: lantern-check logs runs") }
    if let area = options["--area"], !reader.areas().contains(area) { die("nothing logged for \(area). There is: \(reader.areas().joined(separator: " "))") }
    print(reader.report(area: options["--area"], problemsOnly: options["--problems"] != nil, act: number("--act"), limit: number("--lines") ?? 60))
    exit(0)
}

if words.first == "gamemode" {
    guard let minutes = Int(options["--minutes"] ?? "60"), (1...10_080).contains(minutes) else { die("--minutes takes 1 to 10080", code: 2) }
    print(MacGameMode.report(minutes: minutes))
    exit(0)
}

if words.first == "fps" {
    let home = folder("--home"), log = words.dropFirst().first == "record" ? RunLog(home: home, kind: .check) : .disabled
    setvbuf(stdout, nil, _IOLBF, 0)
    do { print(try await FrameCommand.run(Array(words.dropFirst()), options: options, home: home, log: log) { print($0) }) }
    catch let error as FrameCommand.Failure { log.close(reason: "refused"); die(error.text) }
    log.close(reason: "command over")
    exit(0)
}

// Only commands that change something leave a log of their own.
let log = ["setup", "stop"].contains(words.first) ? RunLog(home: folder("--home"), kind: .check) : .disabled
let backend = LiveBackend(home: folder("--home"), resources: folder("--resources"), log: log)
switch words.first {
case "status":
    let s = await backend.currentSnapshot()
    print("data: \(await backend.dataFolder().path)")
    for step in SetupStep.allCases { print("\(step.rawValue): \(text(s.steps[step]))") }
    if let e = await backend.installedEngine() { print("engine id: \(e.id), \(e.bytes / 1_000_000) MB on disk") }
    print("steam running: \(s.steamRunning), signed in: \(s.isSignedIn), Steam for Mac running: \(s.macSteamRunning)")
    if let free = s.freeDiskBytes { print("free space: \(free / 1_000_000_000) GB") }
    for g in s.games { print("game \(g.appID) \(g.title): \(g.status), \(g.rating.rawValue)\(g.antiCheat.isEmpty ? "" : ", " + g.antiCheat.joined(separator: "/")). \(g.advice)") }
    if let p = s.problem { print("problem: \(p)") }

case "setup":
    let last = options["--through"] ?? "steam"
    guard let step = SetupStep(rawValue: last) else { die("--through takes engine, windows or steam", code: 2) }
    let printer = Task {
        var shown: [SetupStep: String] = [:]
        for await s in await backend.snapshots() {
            for step in SetupStep.allCases where s.steps[step] != .waiting {
                let line = text(s.steps[step])
                if shown[step] != line { shown[step] = line; print("\(step.rawValue): \(line)"); fflush(stdout) }
            }
        }
    }
    let ok = await backend.setUp(through: step)
    printer.cancel()
    let s = await backend.currentSnapshot()
    for step in SetupStep.allCases { print("= \(step.rawValue): \(text(s.steps[step]))") }
    if let p = s.problem { print("problem: \(p)") }
    log.close(reason: "command over")
    exit(ok ? 0 : 1)

case "env":
    guard words.count == 2, let id = Int(words[1]) else { die("env needs a Steam app id, such as 730", code: 2) }
    do {
        let plan = try await backend.launchPlan(appID: id)
        print("\(plan.title) (\(plan.appID))\ngraphics: \(plan.graphics)\(plan.dxmt.map { ", DXMT: \($0)" } ?? ""), \(plan.graphicsReason)")
        print("program: \(plan.program)\narguments: \(plan.arguments.joined(separator: " "))")
        for (k, v) in plan.environment.sorted(by: { $0.key < $1.key }) { print("  \(k)=\(v)") }
    } catch { die(error.localizedDescription) }

case "games":
    _ = await backend.currentSnapshot()
    var games: [CatalogGame] = []
    let clock = ContinuousClock()
    let first = await clock.measure { games = await backend.ownedGames() }, again = await clock.measure { games = await backend.ownedGames() }
    for g in games { print("\(g.appID) \(g.title)\(g.rating == .unknown ? "" : ", " + g.rating.rawValue)") }
    print("\(games.count) games, \(games.filter { $0.capsuleURL?.isFileURL == true }.count) with their cover on this Mac. Read in \(first.formatted(.units(allowed: [.milliseconds]))), again in \(again.formatted(.units(allowed: [.milliseconds])))")

case "search":
    do {
        let found = try await backend.searchStore(words.dropFirst().joined(separator: " "))
        for g in found { print("\(g.appID) \(g.title): \(g.isOwned ? "owned" : g.price ?? "no price")\(g.rating == .unknown ? "" : ", " + g.rating.rawValue)") }
        print("\(found.count) results")
    } catch { die(error.localizedDescription) }

case "stop":
    await backend.stopEverything()
    let s = await backend.currentSnapshot()
    print(s.problem ?? "stopped")
    log.close(reason: "command over")

default:
    die(usage, code: 2)
}
