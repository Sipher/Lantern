import Foundation

/// The games on the accounts that signed in to Lantern's Windows Steam, read from Steam's own files.
/// No network, no sign-in data, nothing under `userdata` (the licence list there is encrypted anyway).
///
/// A game counts as owned when two records agree:
/// - `appcache/packageinfo.vdf`: the purchases and free licences Steam was told about at sign-in, each with its
///   apps. It keeps free weekends that ended and purchases that were taken back.
/// - `appcache/librarycache/<app>/`: made for every app that Steam's own library shows.
/// `appcache/appinfo` then says what each app is, so only games stay. It also holds apps Steam has merely seen.
///
/// Steam may write a new purchase to packageinfo.vdf late, so games that are installed count too.
/// Two accounts on one Steam share these files: the list then covers both.
enum OwnedLibrary {
    struct App: Equatable, Sendable {
        var name = "", type = "", systems = "", isFree = false
        /// Steam leaves the systems out for old games, which are Windows games.
        var isWindowsGame: Bool { type == "game" && (systems.isEmpty || systems.contains("windows")) }
    }
    struct Game: Equatable, Sendable {
        let appID: Int
        let title: String
        /// The upright cover Steam keeps on disk.
        let cover: URL?
    }
    struct Contents: Equatable, Sendable {
        var games: [Game] = []
        var apps: [Int: App] = [:]
    }

    static func read(steamRoot: URL, installed: Set<Int> = []) -> Contents {
        assemble(steamRoot: steamRoot, installed: installed, apps: SteamFiles.appFiles(steamRoot).reduce(into: [:]) { all, file in
            all.merge(SteamFiles.contents(file).map(SteamFiles.apps) ?? [:]) { _, new in new }
        })
    }

    static func assemble(steamRoot: URL, installed: Set<Int>, apps: [Int: App]) -> Contents {
        let covers = steamRoot.appending(path: "appcache/librarycache", directoryHint: .isDirectory)
        let shown = Set(((try? FileManager.default.contentsOfDirectory(atPath: covers.path)) ?? []).compactMap { Int($0) })
        let licensed = SteamFiles.contents(steamRoot.appending(path: "appcache/packageinfo.vdf")).map(SteamFiles.licensedApps) ?? []
        let games = licensed.intersection(shown).union(installed).compactMap { id -> Game? in
            guard let app = apps[id], app.isWindowsGame, !app.name.isEmpty else { return nil }
            return Game(appID: id, title: app.name, cover: cover(in: covers.appending(path: String(id), directoryHint: .isDirectory)))
        }
        return Contents(games: games.sorted {
            let order = $0.title.localizedCaseInsensitiveCompare($1.title)
            return order == .orderedSame ? $0.appID < $1.appID : order == .orderedAscending
        }, apps: apps)
    }

    /// At the top of the app's folder, or one level down in a folder named after a hash.
    static func cover(in folder: URL) -> URL? {
        let names = ["library_600x900.jpg", "library_capsule.jpg"]
        guard let inside = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return nil }
        for name in names where inside.contains(name) { return folder.appending(path: name) }
        for name in names {
            for sub in inside.sorted() where !sub.contains(".") {
                let file = folder.appending(path: sub).appending(path: name)
                if FileManager.default.fileExists(atPath: file.path) { return file }
            }
        }
        return nil
    }

    /// Titles come from files and from the network: one line, no control characters, a sane length.
    static func cleanTitle(_ raw: String) -> String {
        let plain = String(String.UnicodeScalarView(raw.unicodeScalars.prefix(1000).map {
            CharacterSet.controlCharacters.contains($0) && $0 != "\u{200D}" || CharacterSet.newlines.contains($0) ? " " : $0
        }))
        return String(plain.trimmingCharacters(in: .whitespaces).prefix(200))
    }
}

/// Remembers what was read, by file date and size, so only files Steam rewrote are read again.
final class OwnedLibraryCache: @unchecked Sendable {
    static let shared = OwnedLibraryCache()

