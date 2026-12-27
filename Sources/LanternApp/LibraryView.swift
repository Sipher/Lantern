import LanternCore
import SwiftUI

struct LibraryActions {
    var select: (Int) -> Void = { _ in }
    var move: (Int) -> Void = { _ in }
    var primary: () -> Void = {}
    var openSteam: () -> Void = {}
    var stop: () -> Void = {}
    var stopGame: () -> Void = {}
    var find: () -> Void = {}
    var familyView: () -> Void = {}
    var dismissProblem: () -> Void = {}
}

struct LibraryState: Equatable {
    /// The row at the bottom.
    var games: [GameInfo]
    var selected: GameInfo?
    var offer: StoreOffer?
    var hasPIN = false
    var offersPIN = true
    var activity: Activity?
    var steamRunning = false
    var problem: String?
}

struct RootView: View {
    let model: LanternModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Screen { case loading, setup, library }
    private var screen: Screen { !model.hasLoaded ? .loading : model.snapshot.isReady ? .library : .setup }

    var body: some View {
        @Bindable var model = model
        let snapshot = model.snapshot
        ZStack {
            Theme.ground
            switch screen {
            case .loading:
                Color.clear
            case .setup:
                SetupView(state: SetupState(steps: snapshot.steps, isWorking: model.isSettingUp, isCancelling: model.isCancellingSetUp,
                                            freeDiskBytes: snapshot.freeDiskBytes, problem: snapshot.problem),
                          actions: model.setupActions)
                    .transition(.opacity)
            case .library:
                LibraryView(state: LibraryState(games: model.shelf, selected: model.selectedGame, offer: model.visitedOffer, hasPIN: model.hasPIN, offersPIN: model.offersPIN, activity: model.activity,
                                                steamRunning: snapshot.steamRunning, problem: snapshot.problem),
                            actions: model.libraryActions, isSearching: $model.isSearching, searchWords: $model.searchWords,
                            submitSearch: { if let first = model.results.first { model.open(first) } }) {
                    SearchView(words: model.searchWords.trimmingCharacters(in: .whitespaces), results: model.results, store: model.storeSearch,
                               isLibraryLoaded: model.isLibraryLoaded, open: { model.open($0) })
                } bell: {
                    BellButton(notices: model.notices, unread: model.unread, isOpen: $model.showingNotices, dismiss: { model.dismiss($0) }, silence: { model.silence($0) })
                }
                .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.5), value: screen)
        .ignoresSafeArea()
        .tint(Theme.ember)
        .confirmationDialog("Stop everything?", isPresented: $model.confirmingStop) {
            Button("Stop Everything", role: .destructive) { model.stopEverything() }
        } message: {
            Text(StopCopy.message)
        }
        .confirmationDialog("Stop this game?", isPresented: $model.confirmingStopGame) {
            Button("Stop Game", role: .destructive) { model.stopGame() }
        } message: {
            Text("Steam stays open. Unsaved progress is lost, and leaving an online match early can count against you.")
        }
        .sheet(isPresented: $model.addingPIN) { FamilyViewSheet(isSaved: model.hasPIN, reveal: { await model.revealPIN() }, test: { await model.testPIN() }, save: { await model.savePIN($0) }) }
        .confirmationDialog("Restart Steam?", isPresented: $model.confirmingSteamRestart) {
            Button("Restart Steam") { model.restartSteam() }
        } message: {
            Text(model.restartSteamMessage)
        }
    }
}

enum StopCopy {
    static let message = "This closes Windows Steam and any game started from Lantern. Unsaved progress is lost."
}

struct LibraryView<Search: View, Bell: View>: View {
    let state: LibraryState
    let actions: LibraryActions
    @Binding var isSearching: Bool
    @Binding var searchWords: String
    let submitSearch: () -> Void
    @ViewBuilder let search: () -> Search
    @ViewBuilder let bell: () -> Bell
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            ZStack(alignment: .top) {
                HeroArt(game: state.selected, size: size)
                    .id(state.selected?.appID ?? 0)
                    .transition(.opacity)

                if isSearching {
                    Theme.ground.opacity(0.94)
                    search().padding(.top, 88)
                } else {
                VStack(alignment: .leading, spacing: 0) {
                    Spacer(minLength: 12)
                    if let game = state.selected {
                        GameDetails(game: game, offer: state.offer, activity: state.activity, steamRunning: state.steamRunning,
                                    hasProblem: state.problem != nil, actions: actions)
                    } else {
                        EmptyDetails(steamRunning: state.steamRunning, isOpeningSteam: state.activity != nil, openSteam: actions.openSteam, find: actions.find)
                    }
                    if !state.games.isEmpty {
                        Shelf(games: state.games, selectedID: state.selected?.appID, actions: actions)
                            .padding(.top, 26)
                    }
                }
                .padding(.top, 88)
                .padding(.bottom, state.games.isEmpty ? 56 : 0)
                }

                topBar
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.35), value: state.selected?.appID)
        }
    }

    /// Everything that isn't about one game.
    private var topBar: some View {
        HStack(spacing: 8) {
            SearchField(text: $searchWords, isOpen: $isSearching, submit: submitSearch)
            Spacer(minLength: 12)
            Button(state.steamRunning ? "Show Steam" : "Open Steam", action: actions.openSteam)
                .buttonStyle(BarButtonStyle())
                .disabled(state.activity != nil || isPlaying)
                .help(isPlaying ? "Steam's window can't open beside a running game" : "Open Steam's own window")
            if state.offersPIN {
                Button(action: actions.familyView) {
                    Label(state.hasPIN ? "Family View" : "Add Family View PIN", systemImage: state.hasPIN ? "lock.open.fill" : "lock.fill")
                }
                .buttonStyle(BarButtonStyle())
                .help(state.hasPIN ? "Change or remove the saved PIN" : "Save your PIN, so games start without asking")
            }
            bell()
            SettingsLink { Image(systemName: "gearshape").accessibilityLabel("Settings") }
                .buttonStyle(BarButtonStyle(isSquare: true))
                .help("Settings")
        }
        .padding(.top, 40)
        .padding(.horizontal, Theme.margin)
    }

    private var isPlaying: Bool { state.games.contains { $0.status == .running } }
}

