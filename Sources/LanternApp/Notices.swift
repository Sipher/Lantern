import SwiftUI

/// Something worth knowing that must not get in the way. It waits behind the bell.
struct Notice: Identifiable, Equatable {
    enum Kind: String { case problem, steamNew = "steam-new", macSteam = "mac-steam" }
    let kind: Kind
    let text: String
    /// Comes with a button that restarts Steam.
    var offersRestart = false
    /// A new problem counts as unread even when an older one was read.
    var id: String { kind == .problem ? "problem \(text)" : kind.rawValue }
    /// Problems answer something the player just did, so they can be cleared but never silenced for good.
    var canSilence: Bool { kind != .problem }
    /// Opens the bell by itself, once: the player is waiting for this answer.
    var isUrgent: Bool { kind != .macSteam }
}

struct BellButton: View {
    let notices: [Notice]
    let unread: Int
    @Binding var isOpen: Bool
    let dismiss: (Notice) -> Void
    let silence: (Notice) -> Void
    let restart: () -> Void

    var body: some View {
        Button { isOpen.toggle() } label: { Image(systemName: "bell.fill") }
            .buttonStyle(BarButtonStyle(isSquare: true))
            .overlay(alignment: .topTrailing) {
                if unread > 0 {
                    Text(unread.formatted())
                        .font(.system(size: 10.5, weight: .bold)).monospacedDigit()
                        .foregroundStyle(.white)
                        .padding(.horizontal, 4)
                        .frame(minWidth: 17, minHeight: 17)
                        .background(Theme.badge, in: .capsule)
                        .offset(x: 6, y: -6)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .help("Messages")
            .accessibilityLabel(unread == 0 ? "Messages" : "Messages, \(unread) new")
            .popover(isPresented: $isOpen, arrowEdge: .bottom) {
                NoticeList(notices: notices, dismiss: dismiss, silence: silence, restart: restart).preferredColorScheme(.dark)
            }
    }
}

struct NoticeList: View {
    let notices: [Notice]
    let dismiss: (Notice) -> Void
    let silence: (Notice) -> Void
    let restart: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if notices.isEmpty {
                Text("No messages").foregroundStyle(Theme.secondary).padding(18)
            }
            ForEach(notices) { notice in
                if notice != notices.first { Theme.hairline.frame(height: 1) }
                HStack(alignment: .firstTextBaseline, spacing: 11) {
                    Image(systemName: notice.kind == .problem ? "exclamationmark.triangle.fill" : "info.circle")
                        .foregroundStyle(notice.kind == .problem ? Theme.warning : Theme.secondary)
                        .accessibilityLabel(notice.kind == .problem ? "Problem" : "Note")
                    VStack(alignment: .leading, spacing: 9) {
                        Text(notice.text).foregroundStyle(Theme.text).lineSpacing(2).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                        HStack(spacing: 8) {
                            if notice.offersRestart { Button("Restart Steam…", action: restart) }
                            Button(notice.canSilence ? "Never show again" : "Dismiss") { notice.canSilence ? silence(notice) : dismiss(notice) }
                        }
                        .buttonStyle(QuietButtonStyle(isCompact: true))
                    }
                }
                .padding(16)
            }
        }
        .font(.system(size: 13))
        .frame(width: 340, alignment: .leading)
        .background(Theme.raised)
    }
}
