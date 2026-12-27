import SwiftUI

/// The lantern from the app icon. Its light follows setup: a small flame at first, full once Steam is in.
struct LanternMark: View {
    /// 0 is unlit, 1 is full.
    let light: Double

    var body: some View {
        Canvas { context, size in draw(in: &context, size: size) }
            .accessibilityHidden(true)
    }

    // Coordinates match the 1024-point icon, centred on x and starting at the top of the handle.
    private func draw(in context: inout GraphicsContext, size: CGSize) {
        let light = min(max(light, 0), 1)
        let unit = min(size.width / 680, size.height / 760)
        let origin = CGPoint(x: size.width / 2, y: (size.height - 644 * unit) / 2)
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: origin.x + x * unit, y: origin.y + y * unit) }
        func bar(_ halfWidth: CGFloat, _ y: CGFloat, _ height: CGFloat, _ radius: CGFloat) -> Path {
            Path(roundedRect: CGRect(origin: p(-halfWidth, y), size: CGSize(width: halfWidth * 2 * unit, height: height * unit)), cornerRadius: radius * unit)
        }
        let edge = Color(hex: 0x2B211B), middle = Color(hex: 0x6B5445)
        func metal(_ halfWidth: CGFloat) -> GraphicsContext.Shading {
            .linearGradient(Gradient(colors: [edge, middle, edge]), startPoint: p(-halfWidth, 0), endPoint: p(halfWidth, 0))
        }

        // Light pooling on whatever it stands on.
        var pool = context
        pool.translateBy(x: p(0, 640).x, y: p(0, 640).y)
        pool.scaleBy(x: 1, y: 0.16)
        let reach = 330 * unit
        pool.fill(Path(ellipseIn: CGRect(x: -reach, y: -reach, width: reach * 2, height: reach * 2)),
                  with: .radialGradient(Gradient(colors: [Color(hex: 0xF39A4B, opacity: 0.55 * light), Color(hex: 0xF39A4B, opacity: 0.14 * light), .clear]),
                                        center: .zero, startRadius: 0, endRadius: reach))

        var handle = Path()
        handle.move(to: p(-100, 142))
        handle.addCurve(to: p(0, 18), control1: p(-98, 62), control2: p(-56, 18))
        handle.addCurve(to: p(100, 142), control1: p(56, 18), control2: p(98, 62))
        context.stroke(handle, with: metal(118), style: StrokeStyle(lineWidth: 32 * unit))

        var glass = Path()
        glass.move(to: p(-152, 248))
        glass.addCurve(to: p(-124, 540), control1: p(-184, 350), control2: p(-176, 450))
        glass.addLine(to: p(124, 540))
        glass.addCurve(to: p(152, 248), control1: p(176, 450), control2: p(184, 350))
        glass.closeSubpath()
        context.fill(glass, with: .color(Color(hex: 0x1D130B)))
        context.fill(glass, with: .radialGradient(
            Gradient(stops: [
                .init(color: Color(hex: 0xFFE3A6, opacity: 0.3 + 0.7 * light), location: 0),
                .init(color: Color(hex: 0xFFB04F, opacity: 0.2 + 0.8 * light), location: 0.3),
                .init(color: Color(hex: 0xEB7420, opacity: 0.1 + 0.85 * light), location: 0.62),
                .init(color: Color(hex: 0x9C3A12, opacity: 0.1 + 0.8 * light), location: 1),
            ]), center: p(0, 420), startRadius: 0, endRadius: 225 * unit))

        // The flame grows from its base.
        let grow = 0.55 + 0.45 * light
        func f(_ x: CGFloat, _ y: CGFloat) -> CGPoint { p(x * grow, 494 + (y - 494) * grow) }
        var flame = Path()
        flame.move(to: f(16, 286))
        flame.addCurve(to: f(68, 424), control1: f(26, 346), control2: f(68, 368))
        flame.addCurve(to: f(0, 494), control1: f(68, 466), control2: f(38, 494))
        flame.addCurve(to: f(-68, 424), control1: f(-38, 494), control2: f(-68, 466))
        flame.addCurve(to: f(16, 286), control1: f(-68, 364), control2: f(4, 362))
        context.fill(flame, with: .radialGradient(Gradient(colors: [Color(hex: 0xFFD684), Color(hex: 0xFFF4D6)]),
                                                  center: f(0, 450), startRadius: 0, endRadius: 80 * unit * grow))

        for side in [-1.0, 1.0] {
            var rib = Path()
            rib.move(to: p(104 * side, 248))
            rib.addCurve(to: p(92 * side, 540), control1: p(126 * side, 350), control2: p(126 * side, 446))
            context.stroke(rib, with: .color(Color(hex: 0x3A2113)), lineWidth: 16 * unit)
        }

        var cap = Path()
        cap.move(to: p(-84, 98))
        cap.addQuadCurve(to: p(84, 98), control: p(0, 72))
        cap.addCurve(to: p(198, 190), control1: p(116, 150), control2: p(150, 170))
        cap.addQuadCurve(to: p(184, 210), control: p(202, 210))
        cap.addLine(to: p(-184, 210))
        cap.addQuadCurve(to: p(-198, 190), control: p(-202, 210))
        cap.addCurve(to: p(-84, 98), control1: p(-150, 170), control2: p(-116, 150))
        context.fill(cap, with: metal(200))
        // Lamplight reaching the underside of the cap.
        context.fill(cap, with: .linearGradient(Gradient(colors: [.clear, Color(hex: 0xF39A4B, opacity: 0.45 * light)]),
                                                startPoint: p(0, 120), endPoint: p(0, 210)))

        context.fill(bar(146, 208, 12, 0), with: .color(Color(hex: 0x24150C)))
        context.fill(bar(166, 218, 34, 16), with: metal(166))
        context.fill(bar(138, 246, 5, 2.5), with: .color(Color(hex: 0xFFC27A, opacity: 0.1 + 0.7 * light)))
        var base = Path()
        base.move(to: p(-110, 574))
        base.addLine(to: p(110, 574))
        base.addLine(to: p(142, 628))
        base.addQuadCurve(to: p(130, 644), control: p(146, 644))
        base.addLine(to: p(-130, 644))
        base.addQuadCurve(to: p(-142, 628), control: p(-146, 644))
        base.closeSubpath()
        context.fill(base, with: .linearGradient(Gradient(colors: [Color(hex: 0x1C1512), Color(hex: 0x4A392F), Color(hex: 0x1C1512)]),
                                                 startPoint: p(-142, 0), endPoint: p(142, 0)))
        context.fill(bar(149, 538, 42, 20), with: metal(149))
        context.fill(bar(116, 539, 5, 2.5), with: .color(Color(hex: 0xFFC27A, opacity: 0.1 + 0.7 * light)))
    }
}

/// The night around the lantern, and the light it throws.
struct LanternLight: View {
    let light: Double
    let center: UnitPoint

    var body: some View {
        GeometryReader { proxy in
            let reach = max(proxy.size.width, proxy.size.height)
            ZStack {
                Theme.ground
                RadialGradient(stops: [
                    .init(color: Color(hex: 0xF7A04E, opacity: 0.85 * light), location: 0),
                    .init(color: Color(hex: 0xE0803A, opacity: 0.5 * light), location: 0.14),
                    .init(color: Color(hex: 0xC2642A, opacity: 0.22 * light), location: 0.3),
                    .init(color: Color(hex: 0x7A3A1A, opacity: 0.1 * light), location: 0.6),
                    .init(color: .clear, location: 1),
                ], center: center, startRadius: 0, endRadius: reach * 0.72)
            }
        }
        .accessibilityHidden(true)
    }
}
