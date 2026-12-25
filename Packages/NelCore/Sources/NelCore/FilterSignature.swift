import CryptoKit
import Foundation

public enum FilterSignature {
    /// Base64 Ed25519 public keys the app accepts: the maintainer's main key, then the backup. With no keys
    /// nothing verifies and the app never updates. Adding or replacing a key needs a new build.
    public static let publicKeys: [String] = [
        "gVEHxz1C8MZsfaNTwDKLpige07uvafZbuSkuQXKx3cE=",
        "LtlUBknFwi9AaE6OjmOHZNq1mAWeIpjHTXNNwSh8rmg=",
    ]

    /// - data: the exact bytes of `filters.json`.
    /// - signature: the contents of `filters.json.sig`, which is base64 text. Whitespace around it is ignored.
    /// - keys: base64 of 32-byte raw public keys. One match is enough; malformed keys match nothing.
    public static func verify(_ data: Data, signature: Data, keys: [String] = publicKeys) -> Bool {
        let text = String(decoding: signature, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let raw = Data(base64Encoded: text), raw.count == 64 else { return false }
        return keys.contains { key in
            guard let bytes = Data(base64Encoded: key),
                  let publicKey = try? Curve25519.Signing.PublicKey(rawRepresentation: bytes) else { return false }
            return publicKey.isValidSignature(raw, for: data)
        }
    }
}
