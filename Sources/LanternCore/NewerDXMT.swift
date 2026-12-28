import Foundation
import HighballKit

/// The official DXMT 0.81, which games get instead of the engine's own unless they need that one or the player chose it. It has a folder of its own outside the
/// engines, so nothing of the engine is overwritten and a new engine doesn't take it away.
struct NewerDXMT: Sendable {
    static let version = "0.81"
    struct Archive: Sendable {
        let url: URL
        let sha256: String
        let size: Int
        /// The kit's downloader takes its own type, which can only be decoded.
        func component() throws -> EngineManifest.Component {
            struct Fields: Encodable { let kind = "renderer"; let url: URL; let sha256: String; let size: Int }
            return try JSONDecoder().decode(EngineManifest.Component.self, from: JSONEncoder().encode(Fields(url: url, sha256: sha256, size: size)))
        }
    }
    static let locked = Archive(
        url: URL(string: "https://github.com/3Shain/dxmt/releases/download/v0.81/dxmt-v0.81.tar.gz")!,
        sha256: "476e59eccd974c3dc74510ea8a9d8d923684414ff1a67c3c76d919cc05eccbe3", size: 35092578)
    /// Every file Lantern takes from it, all for Intel. The archive's aarch64 files stay out.
    static let lockedFiles = [
        "i386-windows/d3d10core.dll": "766898c9b753f1a6954acbb0214b1148f22ec17e4c677864ed1e6067938d39b0",
        "i386-windows/d3d11.dll": "fe3e53aa41229a83e3d7bbc731d1daf66567f54d9aaa0d010e42f140ece2df39",
        "i386-windows/dxgi.dll": "d684a8a3f5f42e97a02fa20edf683b2d89cce6a51178cd9b78e127373d1238f6",
        "i386-windows/winemetal.dll": "de86739f50bf29788bdfc276810369caf3bfe16d0453985d2191500c3e3ebc4a",
        "x86_64-unix/winemetal.so": "e45f6c936ac61e241c40b86a49f1ac59706de68bb392b32d5be5b8e1ed585ca0",
        "x86_64-windows/d3d10core.dll": "b1ae6d474e8dacae443d3d1ce66e8750238dcb2ff941f19876e9904f2ca63664",
        "x86_64-windows/d3d11.dll": "f7a88e0c970063bc5919966e6831ae24a000242c0e4591a2770a07c69ae72dbe",
        "x86_64-windows/dxgi.dll": "92ed6ac27f7c8de575aae0f947df63c7b006b8530ea6cec325f31711af5c21a2",
        "x86_64-windows/nvapi64.dll": "f8000da59564dfba5f38e72c919728e66eeb37e8ed8482e8b4005e2e24072ef5",
        "x86_64-windows/nvngx.dll": "fe7fbe6ce39b145039fc4da078958205d6909b2adda5cb0174bf5c8e65d4497c",
        "x86_64-windows/winemetal.dll": "41b5e68aaed2b8625e096faefa6e10aa8a9461b31747232be9cfe968442dbb77",
    ]
    static let neededBytes: Int64 = 300_000_000
    /// Games that need what only the engine's DXMT does, by Steam app id, and what that is. Used under Automatic alone. The ids and
    /// the reasons are the compatibility database's; docs/dependencies.md says what 0.81 lacks.
    static let unfit = [
        2_698_780: "ContractVille stops at start when a shared texture can't be made",
        3_626_940: "the Gold Mining Simulator 2 demo stops at start when a shared texture can't be made",
        2_885_380: "Gold Mining Simulator 2 is taken to stop like its demo when a shared texture can't be made",
        2_591_280: "F1 Manager 2024 likely stopped at its intro video over a shared texture that can't be made",
        460_920: "Steep asks for 8 samples per pixel, and no Mac offers more than 4",
    ]

    let paths: HighballPaths
    var archive = Self.locked
    var files = Self.lockedFiles
    /// The archive's one top folder.
    var top = "v0.81"

    private var store: EngineStore { EngineStore(paths: paths) }
    private var root: URL { paths.home.appending(path: "graphics/dxmt-\(Self.version)", directoryHint: .isDirectory) }
    /// What goes on Wine's DLL path. The kit reads the graphics method from the last two names, so they are the engine's.
    var folder: URL { root.appending(path: "dxmt/wine", directoryHint: .notDirectory) }

    enum State: Equatable, Sendable { case whole, missing, damaged(String) }

    /// Compares every file with the lock. Any other file, or a link, counts as damage too: Wine would load it.
    func state() -> State { state(of: folder) }

    private func state(of folder: URL) -> State {
        let fm = FileManager.default
        guard fm.fileExists(atPath: folder.path) else { return .missing }
        guard let found = try? fm.subpathsOfDirectory(atPath: folder.path) else { return .damaged("unreadable") }
        let folders = Set(files.keys.map { String($0.prefix { $0 != "/" }) })
        for name in found where !name.hasSuffix(".DS_Store") {
            let type = (try? fm.attributesOfItem(atPath: folder.appending(path: name).path))?[.type] as? FileAttributeType
            guard type == .typeRegular && files[name] != nil || type == .typeDirectory && folders.contains(name) else { return .damaged(name) }
        }
        for (name, digest) in files.sorted(by: { $0.key < $1.key }) {
            guard let have = try? store.sha256(of: folder.appending(path: name)), have == digest else { return .damaged(name) }
        }
        return .whole
    }

