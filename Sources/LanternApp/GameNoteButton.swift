import LanternCore
import SwiftUI

/// Opens a game's note. Only a click does that.
struct GameNoteButton: View {
    let note: GameNote
    let gameTitle: String
    @State private var isOpen = false

    var body: some View {
        Button { isOpen.toggle() } label: {
            Image(systemName: "info.circle")
                .font(.system(size: 18))
                .foregroundStyle(Theme.secondary)
                .frame(width: 36, height: 46)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help("About playing \(gameTitle) here")
        .accessibilityLabel("About playing \(gameTitle) here")
        .popover(isPresented: $isOpen, arrowEdge: .bottom) {
            GameNoteView(note: note).preferredColorScheme(.dark)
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