/// The selected game's art, and the light it throws on the rest of the window.
struct HeroArt: View {
    let game: GameInfo?
    let size: CGSize

    var body: some View {
        ArtImage(url: game?.heroURL, maxPixel: 1920) { art in
            LitArt(art: art, size: size)
        } fallback: {
            ZStack(alignment: .top) {
                Theme.ground
                ArtLayer(size: size) { FallbackArt(title: game?.title ?? "", seed: game?.appID ?? 0, shape: .hero) }
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .accessibilityHidden(true)
    }
}

struct LitArt: View {
    let art: Art
    let size: CGSize

    var body: some View {
        ZStack(alignment: .top) {
            if let glow = art.glow {
                Image(decorative: glow, scale: 1).resizable().interpolation(.high)
            }
            ArtLayer(size: size) {
                Image(decorative: art.image, scale: 1).resizable().aspectRatio(contentMode: .fill)
                    .frame(width: size.width, height: ArtLayer<EmptyView>.height(in: size), alignment: .trailing)
            }
        }
        .frame(width: size.width, height: size.height)
    }
}

/// Holds art at the top of the window and fades it out before the text starts.
struct ArtLayer<Content: View>: View {
    let size: CGSize
    @ViewBuilder let content: Content

    static func height(in size: CGSize) -> CGFloat { min(size.width * 0.46, size.height * 0.74) }

    /// The text block and shelf have a fixed height, so the top of the title is known. From there down
    /// little enough art shows through that even pure white keeps text above 4.5:1 (see `--check`).
    static func titleTop(in size: CGSize) -> CGFloat { size.height - 360 }

    var body: some View {
        let height = Self.height(in: size)
        let title = min(Self.titleTop(in: size) / height, 0.8)
        content
            .frame(width: size.width, height: height)
            .clipped()
            .overlay(alignment: .top) {
                LinearGradient(colors: [Theme.ground.opacity(0.45), .clear], startPoint: .top, endPoint: .bottom).frame(height: 64)
            }
            .mask {
                LinearGradient(stops: [
                    .init(color: .black, location: 0),
                    .init(color: .black, location: title * 0.5),
                    .init(color: .black.opacity(0.74), location: title * 0.78),
                    .init(color: .black.opacity(0.3), location: title),
                    .init(color: .black.opacity(0.13), location: title + (1 - title) * 0.45),
                    .init(color: .clear, location: 1),
                ], startPoint: .top, endPoint: .bottom)
            }
    }
}

struct GameDetails: View {
    let game: GameInfo
    var offer: StoreOffer?
    let activity: Activity?
    let steamRunning: Bool
    let hasProblem: Bool
    let actions: LibraryActions

    private var action: PrimaryAction { PrimaryAction(game: game, activity: activity, offer: offer) }

    var body: some View {
        HStack(alignment: .bottom, spacing: 48) {
            VStack(alignment: .leading, spacing: 0) {
                title
                facts.padding(.top, 10)
                buttons.padding(.top, 24)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if !game.advice.isEmpty || warnsAboutAntiCheat {
                VStack(alignment: .leading, spacing: 12) {
                    if !game.advice.isEmpty {
                        Text(game.advice)
                            .font(.system(size: 14))
                            .foregroundStyle(Theme.text)
                            .lineSpacing(4)
                            .lineLimit(5)
                            .textSelection(.enabled)
                    }
                    if warnsAboutAntiCheat {
                        Text(antiCheatText)
                            .font(.system(size: 12.5))
                            .foregroundStyle(Theme.secondary)
                            .lineSpacing(3)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: 310, alignment: .leading)
            }
        }
        .padding(.horizontal, Theme.margin)
    }

    /// Long names step down in size, so the title never climbs into the bright part of the art.
    private var title: some View {
        ViewThatFits(in: .horizontal) {
            Text(game.title).font(Theme.display(44)).lineLimit(1)
            Text(game.title).font(Theme.display(33)).lineLimit(1)
            Text(game.title).font(Theme.display(24)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(Theme.text)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    /// A game that can't start here carries no risk to an account.
    private var warnsAboutAntiCheat: Bool { !game.antiCheat.isEmpty && game.rating != .blocked }

    private var antiCheatText: String {
        let names = game.antiCheat.formatted(.list(type: .and))
        return game.antiCheat.contains("VAC")
            ? "Uses \(names) anti-cheat. Valve doesn't officially support online play through Wine, so it carries some risk to your account."
            : "Uses \(names) anti-cheat. Online play through Wine isn't officially supported and carries some risk to your account."
    }

    private var facts: some View {
        HStack(spacing: 18) {
            Text(game.rating.words)
                .fontWeight(.semibold)
                .foregroundStyle(game.rating == .blocked ? Theme.warning : Theme.text)
            if let note = action.note {
                Text(note).monospacedDigit()
            } else {
                if let size = game.sizeText { Text(size) }
                if let played = game.lastPlayedText() { Text(played) }
            }
        }
        .font(.system(size: 14))
        .foregroundStyle(Theme.secondary)
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }

    /// Stop ends a start that hangs. A game that runs has its own button, which leaves Steam open.
    private var showsStop: Bool { activity != nil || hasProblem && steamRunning }

    private var buttons: some View {
        HStack(spacing: 10) {
            primary
            if game.status == .running {
                Button("Stop Game", action: actions.stopGame)
                    .buttonStyle(QuietButtonStyle())
                    .help("Close this game and leave Steam open")
            } else if showsStop {
                Button("Stop", action: actions.stop)
                    .buttonStyle(QuietButtonStyle())
                    .help("Stop Windows Steam and its games")
            }
        }
        .fixedSize()
    }

    @ViewBuilder private var primary: some View {
        if action.isEnabled {
            if game.rating == .blocked {
                Button(action.label, action: actions.primary).buttonStyle(QuietButtonStyle())
            } else {
                Button(action.label, action: actions.primary)
                    .buttonStyle(EmberButtonStyle())
                    .keyboardShortcut(.defaultAction)
            }
        } else {
            BusyLabel(text: action.label, fraction: action.fraction, isLive: game.status == .running, isWaiting: action.isWorking)
        }
    }
}

/// Takes the main button's place while there is nothing to press.
private struct BusyLabel: View {
    let text: String
    let fraction: Double?
    let isLive: Bool
    let isWaiting: Bool

    var body: some View {
        HStack(spacing: 9) {
            if isWaiting { ProgressView().controlSize(.small) }
            if isLive { Circle().fill(Theme.ember).frame(width: 8, height: 8) }
            Text(text).font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.text)
        }
        .padding(.horizontal, 24)
        .frame(minWidth: 148, minHeight: 46)
        .background {
            GeometryReader { proxy in
                Theme.ember.opacity(0.16)
                if let fraction {
                    Theme.ember.opacity(0.38).frame(width: proxy.size.width * min(max(fraction, 0), 1))
                }
            }
        }
        .clipShape(.rect(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.ember.opacity(0.55)) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
        .accessibilityValue(fraction.map { "\(Int($0 * 100)) percent" } ?? "")
    }
}

private struct EmptyDetails: View {
    let steamRunning: Bool
    let isOpeningSteam: Bool
    let openSteam: () -> Void
    let find: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("No games yet")
                .font(Theme.display(44))
                .foregroundStyle(Theme.text)
                .accessibilityAddTraits(.isHeader)
            Text("Sign in to Steam once. After that you find and start your games here.")
                .font(.system(size: 15))
                .foregroundStyle(Theme.secondary)
                .padding(.top, 10)
            HStack(spacing: 10) {
                Button(isOpeningSteam ? "Opening Steam" : steamRunning ? "Show Steam" : "Open Steam", action: openSteam)
                    .buttonStyle(EmberButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .disabled(isOpeningSteam)
                Button("Find a Game", action: find).buttonStyle(QuietButtonStyle())
            }
            .padding(.top, 24)
        }
        .padding(.horizontal, Theme.margin)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Every game in one row. Left and right arrows move through it.
struct Shelf: View {
    let games: [GameInfo]
    let selectedID: Int?
    let actions: LibraryActions
    @FocusState private var isFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(games) { game in
                        ShelfItem(game: game, isSelected: game.appID == selectedID, showsFocus: isFocused) { actions.select(game.appID) }
                            .id(game.appID)
                    }
                    Button(action: actions.find) {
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
                if direction == .left { actions.move(-1) }
                if direction == .right { actions.move(1) }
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
        .accessibilityLabel("\(game.title), \(game.statusWords), \(game.rating.words)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder private var badge: some View {
        switch game.status {
        case .installing(let fraction):
            ProgressTrack(fraction: fraction ?? 0.05)
                .padding(8)
                .background(LinearGradient(colors: [.clear, Theme.ground.opacity(0.9)], startPoint: .top, endPoint: .bottom))
        case .running:
            Text("Running")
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
