import Foundation

/// Reads the end of a file that somebody else writes. Steam's and Wine's logs grow without limit.
enum FileTail {
    /// The last `most` bytes as text, but nothing before the offset `start`. Empty when there is nothing to read.
    static func text(_ url: URL, last most: Int, notBefore start: UInt64 = 0) -> String {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return "" }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0, most64 = UInt64(most)
        try? handle.seek(toOffset: max(start, size > most64 ? size - most64 : 0))
        return String(decoding: (try? handle.read(upToCount: most)) ?? Data(), as: UTF8.self)
    }
}
