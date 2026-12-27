import LanternCore
import SwiftUI

/// Opens a game's note. The first time, the note opens by itself.
struct GameNoteButton: View {
    let note: GameNote
    let game: GameInfo
    @Bindable var model: LanternModel
    @Environment(\.controlActiveState) private var windowState

    /// Only in the window the player looks at: not behind Settings or another app.
    private var isDue: Bool { model.isNoteDue && windowState == .key }

    var body: some View {
        Button { model.openNote = model.openNote == game.appID ? nil : game.appID } label: {
            Image(systemName: "info.circle")
                .font(.system(size: 18))
                .foregroundStyle(Theme.secondary)
                .frame(width: 36, height: 46)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help("About playing \(game.title) here")
        .accessibilityLabel("About playing \(game.title) here")
        .popover(isPresented: Binding(get: { model.openNote == game.appID }, set: { if !$0, model.openNote == game.appID { model.openNote = nil } }), arrowEdge: .bottom) {
            GameNoteView(note: note).preferredColorScheme(.dark)
                .onAppear { model.noteAppeared(appID: game.appID) }
        }
        .task(id: isDue) {
            // A second for the screen to settle, and for a sheet or the bell to finish closing.
            guard isDue, (try? await Task.sleep(for: .seconds(1))) != nil else { return }
            model.openNoteByItself()
        }
    }
}

struct GameNoteView: View {
    let note: GameNote

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(note.title).fontWeight(.semibold).accessibilityAddTraits(.isHeader)
            ForEach(note.paragraphs, id: \.self) { Text($0).lineSpacing(2).textSelection(.enabled) }
            if let link = note.link { Link(note.linkTitle, destination: link).foregroundStyle(Theme.ember) }
        }
        .font(.system(size: 13))
        .foregroundStyle(Theme.text)
        .fixedSize(horizontal: false, vertical: true)
        .padding(16)
        .frame(width: 340, alignment: .leading)
        .background(Theme.raised)
    }
}
