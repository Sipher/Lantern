import CoreGraphics
import ImageIO
import LanternCore
import SwiftUI

struct Art: @unchecked Sendable {
    let image: CGImage
    /// The light the picture throws on the window below it. Its brightness is capped,
    /// so text set on it keeps its contrast whatever the art looks like.
    let glow: CGImage?
    /// Bytes in memory.
    var cost: Int { [image, glow].reduce(0) { $0 + ($1.map { $0.bytesPerRow * $0.height } ?? 0) } }

    init(image: CGImage) {
        self.image = image
        glow = Self.glow(from: image)
    }

    /// Averages the picture into a few columns of colour, then spreads them smoothly and lets them
    /// fall off towards the bottom. Done once per picture, so it costs nothing while a game runs.
    private static func glow(from image: CGImage) -> CGImage? {
        let columns = 6, width = 360, height = 240
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let small = CGContext(data: nil, width: columns, height: 1, bitsPerComponent: 8, bytesPerRow: columns * 4,
                                    space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
              let source = small.data?.bindMemory(to: UInt8.self, capacity: columns * 4),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
              let bytes = context.data?.bindMemory(to: UInt8.self, capacity: width * height * 4) else { return nil }
        small.interpolationQuality = .high
        small.draw(image, in: CGRect(x: 0, y: 0, width: columns, height: 1))

        func level(_ c: SIMD3<Double>) -> Double { 0.3 * c.x + 0.59 * c.y + 0.11 * c.z }
        let lights = (0..<columns).map { column in
            let raw = SIMD3(Double(source[column * 4]), Double(source[column * 4 + 1]), Double(source[column * 4 + 2])) / 255
            let grey = SIMD3(repeating: level(raw))
            // Richer than the average, a little towards lamplight, and never brighter than the cap.
            let rich = (grey + (raw - grey) * 1.4) * SIMD3(1.04, 0.98, 0.9)
            let clamped = rich.clamped(lowerBound: .zero, upperBound: .one)
            return clamped * min(1, 0.2 / max(level(clamped), 0.001))
        }
        let ground = SIMD3(18.0, 16.0, 13.0) / 255
        var noise = SystemRandomNumberGenerator()
        for y in 0..<height {
            let down = Double(y) / Double(height - 1)
            let strength = 0.92 - 0.62 * down * down
            for x in 0..<width {
                let position = Double(x) / Double(width - 1) * Double(columns - 1)
                let left = min(Int(position), columns - 2)
                let t = position - Double(left), ease = t * t * (3 - 2 * t)
                let light = lights[left] * (1 - ease) + lights[left + 1] * ease
                let color = ground * (1 - strength) + light * strength
                // Dither, or a dark gradient this slow shows bands.
                let grain = Double.random(in: -0.5...0.5, using: &noise)
                for channel in 0..<3 {
                    bytes[(y * width + x) * 4 + channel] = UInt8(min(max(color[channel] * 255 + 0.5 + grain, 0), 255))
                }
            }
        }
        return context.makeImage()
    }
}

/// Loads, downsizes and keeps game art. Files stay on disk, so art survives going offline.
@MainActor
final class ArtStore {
    static let shared = ArtStore()

    private final class Box { let art: Art; init(_ art: Art) { self.art = art } }
    private let memory = NSCache<NSString, Box>()
    private var inFlight: [NSString: Task<Art?, Never>] = [:]
    private let session: URLSession
    var log = RunLog.disabled
    private var isPaused = false

    private init() {
        memory.countLimit = 160
        // About 25 of the largest pictures. The memory belongs to the game.
        memory.totalCostLimit = 128 << 20
        let configuration = URLSessionConfiguration.default
        let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appending(path: "Lantern/Art")
        configuration.urlCache = URLCache(memoryCapacity: 4 << 20, diskCapacity: 300 << 20, directory: folder)
        configuration.requestCachePolicy = .returnCacheDataElseLoad
        configuration.timeoutIntervalForRequest = 20
        configuration.httpMaximumConnectionsPerHost = 3
        session = URLSession(configuration: configuration)
    }

    /// Loads nothing more, and returns once nothing is loading: a picture that arrives makes the cache's folder again.
    func pause() async { isPaused = true; for task in inFlight.values { task.cancel(); _ = await task.value } }
    func resume() { isPaused = false }

    private func key(_ url: URL, _ maxPixel: Int) -> NSString { "\(maxPixel) \(url.absoluteString)" as NSString }

    func cached(_ url: URL?, maxPixel: Int) -> Art? {
        url.flatMap { memory.object(forKey: key($0, maxPixel))?.art }
    }

