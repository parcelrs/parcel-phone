// The messages Parcel and the phone exchange (see Parcel's src/companion.rs); JSON, encrypted as a whole.
import Foundation
import UIKit

struct AgentInfo: Codable, Identifiable, Equatable, Hashable {
    let id: String
    let project: String
    let title: String
    /// 0 working, 1 waiting for you, 2 idle.
    let state: Int
    let agent: String?
    let branch: String
    /// What the agent asks when it waits (state 1); absent from older Macs.
    var ask: String? = nil
    /// The second opinion it takes part in, or one it can be given now; absent from older Macs.
    var review: ReviewInfo? = nil
}

/// A second opinion as the Mac describes it on an agent: a line, how it reads ("offer", "working", "waiting",
/// "ready", "undecided"), what can be done now ("start", "stop", "send", "dismiss", "more", "finish") and the
/// other agent's session.
struct ReviewInfo: Codable, Equatable, Hashable {
    let text: String
    let tone: String
    let actions: [String]
    var other: String? = nil
    /// Wants the person: an agent waits in it, or it stopped to ask.
    var needsYou: Bool { tone == "waiting" || tone == "undecided" || tone == "ready" }
}

struct ProjectInfo: Codable, Identifiable, Equatable, Hashable {
    var id: String { root }
    let root: String
    let name: String
    /// A 64 px PNG in base64url, when the project has an icon or a stack logo.
    var icon: String?
    /// The workspace it is listed in on the Mac.
    var workspace: String?
    /// Its place in the Mac's own list (the order projects were added) and when it was last used (seconds
    /// since the epoch, 0 never); older Macs send neither.
    var order: Int?
    var used: Int?
}

struct SavedAccount: Codable, Identifiable, Equatable {
    var id: String { profile }
    let profile: String
    let account: String
    let active: Bool?
    /// This account's limits, as last read; the active account's are live. Absent from older Macs.
    var usage: AccountUsage? = nil
    /// When those limits were read, in seconds since the epoch.
    var as_of: Double? = nil
}

struct AccountUsage: Codable, Equatable {
    let five_hour_percent: Double?
    let five_hour_resets_at: String?
    let week_percent: Double?
}

struct ToolAccounts: Codable, Identifiable, Equatable {
    var id: String { tool }
    let tool: String
    let title: String?
    let logged_in: Bool?
    let account: String?
    let profile: String?
    let usage: AccountUsage?
    let saved: [SavedAccount]
}

struct PhoneState: Codable, Equatable {
    var agents: [AgentInfo] = []
    var projects: [ProjectInfo] = []
    var tools: [String] = []
    var accounts: [ToolAccounts] = []
    /// The Mac's workspaces, in its order.
    var workspaces: [String] = []
}

/// One turn of the agent's conversation, from its own log.
/// Every field past `role` / `text` is optional on the wire, so older Macs (no `id` / `answered` / `answer`) still decode.
struct ChatMsg: Decodable, Equatable {
    /// "user", "assistant", "tool" or "question".
    let role: String
    let text: String
    var options: [String] = []
    /// The tool call's id (tool and question turns); several questions of one call share it.
    var callId: String? = nil
    /// A question that got its answer.
    var answered: Bool = false
    /// What was chosen, when the log says.
    var answer: String? = nil
    /// Sent from here and not yet seen in the log.
    var pending: Bool = false
    /// For a pending turn: how many user turns with the same text the log had when it was sent, and when.
    var pendingBase: Int = 0
    /// A pending turn the Mac did not take (its terminal is gone, or no word came back in time): tap to send again.
    var failed: Bool = false
    /// No word from the Mac in time: it may have gone through (an older Parcel never answers); tap to send again.
    var unconfirmed: Bool = false
    /// The Mac said the turn reached the agent; the log's copy is on its way.
    var acked: Bool = false
    var sentAt: Date? = nil

    enum CodingKeys: String, CodingKey { case role, text, options, id, answered, answer }
    init(role: String, text: String, options: [String] = [], pending: Bool = false) { self.role = role; self.text = text; self.options = options; self.pending = pending }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        role = (try? c.decodeIfPresent(String.self, forKey: .role)) ?? "assistant"
        text = (try? c.decodeIfPresent(String.self, forKey: .text)) ?? ""
        options = (try? c.decodeIfPresent([String].self, forKey: .options)) ?? []
        callId = (try? c.decodeIfPresent(String.self, forKey: .id)) ?? nil
        answered = (try? c.decodeIfPresent(Bool.self, forKey: .answered)) ?? false
        answer = (try? c.decodeIfPresent(String.self, forKey: .answer)) ?? nil
        if answer?.isEmpty == true { answer = nil }
    }

    var isUnansweredQuestion: Bool { role == "question" && !answered }
}

