import XCTest
@testable import HighballKit
@testable import LanternCore

/// Steam's binary files in miniature, made up here.
private indirect enum Value {
    case text(String), number(UInt32), list([(String, Value)])

    /// `keys` collects the key names of a shard; nil writes them out, as packageinfo.vdf does.
    func bytes(_ name: String, _ keys: inout [String]?) -> [UInt8] {
        var out: [UInt8]
        switch self { case .text: out = [1]; case .number: out = [2]; case .list: out = [0] }
        if keys != nil {
            if !keys!.contains(name) { keys!.append(name) }
            out += le(UInt32(keys!.firstIndex(of: name)!))
        } else { out += Array(name.utf8) + [0] }
        switch self {
        case let .text(s): out += Array(s.utf8) + [0]
        case let .number(n): out += le(n)
        case let .list(items): for (k, v) in items { out += v.bytes(k, &keys) }; out += [8]
        }
        return out
    }
}
private func le(_ n: UInt32) -> [UInt8] { (0..<4).map { UInt8(truncatingIfNeeded: n >> (8 * $0)) } }

private struct FakeApp {
    var id: UInt32, name: String, type = "game", systems: String? = "windows", free = false
    /// Some index rows are 4 bytes longer than the rest.
    var longRow = false
    var tree: Value {
        .list([("appid", .number(id)),
               ("common", .list([("name", .text(name)), ("type", .text(type))] + (systems.map { [("oslist", .text($0))] } ?? []))),
               ("depots", .list([("1", .list([("manifests", .list([]))])), ("name", .text("not the title"))])),
               ("extended", .list(free ? [("isfreeapp", .number(1))] : []))])
    }
}

private func shard(_ apps: [FakeApp], magic: UInt32 = 0x0756_442A) -> [UInt8] {
    var keys: [String]? = [], index: [UInt8] = [], data: [UInt8] = []
    for app in apps {
        let entry = [UInt8](repeating: 7, count: 20) + app.tree.bytes("appinfo", &keys) + [8]
        let rest = app.longRow ? 0x44 : 0x40
        index += le(app.id) + le(UInt32(data.count)) + le(UInt32(entry.count)) + le(UInt32(rest)) + [UInt8](repeating: 9, count: rest)
        data += entry
    }
    var names: [UInt8] = []
    for key in keys! { names += Array(key.utf8) + [0] }
    let sizes: [Int] = [apps.count, index.count, keys!.count, names.count, data.count, 0, 0]
    var out: [UInt8] = le(magic) + le(1) + le(0) + le(256)
    for size in sizes { out += le(UInt32(size)) }
    return out + index + names + data
}

private func packages(_ all: [(id: UInt32, apps: [UInt32], extended: [(String, Value)])]) -> [UInt8] {
    var none: [String]?
    var out: [UInt8] = le(0x0656_5528) + le(1)
    for p in all {
        let apps = p.apps.enumerated().map { ("\($0.offset)", Value.number($0.element)) }
        let tree = Value.list([("packageid", .number(p.id)), ("extended", .list(p.extended)), ("appids", .list(apps))])
        out += le(p.id)
        out += [UInt8](repeating: 5, count: 32)
        out += tree.bytes("\(p.id)", &none)
        out += [8]
    }
    return out + le(.max)
}

final class CatalogTests: XCTestCase {
    var root: URL!
    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "lantern-catalog-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root.appending(path: "appcache/appinfo"), withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    private func write(_ bytes: [UInt8], _ path: String) throws {
        let file = root.appending(path: path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(bytes).write(to: file)
    }
    private func show(_ ids: Int...) throws {
        for id in ids { try FileManager.default.createDirectory(at: root.appending(path: "appcache/librarycache/\(id)"), withIntermediateDirectories: true) }
    }

    // MARK: Owned games

