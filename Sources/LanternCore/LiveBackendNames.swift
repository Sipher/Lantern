import Foundation
import HighballKit

extension LiveBackend {
    // MARK: Names in the Dock

    /// Works on a few small files without giving up its turn, so a look can't undo the name of a launch in between.
    /// Trouble here never reaches the player: the launch goes on under the name that is there.
    private func apply(_ choice: DockNameChoice, engineID: String) {
        guard !engineID.isEmpty else { return }
        let names = LoaderNames(bin: paths.engine(engineID).appending(path: "engine/bin"))
        do {
            let before = names.state
            guard before != .foreign else { return }
            switch choice {
            case .leave: return
            case .plain: try names.restorePlain()
            case let .name(name): try names.point(to: name)
            case let .game(name, appID): try point(names, to: name, appID: appID)
            }
            dockNameTrouble = nil
            if names.state != before { log.info(area, "dock_name", ["next_programs": choice.logged, "as_game": names.state.isGame ? true : nil]) }
        } catch {
            var kept = "as it was"
            // The rest name has to work before anything else does. Without it, Wine's own file.
            if choice == .name(DockName.rest), (try? names.restorePlain()) != nil { kept = "Wine's own" }
            let text = LogError.describe(error)
            guard text != dockNameTrouble else { return }   // the regular look tries again and again
            dockNameTrouble = text
            log.warn(area, "dock_name.failed", ["wanted": choice.logged, "error": text, "kept": kept])
        }
    }

    /// Without its bundle the game starts all the same, under its name, only without Game Mode.
    private func point(_ names: LoaderNames, to name: String, appID: Int) throws {
        do { try names.point(toGame: name, appID: appID) } catch {
            log.warn(area, "mac_game_mode.no_bundle", ["wanted": name, "error": LogError.describe(error), "what": "the game starts without it, so macOS won't switch Game Mode on"])
            try names.point(to: name)
        }
    }

    /// Steam's name again, or none when the setting is off. Not while a game runs or starts, also not between a first start that ended and the next one.
    func restDockName(engineID: String) {
        apply(.atRest(enabled: snapshot.settings.gameNames, gameRuns: snapshot.isGameRunning || !watchedGameFolders.isEmpty, starting: dockNameIsTaken || launchWatch?.stage == .closedEarly), engineID: engineID)
    }

    /// The game's name for what Steam starts next. Nothing may wait between this and the launch.
    func nameNextPrograms(_ title: String, appID: Int, steamReady: Bool, engineID: String) {
        dockNameIsTaken = true   // until `end`
        apply(.forGame(title, appID: snapshot.settings.macGameMode ? appID : nil, enabled: snapshot.settings.gameNames, steamReady: steamReady), engineID: engineID)
    }

    /// Steam that isn't open yet starts alone, so that its own windows don't get the game's name. Only for the name, so not when there will be none.
    func openSteamFirst(_ game: SteamGame, plan: LaunchPlan, ready r: Ready, stops: Int) async throws -> BeforePlay {
        let steamRoot = r.bottle.steamFolder
        guard DockNameChoice.forGame(game.name, enabled: snapshot.settings.gameNames, steamReady: true) != .leave,
              LoaderNames(bin: r.engine.wineBinary.deletingLastPathComponent()).state != .foreign, await steams().isEmpty else { return .goOn }
        let ready = try await startSteamAlone(plan, runner: r.runner(paths), stops: stops, limit: 45) { began in
            SteamConnectionLog.isReady(steamRoot: steamRoot, since: began) ? true : nil
        }
        guard stops == stopCount else { return .stopped }
        await refresh()
        log.info(area, "before_play.steam", ["running": snapshot.steamRunning, "signed_in": ready == true])
        return ready == true ? .goOn : .goOnUnready
    }

    /// Starts Steam without a window and waits until `answer` has one. Nil after the limit, when Steam is gone, or on Stop.
    func startSteamAlone<T: Sendable>(_ plan: LaunchPlan, runner: WineRunner, stops: Int, limit: TimeInterval,
                                      until answer: @escaping @Sendable (_ began: Date) -> T?) async throws -> T? {
        log.info(area, "before_play.open_steam", ["what": "Steam alone first, then the game"])
        enter(.steamStarts(again: false))
        let began = Date()
        let outcome = launch(area) { (try await runner.start(URL(fileURLWithPath: plan.program), arguments: ["-silent"], renderer: plan.renderer, extraEnvironment: plan.launchEnvironment, onOutput: $0), false) }
        var gone = 0   // Steam restarts itself while it updates, so one look without it means nothing
        while Date().timeIntervalSince(began) < limit {
            try await Task.sleep(for: .seconds(1))
            guard stops == stopCount else { return nil }
            if let said = await offload({ answer(began) }) { return said }
            if outcome.isOver { gone = await steams().isEmpty ? gone + 1 : 0 }
            if gone >= 10 { return nil }
        }
        return nil
    }
}

private extension DockNameChoice {
    var logged: String {
        switch self {
        case .leave: "unchanged"
        case .plain: "wine"
        case let .name(name), let .game(name, _): name
        }
    }
}

private extension LoaderNames.State {
    /// Whether macOS is told that what starts next is a game.
    var isGame: Bool { if case .game = self { true } else { false } }
}
