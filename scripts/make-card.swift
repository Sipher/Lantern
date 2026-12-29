#!/usr/bin/env swift
// Draws the picture that links to the website show, site/img/card.png, offscreen (no window).
// The lantern is the drawing in site/index.html, so the two can't differ.
// Usage: swift scripts/make-card.swift   (from the repo's folder)
import AppKit

let size = NSSize(width: 1200, height: 630)
func color(_ hex: Int, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

let page = try String(contentsOfFile: "site/index.html", encoding: .utf8)
guard let start = page.range(of: "<svg "), let end = page.range(of: "</svg>") else { fatalError("no lantern in site/index.html") }
let svg = page[start.lowerBound..<end.upperBound]
    .replacingOccurrences(of: "<svg ", with: #"<svg xmlns="http://www.w3.org/2000/svg" width="430" height="700" "#)
guard let lantern = NSImage(data: Data(svg.utf8)) else { fatalError("the lantern can't be drawn") }

let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height), bitsPerSample: 8, samplesPerPixel: 4,
                              hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    .retagging(with: .sRGB)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)

color(0x12100D).setFill()
NSRect(origin: .zero, size: size).fill()
// The same glow as behind the lantern on the page.
let light = NSPoint(x: 965, y: 270)
NSGradient(colorsAndLocations: (color(0xA4552A, 0.55), 0), (color(0x7A3A1A, 0.33), 0.35), (color(0x3A1F10, 0.25), 0.65), (color(0x12100D, 0), 1))!
    .draw(fromCenter: light, radius: 0, toCenter: light, radius: 620, options: [])
lantern.draw(in: NSRect(x: 795, y: 38, width: 340, height: 553.5))

/// Draws text with its top `top` points below the picture's upper edge.
func write(_ text: String, _ points: CGFloat, _ weight: NSFont.Weight, _ width: NSFont.Width, _ ink: NSColor, top: CGFloat, lines: CGFloat = 1) {
    let style = NSMutableParagraphStyle()
    style.lineHeightMultiple = lines
    let font = NSFont.systemFont(ofSize: points, weight: weight, width: width)
    let string = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: ink, .paragraphStyle: style])
    let height = string.boundingRect(with: NSSize(width: 740, height: 600), options: .usesLineFragmentOrigin).height
    string.draw(with: NSRect(x: 72, y: size.height - top - height, width: 740, height: height), options: .usesLineFragmentOrigin)
}
write("Lantern", 34, .heavy, .expanded, color(0xF39A4B), top: 72)
write("Play Windows\nSteam games\non your Mac", 76, .heavy, .expanded, color(0xF6EEE3), top: 156, lines: 0.94)
write("A free, open source app for Apple silicon.\nEarly alpha.", 28, .regular, .standard, color(0xC9BDAD), top: 474)

try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "site/img/card.png"))
print("wrote site/img/card.png")
