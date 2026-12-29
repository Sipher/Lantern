import AppKit
import LanternCore
import SwiftUI

extension Headless {
    /// A newer version, from a made-up answer.
    @MainActor static func newerVersion() async -> UpdateChecker {
        let updates = UpdateChecker(running: "0.1.1", defaults: MemoryDefaults(suiteName: "lantern-check")) { Data(#"[{"tag_name":"v0.1.2-alpha","draft":false}]"#.utf8) }
        await updates.check()
        return updates
    }

    @MainActor static func checkUpdateButton(_ expect: @MainActor (Bool, String) -> Void) async {
        var model = await loaded(.library)
        expect(model.updates.running == nil && model.updates.offered == nil, "pictures and checks never look for a new version")
        model = await loaded(.library, updates: await newerVersion())
        expect(model.updates.offered?.description == "0.1.2" && model.notices.isEmpty && model.isQuiet, "a newer version is offered, and not behind the bell")
        guard let version = model.updates.offered else { return }
        // Its backing over pure white art, as the bar's other buttons have.
        let size = CGSize(width: 100, height: 40)
        let ratio = bitmap(of: ZStack { Color.white; UpdateButton(version: version) }, size: size).flatMap { image -> Double? in
            guard let behind = luminance(image.colorAt(x: 100, y: 16)), let text = luminance(NSColor(Theme.ember)) else { return nil }
            return (text + 0.05) / (behind + 0.05)
        } ?? 0
        expect(ratio >= 4.5, "the Update button over pure white art: \(ratio.formatted(.number.precision(.fractionLength(1)))):1")
        model.updates.isOn = false
        expect(model.updates.offered == nil, "and hidden when the check is switched off")
        for scene in [PreviewScene.running, .welcome] { expect(await !loaded(scene).isQuiet, "no check during \(scene.rawValue)") }
        model = await loaded(.library)
        model.performPrimary()
        expect(!model.isQuiet, "nor while a game starts")
    }
}
