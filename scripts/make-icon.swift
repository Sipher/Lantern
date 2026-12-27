#!/usr/bin/env swift
// Draws Lantern's app icon offscreen with CoreGraphics (no window) and builds AppIcon.icns.
// Usage: swift scripts/make-icon.swift [output-dir]   (default: Resources)
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let space = CGColorSpace(name: CGColorSpace.sRGB)!
func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: space, components: [CGFloat((hex >> 16) & 255) / 255, CGFloat((hex >> 8) & 255) / 255,
                                            CGFloat(hex & 255) / 255, a])!
}
func gradient(_ stops: [(CGFloat, CGColor)]) -> CGGradient {
    CGGradient(colorsSpace: space, colors: stops.map(\.1) as CFArray, locations: stops.map(\.0))!
}

extension CGContext {
    func fill(_ path: CGPath, linear stops: [(CGFloat, CGColor)], from: CGPoint, to: CGPoint) {
        saveGState(); addPath(path); clip()
        drawLinearGradient(gradient(stops), start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        restoreGState()
    }
    func radial(_ stops: [(CGFloat, CGColor)], at c: CGPoint, radius: CGFloat, squash: CGFloat = 1) {
        saveGState(); translateBy(x: c.x, y: c.y); scaleBy(x: 1, y: squash)
        drawRadialGradient(gradient(stops), startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: radius, options: [])
        restoreGState()
    }
}

func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

/// The macOS icon tile: 824 pt inside a 1024 pt canvas, with continuous-curvature corners.
func tile() -> CGPath {
    let r = CGRect(x: 100, y: 100, width: 824, height: 824)
    let a: CGFloat = 250, b: CGFloat = 92   // corner extent and control-point inset
    let path = CGMutablePath()
    path.move(to: p(r.minX + a, r.minY))
    path.addLine(to: p(r.maxX - a, r.minY))
    path.addCurve(to: p(r.maxX, r.minY + a), control1: p(r.maxX - b, r.minY), control2: p(r.maxX, r.minY + b))
    path.addLine(to: p(r.maxX, r.maxY - a))
    path.addCurve(to: p(r.maxX - a, r.maxY), control1: p(r.maxX, r.maxY - b), control2: p(r.maxX - b, r.maxY))
    path.addLine(to: p(r.minX + a, r.maxY))
    path.addCurve(to: p(r.minX, r.maxY - a), control1: p(r.minX + b, r.maxY), control2: p(r.minX, r.maxY - b))
    path.addLine(to: p(r.minX, r.minY + a))
    path.addCurve(to: p(r.minX + a, r.minY), control1: p(r.minX, r.minY + b), control2: p(r.minX + b, r.minY))
    path.closeSubpath()
    return path
}

/// Coordinates are a 1024 pt canvas with y pointing up. `pixels` picks small-size optical tweaks.
func draw(_ g: CGContext, pixels: Int) {
    let small = pixels <= 64
    let flame = p(512, 430)

    // Soft drop shadow, then the night ground.
    g.saveGState()
    g.setShadow(offset: CGSize(width: 0, height: -12 * CGFloat(pixels) / 1024), blur: 28 * CGFloat(pixels) / 1024, color: rgb(0x000000, 0.38))
    g.addPath(tile()); g.setFillColor(rgb(0x14100E)); g.fillPath()
    g.restoreGState()

    g.saveGState(); g.addPath(tile()); g.clip()
    g.fill(tile(), linear: [(0, rgb(0x2A211C)), (1, rgb(0x0F0C0B))], from: p(512, 924), to: p(512, 100))
    // The one light source spilling into the night, and pooling on the ground.
    g.radial([(0, rgb(0xFF8A2A, 0.52)), (0.35, rgb(0xE8641C, 0.24)), (0.7, rgb(0xB0410F, 0.07)), (1, rgb(0xB0410F, 0))], at: flame, radius: 470)
    g.radial([(0, rgb(0xFF9838, 0.42)), (0.5, rgb(0xD8601A, 0.14)), (1, rgb(0xD8601A, 0))], at: p(512, 196), radius: 320, squash: 0.2)

    // Generous margins at large sizes; a little larger at tiny sizes so it survives 16 and 32 px.
    let scale: CGFloat = small ? 1.08 : 0.93
    g.saveGState()
    g.translateBy(x: 512, y: 512); g.scaleBy(x: scale, y: scale); g.translateBy(x: -512, y: -514)

    let metal: [(CGFloat, CGColor)] = small ? [(0, rgb(0xA58670)), (0.5, rgb(0xD0AE91)), (1, rgb(0x93766A))]
        : [(0, rgb(0x6E5647)), (0.5, rgb(0x9A7C66)), (1, rgb(0x5C473B))]
    func metalFill(_ path: CGPath) { g.fill(path, linear: metal, from: p(280, 0), to: p(744, 0)) }

    // Carry handle: one bold arch.
    let handle = CGMutablePath()
    handle.move(to: p(404, 712))
    handle.addCurve(to: p(512, 850), control1: p(404, 798), control2: p(446, 850))
    handle.addCurve(to: p(620, 712), control1: p(578, 850), control2: p(620, 798))
    metalFill(handle.copy(strokingWithWidth: small ? 52 : 38, lineCap: .round, lineJoin: .round, miterLimit: 4))

    // Roof.
    let roof = CGMutablePath()
    roof.move(to: p(300, 666))
    roof.addCurve(to: p(422, 764), control1: p(362, 690), control2: p(398, 724))
    roof.addQuadCurve(to: p(602, 764), control: p(512, 792))
    roof.addCurve(to: p(724, 666), control1: p(626, 724), control2: p(662, 690))
    roof.addQuadCurve(to: p(702, 644), control: p(732, 644))
    roof.addLine(to: p(322, 644))
    roof.addQuadCurve(to: p(300, 666), control: p(292, 644))
    roof.closeSubpath()
    metalFill(roof)
    g.fill(roof, linear: [(0, rgb(0x140C08, 0)), (1, rgb(0x140C08, 0.34))], from: p(512, 660), to: p(512, 790))
    g.setFillColor(rgb(0x2A1810)); g.fill(CGRect(x: 356, y: 620, width: 312, height: 26))

    // Glass: the ember.
    let glass = CGMutablePath()
    glass.move(to: p(356, 626))
    glass.addLine(to: p(668, 626))
    glass.addCurve(to: p(636, 278), control1: p(716, 510), control2: p(702, 378))
    glass.addLine(to: p(388, 278))
    glass.addCurve(to: p(356, 626), control1: p(322, 378), control2: p(308, 510))
    glass.closeSubpath()
    g.saveGState()
    g.setShadow(offset: .zero, blur: 90 * CGFloat(pixels) / 1024, color: rgb(0xFF8420, 0.85))
    g.addPath(glass); g.setFillColor(rgb(0xD9571A)); g.fillPath()
    g.restoreGState()
    g.saveGState(); g.addPath(glass); g.clip()
    g.radial([(0, rgb(0xFFF0B8)), (0.22, rgb(0xFFC95A)), (0.55, rgb(0xF9861F)), (0.82, rgb(0xD4521A)), (1, rgb(0x93300F))], at: flame, radius: 240)
    g.restoreGState()

    // Flame: a single teardrop.
    let drop = CGMutablePath()
    drop.move(to: p(530, 566))
    drop.addCurve(to: p(586, 418), control1: p(526, 510), control2: p(586, 486))
    drop.addCurve(to: p(510, 338), control1: p(586, 372), control2: p(554, 338))
    drop.addCurve(to: p(440, 414), control1: p(468, 338), control2: p(440, 372))
    drop.addCurve(to: p(530, 566), control1: p(440, 478), control2: p(528, 496))
    drop.closeSubpath()
    g.saveGState()
    g.setShadow(offset: .zero, blur: 46 * CGFloat(pixels) / 1024, color: rgb(0xFFF2C0, 0.95))
    g.addPath(drop); g.setFillColor(rgb(0xFFF6D2)); g.fillPath()
    g.restoreGState()
    g.fill(drop, linear: [(0, rgb(0xFFFDF0)), (1, rgb(0xFFE9A6))], from: p(512, 360), to: p(512, 560))
    if !small {
        g.saveGState(); g.addPath(drop); g.clip()
        g.radial([(0, rgb(0xFFC44E, 0.95)), (0.6, rgb(0xFFD36A, 0.45)), (1, rgb(0xFFD36A, 0))], at: p(512, 386), radius: 62, squash: 1.2)
        g.restoreGState()
    }

    // Two cage bars following the glass. Dropped at tiny sizes, where they only muddy the light.
    if pixels > 40 {
        for side in [CGFloat(-1), 1] {
            let bar = CGMutablePath()
            bar.move(to: p(512 + side * 100, 632))
            bar.addCurve(to: p(512 + side * 92, 272), control1: p(512 + side * 140, 510), control2: p(512 + side * 136, 378))
            g.addPath(bar); g.setStrokeColor(rgb(0x3A2318, 0.88)); g.setLineWidth(small ? 26 : 18); g.strokePath()
        }
    }

    // Collar and foot.
    metalFill(CGPath(roundedRect: CGRect(x: 334, y: 598, width: 356, height: 38), cornerWidth: 19, cornerHeight: 19, transform: nil))
    metalFill(CGPath(roundedRect: CGRect(x: 352, y: 246, width: 320, height: 46), cornerWidth: 23, cornerHeight: 23, transform: nil))
    let foot = CGMutablePath()
    foot.move(to: p(392, 250))
    foot.addLine(to: p(632, 250))
    foot.addLine(to: p(664, 196))
    foot.addQuadCurve(to: p(648, 178), control: p(670, 178))
    foot.addLine(to: p(376, 178))
    foot.addQuadCurve(to: p(360, 196), control: p(354, 178))
    foot.closeSubpath()
    g.fill(foot, linear: [(0, rgb(0x4A382E)), (0.5, rgb(0x72594A)), (1, rgb(0x3C2D25))], from: p(360, 0), to: p(664, 0))

    // Light catching the metal that faces the glass.
    g.setFillColor(rgb(0xFFAE55, 0.8))
    g.fill(CGRect(x: 372, y: 600, width: 280, height: small ? 12 : 7))
    g.fill(CGRect(x: 396, y: 283, width: 232, height: small ? 12 : 7))
    g.restoreGState()   // lantern transform
    g.restoreGState()   // tile clip

    // A faint top edge so the dark tile holds its shape on a dark Dock.
    g.saveGState(); g.addPath(tile()); g.clip()
    g.addPath(tile()); g.setLineWidth(6); g.replacePathWithStrokedPath(); g.clip()
    g.drawLinearGradient(gradient([(0, rgb(0xFFE6CF, 0.13)), (0.4, rgb(0xFFE6CF, 0.05)), (1, rgb(0xFFE6CF, 0.02))]),
                         start: p(512, 924), end: p(512, 100), options: [])
    g.restoreGState()
}

func render(_ pixels: Int) -> CGImage {
    let g = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    g.interpolationQuality = .high
    g.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
    draw(g, pixels: pixels)
    return g.makeImage()!
}

func write(_ image: CGImage, to url: URL) throws {
    guard let d = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        throw CocoaError(.fileWriteUnknown)
    }
    CGImageDestinationAddImage(d, image, nil)
    if !CGImageDestinationFinalize(d) { throw CocoaError(.fileWriteUnknown) }
}

let fm = FileManager.default
let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Resources", isDirectory: true)
let work = fm.temporaryDirectory.appendingPathComponent("lantern-icon-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
let set = work.appendingPathComponent("AppIcon.iconset", isDirectory: true)
try fm.createDirectory(at: set, withIntermediateDirectories: true)
try fm.createDirectory(at: out, withIntermediateDirectories: true)
defer { try? fm.removeItem(at: work) }

for points in [16, 32, 128, 256, 512] {
    try write(render(points), to: set.appendingPathComponent("icon_\(points)x\(points).png"))
    try write(render(points * 2), to: set.appendingPathComponent("icon_\(points)x\(points)@2x.png"))
}
try write(render(1024), to: out.appendingPathComponent("AppIcon.png"))

let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", set.path, "-o", out.appendingPathComponent("AppIcon.icns").path]
try iconutil.run()
iconutil.waitUntilExit()
if iconutil.terminationStatus != 0 { fatalError("iconutil failed") }
print("wrote \(out.path)/AppIcon.icns and AppIcon.png")
