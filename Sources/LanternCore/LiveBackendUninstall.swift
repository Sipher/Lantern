import Foundation
import HighballKit

extension LiveBackend {
    // MARK: Uninstall

    public func uninstallOverview(measuring: Bool) async -> UninstallOverview {
        guard let uninstaller else { return UninstallOverview(refusal: Self.cannotUninstall) }
        await refresh()
        let (windows, home) = (self.windows, paths.home)
        var overview = await offload { () -> UninstallOverview in
            let bottle = windows.bottle()
            let games = (bottle.map(SteamLibrary.games(in:)) ?? []).filter { game in
                game.libraryRoot.map { Uninstaller.goes($0.appending(path: "steamapps"), with: home) } ?? false
            }
            var found = UninstallOverview(games: games.count, gameBytes: games.reduce(0) { $0 + $1.sizeOnDisk })
            found.stays = Uninstaller.stays(home: home, userHome: uninstaller.userHome, bottle: bottle).map(\.path)
            if case let .stays(why) = Uninstaller.place(of: uninstaller.bundle) { found.appStays = why }
            if measuring { found.bytes = uninstaller.items(home: home).reduce(0) { $0 + Uninstaller.size(of: $1) } }
            return found
        }
        overview.refusal = await uninstallProblem(uninstaller) ?? uninstallRefusal()
        return overview
    }

    private static let cannotUninstall = "This copy of Lantern can't uninstall itself. Its README says how to do it by hand."

    /// What the disk and other programs say.
    private func uninstallProblem(_ uninstaller: Uninstaller) async -> String? {
        let home = paths.home
        return await offload {
            if uninstaller.otherCopyRuns() { return "Another copy of Lantern is open. Quit it first, then try again." }
            return Uninstaller.problem(home: home, userHome: uninstaller.userHome, volumes: FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil) ?? [])
        }
    }

    /// What Lantern itself knows.
    private func uninstallRefusal() -> String? {
        if !watchedGameFolders.isEmpty, !snapshot.isGameRunning { return "A game is running. Quit it first, then uninstall Lantern." }
        return snapshot.uninstallRefusal(busyWith: operation)
    }

    public func uninstall() async -> UninstallResult { await log.asAction { await moveToTrash() } }

    private func moveToTrash() async -> UninstallResult {
        guard let uninstaller else { return .refused(Self.cannotUninstall) }
        await refresh()
        if let problem = await uninstallProblem(uninstaller) { return refuse(problem) }
        // Nothing may come between the last look at the state and `begin`.
        if let refusal = uninstallRefusal() { return refuse(refusal) }
        guard begin("uninstalling", .app) else { return refuse("Lantern is busy. Try again in a moment.") }
        isUninstalling = true
        let home = paths.home
        // Keeps lantern-check or another copy from setting up in the meantime. It makes a missing folder, so only for one that is there.
        let lock = LogFolder.kind(home) == .missing ? nil : SetupLock(home: home)
        defer { withExtendedLifetime(lock) {} }
        if lock == nil, LogFolder.kind(home) != .missing { return goOn("Another copy of Lantern is setting up. Let it finish, then try again.") }

        log.info(.app, "uninstall.start", ["steam_running": snapshot.steamRunning])
        await stopFetchingDXMT()?.value
        await closeSteam()
        await stopAll()
        guard await nothingRuns() else { return goOn("Some Windows programs didn't stop, so nothing was moved. Choose Stop Everything, then try again.") }

        let sizes = await offload { uninstaller.items(home: home).map { ($0, Uninstaller.size(of: $0)) } }
        await stopLooking()
        log.info(.app, "uninstall.move", ["items": sizes.count, "gb": Double(sizes.reduce(0) { $0 + $1.1 }) / 1e9])
        await log.pause()   // from here on a line would make the folder again
        let (moved, left) = await offload { uninstaller.move(sizes.map(\.0)) }
        if left.contains(where: { $0.url == home }) {
            await log.resume()
            startPolling()
            return goOn("Lantern's data could not be moved to the Trash, so nothing was removed. It is still in \(home.path). \(left[0].reason)")
        }
        let appStays: String? = if case let .stays(why) = Uninstaller.place(of: uninstaller.bundle), !moved.contains(uninstaller.bundle) { why } else { nil }
        return .moved(UninstallReport(bytes: sizes.filter { moved.contains($0.0) }.reduce(0) { $0 + $1.1 },
                                      left: left.map { "\($0.url.path): \($0.reason)" }, appStays: appStays))
    }

    private func refuse(_ why: String) -> UninstallResult { log.info(.app, "uninstall.refused", ["reason": why]); return .refused(why) }

    /// Ends an uninstall that moved nothing. Lantern is as usable as before.
    private func goOn(_ why: String) -> UninstallResult {
        isUninstalling = false
        dxmtLookAt = .distantPast
        end()
        log.warn(.app, "uninstall.failed", ["reason": why])
        return .refused(why)
    }

    /// Asks Steam to close first, so that it can put its work away, such as saves on their way to Steam Cloud.
    private func closeSteam() async {
        guard snapshot.steamRunning else { return }
        let (windows, paths) = (self.windows, self.paths)
        let runner = await offload { () -> WineRunner? in
            guard let bottle = windows.bottle(), let engine = try? EngineStore(paths: paths).engine(bottle.settings.engineID) else { return nil }
            return WineRunner(paths: paths, engine: engine, bottle: bottle)
        }
        try? await runner?.stopSteam()
    }

    /// Looks for anything of the environment, and for any program from Lantern's engines. Gives them three seconds to go.
    private func nothingRuns() async -> Bool {
        let (windows, engines) = (self.windows, paths.engines)
        for attempt in 0..<4 {
            if attempt > 0 { try? await Task.sleep(for: .seconds(1)) }
            if await offload({ ProcessTable.processes(ofPrefix: windows.url).isEmpty && WindowsEnvironment.engineProcesses(under: engines).isEmpty }) { return true }
        }
        return false
    }
}

private extension Uninstaller {
    func items(home: URL) -> [URL] {
        let app: URL? = if case let .movable(url) = Self.place(of: bundle) { url } else { nil }
        return Self.paths(home: home, userHome: userHome, app: app)
    }
}
