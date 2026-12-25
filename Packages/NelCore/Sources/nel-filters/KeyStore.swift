#if os(macOS)
import Foundation
import Security

/// Where the private signing keys are. Behind a protocol so that tests never touch the real Keychain.
protocol KeyStore {
    /// Fails with `KeyStoreError.exists` rather than replace a key.
    func add(_ key: Data, name: String) throws
    func read(_ name: String) throws -> Data
}

enum KeyStoreError: Error, Equatable, CustomStringConvertible {
    case exists(String), missing(String), keychain(String)

    var description: String {
        switch self {
        case .exists(let name): "the Keychain already has a key named \(name); it was not replaced"
        case .missing(let name): "the Keychain has no key named \(name); make one with keygen or restore it with import-key"
        case .keychain(let why): "Keychain: \(why)"
        }
    }
}

/// Generic passwords in the login Keychain, on this Mac only (never synchronised). The value is base64 text.
struct KeychainKeyStore: KeyStore {
    static let service = "nel-filters-signing"

    private func query(_ name: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: Self.service, kSecAttrAccount: name]
    }

    func add(_ key: Data, name: String) throws {
        var item = query(name)
        item[kSecAttrLabel] = "nel filters signing key (\(name))"
        item[kSecValueData] = Data(key.base64EncodedString().utf8)
        switch SecItemAdd(item as CFDictionary, nil) {
        case errSecSuccess: return
        case errSecDuplicateItem: throw KeyStoreError.exists(name)
        case let status: throw Self.error(status)
        }
    }

    func read(_ name: String) throws -> Data {
        var item = query(name), result: CFTypeRef?
        item[kSecReturnData] = true
        switch SecItemCopyMatching(item as CFDictionary, &result) {
        case errSecSuccess:
            guard let text = result as? Data, let key = Data(base64Encoded: text) else { throw KeyStoreError.keychain("\(name) is not a key") }
            return key
        case errSecItemNotFound: throw KeyStoreError.missing(name)
        case let status: throw Self.error(status)
        }
    }

    private static func error(_ status: OSStatus) -> KeyStoreError {
        .keychain(SecCopyErrorMessageString(status, nil) as String? ?? "error \(status)")
    }
}
#endif