    func testOnlyGamesBothRecordsAgreeOn() throws {
        try write(shard([FakeApp(id: 10, name: "Zebra Run"), FakeApp(id: 11, name: "apple Farm", systems: nil), FakeApp(id: 12, name: "Zebra Run Soundtrack", type: "Music"),
                         FakeApp(id: 13, name: "Zebra Hats", type: "DLC"), FakeApp(id: 14, name: "Server", type: "Tool"), FakeApp(id: 15, name: "Mac Only", systems: "macos")]),
                  "appcache/appinfo/appinfo_00.vdf")
        try write(shard([FakeApp(id: 20, name: "Taken Back"), FakeApp(id: 21, name: "Only Seen"), FakeApp(id: 22, name: "Everyone Has It"),
                         FakeApp(id: 23, name: "Last Weekend"), FakeApp(id: 24, name: "Just Installed", type: "Game")]), "appcache/appinfo/appinfo_01.vdf")
        try write(packages([(0, [22], []), (5, [10, 12, 13, 14, 15, 20], []), (6, [11], [("starttime", .number(1)), ("expirytime", .number(2))]),
                            (7, [23], [("freeweekend", .number(1))])]), "appcache/packageinfo.vdf")
        try show(10, 11, 12, 13, 14, 15, 21, 22, 23)
        let found = OwnedLibrary.read(steamRoot: root, installed: [24, 14, 999])
        XCTAssertEqual(found.games.map(\.title), ["apple Farm", "Just Installed", "Zebra Run"], "a giveaway that ended stays the player's")
        XCTAssertEqual(found.apps.count, 11)
    }

    func testLongerIndexRowsDoNotLoseTheShard() {
        let apps = SteamFiles.apps(shard([FakeApp(id: 1, name: "One"), FakeApp(id: 2, name: "Two", longRow: true), FakeApp(id: 3, name: "Three", free: true)]))
        XCTAssertEqual(apps.mapValues(\.name), [1: "One", 2: "Two", 3: "Three"])
        XCTAssertEqual(apps[3]?.isFree, true)
        XCTAssertEqual(apps[1]?.isFree, false)
    }

    func testTheSingleFileOfOlderSteams() {
        func file(table: Bool) -> [UInt8] {
            var keys: [String]? = table ? [] : nil
            let entry = [UInt8](repeating: 3, count: 60) + FakeApp(id: 5, name: "Five").tree.bytes("appinfo", &keys) + [8]
            var apps: [UInt8] = le(5) + le(UInt32(entry.count))
            apps += entry + le(0)
            var out: [UInt8] = le(table ? 0x0756_4429 : 0x0756_4428) + le(1)
            guard let keys else { return out + apps }
            out += le(UInt32(16 + apps.count)) + le(0)
            out += apps + le(UInt32(keys.count))
            for key in keys { out += Array(key.utf8) + [0] }
            return out
        }
        XCTAssertEqual(SteamFiles.apps(file(table: false))[5]?.name, "Five")
        XCTAssertEqual(SteamFiles.apps(file(table: true))[5]?.name, "Five")
    }

    func testDamagedFilesGiveFewerGamesAndNeverCrash() throws {
        let good = shard([FakeApp(id: 1, name: "One"), FakeApp(id: 2, name: "Two", longRow: true)])
        let bought = packages([(5, [1], []), (6, [2], [])])
        for cut in 0..<good.count { _ = SteamFiles.apps(Array(good.prefix(cut))) }
        for cut in 0..<bought.count { XCTAssertTrue(SteamFiles.licensedApps(Array(bought.prefix(cut))).isSubset(of: [1, 2])) }
        for bytes in [good, bought] {
            for at in bytes.indices {
                for value in [0, 1, 8, 0x7F, 0xFF] as [UInt8] {
                    var bad = bytes
                    bad[at] = value
                    _ = SteamFiles.apps(bad)
                    _ = SteamFiles.licensedApps(bad)
                }
            }
        }
        XCTAssertEqual(SteamFiles.licensedApps(Array(bought.dropLast(20))), [1], "what came before the damage counts")
        XCTAssertEqual(SteamFiles.apps(shard([FakeApp(id: 1, name: "One")], magic: 0x0756_442B)), [:], "a newer format")
        let endless: [UInt8] = le(0x0656_5528) + le(1) + le(5) + [UInt8](repeating: 0, count: 200_032)
        XCTAssertEqual(SteamFiles.licensedApps(endless), [], "nested without end")
        XCTAssertEqual(OwnedLibrary.read(steamRoot: root).games, [], "nothing there yet")
    }

