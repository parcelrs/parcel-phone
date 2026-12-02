import SwiftUI

// Moving between sessions without going back to the list: the card overview, the card that slides in while a
// session is swiped aside, the account menu of a session's tool, and the account limits line.

/// Every session as a card, grouped by project, in the Mac's order (the one used last first); tap one to go.
struct SessionSwitcher: View {
    @EnvironmentObject var link: Link
    @Environment(\.dismiss) private var dismiss
    let current: String
    let pick: (String) -> Void
    @State private var showNew = false

    struct Section: Identifiable { let id: String; let agents: [AgentInfo] }
    var sections: [Section] {
        var by: [String: [AgentInfo]] = [:]
        var order: [String] = []
        for a in link.state.agents { if by[a.project] == nil { order.append(a.project) }; by[a.project, default: []].append(a) }
        return order.map { Section(id: $0, agents: by[$0] ?? []) }
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 18) {
                        if sections.isEmpty {
                            ContentUnavailableView("No sessions", systemImage: "rectangle.stack", description: Text("Start an agent to see it here."))
                        }
                        ForEach(sections) { s in
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(spacing: 8) {
                                    ProjectBadge(name: s.id, image: link.state.projects.first { $0.name == s.id }.flatMap { link.icons[$0.root] }, size: 20)
                                    Text(s.id).font(.subheadline.weight(.semibold))
                                    Spacer()
                                    Text("\(s.agents.count)").font(.caption).foregroundStyle(.secondary)
                                }
                                .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
                                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                                    ForEach(s.agents) { a in
                                        SessionCard(agent: a, current: a.id == current) { pick(a.id); dismiss() }.id(a.id)
                                    }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 14).padding(.vertical, 10)
                }
                .onAppear { proxy.scrollTo(current, anchor: .center) }
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Sessions")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button { showNew = true } label: { Image(systemName: "plus") }.disabled(!link.macOnline).accessibilityLabel("New agent")
                }
            }
            .sheet(isPresented: $showNew) { NewAgentView(preset: nil) { a in pick(a.id); dismiss() } }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

/// One session in the overview: tool, what it is on, its state, and its question when it waits.
struct SessionCard: View {
    let agent: AgentInfo
    let current: Bool
    let open: () -> Void
    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    ToolBadge(tool: agent.agent, size: 20)
                    Text(agent.agent ?? "Agent").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    Spacer(minLength: 0)
                    if current { Image(systemName: "checkmark.circle.fill").font(.caption).foregroundStyle(.tint) }
                }
                Text(sessionTitle(agent)).font(.subheadline.weight(.medium)).foregroundStyle(.primary).lineLimit(2).multilineTextAlignment(.leading)
                if agent.state == 1, let ask = sessionAsk(agent) {
                    Text(ask).font(.caption).foregroundStyle(.orange).lineLimit(3).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                HStack(spacing: 5) {
                    StateDot(state: agent.state)
                    Text(stateName(agent.state)).font(.caption2).foregroundStyle(stateColor(agent.state)).lineLimit(1)
                    if !agent.branch.isEmpty { Text("· " + agent.branch).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 112, alignment: .topLeading)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(current ? Color.accentColor : agent.state == 1 ? Color.orange.opacity(0.6) : .clear, lineWidth: current ? 2 : 1.5))
            .contentShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(sessionSpoken(agent))
        .accessibilityAddTraits(current ? [.isButton, .isSelected] : .isButton)
        .accessibilityHint(current ? "The session on screen" : "Opens this session")
    }
}

/// What slides in beside the session being swiped away: the neighbour's name and state, until its
/// conversation arrives.
struct SessionPeek: View {
    @EnvironmentObject var link: Link
    let agent: AgentInfo
    var body: some View {
        VStack(spacing: 10) {
            ProjectBadge(name: agent.project, image: link.state.projects.first { $0.name == agent.project }.flatMap { link.icons[$0.root] }, size: 44)
            Text(agent.project).font(.headline)
            HStack(spacing: 6) { ToolBadge(tool: agent.agent, size: 18); Text(sessionTitle(agent)).font(.subheadline).lineLimit(2) }
            HStack(spacing: 5) { StateDot(state: agent.state); Text(stateName(agent.state)).font(.caption).foregroundStyle(stateColor(agent.state)) }
            if agent.state == 1, let ask = sessionAsk(agent) { Text(ask).font(.caption).foregroundStyle(.secondary).lineLimit(3).multilineTextAlignment(.center) }
        }
        .padding(.horizontal, 32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemGroupedBackground))
        .accessibilityHidden(true)
    }
}

