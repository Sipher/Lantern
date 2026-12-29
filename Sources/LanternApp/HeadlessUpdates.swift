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

    /// The Update button over bright and dark art, and beside the longest words the bar can hold.
    @MainActor static func renderUpdate(to folder: URL, sizes: [CGSize]) async {
        for (name, scene) in [("update", PreviewScene.library), ("update-deadlock", .deadlock), ("update-opening", .firstStart)] {
            let model = await loaded(scene, updates: await newerVersion())
            model.selectedID = scene.selectedID
            if scene == .firstStart { model.openSteam() }
            for size in sizes {
                await write(RootView(model: model).overlay(alignment: .topLeading) { MockWindowButtons() }, size: size, to: folder.appending(path: "\(name)-\(Int(size.width)).png"))
            }
            guard scene == .library, let version = model.updates.offered else { continue }
            await write(UpdateSteps(version: version), size: CGSize(width: 320, height: 240), to: folder.appending(path: "update-steps.png"))
            await write(HelpSettings(model: model).tint(Theme.ember), size: CGSize(width: SettingsView.size.width, height: 640), to: folder.appending(path: "settings-help-update.png"))
        }
    }

    @MainActor static func checkUpdateButton(_ expect: @MainActor (Bool, String) -> Void) async {
        var model = await loaded(.library)
        expect(model.updates.running == nil && model.updates.offered == nil, "pictures and checks never look for a new version")
        model = await loaded(.library, updates: await newerVersion())
        expect(model.updates.offered?.description == "0.1.2" && model.notices.isEmpty && model.isQuiet, "a newer version is offered, and not behind the bell")
        guard let version = model.updates.offered else { return }
        let waiting = Button {} label: { BarLabel("Opening Steam", .steam) }.buttonStyle(BarButtonStyle()).disabled(true)
        for (name, button, color, strength) in [("Update", AnyView(UpdateButton(version: version)), Theme.ember, 1), ("Opening Steam", AnyView(waiting), Theme.secondary, 0.7)] as [(String, AnyView, Color, CGFloat)] {
            // The button's own backing over pure white art, above its words.
            let backing = bitmap(of: ZStack { Color.white; button }, size: CGSize(width: 160, height: 40))?.colorAt(x: 160, y: 16)?.usingColorSpace(.sRGB)
            let words = NSColor(color).usingColorSpace(.sRGB).flatMap { backing?.blended(withFraction: strength, of: $0) }
            let ratio = luminance(words).flatMap { text in luminance(backing).map { (text + 0.05) / ($0 + 0.05) } } ?? 0
            expect(ratio >= 4.5, "\(name) over pure white art: \(ratio.formatted(.number.precision(.fractionLength(1)))):1")
        }
        model.updates.isOn = false
        expect(model.updates.offered == nil, "and hidden when the check is switched off")
        for scene in [PreviewScene.running, .welcome] { expect(await !loaded(scene).isQuiet, "no check during \(scene.rawValue)") }
        model = await loaded(.library)
        model.performPrimary()
        expect(!model.isQuiet, "nor while a game starts")
    }
}
