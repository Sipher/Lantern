import LanternCore
import SwiftUI

extension Headless {
    /// A game opened from the search before the first one is installed, and the search itself at that point.
    @MainActor static func renderGuide(to folder: URL, sizes: [CGSize]) async {
        for (name, isOpen) in [("guide-found-game", false), ("guide-search", true)] {
            let model = await loaded(.empty)
            if isOpen { model.isSearching = true } else { model.open(terraria) }
            while isOpen, !model.isLibraryLoaded { try? await Task.sleep(for: .milliseconds(5)) }
            for size in sizes {
                await write(RootView(model: model).overlay(alignment: .topLeading) { MockWindowButtons() }, size: size, to: folder.appending(path: "\(name)-\(Int(size.width)).png"))
            }
        }
    }

    private static let terraria = SearchResults.Item(game: PreviewBackend.owned.first { $0.appID == 105_600 }!, installed: nil)

    @MainActor static func checkGuide(_ expect: @MainActor (Bool, String) -> Void) async {
        @MainActor func wait(_ condition: @MainActor () -> Bool) async -> Bool {
            for _ in 0..<800 { if condition() { return true }; try? await Task.sleep(for: .milliseconds(10)) }
            return false
        }
        for (scene, step) in [(.welcome, .downloadSteam), (.setup, .downloadSteam), (.setupFailed, .downloadSteam), (.fresh, .signIn), (.signingIn, .signIn),
                              (.empty, .firstGame), (.library, nil), (.repair, nil)] as [(PreviewScene, GuideStep?)] {
            expect(await loaded(scene).snapshot.guideStep == step, "\(scene.rawValue): \(step.map { "step \($0.rawValue)" } ?? "no steps")")
        }

        for (scene, shows) in [(.fresh, false), (.firstStart, false), (.signingIn, false), (.empty, true), (.library, true), (.steamOpen, true)] as [(PreviewScene, Bool)] {
            expect(await loaded(scene).barHasSteam == shows, "\(scene.rawValue): \(shows ? "Steam's button is in the bar" : "the page's own Steam button is the only one")")
        }
        let page = await loaded(.fresh)
        page.isSearching = true
        expect(page.barHasSteam, "the search has it in the bar")
        page.open(terraria)
        expect(page.barHasSteam, "and so has a game's page")
        page.leavePage()
        expect(!page.barHasSteam, "until the sign-in page is back")

        // Somebody who had one of these selected in an older Lantern.
        guard let memory = MemoryDefaults(suiteName: "lantern-check") else { return expect(false, "no memory for the check") }
        memory.set(730, forKey: "selectedGame")
        var model = await loaded(.fresh, defaults: memory)
        expect(model.selectedGame == nil && model.shelf.isEmpty && !model.isNoteDue, "without games no game is shown, whatever was selected before")
        expect(model.notices.isEmpty && model.isSteamNew, "the slow first start is said on the screen, not behind the bell too")
        model.performPrimary(); model.selectNeighbor(1)
        expect(model.activity == nil, "and there is nothing to install by accident")
        model = await loaded(.library, defaults: memory)
        expect(model.selectedGame?.appID == 730, "with the game installed the selection still holds")

        model = await loaded(.fresh)
        guard let steam = model.backend as? PreviewBackend else { return expect(false, "no backend for the check") }
        for _ in 0..<20 { await Task.yield() }
        expect(!model.offersPIN, "no Family View PIN is asked for before the sign-in")
        model.openSteam()
        expect(model.steamButton.kind == .opening && model.offersStop, "the sign-in button opens Steam, and Stop is there while it opens")
        expect(await wait { model.steamButton.kind == .view && model.activity == nil } && model.snapshot.guideStep == .signIn, "an open Steam isn't a sign-in yet")
        await steam.change { $0.isSignedIn = true }
        expect(await wait { model.snapshot.guideStep == .firstGame }, "the sign-in is noticed and the next step comes by itself")
        expect(await wait { model.offersPIN }, "now a PIN can be added")

        model.open(terraria)
        expect(model.selectedGame?.appID == 105_600 && model.canLeavePage, "a game from the search opens, with a way back")
        model.leavePage()
        expect(model.selectedGame == nil, "which leads to the steps")
        model.open(terraria); model.performPrimary()
        expect(await wait { model.snapshot.guideStep == nil && !model.canLeavePage } && model.selectedGame?.appID == 105_600, "it installs from there, and the steps are over once it downloads")
        _ = await wait { model.activity == nil }
        await steam.change { $0.games = [] }
        expect(await wait { model.selectedGame == nil } && model.snapshot.guideStep == .firstGame, "when the last game is removed the last step is back")

        model = await loaded(.fresh)
        _ = await model.savePIN("0000")
        expect(await wait { model.offersPIN }, "a PIN that is saved can be removed without a sign-in")
    }
}
