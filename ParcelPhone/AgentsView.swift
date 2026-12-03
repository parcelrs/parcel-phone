import SwiftUI

/// Agents, one card per project with that project's agents inside; projects with someone waiting first.
struct AgentsView: View {
    @EnvironmentObject var link: Link
    @State private var showNew = false
    @State private var showSettings = false
    @State private var path: NavigationPath = NavigationPath()

    struct Group: Identifiable { let id: String; let project: String; let agents: [AgentInfo]; var rank: Int { agents.map { $0.state == 1 ? 0 : $0.state == 0 ? 1 : 2 }.min() ?? 2 } }
    var groups: [Group] {
        // The order the Mac lists them in (its tabs), projects as they first appear: a session keeps its place
        // while its state changes; a waiting one is marked, not moved.
        var by: [String: [AgentInfo]] = [:]
        var order: [String] = []
        for a in link.state.agents { if by[a.project] == nil { order.append(a.project) }; by[a.project, default: []].append(a) }
        return order.map { Group(id: $0, project: $0, agents: by[$0] ?? []) }
    }
    var waiting: Int { link.state.agents.filter { $0.state == 1 }.count }

    private func openPendingAgent() {
        guard let id = link.openAgent, let a = link.state.agents.first(where: { $0.id == id }) else { return }
        link.openAgent = nil
        path = NavigationPath()
        path.append(a)
    }

    var body: some View {
        NavigationStack(path: $path) {
            let groups = self.groups
            return ScrollView {
                LazyVStack(spacing: 12) {
                    if !link.macOnline { StatusCard(connected: link.connected) }
                    else if !link.stateReady { VStack(spacing: 10) { ProgressView(); Text("Loading agents…").font(.callout).foregroundStyle(.secondary) }.frame(maxWidth: .infinity).padding(.top, 60) }
                    else if groups.isEmpty { EmptyCard(action: { showNew = true }) }
                    ForEach(groups) { g in ProjectCard(group: g, icon: link.state.projects.first { $0.name == g.project }.flatMap { link.icons[$0.root] }, open: { a in path.append(a) }, openProject: { if let p = link.state.projects.first(where: { $0.name == g.project }) { path.append(p) } }) }
                }.padding(.horizontal, 14).padding(.vertical, 10)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle(waiting > 0 ? "\(waiting) waiting" : "Parcel")
            .navigationDestination(for: AgentInfo.self) { a in SessionView(id: a.id) }
            // A tapped notification: straight to that agent, once the Mac's list has it (cold start).
            .onReceive(link.$openAgent) { _ in openPendingAgent() }
            .onChange(of: link.state.agents.map(\.id)) { _, _ in openPendingAgent() }
            .navigationDestination(for: ProjectInfo.self) { p in ProjectView(project: p) }
            .navigationDestination(for: String.self) { page in if page == "projects" { ProjectsView() } else { AccountsView() } }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Button { path.append("projects") } label: { Label("Projects", systemImage: "folder") }
                        Button { path.append("accounts") } label: { Label("Accounts", systemImage: "person.crop.circle") }
                        Divider()
                        Button { showSettings = true } label: { Label("Settings", systemImage: "gearshape") }
                    } label: { Image(systemName: "line.3.horizontal") }
                }
                ToolbarItem(placement: .topBarTrailing) { Button { showNew = true } label: { Image(systemName: "plus.circle.fill").font(.title3) }.disabled(!link.macOnline) }
            }
            .sheet(isPresented: $showNew) { NewAgentView(preset: nil) { a in path.append(a) } }
            .sheet(isPresented: $showSettings) { NavigationStack { SettingsView().toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showSettings = false } } } } }
            .refreshable { link.connect() }
        }
    }
}