/// A project's git and deploy picture, for its page.
struct ProjectDetail: Codable, Equatable {
    var root = ""; var name = ""; var branch = ""; var base = ""
    var worktrees: [WorktreeInfo] = []
    var ahead = 0; var behind = 0; var behind_base = 0
    var staged = 0; var unstaged = 0; var untracked = 0; var conflicts = 0
    var has_remote = false; var has_upstream = false
    var changes: [ChangeInfo] = []
    var pr: PrInfo?
    var merged = false
    var commits: [CommitInfo] = []
    var deploys: [DeployInfo] = []
    var servers: [ServerInfo] = []
    var merge_methods: [String] = []
    var web_url: String?
    var dirty: Int { staged + unstaged + untracked + conflicts }
}
struct WorktreeInfo: Codable, Equatable, Identifiable { var id: String { path }; let path: String; let name: String; let branch: String; let main: Bool; let current: Bool }
struct ChangeInfo: Codable, Equatable, Identifiable { var id: String { path }; let path: String; let status: String; let staged: Bool }
struct PrInfo: Codable, Equatable { let number: Int; let title: String; let url: String; let draft: Bool; let checks: String; let checks_name: String; let merge_state: String; let review: String }
struct CommitInfo: Codable, Equatable, Identifiable { var id: String { short }; let short: String; let subject: String; let when: String; let pushed: Bool }
struct DeployInfo: Codable, Equatable, Identifiable { let id: String; let name: String; let kind: String; let commands: [DeployCommand] }
struct DeployCommand: Codable, Equatable, Identifiable { var id: String { label }; let label: String; let command: String; let production: Bool; let primary: Bool }
struct ServerInfo: Codable, Equatable, Identifiable { var id: Int { Int(pid) }; let pid: UInt32; let port: Int; let name: String; let command: String; let uptime: Int }

/// Parcel → phone.
enum Up: Decodable {
    case project(ProjectDetail)
    case busy(root: String, what: String, done: Bool)
    case state(PhoneState)
    /// Project icons by root (64 px PNG, base64url), sent once each.
    case icons([String: String])
    case screen(id: String, lines: [String])
    case chat(id: String, messages: [ChatMsg], session: String?)
    case note(String)
    /// A prompt sent from here reached the agent (or could not).
    case sent(id: String, text: String, ok: Bool)

    private enum Keys: String, CodingKey { case t, agents, projects, tools, accounts, workspaces, id, lines, text, messages, session, root, what, done, ok, icons }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        switch try c.decode(String.self, forKey: .t) {
        case "state":
            var s = PhoneState()
            s.agents = try c.decodeIfPresent([AgentInfo].self, forKey: .agents) ?? []
            s.projects = try c.decodeIfPresent([ProjectInfo].self, forKey: .projects) ?? []
            s.tools = try c.decodeIfPresent([String].self, forKey: .tools) ?? []
            s.accounts = try c.decodeIfPresent([ToolAccounts].self, forKey: .accounts) ?? []
            s.workspaces = (try? c.decodeIfPresent([String].self, forKey: .workspaces)) ?? []
            self = .state(s)
        case "icons": self = .icons(try c.decode([String: String].self, forKey: .icons))
        case "screen": self = .screen(id: try c.decode(String.self, forKey: .id), lines: try c.decode([String].self, forKey: .lines))
        case "project": self = .project(try ProjectDetail(from: decoder))
        case "busy": self = .busy(root: try c.decode(String.self, forKey: .root), what: try c.decode(String.self, forKey: .what), done: try c.decode(Bool.self, forKey: .done))
        case "chat": self = .chat(id: try c.decode(String.self, forKey: .id), messages: try c.decode([ChatMsg].self, forKey: .messages), session: try c.decodeIfPresent(String.self, forKey: .session))
        case "note": self = .note(try c.decode(String.self, forKey: .text))
        case "sent": self = .sent(id: try c.decode(String.self, forKey: .id), text: try c.decode(String.self, forKey: .text), ok: try c.decode(Bool.self, forKey: .ok))
        default: throw DecodingError.dataCorruptedError(forKey: .t, in: c, debugDescription: "unknown message")
        }
    }
}

