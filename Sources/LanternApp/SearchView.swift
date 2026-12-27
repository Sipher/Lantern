import LanternCore
import SwiftUI

/// What the search shows: the player's own games first, then Steam's store.
struct SearchResults: Equatable {
    struct Item: Identifiable, Equatable {
        let game: CatalogGame
        /// Nil for a game that isn't on this Mac.
        let installed: GameInfo?
        var id: Int { game.appID }
        var isDownloaded: Bool { installed.map { $0.status != .notInstalled } ?? false }

        var caption: String {
            if let installed, isDownloaded { return installed.statusWords.capitalizedFirst }
            if !game.isOwned, let price = game.price { return price }
            return game.rating == .unknown ? (game.isOwned ? "In your library" : "On Steam") : game.rating.words
        }
    }
    var mine: [Item] = []
    var store: [Item] = []
    var first: Item? { mine.first ?? store.first }

    /// Downloaded games lead, then the best match by name. `titles` keeps its work from one call to the next.
    static func make(words: String, owned: [CatalogGame], installed: [GameInfo], store: [CatalogGame], titles: inout SearchTitles) -> SearchResults {
        let words = words.trimmingCharacters(in: .whitespaces)
        let here = Dictionary(installed.map { ($0.appID, $0) }, uniquingKeysWith: { a, _ in a })
        var mine = owned
        let known = Set(owned.map(\.appID))
        for game in installed where game.status != .notInstalled && !known.contains(game.appID) { mine.append(CatalogGame(game)) }
        let asked = SearchTitle(words)
        if !words.isEmpty { mine = mine.filter { titles[$0.title].matches(asked) } }
        let ranked: [(item: Item, rank: Int)] = mine.map { game in
            let item = Item(game: game, installed: here[game.appID])
            let leads = words.isEmpty || titles[game.title].plain.hasPrefix(asked.plain)
            return (item, (item.isDownloaded ? 0 : 2) + (leads ? 0 : 1))
        }
        let items = ranked.sorted { a, b in
            if a.rank != b.rank { return a.rank < b.rank }
            return a.item.game.title.localizedStandardCompare(b.item.game.title) == .orderedAscending
        }.map(\.item)
        let shown = Set(items.map(\.id)), ownedIDs = Set(mine.map(\.appID)).union(known)
        return SearchResults(mine: items, store: words.isEmpty ? [] : store.filter { !shown.contains($0.appID) && !ownedIDs.contains($0.appID) }
            .map { Item(game: $0, installed: here[$0.appID]) })
    }

}

/// A text without case, accents and punctuation.
struct SearchTitle {
    let plain: String
    private let joined: String

    init(_ text: String) {
        plain = String(text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .map { $0.isLetter || $0.isNumber ? $0 : " " }).split(separator: " ").joined(separator: " ")
        joined = plain.replacingOccurrences(of: " ", with: "")
    }

    /// Every word must appear, with punctuation ignored: "eye divine" finds "E.Y.E: Divine Cybermancy".
    func matches(_ words: SearchTitle) -> Bool {
        words.plain.split(separator: " ").allSatisfy { plain.contains($0) || joined.contains($0) }
    }
}

/// Folding a title is the slow part of a search, so each is done once and not once per letter typed.
struct SearchTitles {
    private var known: [String: SearchTitle] = [:]
    subscript(title: String) -> SearchTitle {
        mutating get {
            if let hit = known[title] { return hit }
            let made = SearchTitle(title)
            known[title] = made
            return made
        }
    }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

extension CatalogGame {
    init(_ game: GameInfo) {
        self.init(appID: game.appID, title: game.title, isOwned: true, rating: game.rating, advice: game.advice, antiCheat: game.antiCheat, capsuleURL: game.capsuleURL)
    }
}

enum StoreSearch: Equatable { case idle, searching, done, failed(String) }

struct SearchField: View {
    @Binding var text: String
    @Binding var isOpen: Bool
    let submit: () -> Void
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.secondary)
            TextField("Find a game", text: $text, prompt: Text("Find a game").foregroundStyle(Theme.secondary))
                .textFieldStyle(.plain)
                .font(.system(size: 14))
                .foregroundStyle(Theme.text)
                .focused($isFocused)
                .onSubmit(submit)
                .onExitCommand { isOpen = false }
            if isOpen {
                Button { isOpen = false } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 13)).foregroundStyle(Theme.secondary).frame(width: 22, height: 22).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help("Close search")
                .accessibilityLabel("Close search")
            }
        }
        .padding(.leading, 11)
        .padding(.trailing, 6)
        .frame(width: 300, height: 32)
        .background(Theme.raised.opacity(0.94), in: .rect(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(isFocused ? Theme.ember : Theme.hairline, lineWidth: isFocused ? 1.5 : 1) }
        .contentShape(.rect)
        .onTapGesture { isFocused = true }
        .onChange(of: isFocused) { _, focused in if focused { isOpen = true } }
        .onChange(of: isOpen) { _, open in isFocused = open }
    }
}