/// A project with its agents as rows; the row says what the agent is on and its state.
struct ProjectCard: View {
    let group: AgentsView.Group
    var icon: UIImage? = nil
    let open: (AgentInfo) -> Void
    let openProject: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: openProject) {
                HStack(spacing: 10) {
                    ProjectBadge(name: group.project, image: icon)
                    Text(group.project).font(.headline).foregroundStyle(.primary)
                    Spacer()
                    Text("\(group.agents.count)").font(.caption).foregroundStyle(.secondary)
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).padding(.bottom, 10)
            ForEach(group.agents) { a in
                Button { open(a) } label: {
                    HStack(spacing: 10) {
                        ToolBadge(tool: a.agent, size: 24)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(a.title.isEmpty || a.title == a.project ? (a.agent ?? "Agent") : a.title).font(.subheadline).foregroundStyle(.primary).lineLimit(2)
                            if a.state == 1, let ask = a.ask?.trimmingCharacters(in: .whitespacesAndNewlines), !ask.isEmpty {
                                Text(ask).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            }
                            // A second opinion under way (not the offer of one: that is in the session).
                            if let r = a.review, r.tone != "offer" {
                                Label(r.text, systemImage: "person.2").font(.caption).foregroundStyle(r.needsYou ? Color.orange : .secondary).lineLimit(1)
                            }
                            HStack(spacing: 5) {
                                StateDot(state: a.state)
                                Text(stateName(a.state)).font(.caption).foregroundStyle(stateColor(a.state))
                                if !a.branch.isEmpty { Text("· " + a.branch).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                            }
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                    }
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
                }.buttonStyle(.plain)
                if a.id != group.agents.last?.id { Divider() }
            }
        }
        .card()
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(group.rank == 0 ? Color.orange.opacity(0.55) : .clear, lineWidth: 1.5))
    }
}

struct StatusCard: View {
    let connected: Bool
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: connected ? "desktopcomputer.trianglebadge.exclamationmark" : "antenna.radiowaves.left.and.right").font(.title2).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(connected ? "Your Mac is offline" : "Connecting…").font(.headline)
                Text(connected ? "Open Parcel on the Mac; it reconnects by itself." : "Reaching the relay.").font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
        }.card()
    }
}

struct EmptyCard: View {
    let action: () -> Void
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "sparkles").font(.title).foregroundStyle(.secondary)
            Text("No agents running").font(.headline)
            Text("Start one in any project; it keeps working on the Mac while you're away.").font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button("New agent", action: action).buttonStyle(.borderedProminent)
        }.frame(maxWidth: .infinity).card()
    }
}

