// The pairing: the link Parcel shows as a QR code carries the relay's address and, in its fragment, the
// 32-byte key. The key lives in the Keychain; the relay's room is the first 16 bytes of the key's SHA-256.
import Foundation
import CryptoKit
import Security

struct Pairing: Equatable {
    let relay: URL      // https://relay.example.com
    let key: SymmetricKey

    var room: String {
        let digest = SHA256.hash(data: key.withUnsafeBytes { Data($0) })
        return digest.prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    var socketURL: URL {
        var c = URLComponents(url: relay, resolvingAgainstBaseURL: false)!
        c.scheme = relay.scheme == "http" ? "ws" : "wss"
        c.path = "/ws"
        c.fragment = nil
        c.queryItems = [URLQueryItem(name: "room", value: room), URLQueryItem(name: "role", value: "phone")]
        return c.url!
    }

    /// From the pairing link ("https://relay.example.com/#<base64url key>").
    static func parse(_ text: String) -> Pairing? {
        guard let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)), let fragment = url.fragment, let raw = base64url(fragment), raw.count == 32,
              let host = url.host, let scheme = url.scheme, var c = URLComponents(string: "\(scheme)://\(host)") else { return nil }
        c.port = url.port
        guard let relay = c.url else { return nil }
        return Pairing(relay: relay, key: SymmetricKey(data: raw))
    }

    static func base64url(_ s: String) -> Data? { base64urlDecode(s) }

    // ───────── Keychain (the shared group, so the notification extension can open pushes) ─────────
    static func load() -> Pairing? {
        guard let relay = SharedKeychain.read("relay").flatMap({ String(data: $0, encoding: .utf8) }).flatMap(URL.init(string:)), let key = SharedKeychain.pairingKey() else { return nil }
        return Pairing(relay: relay, key: key)
    }
    func save() {
        SharedKeychain.write("relay", relay.absoluteString.data(using: .utf8)!)
        SharedKeychain.write("key", key.withUnsafeBytes { Data($0) })
    }
    static func forget() { SharedKeychain.delete("relay"); SharedKeychain.delete("key") }
}
