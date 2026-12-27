import LanternCore
import SwiftUI

/// Night ground, lamp-lit text, one ember.
enum Theme {
    static let ground = Color(hex: 0x12100D)
    static let raised = Color(hex: 0x211C17)
    static let text = Color(hex: 0xF6EEE3)
    static let secondary = Color(hex: 0xC9BDAD)
    static let ember = Color(hex: 0xF39A4B)
    static let onEmber = Color(hex: 0x1C0F04)
    static let warning = Color(hex: 0xFF9C86)
    static let badge = Color(hex: 0xD92D20)
    static let hairline = Color(hex: 0xF6EEE3, opacity: 0.14)
    static let margin: CGFloat = 36

    static func display(_ size: CGFloat) -> Font { .system(size: size, weight: .bold).width(.expanded) }
}

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB, red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255, opacity: opacity)
    }
}

/// The ember button: at most one on screen.
struct EmberButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(Theme.onEmber)
            .padding(.horizontal, 30)
            .frame(minWidth: 148, minHeight: 46)
            .background(Theme.ember, in: .rect(cornerRadius: 10))
            .brightness(configuration.isPressed ? -0.08 : 0)
            .contentShape(.rect(cornerRadius: 10))
    }
}

struct QuietButtonStyle: ButtonStyle {
    var isCompact = false
    @State private var isHovering = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: isCompact ? 13 : 15, weight: .medium))
            .foregroundStyle(Theme.text)
            .padding(.horizontal, isCompact ? 12 : 18)
            .frame(minHeight: isCompact ? 30 : 46)
            .background(Theme.text.opacity(configuration.isPressed ? 0.2 : isHovering ? 0.16 : 0.1), in: .rect(cornerRadius: isCompact ? 7 : 10))
            .contentShape(.rect(cornerRadius: isCompact ? 7 : 10))
            .onHover { isHovering = $0 }
    }
}

/// The small buttons along the top, readable over any art.
struct BarButtonStyle: ButtonStyle {
    var isSquare = false
    @State private var isHovering = false
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .labelStyle(.titleAndIcon)
            .foregroundStyle(isEnabled ? Theme.text : Theme.secondary.opacity(0.7))
            .padding(.horizontal, isSquare ? 0 : 13)
            .frame(minWidth: 32, minHeight: 32)
            .background(isHovering && isEnabled ? Color(hex: configuration.isPressed ? 0x4A443D : 0x3A342E) : Theme.raised.opacity(0.94), in: .rect(cornerRadius: 8))
            .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.hairline) }
            .contentShape(.rect)
            .fixedSize()
            .onHover { isHovering = $0 }
    }
}

struct ProgressTrack: View {
    let fraction: Double
    var body: some View {
        GeometryReader { proxy in
            Capsule().fill(Theme.text.opacity(0.14))
            Capsule().fill(Theme.ember)
                .frame(width: max(4, proxy.size.width * min(max(fraction, 0), 1)))
        }
        .frame(height: 4)
        .accessibilityHidden(true)
    }
}

/// An inline message. Never a modal, never on its own timer.
struct NoticeView: View {
    enum Tone { case problem, info }
    let tone: Tone
    let message: String
    var dismiss: (() -> Void)?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 11) {
            Image(systemName: tone == .problem ? "exclamationmark.triangle.fill" : "info.circle")
                .foregroundStyle(tone == .problem ? Theme.warning : Theme.secondary)
                .accessibilityLabel(tone == .problem ? "Problem" : "Note")
            Text(message)
                .foregroundStyle(Theme.text)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            if let dismiss {
                Button(action: dismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Theme.secondary)
                        .frame(width: 24, height: 24)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss")
                .help("Dismiss")
            }
        }
        .font(.system(size: 13))
        .padding(.leading, 14)
        .padding(.trailing, dismiss == nil ? 16 : 8)
        .padding(.vertical, 10)
        .background(Theme.raised.opacity(0.96), in: .rect(cornerRadius: 9))
        .frame(maxWidth: 520, alignment: .leading)
        .accessibilityElement(children: .contain)
    }
}

extension GameInfo.Rating {
    var words: String {
        switch self {
        case .great: "Runs great"
        case .good: "Runs well"
        case .rough: "May not run well"
        case .blocked: "Doesn't run on a Mac"
        case .unknown: "Not tested yet"
        }
    }
}

extension GameInfo {
    var sizeText: String? { sizeOnDisk.map { $0.formatted(.byteCount(style: .file)) } }

    func lastPlayedText(now: Date = .now) -> String? {
        guard let lastPlayed else { return nil }
        let calendar = Calendar.current
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: lastPlayed), to: calendar.startOfDay(for: now)).day ?? 0
        return switch days {
        case ...0: "Played today"
        case 1: "Played yesterday"
        case 2...30: "Played \(days) days ago"
        default: "Played \(lastPlayed.formatted(.dateTime.day().month(.wide).year()))"
        }
    }

    var statusWords: String {
        switch status {
        case .notInstalled: "not installed"
        case .installing: "downloading"
        case .updateNeeded: "update available"
        case .ready: "ready to play"
        case .running: "running"
        }
    }
}
