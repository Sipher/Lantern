import Foundation
import HighballKit

/// Moves Lantern off a Mac: a fixed list of exact paths, to the Trash and nowhere else. A failure is reported, never made up for by deleting.
///
/// Every place comes from outside and there is no default, so nothing but the app itself can reach a real home, a real Trash or an installed app.
public struct Uninstaller: Sendable {
    static let appID = "local.lantern.app"

    let userHome: URL
    /// The running program's bundle.
    let bundle: URL
    let otherCopyRuns: @Sendable () -> Bool
    let trash: @Sendable (URL) throws -> Void

    public init(userHome: URL, bundle: URL, otherCopyRuns: @escaping @Sendable () -> Bool, trash: @escaping @Sendable (URL) throws -> Void) {
        self.userHome = userHome; self.bundle = bundle; self.otherCopyRuns = otherCopyRuns; self.trash = trash
    }

    // MARK: What goes

    static func usualHome(of userHome: URL) -> URL { userHome.appending(path: "Library/Application Support/Lantern") }

    /// Everything Lantern keeps on a Mac, in the order it goes: the data first and the app last, so that a failure leaves an app that can say so.
    static func paths(home: URL, userHome: URL, app: URL?) -> [URL] {
        let library = userHome.appending(path: "Library")
        return [home, library.appending(path: "Caches/Lantern"), library.appending(path: "HTTPStorages/\(appID)"),
                library.appending(path: "Preferences/\(appID).plist")] + (app.map { [$0] } ?? [])
    }

    enum AppPlace: Equatable { case movable(URL), stays(String) }

    /// The identifier is read from the disk, from the very bundle that would go.
    static func place(of bundle: URL, isReadOnly: Bool? = nil) -> AppPlace {
        let info = NSDictionary(contentsOf: bundle.appending(path: "Contents/Info.plist"))
        guard bundle.pathExtension == "app", info?["CFBundleIdentifier"] as? String == appID else {
            return .stays("This copy of Lantern isn't an installed app, so the program itself stays where it is.")
        }
        // macOS runs a downloaded app that was never moved from a read-only place of its own.
        let readOnly = isReadOnly ?? ((try? bundle.resourceValues(forKeys: [.volumeIsReadOnlyKey]))?.volumeIsReadOnly == true)
        if readOnly || bundle.path.contains("/AppTranslocation/") {
            return .stays("The app itself stays, because this copy runs from a disk image or a download. Eject the disk image, and move any other copy of Lantern to the Trash yourself.")
        }
        if bundle.pathComponents.contains(".build-pack") { return .stays("The app itself stays in its build folder: \(bundle.path)") }
        return .movable(bundle)
    }

    // MARK: Whether that folder is Lantern's

    /// What a home can hold at its top. In a folder somebody chose, anything else means that it is shared with other files.
    static let known: Set<String> = [".DS_Store", ".metadata_never_index", ".setup.lock", ".trash", "bottles", "downloads", "engines", "family-view-pin", "family-view-pin.new",
                                     "graphics", "logs", "manifests", "pin-paused", "running.json", "save-backups", "settings.json", "tools"]

    /// Why this folder must not go to the Trash, or nil. Folders are compared by what they are on the disk, not by how their path is written.
    static func problem(home: URL, userHome: URL, volumes: [URL]) -> String? {
        let refusal = "Lantern's data folder can't be removed safely, so nothing was moved: \(home.path)"
        switch LogFolder.kind(home) {
        case .missing, .link: break   // only the link itself would go
        case .other: return refusal
        case .folder:
            guard let own = identity(home), let above = identity(home.appending(path: "..")), own.device == above.device, own != above else { return refusal }
            let owned = ["", "Desktop", "Documents", "Downloads", "Movies", "Music", "Pictures", "Library", "Library/Application Support"].map { userHome.appending(path: $0) }
            for place in owned + volumes where isInside(place, own) { return refusal }
        }
        guard home.standardizedFileURL.path != usualHome(of: userHome).standardizedFileURL.path, LogFolder.kind(home) != .missing else { return nil }
        let marker = home.appending(path: "bottles/\(LanternHome.bottleName)/.lantern-ready")
        guard FileManager.default.fileExists(atPath: marker.path),
              let names = try? FileManager.default.contentsOfDirectory(atPath: home.resolvingSymlinksInPath().path), known.isSuperset(of: names) else { return refusal }
        return nil
    }

