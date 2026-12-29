import AppKit
import LanternCore
import SwiftUI

/// Uninstalling, as pictures and as a check. Both use made-up data, and nothing is moved.
extension Headless {
    @MainActor static func drawUninstall(to folder: URL) async {
        let model = await loaded(.library)
        await model.measureForUninstall()
        // As tall as the whole tab, because a picture can't scroll to the bottom.
        await write(HelpSettings(model: model).tint(Theme.ember), size: CGSize(width: SettingsView.size.width, height: 560), to: folder.appending(path: "settings-uninstall.png"))
        await write(UninstallProgress().background(Theme.raised), size: UninstallProgress.size, to: folder.appending(path: "uninstall-progress.png"))
        var overview = await model.uninstallOverview()
        draw(UninstallFlow.question(overview, hasPIN: true), to: folder.appending(path: "uninstall-question.png"))
        overview.stays = ["/Volumes/Games/SteamLibrary/steamapps"]
        overview.appStays = "The app itself stays, because this copy runs from a disk image or a download. Eject the disk image, and move any other copy of Lantern to the Trash yourself."
        draw(UninstallFlow.question(overview, hasPIN: false), to: folder.appending(path: "uninstall-question-stays.png"))
    }

    /// The alert's own window, which never comes on screen.
    @MainActor private static func draw(_ alert: NSAlert, to url: URL) {
        alert.layout()
        guard let view = alert.window.contentView else { return print("FAIL \(url.path)") }
        // The window draws its ground, not the view.
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor(Theme.raised).cgColor
        guard let bitmap = capture(view) else { return print("FAIL \(url.path)") }
        do { try bitmap.representation(using: .png, properties: [:])?.write(to: url); print(url.path) } catch { print("FAIL \(url.path): \(error.localizedDescription)") }
    }

    @MainActor static func checkUninstall(_ expect: @MainActor (Bool, String) -> Void) async {
        for (scene, word) in [(PreviewScene.running, "is running"), (.installing, "downloading"), (.setup, "setting up")] {
            let model = await loaded(scene)
            let refusal = await model.uninstallOverview().refusal
            expect(refusal?.contains(word) == true, "uninstalling is refused with a reason (\(scene.rawValue))")
            if case .refused = await model.uninstall() { expect(!model.isUninstalling, "and Lantern goes on (\(scene.rawValue))") } else { expect(false, "it was not refused") }
        }
        let model = await loaded(.library)
        await model.measureForUninstall()
        let overview = await model.uninstallOverview(), text = UninstallCopy.confirmation(overview, hasPIN: true)
        expect(overview.refusal == nil && ["all 5 games", "Steam Cloud", "empty the Trash", "saved PIN", "not touched"].allSatisfy(text.contains), "the question says what goes and what stays")
        let alert = UninstallFlow.question(overview, hasPIN: true)
        expect(alert.buttons.map(\.title) == ["Cancel", "Move to Trash"] && alert.buttons.map(\.keyEquivalent) == ["\r", ""], "Cancel is the default")
        guard case let .moved(report) = await model.uninstall() else { return expect(false, "it was refused") }
        expect(UninstallCopy.farewell(report).title == "Lantern is in the Trash" && model.isUninstalling && !model.remembers, "afterwards nothing is remembered any more")
        model.setUp(); model.performPrimary()
        expect(model.activity == nil, "and no button does anything")
        let partly = UninstallCopy.farewell(UninstallReport(bytes: 1, left: ["/x: no"]))
        expect(partly.title == "Not everything could be moved" && partly.text.contains("/x: no"), "what is left is named")
        ArtStore.shared.resume()
    }
}
