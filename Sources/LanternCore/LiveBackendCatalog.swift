import Foundation
import HighballKit

extension LiveBackend {
    public func ownedGames() async -> [CatalogGame] {
        let shelf = await shelf()
        return await offload(qos: .userInitiated) { shelf.contents.games.map { shelf.game($0.appID, $0.title, isOwned: true, cover: $0.cover) } }
    }

    public func searchStore(_ words: String) async throws -> [CatalogGame] {
        guard let term = StoreSearch.term(words), let url = StoreSearch.url(term: term, country: StoreSearch.country()) else { return [] }
        let began = ProcessInfo.processInfo.systemUptime
        do {
            let items = try StoreSearch.items(await StoreSearch.fetch(url))
            try Task.checkCancellation()
            let shelf = await shelf()
            let found = await offload(qos: .userInitiated) { shelf.results(items) }
            // How it went, never the words.
            log.debug(.app, "search.done", ["results": found.count, "dur": LogFormat.seconds(ProcessInfo.processInfo.systemUptime - began)])
            return found
        } catch {
            if !Messages.isCancellation(error) { log.info(.app, "search.failed", ["error": error.localizedDescription]) }
            throw error
        }
    }

    public func openStorePage(appID: Int) async {
        guard appID > 0 else { return }
        await steamWindow(["steam://store/\(appID)"])
    }

    private func shelf() async -> CatalogShelf {
        if database == nil { _ = await currentSnapshot() }   // loads the database and looks for installed games
        let (paths, resources, database) = (self.paths, self.resources, self.database)
        // Steam sets StateFlags 4 once a game is whole. A download that was begun is no less the player's.
        let installed = Set(installedGames.map(\.appid))
        return await offload(qos: .userInitiated) {
            let bottle = WindowsEnvironment(paths: paths).bottle()
            let contents = bottle.flatMap(SteamLibrary.steamRoot(of:)).map { OwnedLibraryCache.shared.contents(steamRoot: $0, installed: installed) }
            return CatalogShelf(contents: contents ?? .init(), database: database, resources: resources, engineID: bottle?.settings.engineID ?? "")
        }
    }
}

/// Fills in what the compatibility database knows, the way the library's game list does.
struct CatalogShelf: Sendable {
    let contents: OwnedLibrary.Contents
    let database: GameDB?
    let resources: URL
    let engineID: String

    func game(_ appID: Int, _ title: String, isOwned: Bool, price: String? = nil, cover: URL? = nil) -> CatalogGame {
        let entry = database?[appID]
        let supported = GameRules.isSupported(entry: entry, recipe: entry.flatMap { ResourceLocator.recipe($0.id, in: resources) }, engineID: engineID)
        return CatalogGame(appID: appID, title: title, isOwned: isOwned, price: isOwned ? nil : price,
                           rating: GameRules.rating(entry: entry, supported: supported),
                           advice: GameRules.advice(appID: appID, entry: entry, supported: supported),
                           antiCheat: entry?.anticheat?.names ?? [], capsuleURL: cover ?? GameRules.capsule(appID))
    }

    /// In the store's order, without what Steam's own files say is not a game (add-ons, soundtracks, tools).
    func results(_ items: [StoreSearch.Item]) -> [CatalogGame] {
        let owned = Dictionary(contents.games.map { ($0.appID, $0) }, uniquingKeysWith: { a, _ in a })
        return items.compactMap { item in
            if let mine = owned[item.appID] { return game(item.appID, mine.title, isOwned: true, cover: mine.cover) }
            let app = contents.apps[item.appID]
            if let type = app?.type, !type.isEmpty, type != "game" { return nil }
            return game(item.appID, item.title, isOwned: false, price: item.price ?? (app?.isFree == true ? "Free" : nil))
        }
    }
}
