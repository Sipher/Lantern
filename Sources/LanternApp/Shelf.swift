import LanternCore
import SwiftUI

/// Every game in one row. Left and right arrows move through it.
struct Shelf: View {
    let games: [GameInfo]
    let selectedID: Int?
    let model: LanternModel
    @FocusState private var isFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(games) { game in
                        ShelfItem(game: game, isOpening: model.launch(of: game)?.stage.isOpening == true, isSelected: game.appID == selectedID, showsFocus: isFocused) { model.select(game.appID) }
                            .id(game.appID)
                    }
                    Button { model.isSearching = true } label: {
                        VStack(spacing: 8) {
                            Image(systemName: "plus").font(.system(size: 18, weight: .medium))
                            Text("Find\na game").font(.system(size: 12, weight: .medium)).multilineTextAlignment(.center)
                        }
                        .foregroundStyle(Theme.text)
                        .frame(width: 80, height: 120)
                        .background(Theme.text.opacity(0.08), in: .rect(cornerRadius: 6))
                        .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.hairline) }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Find a game")
                }
                .padding(.horizontal, Theme.margin)
                .padding(.top, 5)
                .padding(.bottom, 28)
            }
            .focusable()
            .focusEffectDisabled()
            .focused($isFocused)
            .defaultFocus($isFocused, true)
            .onMoveCommand { direction in
                if direction == .left { model.selectNeighbor(-1) }
                if direction == .right { model.selectNeighbor(1) }
            }
            .onChange(of: selectedID) { _, id in
                guard let id else { return }
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) { scroll.scrollTo(id) }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Games")
    }
}

private struct ShelfItem: View {
    let game: GameInfo
    /// Its process runs, but no window was seen yet.
    let isOpening: Bool
    let isSelected: Bool
    let showsFocus: Bool
    let select: () -> Void
    @State private var isHovering = false

    private var isInstalled: Bool { game.status != .notInstalled }

    var body: some View {
        Button(action: select) {
            ArtImage(url: game.capsuleURL, maxPixel: 360) { art in
                Image(decorative: art.image, scale: 1).resizable().aspectRatio(contentMode: .fill)
            } fallback: {
                FallbackArt(title: game.title, seed: game.appID, shape: .capsule)
            }
            .frame(width: 80, height: 120)
            .saturation(isInstalled || isSelected ? 1 : 0.5)
            .overlay(Theme.ground.opacity(isSelected || isHovering ? 0 : isInstalled ? 0.12 : 0.36))
            .overlay(alignment: .bottom) { badge }
            .clipShape(.rect(cornerRadius: 6))
            .overlay {
                if isSelected {
                    RoundedRectangle(cornerRadius: 9).strokeBorder(Theme.ember, lineWidth: showsFocus ? 3 : 2).padding(-4)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(game.title)
        .accessibilityLabel("\(game.title), \(isOpening ? "opening" : game.statusWords), \(game.rating.words)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder private var badge: some View {
        switch game.status {
        case .installing(let fraction):
            ProgressTrack(fraction: fraction ?? 0.05)
                .padding(8)
                .background(LinearGradient(colors: [.clear, Theme.ground.opacity(0.9)], startPoint: .top, endPoint: .bottom))
        case .running:
            Text(isOpening ? "Opening" : "Running")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.onEmber)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 3)
                .background(Theme.ember)
        default:
            EmptyView()
        }
    }
}
