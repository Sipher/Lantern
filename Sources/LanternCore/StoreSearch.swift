import Foundation

/// A search that didn't work, in one sentence for the player.
public struct StoreSearchError: LocalizedError, Equatable, Sendable {
    public let message: String
    public var errorDescription: String? { message }

    static let offline = StoreSearchError(message: "Your Mac is offline, so Lantern can't search Steam's store.")
    static let silent = StoreSearchError(message: "Steam's store didn't answer. Try again in a moment.")
    static let busy = StoreSearchError(message: "Steam's store is getting too many searches. Wait a minute, then try again.")
    static let unreadable = StoreSearchError(message: "Steam's store sent something Lantern can't read. Try again later.")
}

/// Steam's public store search. It is sent the words and the Mac's region (for prices), without an account or cookies.
enum StoreSearch {
    struct Item: Equatable, Sendable {
        let appID: Int
        let title: String
        /// "$4.99", "Free" when the store says it costs nothing, nil when it names no price.
        let price: String?
    }

    /// One line with single spaces, at most 100 characters; nil when too short to search for.
    static func term(_ words: String) -> String? {
        let plain = OwnedLibrary.cleanTitle(words).split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(100)
        return plain.count < 2 ? nil : plain.trimmingCharacters(in: .whitespaces)
    }

    static func country(_ region: String? = Locale.current.region?.identifier) -> String {
        guard let region = region?.uppercased(), region.utf8.count == 2, region.utf8.allSatisfy({ (65...90).contains($0) }) else { return "US" }
        return region
    }

    static func url(term: String, country: String) -> URL? {
        // URLComponents leaves "+" alone, which a server reads as a space: "C++" would lose its name.
        let plain = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        guard let encoded = term.addingPercentEncoding(withAllowedCharacters: plain) else { return nil }
        return URL(string: "https://store.steampowered.com/api/storesearch/?term=\(encoded)&l=english&cc=\(country)")
    }

    // MARK: Answer

    /// Reads each item by itself, so one odd item doesn't cost the others.
    static func items(_ data: Data) throws -> [Item] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let raw = root["items"] as? [Any] else {
            throw StoreSearchError.unreadable
        }
        var seen = Set<Int>()
        return raw.prefix(100).compactMap { $0 as? [String: Any] }.compactMap { item in
            // A package or bundle has a number of another kind.
            guard item["type"] as? String == "app", let id = whole(item["id"]), (1...Int(UInt32.max)).contains(id),
                  let name = item["name"] as? String, (item["platforms"] as? [String: Any])?["windows"] as? Bool == true,
                  item["streamingvideo"] as? Bool != true else { return nil }
            let title = OwnedLibrary.cleanTitle(name)
            guard !title.isEmpty, !isSoundtrack(title), seen.insert(id).inserted else { return nil }
            return Item(appID: id, title: title, price: price(item["price"]))
        }
    }

    /// The store lists soundtracks as apps, with nothing but the title to tell.
    static func isSoundtrack(_ title: String) -> Bool { title.range(of: #"\b(soundtrack|OST)\b"#, options: [.regularExpression, .caseInsensitive]) != nil }

    /// Steam counts in hundredths for every currency, yen included.
    static func price(_ raw: Any?) -> String? {
        guard let raw = raw as? [String: Any], let cents = whole(raw["final"]), (0...1_000_000_000_000).contains(cents) else { return nil }
        if cents == 0 { return "Free" }
        guard let code = raw["currency"] as? String, code.utf8.count == 3, code.utf8.allSatisfy({ (65...90).contains($0) }) else { return nil }
        return (Decimal(cents) / 100).formatted(.currency(code: code).locale(Locale(identifier: "en_US")))
    }

    /// A whole number, not true, 1.5 or "1".
    private static func whole(_ raw: Any?) -> Int? {
        guard let n = raw as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return nil }
        return Int(exactly: n.doubleValue)
    }

    // MARK: Request

    private static let largest = 1 << 20

    static func fetch(_ url: URL) async throws -> Data {
        let settings = URLSessionConfiguration.ephemeral
        settings.timeoutIntervalForRequest = 8
        settings.timeoutIntervalForResource = 12
        settings.httpShouldSetCookies = false
        settings.httpCookieAcceptPolicy = .never
        settings.urlCredentialStorage = nil
        // Without these, macOS names the app, its version and the player's languages.
        settings.httpAdditionalHeaders = ["User-Agent": "Mozilla/5.0", "Accept-Language": "en"]
        let session = URLSession(configuration: settings, delegate: NoRedirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        do {
            let (bytes, response) = try await session.bytes(from: url)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 429 || status == 403 { throw StoreSearchError.busy }
            guard status == 200 else { throw StoreSearchError.silent }
            var data = Data()
            for try await byte in bytes {
                data.append(byte)
                if data.count > largest { throw StoreSearchError.unreadable }
            }
            return data
        } catch { throw friendly(error) }
    }

    /// A cancelled search stays a cancellation, so the window can drop it without a word.
    static func friendly(_ error: Error) -> Error {
        if error is StoreSearchError { return error }
        if Messages.isCancellation(error) { return CancellationError() }
        switch (error as? URLError)?.code {
        case .notConnectedToInternet?, .networkConnectionLost?, .dataNotAllowed?: return StoreSearchError.offline
        default: return StoreSearchError.silent
        }
    }

    /// The words go to Steam's store and nowhere it might point to.
    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? { nil }
    }
}
