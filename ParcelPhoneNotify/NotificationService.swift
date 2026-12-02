// Opens the sealed text of a push ("enc": what the agent asks, AES-256-GCM under the pairing key) and shows it
// in place of the relay's generic line. Neither the relay nor Apple ever see the text.
import UserNotifications

final class NotificationService: UNNotificationServiceExtension {
    private var handler: ((UNNotificationContent) -> Void)?
    private var original: UNNotificationContent?

    override func didReceive(_ request: UNNotificationRequest, withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void) {
        handler = contentHandler
        original = request.content
        guard let content = request.content.mutableCopy() as? UNMutableNotificationContent,
              let enc = request.content.userInfo["enc"] as? String, let framed = base64urlDecode(enc),
              let key = SharedKeychain.pairingKey(), let plain = Crypto.open(framed, with: key),
              let j = try? JSONSerialization.jsonObject(with: plain) as? [String: Any] else { return finish(request.content) }
        let title = (j["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let body = (j["body"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !title.isEmpty || !body.isEmpty else { return finish(request.content) }
        if !title.isEmpty { content.title = title; content.threadIdentifier = title }
        if !body.isEmpty { content.body = body }
        // Sound and badge stay as the relay sent them; the sealed text itself is not kept in the delivered notification.
        var info = content.userInfo; info.removeValue(forKey: "enc")
        // Which agent asks: tapping the notification opens it.
        if let agent = j["agent"] as? String, !agent.isEmpty { info["agent"] = agent }
        content.userInfo = info
        finish(content)
    }

    override func serviceExtensionTimeWillExpire() {
        if let original { finish(original) }
    }

    private func finish(_ content: UNNotificationContent) {
        handler?(content)
        handler = nil
    }
}