func sessionTitle(_ a: AgentInfo) -> String { a.title.isEmpty || a.title == a.project ? (a.agent ?? "Agent") : a.title }
func sessionAsk(_ a: AgentInfo) -> String? {
    guard let t = a.ask?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
    return t
}
func sessionSpoken(_ a: AgentInfo) -> String {
    var s = "\(a.project), \(sessionTitle(a)), \(a.agent ?? "agent"), \(stateName(a.state))"
    if a.state == 1, let ask = sessionAsk(a) { s += ", asks: \(ask)" }
    return s
}

/// The session's tool account: who is signed in, the limits, and the saved accounts to switch to.
struct AccountMenu: View {
    @EnvironmentObject var link: Link
    let tool: ToolAccounts
    var active: String { tool.saved.first { $0.active == true }?.profile ?? tool.profile ?? "" }
    var body: some View {
        Menu {
            Section {
                if tool.saved.isEmpty {
                    Text(tool.account ?? "Not signed in")
                } else {
                    ForEach(tool.saved) { s in
                        let on = s.active == true
                        let l = accountLimits(s.usage ?? (on ? tool.usage : nil), asOf: s.as_of, active: on)
                        Button {
                            guard !on else { return }
                            link.send(.account(tool: tool.tool, profile: s.profile)); link.note = "Switching \(tool.tool) to \(s.profile)…"
                        } label: {
                            if on { Label(s.profile, systemImage: "checkmark") } else { Text(s.profile) }
                            Text("\(s.account) · \(l.text)")
                        }
                        .accessibilityLabel("\(s.profile), \(s.account), \(l.text)")
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
            } header: { Text("\(tool.title ?? tool.tool) account") }
            if tool.saved.isEmpty, let u = tool.usage { Section { Text(accountLimits(u, asOf: nil, active: true).text) } }
        } label: {
            Image(systemName: "person.crop.circle").font(.callout)
        }
        .accessibilityLabel("Account")
        .accessibilityValue(active.isEmpty ? (tool.account ?? "Not signed in") : active)
        .accessibilityHint("Shows the saved accounts to switch to")
    }
}

/// One account's limits in a line: "5h 50% used · resets 00:09 · week 38%", with when they were read for an
/// account not in use; amber from 70 %, red from 90 %.
func accountLimits(_ u: AccountUsage?, asOf: Double?, active: Bool, now: Date = Date()) -> (text: String, color: Color) {
    guard let u, u.five_hour_percent != nil || u.week_percent != nil else { return ("Limits show once it has been in use", .secondary) }
    var parts: [String] = []
    var worst = 0.0
    if var five = u.five_hour_percent {
        let reset = u.five_hour_resets_at.flatMap(parseISODate)
        // The window rolled over since the limits were read: nothing used in it yet.
        if let r = reset, r <= now { five = 0 }
        worst = max(worst, five)
        var p = "5h \(Int(five.rounded()))% used"
        if let r = reset, r > now { p += " · resets " + r.formatted(Calendar.current.isDate(r, inSameDayAs: now) ? .dateTime.hour().minute() : .dateTime.weekday(.abbreviated).hour().minute()) }
        parts.append(p)
    }
    if let w = u.week_percent { worst = max(worst, w); parts.append("week \(Int(w.rounded()))%") }
    if !active, let t = asOf, t > 0 { parts.append(agoText(Date(timeIntervalSince1970: t), now: now)) }
    return (parts.joined(separator: " · "), worst >= 90 ? .red : worst >= 70 ? .orange : .secondary)
}

func agoText(_ d: Date, now: Date = Date()) -> String {
    let s = max(0, now.timeIntervalSince(d))
    if s < 60 { return "just now" }
    if s < 3600 { return "\(Int(s / 60)) min ago" }
    if s < 86400 { return "\(Int(s / 3600)) h ago" }
    return "\(Int(s / 86400)) d ago"
}

func parseISODate(_ s: String) -> Date? {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let d = f.date(from: s) { return d }
    f.formatOptions = [.withInternetDateTime]
    return f.date(from: s)
}

/// Areas that scroll sideways themselves (code blocks, tables): a swipe that starts there is theirs, not a
/// move to the next session. Frames in the global space.
struct NoSwipeZones: PreferenceKey {
    static var defaultValue: [CGRect] = []
    static func reduce(value: inout [CGRect], nextValue: () -> [CGRect]) { value.append(contentsOf: nextValue()) }
}

extension View {
    func noSessionSwipe() -> some View {
        background(GeometryReader { g in Color.clear.preference(key: NoSwipeZones.self, value: [g.frame(in: .global)]) })
    }
}

/// What the session swipe keeps between gesture callbacks without redrawing the view: the axis it locked to
/// and the sideways-scrolling areas on screen.
final class SwipeTracker {
    var zones: [CGRect] = []
    var horizontal = false
}