struct SearchView: View {
    let words: String
    let results: SearchResults
    let store: StoreSearch
    let isLibraryLoaded: Bool
    let open: (SearchResults.Item) -> Void

    private let columns = [GridItem(.adaptive(minimum: 132, maximum: 160), spacing: 20, alignment: .top)]

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, alignment: .leading, spacing: 24) {
                if !results.mine.isEmpty {
                    Section { cards(results.mine) } header: { header(words.isEmpty ? "Your library" : "Your games", count: results.mine.count) }
                }
                if !words.isEmpty {
                    if !results.store.isEmpty {
                        Section { cards(results.store) } header: { header("On Steam", count: nil) }
                    } else if store != .idle {
                        Section {} header: { storeState }
                    }
                }
            }
            .padding(.horizontal, Theme.margin)
            .padding(.top, 6)
            .padding(.bottom, 36)
            if words.isEmpty, results.mine.isEmpty { emptyLibrary }
        }
        .scrollIndicators(.automatic)
    }

    private func cards(_ items: [SearchResults.Item]) -> some View {
        ForEach(items) { item in SearchCard(item: item) { open(item) } }
    }

    private func header(_ title: String, count: Int?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(title).font(Theme.display(20)).foregroundStyle(Theme.text).accessibilityAddTraits(.isHeader)
            if let count { Text(count.formatted()).font(.system(size: 14)).monospacedDigit().foregroundStyle(Theme.secondary) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 10)
    }

    @ViewBuilder private var storeState: some View {
        VStack(alignment: .leading, spacing: 10) {
            header("On Steam", count: nil)
            switch store {
            case .searching: HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Searching Steam") }
            case .failed(let why): Text(why)
            default: Text(results.mine.isEmpty ? "No game found for “\(words)”. Check the spelling, or try fewer words." : "Nothing else on Steam with that name.")
            }
        }
        .font(.system(size: 14))
        .foregroundStyle(Theme.secondary)
    }

    private var emptyLibrary: some View {
        Text(isLibraryLoaded ? "Type a name to search Steam. Games on your account show up here after you sign in to Steam." : "Reading your library")
            .font(.system(size: 14))
            .foregroundStyle(Theme.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Theme.margin)
    }
}

private struct SearchCard: View {
    let item: SearchResults.Item
    let open: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 0) {
                ArtImage(url: item.game.capsuleURL, maxPixel: 360) { art in
                    Image(decorative: art.image, scale: 1).resizable().aspectRatio(contentMode: .fill)
                } fallback: {
                    FallbackArt(title: item.game.title, seed: item.game.appID, shape: .capsule)
                }
                .aspectRatio(2 / 3, contentMode: .fit)
                .saturation(item.game.rating == .blocked ? 0.35 : 1)
                .clipShape(.rect(cornerRadius: 8))
                .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(isHovering ? Theme.ember : Theme.hairline, lineWidth: isHovering ? 2 : 1) }
                Text(item.game.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.text)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .padding(.top, 9)
                HStack(spacing: 5) {
                    if item.isDownloaded { Circle().fill(Theme.ember).frame(width: 6, height: 6) }
                    Text(item.caption).lineLimit(1)
                }
                .font(.system(size: 12))
                .foregroundStyle(item.game.rating == .blocked && !item.isDownloaded ? Theme.warning : Theme.secondary)
                .padding(.top, 3)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(item.game.title)
        .accessibilityLabel("\(item.game.title), \(item.caption)")
    }
}