/// Projects: every folder Parcel knows, searchable; tap to start an agent there.
struct ProjectsView: View {
    @EnvironmentObject var link: Link
    @State private var query = ""
    @State private var starting: ProjectInfo?
    /// The workspace shown (nil: every project), picked from the chips or by swiping the list sideways.
    @State private var workspace: String?
    /// "added" (the Mac's own order, the default), "used" (last used first) or "name".
    @AppStorage("projectsSort") private var sort = "added"
    /// "all" or "agents" (only projects with an agent open).
    @AppStorage("projectsFilter") private var filter = "all"
    /// The Mac's workspaces that list a project, in its order.
    var workspaces: [String] {
        let used = Set(link.state.projects.compactMap(\.workspace))
        let ordered = link.state.workspaces.filter { used.contains($0) }
        return ordered.isEmpty ? Array(used).sorted() : ordered
    }
    var projects: [ProjectInfo] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        // One workspace when one is picked; only those with agents when so filtered.
        let withAgents = Set(link.state.agents.map(\.project))
        var all = link.state.projects.filter { (workspace == nil || $0.workspace == workspace) && (filter != "agents" || withAgents.contains($0.name)) }
        switch sort {
        case "used": all.sort { ($0.used ?? 0) > ($1.used ?? 0) }
        case "name": all.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        default: if all.contains(where: { $0.order != nil }) { all.sort { ($0.order ?? .max) < ($1.order ?? .max) } }
        }
        return q.isEmpty ? all : all.filter { $0.name.lowercased().contains(q) || $0.root.lowercased().contains(q) }
    }
    var body: some View {
        Group {
            List(projects) { p in
                let running = link.state.agents.filter { $0.project == p.name }.count
                NavigationLink(value: p) {
                    HStack(spacing: 12) {
                        ProjectBadge(name: p.name, image: link.icons[p.root])
                        VStack(alignment: .leading, spacing: 2) { Text(p.name).foregroundStyle(.primary); Text(shortPath(p.root)).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                        Spacer()
                        if running > 0 { Text("\(running)").font(.caption).padding(.horizontal, 7).padding(.vertical, 2).background(Color(.tertiarySystemFill), in: Capsule()) }
                        Button { starting = p } label: { Image(systemName: "plus.circle").foregroundStyle(.tint) }.buttonStyle(.borderless)
                    }
                }
            }
            .searchable(text: $query, prompt: "Search projects")
            // Workspaces: chips under the title; a sideways swipe on the list steps through them, round the ends.
            .safeAreaInset(edge: .top) {
                if workspaces.count > 1 {
                    ScrollViewReader { proxy in
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach([String?.none] + workspaces.map { Optional($0) }, id: \.self) { w in
                                    let on = workspace == w
                                    Button { withAnimation(.snappy) { workspace = w } } label: {
                                        Text(w ?? "All").font(.subheadline.weight(on ? .semibold : .regular))
                                            .padding(.horizontal, 12).padding(.vertical, 6)
                                            .background(on ? Color.accentColor.opacity(0.16) : Color(.tertiarySystemFill), in: Capsule())
                                            .foregroundStyle(on ? Color.accentColor : .primary)
                                    }
                                    .buttonStyle(.plain).id(w ?? "")
                                    .accessibilityAddTraits(on ? .isSelected : [])
                                }
                            }
                            .padding(.horizontal, 16).padding(.vertical, 6)
                        }
                        .background(.bar)
                        .onChange(of: workspace) { _, w in withAnimation { proxy.scrollTo(w ?? "", anchor: .center) } }
                    }
                }
            }
            .simultaneousGesture(DragGesture(minimumDistance: 30).onEnded { g in
                guard workspaces.count > 1, abs(g.translation.width) > abs(g.translation.height) * 2, abs(g.translation.width) > 60 else { return }
                let all: [String?] = [nil] + workspaces.map { Optional($0) }
                let i = all.firstIndex(where: { $0 == workspace }) ?? 0
                let next = g.translation.width < 0 ? (i + 1) % all.count : (i + all.count - 1) % all.count
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                withAnimation(.snappy) { workspace = all[next] }
            })
            .overlay {
                if !link.stateReady {
                    // The Mac's list hasn't arrived: a spinner, not "no projects".
                    VStack(spacing: 10) { ProgressView(); Text(link.macOnline ? "Loading projects…" : link.connected ? "Waiting for your Mac…" : "Connecting…").font(.callout).foregroundStyle(.secondary) }
                } else if projects.isEmpty { ContentUnavailableView(query.isEmpty ? (filter == "agents" ? "No project has an agent" : "No projects yet") : "No matches", systemImage: "folder", description: Text(query.isEmpty ? (link.macOnline ? "Open Parcel on the Mac to see them here." : "Your Mac is offline.") : "")) }
            }
            .navigationTitle("Projects")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Picker("Sort by", selection: $sort) {
                            Text("Order added").tag("added")
                            Text("Last used").tag("used")
                            Text("Name").tag("name")
                        }
                        Picker("Show", selection: $filter) {
                            Text("All projects").tag("all")
                            Text("With agents").tag("agents")
                        }
                    } label: {
                        Image(systemName: sort == "added" && filter == "all" ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                    }
                    .accessibilityLabel("Sort and filter")
                }
            }
            .animation(.snappy, value: sort)
            .animation(.snappy, value: filter)
            .sheet(item: $starting) { p in NewAgentView(preset: p) { _ in } }
        }
    }
}

/// Accounts: each tool's account and limits, with the saved accounts to switch to when one runs out.
struct AccountsView: View {
    @EnvironmentObject var link: Link
    var body: some View {
        Group {
            ScrollView {
                LazyVStack(spacing: 12) {
                    if link.state.accounts.isEmpty { Text("No saved accounts. Install aisw on the Mac and save accounts there.").font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: .infinity).card() }
                    ForEach(link.state.accounts) { t in AccountCard(tool: t) }
                }.padding(.horizontal, 14).padding(.vertical, 10)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Accounts")
        }
    }
}

