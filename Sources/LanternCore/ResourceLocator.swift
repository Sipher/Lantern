import Foundation
import HighballKit
import os

/// Finds the read-only files the app ships: the engine manifest, the recipes and the game database.
enum ResourceLocator {
    static let manifestName = "engine-manifest.json"

    /// The first folder that holds an engine manifest: the caller's, the app bundle's, then the
    /// repo's Resources folder above the running program. Never the working directory: the manifest
    /// names what gets installed, so it must not come from whatever folder Lantern is started in.
    static func locate(explicit: URL?, bundle: URL? = Bundle.main.resourceURL,
                       searchUpFrom starts: [URL] = defaultStarts()) -> URL {
        if let explicit { return explicit }
        var candidates = [bundle].compactMap { $0 }
        for start in starts {
            var dir = start.standardizedFileURL
            for _ in 0..<8 where dir.path != "/" {
                candidates.append(dir.appending(path: "Resources", directoryHint: .isDirectory))
                dir = dir.deletingLastPathComponent()
            }
        }
        return candidates.first(where: isValid) ?? bundle ?? URL(fileURLWithPath: "Resources", isDirectory: true)
    }

    static func isValid(_ dir: URL) -> Bool {
        FileManager.default.fileExists(atPath: dir.appending(path: manifestName).path)
    }

    static func defaultStarts() -> [URL] {
        // Under `swift test` the main bundle is Xcode's test runner; the bundle with this code is in the build folder.
        [Bundle.main.executableURL, Bundle(for: CodeMarker.self).bundleURL]
            .compactMap { $0?.resolvingSymlinksInPath().deletingLastPathComponent() }
    }
    private final class CodeMarker {}

    /// Recipes by path, nil for the many games that have none. The list of games asks for all of them
    /// every few seconds during a download, and the files don't change while Lantern runs.
    private static let recipes = OSAllocatedUnfairLock<[String: Recipe?]>(initialState: [:])

    static func recipe(_ id: String, in resources: URL) -> Recipe? {
        guard !id.isEmpty, !id.contains("/"), id != ResourceLocator.manifestName else { return nil }
        let file = resources.appending(path: "\(id).json")
        if let known = recipes.withLock({ $0[file.path] }) { return known }
        let found = try? Recipe.load(from: file)
        // A file that is there but could not be read may be readable the next time.
        if found != nil || !FileManager.default.fileExists(atPath: file.path) { recipes.withLock { $0[file.path] = .some(found) } }
        return found
    }
}

/// Where Lantern keeps its data. The kit falls back to Highball's folder, or to HIGHBALL_HOME, when
/// it is not told where to go, so every kit call gets this value explicitly.
enum LanternHome {
    static let bottleName = "Games"

    static var defaultURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "Lantern", directoryHint: .isDirectory)
    }
    static func paths(home: URL?) -> HighballPaths { HighballPaths(home: (home ?? defaultURL).standardizedFileURL) }
}
