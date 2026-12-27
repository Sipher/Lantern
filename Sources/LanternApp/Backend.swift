import Foundation
import LanternCore

/// The only place that chooses a backend. `--preview <state>` swaps in scripted data.
@MainActor enum BackendFactory {
    static func make(arguments: [String]) -> (backend: any LanternBackend, log: RunLog) {
        if let scene = PreviewScene(arguments: arguments) { return (PreviewBackend(scene: scene), .disabled) }
        let log = RunLog(version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev")
        ArtStore.shared.log = log
        return (LiveBackend(log: log), log)
    }
}