struct AccountCard: View {
    @EnvironmentObject var link: Link
    let tool: ToolAccounts
    var body: some View {
        let active = tool.saved.first { $0.active == true }?.profile ?? ""
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                ToolBadge(tool: tool.tool, size: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(tool.title ?? tool.tool).font(.headline)
                    Text(tool.account ?? "Not signed in").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
            }
            if let u = tool.usage { LimitBars(usage: u) }
            if !tool.saved.isEmpty {
                Text(tool.saved.count > 1 ? "Switch to" : "Saved account").font(.caption).foregroundStyle(.secondary)
                ForEach(tool.saved) { s in
                    let l = accountLimits(s.usage ?? (s.active == true ? tool.usage : nil), asOf: s.as_of, active: s.active == true)
                    Button {
                        guard s.active != true else { return }
                        link.send(.account(tool: tool.tool, profile: s.profile)); link.note = "Switching \(tool.tool) to \(s.profile)…"
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack { Text(s.profile).fontWeight(s.active == true ? .semibold : .regular); Text(s.account).font(.caption).foregroundStyle(.secondary).lineLimit(1); Spacer(); if s.active == true { Image(systemName: "checkmark").foregroundStyle(.tint) } }
                            Text(l.text).font(.caption2).monospacedDigit().foregroundStyle(l.color).lineLimit(2)
                        }
                        .padding(.vertical, 6).contentShape(Rectangle())
                    }.buttonStyle(.plain).foregroundStyle(.primary)
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(s.active == true ? .isSelected : [])
                    .accessibilityHint(s.active == true ? "" : "Switches \(tool.title ?? tool.tool) to this account")
                    if s.id != tool.saved.last?.id { Divider() }
                }
            }
        }.card()
        let _ = active
    }
}

struct LimitBars: View {
    let usage: AccountUsage
    var body: some View {
        HStack(spacing: 12) {
            // A window that rolled over since the read has nothing used yet.
            if let p = usage.five_hour_percent { bar("5 h", (usage.five_hour_resets_at.flatMap(parseISODate).map { $0 <= Date() } ?? false) ? 0 : p) }
            if let p = usage.week_percent { bar("Week", p) }
        }
    }
    func bar(_ name: String, _ pct: Double) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack { Text(name).font(.caption2).foregroundStyle(.secondary); Spacer(); Text("\(Int(pct))%").font(.caption2.monospacedDigit()).foregroundStyle(pct >= 90 ? .red : pct >= 70 ? .orange : .secondary) }
            ProgressView(value: min(pct, 100), total: 100).tint(pct >= 90 ? .red : pct >= 70 ? .orange : .accentColor)
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject var link: Link
    @AppStorage("return-sends") private var returnSends = true
    var body: some View {
        Group {
            Form {
                Section("Dictation") {
                    Picker("Language", selection: Binding(get: { Dictation.languages.first { Dictation.languageId.hasPrefix(String($0.0.prefix(2))) }?.0 ?? "en-US" }, set: { Dictation.languageId = $0 })) {
                        ForEach(Dictation.languages, id: \.0) { l in Text(l.1).tag(l.0) }
                    }
                }
                Section {
                    Toggle("Return key sends", isOn: $returnSends)
                } header: { Text("Composer") } footer: { Text(returnSends ? "Return sends the message; the ↵ key in the key bar starts a new line." : "Return starts a new line; send with the arrow button.") }
                Section("Relay") {
                    LabeledContent("Address", value: link.pairing?.relay.host ?? "")
                    LabeledContent("Link", value: link.connected ? "Open" : "Closed")
                    LabeledContent("Mac", value: link.macOnline ? "Online" : "Offline")
                    LabeledContent("Push", value: link.pushToken == nil ? "Off" : "On")
                }
                Section { Button("Forget this pairing", role: .destructive) { link.forget() } } footer: { Text("Pair again by scanning the code in Parcel › Settings › Phone.") }
            }
            .navigationTitle("Settings")
        }
    }
}