    func testCovers() throws {
        let folder = root.appending(path: "appcache/librarycache/1")
        XCTAssertNil(OwnedLibrary.cover(in: folder))
        try write([1], "appcache/librarycache/1/library_hero.jpg")
        XCTAssertNil(OwnedLibrary.cover(in: folder))
        try write([1], "appcache/librarycache/1/abc123/library_capsule.jpg")
        XCTAssertEqual(OwnedLibrary.cover(in: folder)?.path.hasSuffix("1/abc123/library_capsule.jpg"), true)
        try write([1], "appcache/librarycache/1/library_600x900.jpg")
        XCTAssertEqual(OwnedLibrary.cover(in: folder)?.path.hasSuffix("1/library_600x900.jpg"), true)
    }

    func testTheCacheSeesWhatSteamRewrites() throws {
        let cache = OwnedLibraryCache()
        try write(shard([FakeApp(id: 1, name: "One")]), "appcache/appinfo/appinfo_00.vdf")
        try write(packages([(5, [1, 2], [])]), "appcache/packageinfo.vdf")
        try show(1, 2)
        XCTAssertEqual(cache.contents(steamRoot: root, installed: []).games.map(\.title), ["One"])
        try write(shard([FakeApp(id: 2, name: "Two")]), "appcache/appinfo/appinfo_01.vdf")
        XCTAssertEqual(cache.contents(steamRoot: root, installed: []).games.map(\.title), ["One", "Two"])
        try write(packages([(5, [2], [])]), "appcache/packageinfo.vdf")
        XCTAssertEqual(cache.contents(steamRoot: root, installed: []).games.map(\.title), ["Two"])
    }

    // MARK: Store

    func testTheAddressCarriesOnlyTheWords() {
        XCTAssertEqual(StoreSearch.url(term: "C++ & café #1?cc=FR", country: "BR")?.absoluteString,
                       "https://store.steampowered.com/api/storesearch/?term=C%2B%2B%20%26%20caf%C3%A9%20%231%3Fcc%3DFR&l=english&cc=BR")
        XCTAssertEqual(StoreSearch.term("  half \n life\u{0} "), "half life")
        XCTAssertNil(StoreSearch.term(" a  "))
        XCTAssertNil(StoreSearch.term(""))
        XCTAssertEqual(StoreSearch.term(String(repeating: "x", count: 5000))?.count, 100)
        XCTAssertEqual(StoreSearch.country("pt"), "PT")
        for odd in [nil, "", "419", "U&", "USA"] as [String?] { XCTAssertEqual(StoreSearch.country(odd), "US") }
    }

