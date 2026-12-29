import AppKit
import SwiftUI

/// The small buttons along the top, readable over any art.
struct BarButtonStyle: ButtonStyle {
    var isSquare = false
    /// Colours the text, the outline and a still glow, for the one button that should be noticed.
    var accent: Color?
    @State private var isHovering = false
    @Environment(\.isEnabled) private var isEnabled
    private let shape = RoundedRectangle(cornerRadius: 8)

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(accent ?? (isEnabled ? Theme.text : Theme.secondary.opacity(0.7)))
            .padding(.horizontal, isSquare ? 0 : 12)
            .frame(minWidth: 32, minHeight: 32)
            .background(isHovering && isEnabled ? Color(hex: configuration.isPressed ? 0x4A443D : 0x3A342E) : Theme.raised.opacity(0.94), in: shape)
            .overlay { shape.strokeBorder(accent ?? Theme.hairline, lineWidth: accent == nil ? 1 : 1.5) }
            .background {
                if let accent { shape.fill(accent).shadow(color: accent.opacity(0.9), radius: 9).shadow(color: accent.opacity(0.5), radius: 4) }
            }
            .contentShape(.rect)
            .fixedSize()
            .onHover { isHovering = $0 }
    }
}

/// An icon and words for `BarButtonStyle`. Everything is placed by what is drawn, not by the empty space fonts and symbols keep
/// around it, so left and right look the same and the icon sits on the middle of the capitals.
struct BarLabel: View {
    enum Icon { case symbol(String), steam, spinner }
    let title: String
    let icon: Icon

    /// As tall as the capitals beside it, and a hair more because round shapes look smaller.
    private static let iconSize: CGFloat = 10
    private static let font = NSFont.systemFont(ofSize: 13, weight: .medium)

    init(_ title: String, _ icon: Icon) { self.title = title; self.icon = icon }

    var body: some View {
        let ink = Self.sideSpace(of: title)
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            image
                .accessibilityHidden(true)
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + Self.font.capHeight / 2 }
            Text(title)
                .padding(.leading, -ink.left)
                .padding(.trailing, -ink.right)
        }
        .offset(y: -0.5)   // a line of text keeps more room above the capitals than below
    }

    @ViewBuilder private var image: some View {
        switch icon {
        case let .symbol(name): Image(systemName: name).font(.system(size: Self.iconSize, weight: .medium)).frame(width: Self.width(of: name), height: Self.iconSize)
        case .steam: SteamMark().frame(width: Self.iconSize, height: Self.iconSize)
        case .spinner: ProgressView().controlSize(.mini).frame(width: Self.iconSize, height: Self.iconSize)
        }
    }

    /// How wide the drawing in a symbol is. The rest of its image is empty, the same on both sides.
    private static func width(of symbol: String) -> CGFloat { symbol == "lock.fill" ? 7 : iconSize }

    /// The empty space a font keeps before the first letter and after the last.
    private static func sideSpace(of title: String) -> (left: CGFloat, right: CGFloat) {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: title, attributes: [.font: font]))
        let ink = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        return (ink.minX, CTLineGetTypographicBounds(line, nil, nil, nil) - ink.maxX)
    }
}

/// Steam's mark in one colour. A trademark of Valve: only for the button that opens Steam.
struct SteamMark: Shape {
    func path(in rect: CGRect) -> Path {
        // Measured on a disc of radius 232 around 0, 0.
        func disc(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat) -> Path { Path(ellipseIn: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)) }
        func area(_ points: [(CGFloat, CGFloat)]) -> Path { var p = Path(); p.addLines(points.map { CGPoint(x: $0.0, y: $0.1) }); p.closeSubpath(); return p }
        let rod = area([(-300, -46.5), (-57, 54.2), (-84, 119.8), (-300, 30.3)])
        let link = area([(-11, -61), (-67, 22), (-5, 83), (75, 28)])
        let mark = disc(0, 0, 232)
            .subtracting(disc(77, -60, 88).union(disc(-70.5, 87, 66)).union(link).union(rod))
            .union(disc(77, -60, 59).subtracting(disc(77, -60, 44)))
            .union(disc(-70.5, 87, 50).subtracting(disc(-70.5, 87, 35.5).union(rod)))
        let scale = min(rect.width, rect.height) / 464
        return mark.applying(CGAffineTransform(translationX: rect.midX, y: rect.midY).scaledBy(x: scale, y: scale))
    }
}
