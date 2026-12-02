// The live link to Parcel through the relay: one WebSocket, reconnecting while the app is in front, every
// frame sealed with the pairing key. Publishes what Parcel sends; sends what the screens ask.
import Foundation
import Combine
import UIKit
import UserNotifications
import Network
import CryptoKit

/// Where frames from the Mac are opened and decoded, one at a time and in order.
private let linkDecodeQueue = DispatchQueue(label: "parcel.link.decode", qos: .userInitiated)

@MainActor
final class Link: ObservableObject {
    static let shared = Link()

    @Published var pairing: Pairing? = Pairing.load()
    @Published var connected = false
    @Published var macOnline = false
    @Published var state = PhoneState()
    /// The watched agent's screen: apart from this object, so its twice-a-second changes redraw only the terminal.
    let feed = ScreenFeed()
    /// What the screen offers (choices, Claude's mode), worked out off the main thread; published only when it changes.
    @Published var screenInfo = ScreenInfo()
    /// Whether Parcel's list (agents, projects) has arrived since the app opened: before that, "nothing" is not an answer.
    @Published var stateReady = false
    /// The watched agent's conversation is on its way (no word from the Mac about it yet).
    @Published var chatLoading = false
    /// Project icons, decoded once, by project root.
    @Published var icons: [String: UIImage] = [:]
    @Published var chat: [ChatMsg] = []
    /// Whether the watched agent keeps a conversation log at all (false: only the terminal view is useful).
    @Published var chatKnown = false
    /// How many turns the Mac sends of the watched conversation; "Earlier" asks for a hundred more.
    @Published var chatMax = 60
    /// The session the chat on screen came from.
    var chatSession: String?
    /// Project pages by root, and which command runs on which project.
    @Published var details: [String: ProjectDetail] = [:]
    @Published var busy: [String: String] = [:]
    @Published var watching: String?
    @Published var note: String?
    /// An agent to open (a tapped notification); the agents screen goes there and clears it.
    @Published var openAgent: String?
    @Published var pushToken: String? { didSet { sendToken() } }
    /// The prompts sent from this phone, newest first (50 at most), to reuse.
    @Published private(set) var history: [String] = UserDefaults.standard.stringArray(forKey: "prompt-history") ?? []
    /// Unsent text per agent, so leaving an agent and coming back keeps it.
    private(set) var drafts: [String: String] = UserDefaults.standard.dictionary(forKey: "drafts") as? [String: String] ?? [:]

    private var task: URLSessionWebSocketTask?
    private var session = URLSession(configuration: .default)
    private var retry: UInt64 = 1
    /// Network changes (Wi-Fi to cellular, back in range): the link is made again at once instead of after a pause.
    private let path = NWPathMonitor()
    private var pathKey: String?
    private var generation = 0
    /// Prompts typed while the link was down: sent, in order, as soon as it is back (agent id, text, when).
    private var draftSave: Task<Void, Never>?
    private var outbox: [(String, String, [PickedFile], Date?)] = []