    private struct Identity: Equatable { let device: dev_t, file: ino_t }
    private static func identity(_ url: URL) -> Identity? {
        var st = stat()
        return stat(url.path, &st) == 0 ? Identity(device: st.st_dev, file: st.st_ino) : nil
    }

    /// Whether `place` is that folder or lies in it.
    private static func isInside(_ place: URL, _ folder: Identity) -> Bool {
        guard let real = realpath(place.path, nil) else { return false }
        defer { free(real) }
        var url = URL(fileURLWithPath: String(cString: real))
        while true {
            if identity(url) == folder { return true }
            guard url.path != "/" else { return false }
            url.deleteLastPathComponent()
        }
    }

    // MARK: What stays

    /// Folders of Lantern's Steam that lie elsewhere, and what links lead to. Moving a folder moves the links in it, never what they point at.
    static func stays(home: URL, userHome: URL, bottle: Bottle?) -> [URL] {
        var found = bottle.map(SteamLibrary.steamappsDirectories(of:)) ?? []
        let names = (try? FileManager.default.contentsOfDirectory(atPath: home.path)) ?? []
        found += ([home] + names.map { home.appending(path: $0) }).filter { LogFolder.kind($0) == .link }.map { $0.resolvingSymlinksInPath() }
        let usual = usualHome(of: userHome)
        if usual.standardizedFileURL.path != home.standardizedFileURL.path, LogFolder.kind(usual) != .missing { found.append(usual) }
        var seen = Set<String>()
        return found.filter { !goes($0, with: home) && seen.insert($0.path).inserted }
    }

    static func goes(_ folder: URL, with home: URL) -> Bool {
        LogFolder.kind(home) == .folder && (folder.resolvingSymlinksInPath().path + "/").hasPrefix(home.resolvingSymlinksInPath().path + "/")
    }

    /// What a path takes on the disk. A link takes nothing.
    static func size(of url: URL) -> Int64 {
        switch LogFolder.kind(url) {
        case .missing, .link: 0
        case .folder: EngineStore.diskBytes(of: url)
        case .other: Int64((try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey]))?.totalFileAllocatedSize ?? 0)
        }
    }

    // MARK: Moving

    struct Left: Equatable { let url: URL, reason: String }

    /// Moves them one by one. When the first can't go, the rest isn't touched. What is still there afterwards was not moved, whatever macOS said.
    func move(_ urls: [URL]) -> (moved: [URL], left: [Left]) {
        var moved: [URL] = [], left: [Left] = []
        for url in urls where LogFolder.kind(url) != .missing {
            var reason = "macOS said it was moved, but it is still there."
            do { try trash(url) } catch { reason = error.localizedDescription }
            if LogFolder.kind(url) == .missing { moved.append(url); continue }
            left.append(Left(url: url, reason: reason))
            if url == urls.first { break }
        }
        return (moved, left)
    }
}

extension BackendSnapshot {
    /// Why Lantern can't be uninstalled in this state, or nil.
    public func uninstallRefusal(busyWith operation: String? = nil) -> String? {
        if let game = games.first(where: { $0.status == .running }) { return "\(game.title) is running. Quit it first, then uninstall Lantern." }
        if let operation { return "Lantern is still \(operation). Wait for it to finish, then try again." }
        if let launch, !launch.stage.isOver { return "\(launch.title) is starting. Wait for it or press Stop, then try again." }
        if steps.values.contains(where: { if case .running = $0 { true } else { false } }) { return "Lantern is still setting up. Wait for it or cancel it, then try again." }
        if let game = games.first(where: \.status.isInstalling) { return "Steam is downloading or updating \(game.title). Let it finish or choose Stop Everything, then try again." }
        return nil
    }
}