/// Phone → Parcel.
/// A photo or file picked to go with a prompt: the Mac saves it and hands its path to the agent.
struct PickedFile: Identifiable, Equatable {
    let id = UUID()
    let name: String
    let data: Data
    /// A small preview for photos.
    var thumb: UIImage?
    static func == (a: PickedFile, b: PickedFile) -> Bool { a.id == b.id }
}

enum Down {
    case hello
    case send(id: String, text: String, files: [PickedFile] = [])
    case key(id: String, key: String)
    case watch(id: String?)
    case earlier(id: String)
    case new(root: String, tool: String, text: String)
    case account(tool: String, profile: String)
    case inspect(root: String)
    case git(root: String, action: String, arg: String)
    case review(id: String, action: String)

    var json: Data {
        var d: [String: Any]
        switch self {
        case .hello: d = ["t": "hello"]
        case .send(let id, let text, let files):
            d = ["t": "send", "id": id, "text": text]
            if !files.isEmpty { d["files"] = files.map { ["name": $0.name, "data": $0.data.base64EncodedString()] } }
        case .key(let id, let key): d = ["t": "key", "id": id, "key": key]
        case .watch(let id): d = ["t": "watch", "id": id ?? NSNull()]
        case .earlier(let id): d = ["t": "earlier", "id": id]
        case .new(let root, let tool, let text): d = ["t": "new", "root": root, "tool": tool, "text": text]
        case .account(let tool, let profile): d = ["t": "account", "tool": tool, "profile": profile]
        case .inspect(let root): d = ["t": "inspect", "root": root]
        case .git(let root, let action, let arg): d = ["t": "git", "root": root, "action": action, "arg": arg]
        case .review(let id, let action): d = ["t": "review", "id": id, "action": action]
        }
        return (try? JSONSerialization.data(withJSONObject: d)) ?? Data()
    }
}

/// A choice the agent's screen offers, read off its last lines: numbered options, yes/no, "press Enter".
struct QuickReply: Identifiable, Equatable {
    let id: String
    let label: String
    /// Keys to send in order.
    let keys: [String]

    /// Compiled once: parsing runs on every screen that arrives.
    private static let option = try! NSRegularExpression(pattern: #"^\s*[❯>›]?\s*(\d)[.)]\s+(.{1,80}?)\s*$"#)

    static func parse(_ lines: [String]) -> [QuickReply] {
        let tail = lines.suffix(16)
        var out: [QuickReply] = []
        let option = QuickReply.option
        for l in tail {
            if let m = option.firstMatch(in: l, range: NSRange(l.startIndex..., in: l)), let n = Range(m.range(at: 1), in: l), let t = Range(m.range(at: 2), in: l) {
                let num = String(l[n]); let text = String(l[t])
                if !out.contains(where: { $0.id == "opt\(num)" }) { out.append(QuickReply(id: "opt\(num)", label: "\(num) · \(text)", keys: [num, "enter"])) }
            }
        }
        if !out.isEmpty { return out }
        let joined = tail.joined(separator: " ").lowercased()
        if joined.contains("(y/n)") || joined.contains("[y/n]") || joined.contains("yes/no") { return [QuickReply(id: "yes", label: "Yes", keys: ["y", "enter"]), QuickReply(id: "no", label: "No", keys: ["n", "enter"])] }
        if joined.contains("press enter") || joined.contains("enter to continue") { return [QuickReply(id: "continue", label: "Continue", keys: ["enter"])] }
        return []
    }
}

/// What the phone reads off the agent's screen, worked out once when a screen arrives (off the main thread) so
/// the views never parse it: the choices it offers and Claude Code's mode footer.
struct ScreenInfo: Equatable {
    var replies: [QuickReply] = []
    var bypass = false, acceptEdits = false, plan = false, shortcuts = false

    init() {}
    init(_ lines: [String]) {
        replies = QuickReply.parse(lines)
        let tail = lines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.suffix(12).joined(separator: " ").lowercased()
        bypass = tail.contains("bypass permissions")
        acceptEdits = tail.contains("accept edits")
        plan = tail.contains("plan mode")
        shortcuts = tail.contains("for shortcuts") || tail.contains("shift+tab")
    }
}

/// The watched agent's screen, apart from `Link`: it changes twice a second while the agent works, and only the
/// terminal view shows it, so nothing else is redrawn with it.
@MainActor
final class ScreenFeed: ObservableObject {
    @Published var lines: [String] = []
}
