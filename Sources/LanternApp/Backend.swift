import Foundation
import LanternCore

enum AppVersion {
    private static func value(_ key: String) -> String? { Bundle.main.object(forInfoDictionaryKey: key) as? String }
    /// Missing outside an app bundle, as in checks and pictures.
    static let number = value("CFBundleShortVersionString") ?? "dev"
    static let name = ["Lantern", value("LanternStage"), number].compactMap { $0 }.joined(separator: " ")
}

/// The only place that chooses a backend. `--preview <state>` swaps in scripted data.
@MainActor enum BackendFactory {
    static func make(arguments: [String]) -> (backend: any LanternBackend, log: RunLog) {
        if let scene = PreviewScene(arguments: arguments) { return (PreviewBackend(scene: scene), .disabled) }
        let log = RunLog(version: AppVersion.number)
        ArtStore.shared.log = log
        return (LiveBackend(log: log, uninstaller: .real), log)
    }
    /// Off beside made-up data, which has no log.
    static func updates(log: RunLog) -> UpdateChecker {
        log === RunLog.disabled ? .off : UpdateChecker(running: AppVersion.number, defaults: .standard, log: log, fetch: UpdateCheck.fetch)
    }
}