    private struct Key: Equatable { let root: String; let installed: Set<Int>; let stamps: [String] }
    private let lock = NSLock()
    private var last: (key: Key, contents: OwnedLibrary.Contents)?
    private var files: [String: (stamp: String, apps: [Int: OwnedLibrary.App])] = [:]

    /// Reads files, so call it off the main actor.
    func contents(steamRoot: URL, installed: Set<Int>) -> OwnedLibrary.Contents {
        lock.lock(); defer { lock.unlock() }
        let appFiles = SteamFiles.appFiles(steamRoot).map { ($0, Self.stamp($0)) }
        let others = ["appcache/packageinfo.vdf", "appcache/librarycache"].map { Self.stamp(steamRoot.appending(path: $0)) }
        let key = Key(root: steamRoot.path, installed: installed, stamps: appFiles.map(\.1) + others)
        if let last, last.key == key { return last.contents }
        var fresh: [String: (stamp: String, apps: [Int: OwnedLibrary.App])] = [:]
        var apps: [Int: OwnedLibrary.App] = [:]
        for (file, stamp) in appFiles {
            let known = files[file.path].flatMap { $0.stamp == stamp ? $0.apps : nil }
            let found = known ?? SteamFiles.contents(file).map(SteamFiles.apps) ?? [:]
            fresh[file.path] = (stamp, found)
            apps.merge(found) { _, new in new }
        }
        files = fresh
        let contents = OwnedLibrary.assemble(steamRoot: steamRoot, installed: installed, apps: apps)
        last = (key, contents)
        return contents
    }

    private static func stamp(_ url: URL) -> String {
        var st = stat()
        guard stat(url.path, &st) == 0 else { return "none" }
        return "\(url.lastPathComponent) \(st.st_mtimespec.tv_sec).\(st.st_mtimespec.tv_nsec) \(st.st_size)"
    }
}

/// Reads Steam's binary files. Every read is checked against the file's end; whatever doesn't make sense is left out.
///
/// HighballKit reads the same files (SteamAppInfo), but it takes every row of a shard's index for equally long. Rows can
/// have 4 bytes more, and then it drops the shard's apps: 28 of the 256 shards on the Mac this was written on.
enum SteamFiles {
    private static let largest = 256 << 20

    /// Copied into memory, not mapped: Steam may cut the file short while it is being read.
    static func contents(_ file: URL) -> [UInt8]? {
        var st = stat()
        guard stat(file.path, &st) == 0, st.st_mode & S_IFMT == S_IFREG, st.st_size <= largest, let data = try? Data(contentsOf: file) else { return nil }
        return [UInt8](data)
    }

    /// The 256 files Steam uses since December 2026, else the single one before them.
    static func appFiles(_ steamRoot: URL) -> [URL] {
        let folder = steamRoot.appending(path: "appcache/appinfo", directoryHint: .isDirectory)
        let shards = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
            .filter { $0.hasPrefix("appinfo_") && $0.hasSuffix(".vdf") }.sorted().map { folder.appending(path: $0) }
        return shards.isEmpty ? [steamRoot.appending(path: "appcache/appinfo.vdf")] : shards
    }

    // MARK: Purchases

    /// Every app that a purchase or free licence brings. Leaves out package 0, which every account has, and free weekends.
    static func licensedApps(_ bytes: [UInt8]) -> Set<Int> {
        var r = Reader(bytes)
        guard let magic = try? r.u32(), magic & 0xFFFF_FF00 == 0x0656_5500, magic & 0xFF >= 0x27, (try? r.u32()) != nil else { return [] }
        let header = 20 + 4 + (magic & 0xFF >= 0x28 ? 8 : 0)   // hash, change number, token
        var all = Set<Int>()
        while let id = try? r.u32(), id != .max {
            var apps = Set<Int>(), isFreeWeekend = false, isItself = false
            do {
                try r.skip(header)
                try r.object(nil) { r, key, type in
                    guard type == Reader.objectType, key == String(id) else { return false }
                    isItself = true
                    try r.object(nil) { r, key, type in
                        guard type == Reader.objectType else { return false }
                        switch key {
                        case "appids":
                            try r.object(nil) { r, _, type in
                                guard type == Reader.int32Type else { return false }
                                apps.insert(Int(try r.u32()))
                                return true
                            }
                        case "extended":
                            try r.object(nil) { r, key, type in
                                guard key == "freeweekend" else { return false }
                                isFreeWeekend = try r.flag(type, keyed: false)
                                return true
                            }
                        default: return false
                        }
                        return true
                    }
                    return true
                }
            } catch { break }
            guard isItself else { break }   // another layout: nothing after this can be trusted
            if id != 0, !isFreeWeekend { all.formUnion(apps) }
        }
        return all
    }

