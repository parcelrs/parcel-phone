// Compiled into the app and its notification service extension: the pairing key in the shared Keychain group,
// base64url, and AES-256-GCM as Parcel frames it. The extension opens the sealed text of a push with these.
import Foundation
import CryptoKit
import Security

/// The Keychain items of the pairing ("relay" and "key"), in an access group both targets have.
enum SharedKeychain {
    static let service = "com.insya.parcel.phone"
    /// The access group both targets share, as `<team id>.com.insya.parcel.shared`. The build puts the developer team's
    /// prefix in (`ParcelKeychainGroup` in both Info.plists, from `$(AppIdentifierPrefix)` as in the entitlements files),
    /// so whoever builds the app with their own team gets their own group. Nil when the build did not sign with a team
    /// (the value then has no team prefix): the app's default group is used.
    static let group: String? = {
        guard let g = Bundle.main.object(forInfoDictionaryKey: "ParcelKeychainGroup") as? String,
              g.range(of: #"^[A-Z0-9]{10}\."#, options: .regularExpression) != nil else { return nil }
        return g
    }()

    private static func query(_ account: String, group: String?) -> [String: Any] {
        var q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
        if let group { q[kSecAttrAccessGroup as String] = group }
        return q
    }
    private static func copy(_ q: [String: Any]) -> Data? {
        var q = q; q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        return SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess ? out as? Data : nil
    }

    /// From the shared group; an item saved by an older build (the app's own group) is moved there on the way.
    static func read(_ account: String) -> Data? {
        if let d = copy(query(account, group: group)) { return d }
        guard let old = copy(query(account, group: nil)) else { return nil }
        write(account, old)
        return old
    }
    static func write(_ account: String, _ data: Data) {
        delete(account)
        var q = query(account, group: group); q[kSecValueData as String] = data; q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(q as CFDictionary, nil)
    }
    /// Every copy of the item this target can reach, in the shared group or not.
    static func delete(_ account: String) { SecItemDelete(query(account, group: nil) as CFDictionary) }

    static func pairingKey() -> SymmetricKey? {
        guard let k = read("key"), k.count == 32 else { return nil }
        return SymmetricKey(data: k)
    }
}

/// Base64url without padding (standard base64 and padding are accepted too).
func base64urlDecode(_ s: String) -> Data? {
    var b = s.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
    while b.count % 4 != 0 { b += "=" }
    return Data(base64Encoded: b)
}

/// AES-256-GCM as Parcel frames it: 12-byte nonce, then ciphertext with the 16-byte tag at the end.
enum Crypto {
    static func seal(_ plain: Data, with key: SymmetricKey) -> Data? {
        guard let box = try? AES.GCM.seal(plain, using: key) else { return nil }
        return box.nonce.withUnsafeBytes { Data($0) } + box.ciphertext + box.tag
    }
    static func open(_ framed: Data, with key: SymmetricKey) -> Data? {
        guard framed.count > 28, let nonce = try? AES.GCM.Nonce(data: framed.prefix(12)) else { return nil }
        let body = framed.dropFirst(12)
        guard let box = try? AES.GCM.SealedBox(nonce: nonce, ciphertext: body.dropLast(16), tag: body.suffix(16)) else { return nil }
        return try? AES.GCM.open(box, using: key)
    }
}