    /// Downloads and unpacks it, unless it is already here and whole.
    func fetch(log: RunLog = .disabled, progress: @escaping @Sendable (Double?, String) -> Void) async throws {
        guard state() != .whole else { return log.info(.setup, "dxmt.present", ["version": Self.version]) }
        if let free = DiskSpace.free(at: paths.home), free < Self.neededBytes {
            throw LanternError("DXMT 0.81 needs 300 MB of free space.")
        }
        let total = Int64(archive.size)
        let watch = DownloadLog(log: log, name: "dxmt-\(Self.version)", size: total)
        defer { watch.end() }
        progress(0, "Downloading, 0 of \(total / 1_000_000) MB")
        let file = try await store.download(archive.component(), name: "dxmt-\(Self.version)") { _, received, _ in
            watch.update(received)
            progress(total > 0 ? min(1, Double(received) / Double(total)) : nil, "Downloading, \(received / 1_000_000) of \(total / 1_000_000) MB")
        }
        watch.finished()
        try Task.checkCancellation()
        progress(nil, "Unpacking")
        try unpack(file)
        if !archive.url.isFileURL { try? FileManager.default.removeItem(at: file) }
        log.info(.setup, "dxmt.installed", ["version": Self.version, "files": files.count])
    }

    /// Takes the locked files out of an archive that is itself the locked one. The folder in use changes only at the very end.
    func unpack(_ file: URL) throws {
        let fm = FileManager.default
        let size = (try fm.attributesOfItem(atPath: file.path)[.size] as? Int) ?? -1
        guard size == archive.size else {
            throw HighballError.checksumMismatch(file: file.lastPathComponent, expected: "\(archive.size) bytes", actual: "\(size) bytes")
        }
        let actual = try store.sha256(of: file)
        guard actual == archive.sha256 else { throw HighballError.checksumMismatch(file: file.lastPathComponent, expected: archive.sha256, actual: actual) }
        let names = try Shell.capture("/usr/bin/tar", ["-tzf", file.path]).split(separator: "\n").map(String.init)
        if let bad = Self.unsafeEntry(in: names) { throw HighballError.invalid("the archive holds a path that leads outside: \(bad)") }

        let scratch = root.deletingLastPathComponent().appending(path: ".unpack-\(UUID().uuidString)", directoryHint: .isDirectory)
        try fm.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: scratch) }
        try Shell.run("/usr/bin/tar", ["-xzf", file.path, "-C", scratch.path] + files.keys.sorted().map { "\(top)/\($0)" })
        let fresh = scratch.appending(path: top)
        guard state(of: fresh) == .whole else { throw HighballError.invalid("the unpacked files are not the locked ones: \(state(of: fresh))") }
        try Task.checkCancellation()
        try fm.createDirectory(at: folder.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? fm.removeItem(at: folder)
        try fm.moveItem(at: fresh, to: folder)
    }

    /// The first name that is absolute or climbs out of the folder it is unpacked into.
    static func unsafeEntry(in names: [String]) -> String? {
        names.first { $0.hasPrefix("/") || $0.split(whereSeparator: { $0 == "/" || $0 == "\\" }).contains("..") }
    }
}

/// What DXMT 0.81 a launch can have. Steam and its games must get the same DXMT, or the next Play restarts Steam.
struct DXMTChoice: Equatable, Sendable {
    /// Nil is the engine's own.
    let folder: URL?
    /// Why 0.81 can't be used, for the log.
    let trouble: String?
    /// Whether the player hears about it.
    let tells: Bool
    static let engine = DXMTChoice(folder: nil, trouble: nil, tells: false)

    var name: String { folder == nil ? "engine" : NewerDXMT.version }

    /// `isChosen` when the player asked for 0.81 by name, and not Automatic.
    static func make(wanted: Bool, isChosen: Bool, downloading: Bool, folder: URL, state: () -> NewerDXMT.State) -> DXMTChoice {
        guard wanted else { return .engine }
        switch state() {
        case .whole: return .init(folder: folder, trouble: nil, tells: false)
        // Settings says how far it is.
        case _ where downloading: return .init(folder: nil, trouble: "still downloading", tells: false)
        case .missing: return .init(folder: nil, trouble: "missing", tells: isChosen)
        case let .damaged(file): return .init(folder: nil, trouble: "not the locked files: \(file)", tells: isChosen)
        }
    }

    /// Wine's DLL path with this DXMT in the engine's place. A path without the engine's DXMT, as for DXVK, stays as it is.
    func path(_ path: String?, engine: InstalledEngine) -> String? {
        guard let folder, let path, let own = engine.rendererDir("dxmt")?.appending(path: "wine").path else { return path }
        return path.split(separator: ":").map { $0 == own ? folder.path : String($0) }.joined(separator: ":")
    }
}
