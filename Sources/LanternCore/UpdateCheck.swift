import Foundation

/// A version of Lantern, from `VERSION` or from the tag of a release. Only the numbers count: `v0.1.0-alpha` is 0.1.0.
public struct ReleaseVersion: Comparable, CustomStringConvertible, Sendable {
    let numbers: [Int]
    public var description: String { numbers.map(String.init).joined(separator: ".") }

    /// Nil for anything that isn't exactly a version, so no other text from outside gets past here.
    public init?(_ text: String) {
        guard let match = text.wholeMatch(of: #/v?(0|[1-9][0-9]{0,3})\.(0|[1-9][0-9]{0,3})\.(0|[1-9][0-9]{0,3})(?:-[0-9a-z.]{1,20})?/#) else { return nil }
        numbers = [match.1, match.2, match.3].compactMap { Int($0) }
    }
    public static func < (a: ReleaseVersion, b: ReleaseVersion) -> Bool { a.numbers.lexicographicallyPrecedes(b.numbers) }
}

/// Asks GitHub which versions of Lantern are published. The answer is untrusted: only version numbers are taken from it.
public enum UpdateCheck {
    /// Where the player gets a new version. Never an address from the answer.
    public static let website = URL(string: "https://sipher.github.io/Lantern/")!
    public static let releasesPage = URL(string: "https://github.com/Sipher/Lantern/releases")!
    /// The whole list, because `/releases/latest` leaves out prereleases such as the alphas.
    static let address = URL(string: "https://api.github.com/repos/Sipher/Lantern/releases")!

    /// Why there is no answer, in a few words for the log.
    struct Failure: Error, Equatable { let reason: String }

    private struct Release: Decodable {
        let tag: String, draft: Bool
        enum CodingKeys: String, CodingKey { case tag = "tag_name", draft }
    }

    static func newest(in data: Data) throws -> ReleaseVersion {
        guard let releases = try? JSONDecoder().decode([Release].self, from: data) else { throw Failure(reason: "unreadable answer") }
        guard let newest = releases.filter({ !$0.draft }).compactMap({ ReleaseVersion($0.tag) }).max() else { throw Failure(reason: "no version in the answer") }
        return newest
    }

    // MARK: Request

    static let largest = 1 << 20

    static var configuration: URLSessionConfiguration {
        let settings = URLSessionConfiguration.ephemeral
        settings.timeoutIntervalForRequest = 8
        settings.timeoutIntervalForResource = 12
        settings.httpShouldSetCookies = false
        settings.httpCookieAcceptPolicy = .never
        settings.urlCredentialStorage = nil
        settings.urlCache = nil
        // Without these, macOS names its version and the player's languages.
        settings.httpAdditionalHeaders = ["User-Agent": "Lantern", "Accept-Language": "en", "Accept": "application/vnd.github+json"]
        return settings
    }

    public static func fetch() async throws -> Data {
        let session = URLSession(configuration: configuration, delegate: SameHost(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        do {
            let (bytes, response) = try await session.bytes(from: address)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200 else { throw Failure(reason: "status \(status)") }
            var data = Data()
            for try await byte in bytes {
                data.append(byte)
                if data.count > largest { throw Failure(reason: "answer too large") }
            }
            return data
        } catch let error as URLError { throw Failure(reason: error.code == .notConnectedToInternet ? "offline" : "network error \(error.errorCode)") }
    }

    /// GitHub redirects within its own address when a project is renamed. Nowhere else.
    static func follows(_ url: URL?) -> Bool { url?.scheme == "https" && url?.host() == address.host() && url?.port == nil }

    private final class SameHost: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? { follows(request.url) ? request : nil }
    }
}
