import Darwin
import Foundation
import HighballKit

/// Closes one game: asks first, then ends what is left. Knows only the game's own programs.
struct GameStop: Sendable {
    struct Program: Equatable, Sendable { let pid: pid_t; let name: String }
    enum Result: Equatable, Sendable { case notRunning, closed, ended([String]), stillRuns([String]) }

    /// The game's programs at this moment.
    var programs: @Sendable () async -> [Program]
    /// Sends the programs with these names what their window's close button would.
    var ask: @Sendable ([Program]) async -> Void
    /// Signals a program after looking once more that it is the game's: a number may have a new owner by now.
    var signal: @Sendable (pid_t, Int32) async -> Void
    var patience: TimeInterval = 8
    var grace: TimeInterval = 2
    var interval: TimeInterval = 0.25

    func run() async -> Result {
        let found = await programs()
        guard !found.isEmpty else { return .notRunning }
        // Beside the wait, so a slow answer doesn't use up more than the patience.
        let asking = Task { await ask(found) }
        defer { asking.cancel() }
        if await areGone(within: patience / 2) { return .closed }
        // A game that was still starting had no window yet to take the first request, so it is asked once more.
        let askingAgain = Task { await ask(await programs()) }
        defer { askingAgain.cancel() }
        if await areGone(within: patience / 2) { return .closed }
        var ended: [String] = []
        for how in [SIGTERM, SIGKILL] {
            let left = await programs()
            if left.isEmpty { break }
            for p in left { await signal(p.pid, how); if !ended.contains(p.name) { ended.append(p.name) } }
            if await areGone(within: grace) { break }
        }
        let left = await programs()
        return left.isEmpty ? .ended(ended) : .stillRuns(left.map(\.name))
    }

    private func areGone(within limit: TimeInterval) async -> Bool {
        let until = Date().addingTimeInterval(limit)
        while true {
            if await programs().isEmpty { return true }
            guard Date() < until else { return false }
            try? await Task.sleep(for: .seconds(interval))
        }
    }
}

extension WindowsEnvironment {
    /// Whether a program lies in `steamapps/common/<folder>`. Only its own path counts, never its arguments: Steam's helpers
    /// name games there. A program without a full path is placed by the folder it works in.
    static func isProgram(_ arguments: [String], workingDirectory: String?, ofGameFolder folder: String) -> Bool {
        guard !folder.isEmpty, !folder.contains("/"), let first = arguments.first, !SteamRestart.isClientProcess(argv0: first) else { return false }
        func plain(_ s: String) -> String { s.replacingOccurrences(of: "\\", with: "/").lowercased() }
        let program = plain(first), place = "/steamapps/common/" + folder.lowercased() + "/"
        guard !program.isEmpty, !program.contains("/../") else { return false }
        let isFullPath = program.hasPrefix("/") || program.dropFirst().hasPrefix(":/")
        return isFullPath ? program.contains(place) : (plain(workingDirectory ?? "") + "/").contains(place)
    }

    /// Looks a process up afresh: from Lantern's engine, in this environment, and one of the game's programs.
    func isProcess(_ pid: pid_t, ofGameFolder folder: String) -> Bool {
        guard let arguments = arguments(of: pid) else { return false }
        return Self.isProgram(arguments, workingDirectory: ProcessTable.workingDirectory(of: pid), ofGameFolder: folder)
    }

    /// Its command line, only if it runs in this environment. It can hold sign-in data, so it is never logged.
    func arguments(of pid: pid_t) -> [String]? {
        guard let info = ProcessTable.commandLineAndEnvironment(of: pid), let declared = info.environment["WINEPREFIX"],
              URL(fileURLWithPath: declared).resolvingSymlinksInPath().path == url.resolvingSymlinksInPath().path else { return nil }
        return info.arguments
    }

    func programs(ofGameFolder folder: String) -> [GameStop.Program] {
        look().running.filter { isProcess($0.pid, ofGameFolder: folder) }.map { .init(pid: $0.pid, name: $0.name) }
    }

    /// The names that may be asked to close by name: none that another program here has too.
    static func namesToAsk(_ programs: [GameStop.Program], running: [Running]) -> [String] {
        let own = Set(programs.map(\.pid))
        let others = Set(running.filter { !own.contains($0.pid) }.map { $0.name.lowercased() })
        return Set(programs.map(\.name)).filter { !others.contains($0.lowercased()) && $0 != "unknown" }.sorted()
    }

    func signal(_ pid: pid_t, _ how: Int32, ofGameFolder folder: String) -> Bool {
        guard pid > 1, Self.engineProcesses(under: paths.home.appending(path: "engines")).contains(pid), isProcess(pid, ofGameFolder: folder) else { return false }
        return kill(pid, how) == 0
    }
}