    // MARK: Apps

    static func apps(_ bytes: [UInt8]) -> [Int: OwnedLibrary.App] {
        var r = Reader(bytes)
        guard let magic = try? r.u32() else { return [:] }
        switch magic {
        case 0x0756_442A: return (try? shard(r)) ?? [:]
        case 0x0756_4428, 0x0756_4429: return (try? single(r, hasKeyTable: magic == 0x0756_4429)) ?? [:]
        default: return [:]
        }
    }

    /// Header, an index row per app, the key names, then a hash and the values per app. A row: app, offset, size, the
    /// length of its rest, the rest.
    private static func shard(_ start: Reader) throws -> [Int: OwnedLibrary.App] {
        var r = start
        try r.skip(12)   // universe, this file's number, how many files
        let count = Int(try r.u32()), indexSize = Int(try r.u32()), keyCount = Int(try r.u32())
        let keysSize = Int(try r.u32()), dataSize = Int(try r.u32())
        try r.skip(8)
        let index = r.offset, keysStart = index + indexSize, data = keysStart + keysSize
        guard data + dataSize <= r.end else { throw Damaged() }
        var table = try r.part(keysStart, keysSize)
        let keys = try table.keys(keyCount)

        var rows: [(app: Int, offset: Int, size: Int)] = []
        var row = try r.part(index, indexSize)
        while row.offset < row.end {
            rows.append((Int(try row.u32()), Int(try row.u32()), Int(try row.u32())))
            try row.skip(Int(try row.u32()))
        }
        guard rows.count == count else { throw Damaged() }
        var apps: [Int: OwnedLibrary.App] = [:]
        for row in rows where row.size > 20 && row.offset + row.size <= dataSize {
            guard var values = try? r.part(data + row.offset + 20, row.size - 20) else { continue }
            apps[row.app] = try? app(&values, keys)
        }
        return apps
    }

    /// The single file before that: per app its id, its size, 60 bytes of dates and hashes, the values. Keys are written
    /// out, or in the newer kind listed at the end of the file.
    private static func single(_ start: Reader, hasKeyTable: Bool) throws -> [Int: OwnedLibrary.App] {
        var r = start
        try r.skip(4)
        var keys: [String]?
        if hasKeyTable {
            let at = Int(try r.u32()) | Int(try r.u32() & 0x7FFF_FFFF) << 32
            guard at < r.end else { throw Damaged() }
            var table = try r.part(at, r.end - at)
            keys = try table.keys(Int(try table.u32()))
        }
        var apps: [Int: OwnedLibrary.App] = [:]
        while let id = try? r.u32(), id != 0, let size = try? r.u32(), var entry = try? r.part(r.offset, Int(size)) {
            if (try? entry.skip(60)) != nil { apps[Int(id)] = try? app(&entry, keys) }
            guard (try? r.skip(Int(size))) != nil else { break }
        }
        return apps
    }

