import CryptoKit
import Darwin
import Foundation
import HighballKit
import Security

/// A small app around a copy of Wine's loader, so that macOS takes what runs in it for a game and can switch Game Mode on.
/// macOS reads the `Info.plist` around the program file of a process; a bare file has none (gamepolicyd's log, 2026-12-27 and 28).
/// Seen with Deadlock on macOS 26.2 (2026-12-28): Game Mode went on, in a borderless window that covers the screen.
/// It lies in the engine's `bin` as `<Game>.app/Contents/MacOS/<Game>`, and `bin/wine` links into it.
struct GameBundle {
    enum Failure: Error, Equatable { case taken, inUse, signature(Int32), noLibraries, system(String, Int32) }
    static let idPrefix = "local.lantern.game."

    let bin: URL
    let name: String
    let appID: Int
    var folder: URL { bin.appending(path: name + ".app", directoryHint: .isDirectory) }

    /// What `bin/wine` links to.
    static func program(_ name: String) -> String { "\(name).app/Contents/MacOS/\(name)" }

    /// The game's name when a link leads into such a bundle.
    static func name(ofLink target: String) -> String? {
        guard let first = target.split(separator: "/", omittingEmptySubsequences: false).first, first.hasSuffix(".app") else { return nil }
        let name = String(first.dropLast(4))
        return DockName.isUsable(name) && program(name) == target ? name : nil
    }

    /// Wine's loader looks for `../lib/wine` from where it lies, and `Contents/lib` leads there. Without that link nothing starts.
    static func hasLibraries(_ name: String, in bin: URL) -> Bool {
        FileManager.default.fileExists(atPath: bin.appending(path: "\(name).app/Contents/lib/wine").path)
    }

    /// Wine's own entries, which it carries inside the loader, with the game's on top. `LSUIElement` stays as Wine has it: Wine
    /// itself asks for a Dock icon once a program shows a window. The loader's sum makes a bundle of another engine differ.
    func infoPlist(loader: URL) throws -> Data {
        var plist = CFBundleCopyInfoDictionaryForURL(loader as CFURL) as? [String: Any] ?? [:]
        let own: [String: Any] = [
            "CFBundleIdentifier": Self.idPrefix + String(appID), "CFBundleName": name, "CFBundleDisplayName": name, "CFBundleExecutable": name,
            "CFBundlePackageType": "APPL", "CFBundleInfoDictionaryVersion": "6.0", "LSUIElement": "1",
            "LSApplicationCategoryType": "public.app-category.games", "LSSupportsGameMode": true, "GCSupportsGameMode": true,
            "LanternLoader": SHA256.hash(data: try Data(contentsOf: loader)).map { String(format: "%02x", $0) }.joined(),
        ]
        plist.merge(own) { $1 }
        return try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
    }

    /// Makes the bundle, or keeps the one that is there when it is whole.
    func prepare(loader: URL) throws {
        let fm = FileManager.default, plist = try infoPlist(loader: loader)
        let exists = Self.exists(folder)
        if exists {
            guard Self.isOurs(folder) else { throw Failure.taken }
            if isWhole(plist: plist) { return }
            guard !Self.running(in: bin).contains(where: { Self.uses($0, name + ".app") }) else { throw Failure.inUse }
        }
        let draft = bin.appending(path: ".lantern-\(UUID().uuidString).app", directoryHint: .isDirectory)
        defer { try? fm.removeItem(at: draft) }
        let contents = draft.appending(path: "Contents"), program = contents.appending(path: "MacOS/\(name)")
        try fm.createDirectory(at: program.deletingLastPathComponent(), withIntermediateDirectories: true)
        try plist.write(to: contents.appending(path: "Info.plist"))
        try Data(contentsOf: loader).write(to: program)
        guard chmod(program.path, 0o755) == 0 else { throw Failure.system("chmod", errno) }
        try fm.createSymbolicLink(atPath: contents.appending(path: "lib").path, withDestinationPath: "../../../lib")
        // Wine's signature covers the entries inside the loader, not this Info.plist. With that mismatch macOS still sees a
        // game, but no longer which file it is, and the Dock would say "wine".
        try Shell.run("/usr/bin/codesign", ["--force", "--sign", "-", draft.path])
        let status = Self.signatureStatus(draft)
        guard status == errSecSuccess else { throw Failure.signature(status) }
        guard fm.fileExists(atPath: contents.appending(path: "lib/wine").path) else { throw Failure.noLibraries }
        guard renamex_np(draft.path, folder.path, exists ? UInt32(RENAME_SWAP) : 0) == 0 else { throw Failure.system("rename", errno) }
    }

    private func isWhole(plist: Data) -> Bool {
        (try? Data(contentsOf: folder.appending(path: "Contents/Info.plist"))) == plist && Self.hasLibraries(name, in: bin)
            && access(folder.appending(path: "Contents/MacOS/\(name)").path, X_OK) == 0 && Self.signatureStatus(folder) == errSecSuccess
    }

    /// Whether the files are the ones that were signed.
    static func signatureStatus(_ bundle: URL) -> OSStatus {
        var code: SecStaticCode?
        let found = SecStaticCodeCreateWithPath(bundle as CFURL, [], &code)
        guard found == errSecSuccess, let code else { return found }
        return SecStaticCodeCheckValidity(code, [], nil)
    }

    static func isOurs(_ bundle: URL) -> Bool {
        var st = stat()
        guard lstat(bundle.path, &st) == 0, st.st_mode & S_IFMT == S_IFDIR, let data = try? Data(contentsOf: bundle.appending(path: "Contents/Info.plist")),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return false }
        return (plist["CFBundleIdentifier"] as? String)?.hasPrefix(idPrefix) == true
    }

    private static func exists(_ file: URL) -> Bool { var st = stat(); return lstat(file.path, &st) == 0 }

    // MARK: What runs from this folder

    /// Program files in `bin` that run now, as paths inside it. A file that is deleted while it runs makes its process
    /// invisible to Stop, so those are never removed.
    static func running(in bin: URL) -> [String] {
        guard let real = realpath(bin.path, nil) else { return [] }
        defer { free(real) }
        let folder = String(cString: real) + "/"
        return ProcessList.inside(folder).compactMap { ProcessList.path(of: $0).map { String($0.dropFirst(folder.count)) } }
    }

    /// The disk doesn't tell upper from lower case, so neither does this.
    static func uses(_ program: String, _ entry: String) -> Bool {
        let program = program.lowercased(), entry = entry.lowercased()
        return program == entry || program.hasPrefix(entry + "/")
    }
}