    func load(_ url: URL, maxPixel: Int) async -> Art? {
        let key = key(url, maxPixel)
        if let hit = memory.object(forKey: key) { return hit.art }
        if let running = inFlight[key] { return await running.value }
        guard !isPaused else { return nil }
        let task = Task.detached(priority: .utility) { [session, log] () -> Art? in
            let began = ProcessInfo.processInfo.systemUptime
            var trouble: String?
            let data: Data?
            if url.isFileURL {
                data = try? Data(contentsOf: url)
            } else if url.scheme == "https" {
                do {
                    let (body, response) = try await session.data(from: url)
                    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                    data = status == 200 ? body : nil
                    if status != 200 { trouble = "status \(status)" }
                } catch { data = nil; trouble = "\((error as NSError).domain) \((error as NSError).code)" }
            } else {
                data = nil
            }
            let art = data.flatMap { Self.decode($0, maxPixel: maxPixel) }
            // A missing picture has a fallback on screen, so it is not a problem.
            log.debug(.app, "art.load", ["url": url, "result": art == nil ? trouble ?? "not a picture" : "ok", "kb": data.map { $0.count / 1000 },
                                         "dur": String(format: "%.2fs", ProcessInfo.processInfo.systemUptime - began)])
            return art
        }
        inFlight[key] = task
        let art = await task.value
        inFlight[key] = nil
        if let art { memory.setObject(Box(art), forKey: key, cost: art.cost) }
        return art
    }

    private nonisolated static func decode(_ data: Data, maxPixel: Int) -> Art? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return Art(image: image)
    }
}

/// Shows art for a URL, or the fallback while it loads and when it can't.
struct ArtImage<Content: View, Fallback: View>: View {
    let url: URL?
    let maxPixel: Int
    @ViewBuilder let content: (Art) -> Content
    @ViewBuilder let fallback: () -> Fallback
    @State private var loaded: (url: URL, art: Art)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var art: Art? {
        if let loaded, loaded.url == url { return loaded.art }
        return ArtStore.shared.cached(url, maxPixel: maxPixel)
    }

    var body: some View {
        ZStack {
            if let art { content(art).transition(.opacity) } else { fallback().transition(.opacity) }
        }
        .task(id: url) {
            guard let url, art == nil else { return }
            // Offline is common right after wake, so try again a few times before settling.
            for wait in [0, 5, 30, 120] {
                try? await Task.sleep(for: .seconds(wait))
                if Task.isCancelled { return }
                if let art = await ArtStore.shared.load(url, maxPixel: maxPixel) {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.3)) { loaded = (url, art) }
                    return
                }
            }
        }
    }
}

/// Stands in for missing art: lamplight on a wall in a tone of its own, with the game's initials cut into it.
struct FallbackArt: View {
    enum Shape { case hero, capsule }
    let title: String
    let seed: Int
    let shape: Shape

    /// Warm neighbours of the ember, so a shelf without art still reads as one set.
    private var tone: Color {
        [Color(hex: 0xA6602B), Color(hex: 0x8E4A34), Color(hex: 0x8A7440), Color(hex: 0xA2552A), Color(hex: 0x7A4F5A)][abs(seed / 10) % 5]
    }

    private var initials: String {
        let words = title.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        return words.prefix(3).compactMap(\.first).map(String.init).joined().uppercased()
    }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            ZStack(alignment: shape == .hero ? .topTrailing : .bottomLeading) {
                LinearGradient(colors: [tone.opacity(0.55), Theme.ground], startPoint: .topTrailing, endPoint: .bottomLeading)
                    .background(Theme.ground)
                RadialGradient(colors: [Color(hex: 0xFFD9A0, opacity: 0.42), tone.opacity(0.2), .clear],
                               center: UnitPoint(x: 0.78, y: 0.12), startRadius: 0, endRadius: max(size.width, size.height) * 0.62)
                switch shape {
                case .hero:
                    Text(initials)
                        .font(.system(size: size.height * 0.92, weight: .black).width(.expanded))
                        .lineLimit(1)
                        .fixedSize()
                        .foregroundStyle(LinearGradient(colors: [Theme.ground.opacity(0.5), Theme.ground.opacity(0.12)], startPoint: .top, endPoint: .bottom))
                        .offset(x: size.width * 0.03, y: -size.height * 0.02)
                case .capsule:
                    Text(title)
                        .font(.system(size: 11, weight: .bold).width(.expanded))
                        .foregroundStyle(Theme.text)
                        .lineLimit(4)
                        .minimumScaleFactor(0.75)
                        .padding(8)
                }
            }
            .frame(width: size.width, height: size.height)
            .clipped()
        }
        .accessibilityHidden(true)
    }
}
