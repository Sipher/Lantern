import Foundation
import Security

/// The player's Family View PIN. It prints as nothing useful, so it can't slip into a log or an error.
struct FamilyViewPIN: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    private let digits: String
    /// Steam's own unlock box takes exactly four digits.
    static let length = 4

    init?(_ text: String) {
        guard text.utf8.count == Self.length, text.utf8.allSatisfy({ (0x30...0x39).contains($0) }) else { return nil }
        digits = text
    }
    /// The one way out: for the Keychain, the helper's input, and the player who asked to see it.
    var secretBytes: Data { Data(digits.utf8) }
    var description: String { "[hidden]" }
    var debugDescription: String { description }
    var customMirror: Mirror { Mirror(self, children: [:]) }
}

/// What the interface may show when saving or removing the PIN fails.
public enum FamilyViewPINError: LocalizedError, Equatable, Sendable {
    case notFourDigits, unavailable, notSaved, notRemoved, olderCopyLeft, notShown
    public var errorDescription: String? {
        switch self {
        case .notFourDigits: "A Family View PIN has four digits."
        case .unavailable: "Lantern can't enter your PIN for you yet, so it didn't save it."
        case .notSaved: "The Mac's Keychain didn't save your PIN. Unlock your Mac's Keychain, then try again."
        case .notRemoved: "The Mac's Keychain didn't remove your PIN. Unlock your Mac's Keychain, then try again."
        case .notShown: "Your Mac couldn't show the saved PIN. Choose Edit to save it again."
        case .olderCopyLeft: "An earlier version of Lantern saved a PIN that this one can't remove. Open Keychain Access, search for \"Lantern Family View\" and delete it there."
        }
    }
}

protocol FamilyViewPINStore: Sendable {
    /// Whether this Lantern can use a saved PIN.
    func hasPIN() -> Bool
    /// Whether only an earlier version's PIN is there, which macOS keeps from this one.
    func hasOnlyOlderPIN() -> Bool
    func pin() -> FamilyViewPIN?
    func save(_ pin: FamilyViewPIN) throws
    func remove() throws
}

/// The login Keychain, on this Mac only.
///
/// macOS ties an item to the signature of the program that saved it. Signed by an Apple team, every version is the
/// same program and shares one item. Signed ad hoc, an update is a stranger to the PIN saved before: reading it would
/// bring up macOS's request for the login password, and even deleting it is refused. So each ad-hoc build keeps its own
/// item, named after its signature, and the PIN is typed once more after an update. No call here ever brings up a window.
struct KeychainPINStore: FamilyViewPINStore {
    static let familyViewService = "local.lantern.app.family-view"
    var service = Self.familyViewService
    var account = Self.owner

    /// Whose item it is: the team that signed Lantern, or this very build.
    static func owner(team: String?, build: Data?) -> String {
        if let team, !team.isEmpty { return "team \(team)" }
        return build.map { $0.map { String(format: "%02x", $0) }.joined() } ?? "unsigned"
    }
    static let owner: String = {
        var code: SecCode?, fixed: SecStaticCode?, info: CFDictionary?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code, SecCodeCopyStaticCode(code, [], &fixed) == errSecSuccess, let fixed,
              SecCodeCopySigningInformation(fixed, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let info = info as? [String: Any] else { return "unsigned" }
        return owner(team: info[kSecCodeInfoTeamIdentifier as String] as? String, build: info[kSecCodeInfoUnique as String] as? Data)
    }()

    private static let lock = NSLock()
    private func quietly<T>(_ body: () -> T) -> T {
        Self.lock.lock(); defer { Self.lock.unlock() }
        SecKeychainSetUserInteractionAllowed(false)
        defer { SecKeychainSetUserInteractionAllowed(true) }
        return body()
    }

    private func query(_ account: String?) -> [String: Any] {
        var q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrSynchronizable as String: false]
        if let account { q[kSecAttrAccount as String] = account }
        return q
    }

    private func accounts() -> [String] {
        var q = query(nil), found: CFTypeRef?
        q[kSecReturnAttributes as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitAll
        guard SecItemCopyMatching(q as CFDictionary, &found) == errSecSuccess else { return [] }
        return (found as? [[String: Any]] ?? []).compactMap { $0[kSecAttrAccount as String] as? String }
    }

    func hasPIN() -> Bool { quietly { accounts().contains(account) } }
    func hasOnlyOlderPIN() -> Bool { quietly { let all = accounts(); return !all.isEmpty && !all.contains(account) } }

    func pin() -> FamilyViewPIN? {
        quietly {
            var q = query(account), found: CFTypeRef?
            q[kSecReturnData as String] = true
            guard SecItemCopyMatching(q as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return nil }
            return FamilyViewPIN(String(decoding: data, as: UTF8.self))
        }
    }

    func save(_ pin: FamilyViewPIN) throws {
        let saved = quietly { () -> Bool in
            for old in accounts() { SecItemDelete(query(old) as CFDictionary) }   // an earlier build's may stay; it is never read
            var item = query(account)
            item[kSecAttrLabel as String] = "Lantern Family View"
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            item[kSecValueData as String] = pin.secretBytes
            return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
        }
        if !saved { throw FamilyViewPINError.notSaved }
    }

    func remove() throws {
        let left = quietly { () -> [String] in
            for each in accounts() { SecItemDelete(query(each) as CFDictionary) }
            return accounts()
        }
        if left.contains(account) { throw FamilyViewPINError.notRemoved }
        if !left.isEmpty { throw FamilyViewPINError.olderCopyLeft }
    }
}