    private init() {
        // Coming back to the front (Control Center, a notification pulled down, a system sheet) keeps a link that
        // is still up; only a dropped one is made again.
        NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in Task { @MainActor in self?.reconnectIfDown() } }
        path.pathUpdateHandler = { [weak self] p in
            // Its first report is the network as it is now: only a change after that makes the link again.
            let key = p.status == .satisfied ? p.availableInterfaces.map(\.name).joined(separator: ",") : ""
            Task { @MainActor in
                guard let self else { return }
                defer { self.pathKey = key }
                guard let was = self.pathKey, was != key, !key.isEmpty, UIApplication.shared.applicationState == .active else { return }
                self.retry = 1; self.connect()
            }
        }
        path.start(queue: .main)
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in Task { @MainActor in self?.disconnect() } }
        connect()
    }

    func pair(_ p: Pairing) { p.save(); pairing = p; state = PhoneState(); stateReady = false; connect() }
    func forget() { Pairing.forget(); pairing = nil; disconnect(); state = PhoneState(); stateReady = false; macOnline = false }

    func connect() {
        guard let p = pairing else { return }
        disconnect()
        generation += 1
        let gen = generation
        let t = session.webSocketTask(with: p.socketURL)
        // A long conversation is one frame; the 1 MB default would fail the receive, drop the link and loop on
        // reconnect (the app stuck "Connecting…").
        t.maximumMessageSize = 32 * 1024 * 1024
        task = t
        t.resume()
        connected = true
        receive(gen)
        ping(gen)
        send(.hello)
        sendToken()
        if let id = watching { send(.watch(id: id)) }
        // What was typed while away goes now.
        let queued = outbox; outbox = []
        for (id, text, files, at) in queued { send(.send(id: id, text: text, files: files)); confirmLater(at) }
        UIApplication.shared.applicationIconBadgeNumber = 0
    }

    func reconnectIfDown() { if task == nil || !connected { retry = 1; connect() } }

    /// The socket failed (a send, a ping, a receive): made again after a short pause that grows a little while it
    /// keeps failing, never past 8 s.
    private func dropped(_ gen: Int) {
        guard gen == generation else { return }
        connected = false
        macOnline = false
        let wait = retry
        retry = min(retry * 2, 8)
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: wait * 1_000_000_000)
            if gen == self.generation, UIApplication.shared.applicationState == .active { self.connect() }
        }
    }

    func disconnect() {
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
        connected = false
    }

    /// The push token, to the relay in the clear (it is the only party that can use it).
    private func sendToken() {
        guard let tok = pushToken, let t = task else { return }
        #if DEBUG
        let sandbox = true
        #else
        let sandbox = false
        #endif
        t.send(.string("{\"t\":\"token\",\"token\":\"\(tok)\",\"sandbox\":\(sandbox)}")) { _ in }
    }

    /// Frames are opened (AES) and decoded (JSON, a whole conversation at times) on a queue of their own, then
    /// applied on the main thread in the order they came: the screen never stalls on a big frame.
    private func receive(_ gen: Int) {
        guard let t = task, gen == generation else { return }
        let key = pairing?.key
        t.receive { [weak self] result in
            switch result {
            case .success(let m):
                linkDecodeQueue.async {
                    let incoming = Link.decode(m, key: key)
                    DispatchQueue.main.async { MainActor.assumeIsolated { self?.accept(incoming, gen) } }
                }
                DispatchQueue.main.async { MainActor.assumeIsolated {
                    guard let self, gen == self.generation else { return }
                    self.retry = 1
                    self.receive(gen)
                } }
            case .failure:
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.dropped(gen) } }
            }
        }
    }

    enum Incoming {
        case mac(online: Bool)
        case up(Up)
        /// A screen with what is read off it.
        case screen(id: String, lines: [String], info: ScreenInfo)
        /// Icons decoded to images.
        case icons([String: UIImage])
    }

    nonisolated static func decode(_ m: URLSessionWebSocketTask.Message, key: SymmetricKey?) -> Incoming? {
        switch m {
        case .string(let s):
            guard let d = s.data(using: .utf8), let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any], j["t"] as? String == "mac" else { return nil }
            return .mac(online: j["online"] as? Bool ?? false)
        case .data(let d):
            guard let key, let plain = Crypto.open(d, with: key), let up = try? JSONDecoder().decode(Up.self, from: plain) else { return nil }
            switch up {
            case .screen(let id, let lines): return .screen(id: id, lines: lines, info: ScreenInfo(lines))
            case .icons(let raw):
                var out: [String: UIImage] = [:]
                for (root, b64) in raw { if let data = Pairing.base64url(b64), let img = UIImage(data: data) { out[root] = img } }
                return .icons(out)
            default: return .up(up)
            }
        @unknown default: return nil
        }
    }

    private func accept(_ incoming: Incoming?, _ gen: Int) {
        guard gen == generation, let incoming else { return }
        switch incoming {
        case .mac(let on):
            if on && !macOnline { send(.hello) }
            if macOnline != on { macOnline = on }
        case .screen(let id, let lines, let info):
            guard id == watching else { return }
            if feed.lines != lines { feed.lines = lines }
            if info != screenInfo { screenInfo = info }
        case .icons(let new):
            icons.merge(new) { _, n in n }
        case .up(let up): apply(up)
        }
    }

    private func ping(_ gen: Int) {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 15_000_000_000)
            guard gen == generation, let t = task else { return }
            // A link that looks open but went dead (the network changed under it) shows on the ping.
            t.sendPing { [weak self] err in if err != nil { Task { @MainActor in self?.dropped(gen) } } }
            ping(gen)
        }
    }

    private func apply(_ up: Up) {
        switch up {
        case .icons, .screen: break
        case .state(let s):
                // An agent that just started waiting: a banner, even on another screen of the app.
                let before = Set(state.agents.filter { $0.state == 1 }.map(\.id))
                for a in s.agents where a.state == 1 && !before.contains(a.id) && !state.agents.isEmpty && a.id != watching {
                    let c = UNMutableNotificationContent(); let body = (a.ask ?? a.title).trimmingCharacters(in: .whitespacesAndNewlines)
                    c.title = a.project; c.body = body.isEmpty ? "The agent is waiting for you" : body; c.threadIdentifier = a.project; c.sound = .default
                    c.userInfo = ["agent": a.id]
                    UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "wait-\(a.id)", content: c, trigger: nil))
                }
                if !stateReady { stateReady = true }
                if s != state { state = s }
                if !macOnline { macOnline = true }
            case .project(let d): details[d.root] = d
            case .busy(let root, let what, let done): if done { busy.removeValue(forKey: root) } else { busy[root] = what }
            case .chat(let id, let messages, let session):
                guard id == watching else { return }
                if chatLoading { chatLoading = false }
                // A conversation never empties by itself: an empty list for the session already shown is a read
                // that missed (the Mac's log mid-write), not a cleared chat.
                // Nor does it blank while the Mac reconnects or looks the session up again (session nil for a moment):
                // only a different agent (watch) clears it.
                if messages.isEmpty, chat.contains(where: { !$0.pending }) { return }
                chatSession = session
                chatKnown = session != nil
                // What was sent from here stays until the log shows it: one more user turn with that text than
                // there was when it was sent (so a repeated "yes" is not taken for the earlier one).
                let lastUser = messages.last { $0.role == "user" }?.text
                let pending = chat.filter { p in
                    guard p.pending else { return false }
                    let key = Link.norm(p.text)
                    let seen = messages.filter { $0.role == "user" && Link.norm($0.text) == key }.count
                    if seen > p.pendingBase { return false }
                    // The log's window slid past the earlier copy as the new one came in: the last user turn is it.
                    if let l = lastUser, Link.norm(l) == key, let at = p.sentAt, Date().timeIntervalSince(at) > 8 { return false }
                    return true
                }
                let next = messages + pending
                if next != chat { chat = next }
            case .note(let text): note = text
            case .sent(let id, let text, let ok):
                guard id == watching else { return }
                let key = Link.norm(text)
                if ok { if let i = chat.firstIndex(where: { $0.pending && Link.norm($0.text) == key }) { chat[i].acked = true; chat[i].unconfirmed = false } }
                else { for i in chat.indices where chat[i].pending && Link.norm(chat[i].text) == key { chat[i].failed = true } }
        }
    }

    func send(_ d: Down) {
        guard let key = pairing?.key, let t = task, let sealed = Crypto.seal(d.json, with: key) else { note = "Not connected"; return }
        let gen = generation
        t.send(.data(sealed)) { [weak self] err in if err != nil { Task { @MainActor in self?.dropped(gen) } } }
    }

    /// Keys in order, a breath apart so the agent's screen takes each.
    func sendKeys(_ id: String, _ keys: [String]) {
        Task { @MainActor in
            for (i, k) in keys.enumerated() {
                if i > 0 { try? await Task.sleep(nanoseconds: 180_000_000) }
                send(.key(id: id, key: k))
            }
        }
    }

    func watch(_ id: String?) {
        // Watching the same agent again (the view came back) keeps its conversation until the Mac resends it.
        if id != watching {
            feed.lines = []; screenInfo = ScreenInfo(); chat = []; chatKnown = false; chatSession = nil; chatMax = 60
            chatLoading = id != nil
            // An older Mac says nothing when there is no conversation: not waited for longer than this.
            if let id { Task { @MainActor [weak self] in try? await Task.sleep(nanoseconds: 6_000_000_000); if self?.watching == id { self?.chatLoading = false } } }
        }
        watching = id
        send(.watch(id: id))
    }

    /// A prompt to the watched agent, shown at once as a pending bubble. The bubble turns into "Not delivered"
    /// when the Mac is away or says the terminal is gone, or when no word comes back in a few seconds.
    func sendPrompt(_ id: String, _ text: String, files: [PickedFile] = []) {
        // Photos show as image chips in the pending bubble, like the log's own "[image]" markers.
        let shown = files.isEmpty ? text : (files.map { $0.thumb != nil ? "[image]" : "📎 \($0.name)" } + [text]).filter { !$0.isEmpty }.joined(separator: " ")
        var m = ChatMsg(role: "user", text: shown, options: [], pending: true)
        let key = Link.norm(text)
        m.pendingBase = chat.filter { !$0.pending && $0.role == "user" && Link.norm($0.text) == key }.count
        m.sentAt = Date()
        chat.append(m)
        // The relay's "Mac offline" flickers while the Mac's own link reconnects: never refuse to send on it.
        // Without a socket at all the prompt waits in the outbox and goes when the link is back.
        guard task != nil else { outbox.append((id, text, files, m.sentAt)); return }
        send(.send(id: id, text: text, files: files))
        confirmLater(m.sentAt)
    }

    /// No word from the Mac about a sent prompt in a while: shown as unconfirmed (tap to send again). Only the
    /// Mac saying the terminal is gone marks it as not delivered.
    private func confirmLater(_ sentAt: Date?) {
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 15_000_000_000)
            guard let self else { return }
            for i in self.chat.indices where self.chat[i].pending && !self.chat[i].acked && self.chat[i].sentAt == sentAt { self.chat[i].unconfirmed = true }
        }
    }

    /// Asks the Mac for a hundred more turns of the watched conversation.
    func earlier(_ id: String) { chatMax += 100; send(.earlier(id: id)) }

    /// Sends a pending turn again (one that was not delivered).
    func resend(_ id: String, _ m: ChatMsg) {
        chat.removeAll { $0.pending && $0.sentAt == m.sentAt && Link.norm($0.text) == Link.norm(m.text) }
        sendPrompt(id, m.text)
    }

    /// Text as compared between a sent prompt and the log's copy of it (the log trims; line endings vary).
    static func norm(_ s: String) -> String { s.replacingOccurrences(of: "\r\n", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Whether the agent is at work (its state from Parcel: 0 working, 1 waiting for you, 2 idle).
    func agentWorking(_ id: String) -> Bool { state.agents.first { $0.id == id }?.state == 0 }

    func remember(_ prompt: String) {
        history.removeAll { $0 == prompt }
        history.insert(prompt, at: 0)
        if history.count > 50 { history.removeLast(history.count - 50) }
        UserDefaults.standard.set(history, forKey: "prompt-history")
    }

    func clearHistory() { history = []; UserDefaults.standard.removeObject(forKey: "prompt-history") }

    func setDraft(_ id: String, _ text: String) {
        guard drafts[id, default: ""] != text else { return }
        if text.isEmpty { drafts.removeValue(forKey: id) } else { drafts[id] = text }
        // Typing changes it every key: written once the hand rests (and kept in memory meanwhile).
        draftSave?.cancel()
        draftSave = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard !Task.isCancelled, let self else { return }
            UserDefaults.standard.set(self.drafts, forKey: "drafts")
        }
    }
}