    func testAnswersAreReadWithSuspicion() throws {
        func app(_ id: String, _ name: String, _ more: String = "", windows: String = "true") -> String {
            #"{"type":"app","id":\#(id),"name":"\#(name)","tiny_image":"https://evil.example/x.jpg","platforms":{"windows":\#(windows)}\#(more)}"#
        }
        let list = [app("1", "Plain", #","price":{"currency":"USD","initial":999,"final":499}"#), app("2", "No price"), app("1", "Again"),
                    app("3", "Mac only", windows: "false"), app(#""4""#, "Text id"), app("5.5", "Half id"), app("-6", "Negative"), app("true", "Bool"), app("1e300", "Huge"),
                    app("7", ""), app("8", "Line\\nbreak \\u202e" + String(repeating: "y", count: 900)), app("9", "Plain Soundtrack"), app("10", "Ghost Hunt"),
                    app("11", "A film", #","streamingvideo":true"#), #"{"type":"sub","id":12,"name":"Pack","platforms":{"windows":true}}"#, "7", "null"]
        let items = try StoreSearch.items(Data(#"{"total":9,"items":[\#(list.joined(separator: ","))]}"#.utf8))
        XCTAssertEqual(items.map(\.appID), [1, 2, 8, 10])
        XCTAssertEqual(items[0], .init(appID: 1, title: "Plain", price: "$4.99"))
        XCTAssertNil(items[1].price)
        XCTAssertEqual(items[2].title.count, 200)
        XCTAssertTrue(items[2].title.hasPrefix("Line break"))
        for bad in ["", "null", "[]", "{}", #"{"items":{}}"#, "<html>"] {
            XCTAssertThrowsError(try StoreSearch.items(Data(bad.utf8))) { XCTAssertEqual($0 as? StoreSearchError, .unreadable) }
        }
        XCTAssertEqual(try StoreSearch.items(Data(#"{"total":0,"items":[]}"#.utf8)), [])
    }

    func testPrices() {
        func price(_ code: String, _ cents: Int) -> String? { StoreSearch.price(["currency": code, "final": cents]) }
        XCTAssertEqual(price("EUR", 1999), "€19.99")
        XCTAssertEqual(price("JPY", 28000), "¥280")
        XCTAssertEqual(price("USD", 0), "Free")
        XCTAssertNil(price("usd", 100))
        XCTAssertNil(price("USD", -1))
        XCTAssertNil(StoreSearch.price(nil))
        XCTAssertNil(StoreSearch.price(["currency": "USD", "final": "100"]))
    }

    func testResultsKnowWhatIsOwnedFreeOrNoGame() {
        let cover = URL(fileURLWithPath: "/covers/1.jpg")
        let contents = OwnedLibrary.Contents(games: [.init(appID: 1, title: "Mine", cover: cover)],
                                             apps: [1: .init(name: "Mine", type: "game"), 2: .init(name: "Gratis", type: "game", isFree: true), 3: .init(name: "Hats", type: "dlc")])
        let shelf = CatalogShelf(contents: contents, database: nil, resources: root, engineID: "")
        let found = shelf.results([.init(appID: 3, title: "Hats", price: "$1.00"), .init(appID: 2, title: "Gratis", price: nil), .init(appID: 1, title: "MINE", price: "$9.99"), .init(appID: 4, title: "Unknown", price: nil)])
        XCTAssertEqual(found, [CatalogGame(appID: 2, title: "Gratis", isOwned: false, price: "Free", capsuleURL: GameRules.capsule(2)),
                               CatalogGame(appID: 1, title: "Mine", isOwned: true, capsuleURL: cover),
                               CatalogGame(appID: 4, title: "Unknown", isOwned: false, capsuleURL: GameRules.capsule(4))])
    }

    func testFailuresAreOnePlainSentence() {
        XCTAssertEqual(StoreSearch.friendly(URLError(.notConnectedToInternet)) as? StoreSearchError, .offline)
        XCTAssertEqual(StoreSearch.friendly(URLError(.timedOut)) as? StoreSearchError, .silent)
        XCTAssertTrue(StoreSearch.friendly(URLError(.cancelled)) is CancellationError)
        XCTAssertEqual((StoreSearchError.silent as Error).localizedDescription, StoreSearchError.silent.message)
    }

    func testNothingIsSetUpYet() async throws {
        let backend = LiveBackend(home: root.appending(path: "home"), resources: root)
        let games = await backend.ownedGames()
        XCTAssertEqual(games, [])
        let found = try await backend.searchStore("a")
        XCTAssertEqual(found, [], "too short to ask")
    }
}
