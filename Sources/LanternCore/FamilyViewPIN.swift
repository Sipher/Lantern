import CryptoKit
import Foundation

/// The player's Family View PIN. It prints as nothing useful, so it can't slip into a log or an error.
struct FamilyViewPIN: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    private let digits: String
    /// Steam's own unlock box takes exactly four digits.
    static let length = 4

    init?(_ text: String) {
        guard text.utf8.count == Self.length, text.utf8.allSatisfy({ (0x30...0x39).contains($0) }) else { return nil }
        digits = text
    }
    /// The one way out: for the encrypted file, the helper's input, and the player who asked to see it.
    var secretBytes: Data { Data(digits.utf8) }
    var description: String { "[hidden]" }
    var debugDescription: String { description }
    var customMirror: Mirror { Mirror(self, children: [:]) }
}

/// What the interface may show when saving or removing the PIN fails.
public enum FamilyViewPINError: LocalizedError, Equatable, Sendable {
    case notFourDigits, unavailable, notSaved, notRemoved, notShown
    public var errorDescription: String? {
        switch self {
        case .notFourDigits: "A Family View PIN has four digits."
        case .unavailable: "Lantern can't enter your PIN for you yet, so it didn't save it."
        case .notSaved: "Your PIN couldn't be saved. Try again."
        case .notRemoved: "Your PIN couldn't be removed. Try again."
        case .notShown: "Your Mac couldn't show the saved PIN. Choose Edit to save it again."
        }
    }
}

protocol FamilyViewPINStore: Sendable {
    /// Whether this Lantern can use a saved PIN.
    func hasPIN() -> Bool
    func pin() -> FamilyViewPIN?
    func save(_ pin: FamilyViewPIN) throws
    func remove() throws
}

/// An encrypted file in Lantern's folder. It survives updates: the Keychain would tie the PIN to one build's signature.
///
/// The key is made in this Mac's security chip and never leaves it, so the file is useless on another Mac. The chip answers
/// any program of the same Mac account that uses the file the way Lantern does: good enough for this PIN, not for a password.
struct FilePINStore: FamilyViewPINStore {
    let file: URL
    private struct Saved: Codable { let key, sender, box: Data }
    private typealias ChipKey = SecureEnclave.P256.KeyAgreement.PrivateKey

    private static func secret(_ shared: SharedSecret) -> SymmetricKey {
        shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: Data(), sharedInfo: Data("Lantern Family View".utf8), outputByteCount: 32)
    }

    /// Only a PIN this Mac can read counts: a file copied from another one is as good as none.
    func hasPIN() -> Bool { pin() != nil }

    func pin() -> FamilyViewPIN? {
        guard let data = try? Data(contentsOf: file), let saved = try? PropertyListDecoder().decode(Saved.self, from: data),
              let key = try? ChipKey(dataRepresentation: saved.key), let sender = try? P256.KeyAgreement.PublicKey(rawRepresentation: saved.sender),
              let shared = try? key.sharedSecretFromKeyAgreement(with: sender), let box = try? AES.GCM.SealedBox(combined: saved.box),
              let digits = try? AES.GCM.open(box, using: Self.secret(shared)) else { return nil }
        return FamilyViewPIN(String(decoding: digits, as: UTF8.self))
    }

    /// Written beside the old file and swapped in, so a failure leaves the old PIN as it was.
    func save(_ pin: FamilyViewPIN) throws {
        let fm = FileManager.default, new = file.appendingPathExtension("new")
        defer { try? fm.removeItem(at: new) }
        do {
            let key = try ChipKey(), sender = P256.KeyAgreement.PrivateKey()
            let secret = Self.secret(try sender.sharedSecretFromKeyAgreement(with: key.publicKey))
            guard let box = try AES.GCM.seal(pin.secretBytes, using: secret).combined else { throw FamilyViewPINError.notSaved }
            let data = try PropertyListEncoder().encode(Saved(key: key.dataRepresentation, sender: sender.publicKey.rawRepresentation, box: box))
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard fm.createFile(atPath: new.path, contents: data, attributes: [.posixPermissions: 0o600]),
                  rename(new.path, file.path) == 0, self.pin() == pin else { throw FamilyViewPINError.notSaved }
        } catch { throw FamilyViewPINError.notSaved }
    }

    func remove() throws {
        guard unlink(file.path) == 0 || errno == ENOENT else { throw FamilyViewPINError.notRemoved }
    }
}