    private static func app(_ r: inout Reader, _ keys: [String]?) throws -> OwnedLibrary.App {
        var app = OwnedLibrary.App()
        func section(_ r: inout Reader, _ key: String, _ type: UInt8) throws -> Bool {
            guard type == Reader.objectType else { return false }
            switch key {
            case "appinfo": try r.object(keys, section)
            case "common":
                try r.object(keys) { r, key, type in
                    guard type == Reader.stringType else { return false }
                    switch key {
                    case "name": app.name = OwnedLibrary.cleanTitle(try r.text())
                    case "type": app.type = try r.text().lowercased()
                    case "oslist": app.systems = try r.text().lowercased()
                    default: return false
                    }
                    return true
                }
            case "extended":
                try r.object(keys) { r, key, type in
                    guard key == "isfreeapp" else { return false }
                    app.isFree = try r.flag(type, keyed: keys != nil)
                    return true
                }
            default: return false
            }
            return true
        }
        try r.object(keys, section)
        return app
    }

    struct Damaged: Error {}

    /// A place in the bytes and the end it may not pass.
    struct Reader {
        static let objectType: UInt8 = 0, stringType: UInt8 = 1, int32Type: UInt8 = 2
        private let bytes: [UInt8]
        private(set) var offset: Int
        let end: Int
        private var depth = 0

        init(_ bytes: [UInt8]) { self.bytes = bytes; offset = 0; end = bytes.count }

        func part(_ start: Int, _ length: Int) throws -> Reader {
            guard start >= 0, length >= 0, start <= end, length <= end - start else { throw Damaged() }
            return Reader(bytes: bytes, offset: start, end: start + length)
        }
        private init(bytes: [UInt8], offset: Int, end: Int) { self.bytes = bytes; self.offset = offset; self.end = end }

        mutating func skip(_ count: Int) throws {
            guard count >= 0, count <= end - offset else { throw Damaged() }
            offset += count
        }
        mutating func u8() throws -> UInt8 { let at = offset; try skip(1); return bytes[at] }
        mutating func u32() throws -> UInt32 {
            let at = offset
            try skip(4)
            return UInt32(bytes[at]) | UInt32(bytes[at + 1]) << 8 | UInt32(bytes[at + 2]) << 16 | UInt32(bytes[at + 3]) << 24
        }
        mutating func skipText() throws {
            while try u8() != 0 {}
        }
        mutating func text() throws -> String {
            let start = offset
            try skipText()
            return String(decoding: bytes[start..<offset - 1], as: UTF8.self)
        }
        mutating func keys(_ count: Int) throws -> [String] {
            guard count <= end - offset else { throw Damaged() }   // each takes a byte at least
            return try (0..<count).map { _ in try text().lowercased() }
        }

        /// Hands each entry to `take`, which reads the value and returns true, or returns false to have it skipped.
        mutating func object(_ keys: [String]?, _ take: (inout Reader, String, UInt8) throws -> Bool) throws {
            guard depth < 64 else { throw Damaged() }
            depth += 1
            defer { depth -= 1 }
            while true {
                let type = try u8()
                if type == 8 { return }
                let key: String
                if let keys {
                    let i = Int(try u32())
                    guard i < keys.count else { throw Damaged() }
                    key = keys[i]
                } else { key = try text().lowercased() }
                if try !take(&self, key, type) { try skipValue(type, keyed: keys != nil) }
            }
        }

        private mutating func skipValue(_ type: UInt8, keyed: Bool) throws {
            switch type {
            case 0:
                // By count, not by recursion: a damaged file can nest without end.
                var open = 1
                while open > 0 {
                    let type = try u8()
                    if type == 8 { open -= 1; continue }
                    if keyed { try skip(4) } else { try skipText() }
                    if type == 0 { open += 1 } else { try skipValue(type, keyed: keyed) }
                }
            case 1: try skipText()
            case 2, 3, 4, 6: try skip(4)
            case 7, 10: try skip(8)
            default: throw Damaged()
            }
        }

        /// A yes or no, which Steam writes as a number or as text.
        mutating func flag(_ type: UInt8, keyed: Bool) throws -> Bool {
            switch type {
            case Self.stringType: return !["", "0", "false"].contains(try text().lowercased())
            case Self.int32Type: return try u32() != 0
            default: try skipValue(type, keyed: keyed); return false
            }
        }
    }
}
