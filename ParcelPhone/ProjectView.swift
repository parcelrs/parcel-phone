import SwiftUI

/// A project's page: branch and worktrees, what changed, commit / push / update, the pull request and its
/// checks, recent commits, deploy targets and dev servers. Every action goes to the Mac.
struct ProjectView: View {
    @EnvironmentObject var link: Link
    let project: ProjectInfo
    @State private var commitMessage = ""
    @State private var showCommit = false
    @State private var showPr = false
    @State private var prTitle = ""
    @State private var confirmDeploy: (DeployInfo, DeployCommand)?
    @State private var confirmDiscard = false
    @State private var showNew = false
    @State private var path: [AgentInfo] = []

    var d: ProjectDetail? { link.details[project.root] }
    var busy: String? { link.busy[project.root] }
    var agents: [AgentInfo] { link.state.agents.filter { $0.project == project.name } }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 12) {
                if let d {
                    branchCard(d)
                    if !agents.isEmpty { agentsCard }
                    changesCard(d)
                    prCard(d)
                    if !d.deploys.isEmpty { deployCard(d) }
                    if !d.servers.isEmpty { serversCard(d) }
                    commitsCard(d)
                } else {
                    HStack { ProgressView(); Text("Reading the project…").foregroundStyle(.secondary) }.frame(maxWidth: .infinity).card()
                }
            }.padding(.horizontal, 14).padding(.vertical, 10)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(project.name)
        .navigationBarTitleDisplayMode(.large)
        .navigationDestination(for: AgentInfo.self) { a in SessionView(id: a.id) }
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button { showNew = true } label: { Image(systemName: "plus.circle.fill").font(.title3) } } }
        .sheet(isPresented: $showNew) { NewAgentView(preset: project) { a in path.append(a) } }
        .onAppear { link.send(.inspect(root: project.root)) }
        .refreshable { link.send(.inspect(root: project.root)) }
        .alert("Commit", isPresented: $showCommit) {
            TextField("What changed", text: $commitMessage)
            Button("Commit") { git("commit", commitMessage); commitMessage = "" }
            Button("Commit and push") { git("commit_push", commitMessage); commitMessage = "" }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Everything changed is staged and committed.") }
        .alert("Pull request", isPresented: $showPr) {
            TextField("Title", text: $prTitle)
            Button("Create") { git("create_pr", prTitle); prTitle = "" }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Pushes the branch and opens a pull request against \(d?.base ?? "the base branch").") }
        .alert("Discard every change?", isPresented: $confirmDiscard) {
            Button("Discard", role: .destructive) { git("discard_all") }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Uncommitted work in this folder is lost.") }
        .confirmationDialog("Deploy to production?", isPresented: Binding(get: { confirmDeploy != nil }, set: { if !$0 { confirmDeploy = nil } }), titleVisibility: .visible) {
            if let (t, c) = confirmDeploy { Button("Run \(c.label) on \(t.name)", role: .destructive) { git("deploy", "\(t.id)|\(c.label)"); confirmDeploy = nil } }
            Button("Cancel", role: .cancel) { confirmDeploy = nil }
        }
    }

    func git(_ action: String, _ arg: String = "") { link.send(.git(root: project.root, action: action, arg: arg)) }

    // ───────── cards ─────────

    func branchCard(_ d: ProjectDetail) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                ProjectBadge(name: d.name, image: link.icons[project.root], size: 34)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) { Image(systemName: "arrow.triangle.branch").foregroundStyle(.secondary); Text(d.branch.isEmpty ? "no branch" : d.branch).font(.headline) }
                    HStack(spacing: 8) {
                        if d.ahead > 0 { Label("\(d.ahead)", systemImage: "arrow.up").font(.caption) }
                        if d.behind > 0 { Label("\(d.behind)", systemImage: "arrow.down").font(.caption) }
                        if d.behind_base > 0 { Text("\(d.behind_base) behind \(d.base)").font(.caption).foregroundStyle(.secondary) }
                        if d.ahead == 0 && d.behind == 0 && d.behind_base == 0 { Text(d.has_upstream ? "Up to date" : d.has_remote ? "Not pushed yet" : "No remote").font(.caption).foregroundStyle(.secondary) }
                    }
                }
                Spacer()
                if busy != nil { ProgressView() }
            }
            if d.worktrees.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(d.worktrees) { w in
                            Button { if !w.current { git("switch_worktree", w.path) } } label: {
                                HStack(spacing: 4) { Image(systemName: w.main ? "house" : "arrow.triangle.branch").font(.caption2); Text(w.branch.isEmpty ? w.name : w.branch).font(.caption) }
                            }.buttonStyle(.bordered).tint(w.current ? .accentColor : .secondary).controlSize(.small)
                        }
                        Button { git("new_worktree") } label: { Image(systemName: "plus").font(.caption) }.buttonStyle(.bordered).controlSize(.small)
                    }
                }
            } else if d.worktrees.count == 1 {
                Button { git("new_worktree") } label: { Label("New worktree", systemImage: "plus").font(.caption) }.buttonStyle(.bordered).controlSize(.small)
            }
            HStack(spacing: 8) {
                Button { git("fetch") } label: { Label("Fetch", systemImage: "arrow.clockwise") }.buttonStyle(.bordered).controlSize(.small)
                if d.behind_base > 0 { Button { git("update") } label: { Label("Update from \(d.base)", systemImage: "arrow.down.to.line") }.buttonStyle(.bordered).controlSize(.small) }
                if d.ahead > 0 || (!d.has_upstream && d.has_remote && !d.commits.isEmpty) { Button { git("push") } label: { Label("Push", systemImage: "arrow.up.to.line") }.buttonStyle(.borderedProminent).controlSize(.small) }
            }
        }.card()
    }

    var agentsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Agents").font(.headline)
            ForEach(agents) { a in
                NavigationLink(value: a) {
                    HStack(spacing: 10) { ToolBadge(tool: a.agent, size: 22); Text(a.title.isEmpty ? (a.agent ?? "Agent") : a.title).font(.subheadline).lineLimit(1); Spacer(); StateDot(state: a.state); Text(stateName(a.state)).font(.caption).foregroundStyle(stateColor(a.state)) }
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }.card()
    }

    func changesCard(_ d: ProjectDetail) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack { Text("Changes").font(.headline); Spacer(); if d.dirty > 0 { Text("\(d.dirty)").font(.caption).foregroundStyle(.secondary) } }
            if d.conflicts > 0 { Label("\(d.conflicts) conflict\(d.conflicts == 1 ? "" : "s") to resolve", systemImage: "exclamationmark.triangle.fill").font(.subheadline).foregroundStyle(.red) }
            if d.changes.isEmpty { Text("Nothing uncommitted.").font(.subheadline).foregroundStyle(.secondary) }
            ForEach(d.changes.prefix(30)) { c in
                HStack(spacing: 8) {
                    Text(c.status).font(.caption.monospaced().bold()).foregroundStyle(statusColor(c.status)).frame(width: 14)
                    Text(c.path).font(.caption.monospaced()).lineLimit(1).truncationMode(.head)
                    Spacer()
                    if c.staged { Image(systemName: "checkmark.circle.fill").font(.caption).foregroundStyle(.green) }
                }
            }
            if d.changes.count > 30 { Text("… and \(d.changes.count - 30) more").font(.caption).foregroundStyle(.secondary) }
            if d.dirty > 0 {
                HStack(spacing: 8) {
                    Button { showCommit = true } label: { Label("Commit…", systemImage: "checkmark.circle") }.buttonStyle(.borderedProminent).controlSize(.small)
                    Button(role: .destructive) { confirmDiscard = true } label: { Label("Discard", systemImage: "trash") }.buttonStyle(.bordered).controlSize(.small)
                }
            }
        }.card()
    }

    func statusColor(_ s: String) -> Color { s == "A" || s == "?" ? .green : s == "D" ? .red : s == "U" ? .orange : .blue }

    func prCard(_ d: ProjectDetail) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Pull request").font(.headline)
            if let pr = d.pr {
                SwiftUI.Link(destination: URL(string: pr.url)!) { HStack { Text("#\(pr.number) \(pr.title)").font(.subheadline).foregroundStyle(.primary).lineLimit(2); Spacer(); Image(systemName: "arrow.up.right").font(.caption).foregroundStyle(.secondary) } }
                HStack(spacing: 10) {
                    checkPill(pr)
                    if pr.draft { Text("Draft").font(.caption).foregroundStyle(.secondary) }
                    if pr.review == "approved" { Label("Approved", systemImage: "checkmark.seal").font(.caption).foregroundStyle(.green) }
                    if pr.review == "changesrequested" { Label("Changes requested", systemImage: "exclamationmark.bubble").font(.caption).foregroundStyle(.orange) }
                }
                HStack(spacing: 8) {
                    if pr.draft { Button { git("ready_pr", "\(pr.number)") } label: { Label("Ready for review", systemImage: "checkmark") }.buttonStyle(.bordered).controlSize(.small) }
                    else if pr.merge_state == "CLEAN" || pr.merge_state == "UNSTABLE" || pr.merge_state == "HAS_HOOKS" {
                        Menu { ForEach(d.merge_methods, id: \.self) { m in Button(m.capitalized) { git("merge", "\(pr.number)|\(m)") } } } label: { Label("Merge", systemImage: "arrow.triangle.merge") }.buttonStyle(.borderedProminent).controlSize(.small).tint(.green)
                    } else if pr.merge_state == "BEHIND" { Button { git("update") } label: { Label("Update from \(d.base)", systemImage: "arrow.down.to.line") }.buttonStyle(.bordered).controlSize(.small) }
                    else if pr.merge_state == "DIRTY" { Label("Conflicts with \(d.base)", systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.red) }
                    else if pr.merge_state == "BLOCKED" { Label("Blocked by rules or reviews", systemImage: "lock").font(.caption).foregroundStyle(.secondary) }
                }
            } else if d.merged {
                Label("Merged into \(d.base)", systemImage: "arrow.triangle.merge").font(.subheadline).foregroundStyle(.purple)
            } else if d.branch == d.base || d.branch.isEmpty {
                Text("On \(d.base); work on a branch to open one.").font(.subheadline).foregroundStyle(.secondary)
            } else {
                Text("None yet.").font(.subheadline).foregroundStyle(.secondary)
                Button { prTitle = d.commits.first?.subject ?? d.branch; showPr = true } label: { Label("Create pull request…", systemImage: "arrow.triangle.pull") }.buttonStyle(.borderedProminent).controlSize(.small).disabled(!d.has_remote)
            }
        }.card()
    }

    func checkPill(_ pr: PrInfo) -> some View {
        let (icon, color, text): (String, Color, String) = pr.checks == "passing" ? ("checkmark.circle.fill", .green, "Checks passing") : pr.checks == "failing" ? ("xmark.circle.fill", .red, "Failing: \(pr.checks_name)") : pr.checks == "pending" ? ("clock", .orange, "Checks running") : ("minus.circle", .secondary, "No checks")
        return Label(text, systemImage: icon).font(.caption).foregroundStyle(color).lineLimit(1)
    }

    func deployCard(_ d: ProjectDetail) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Deploy").font(.headline)
            ForEach(d.deploys) { t in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) { Image(systemName: "shippingbox").foregroundStyle(.secondary); Text(t.name).font(.subheadline.weight(.semibold)); Text(t.kind).font(.caption).foregroundStyle(.secondary) }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(t.commands) { c in DeployButton(target: t, command: c, run: { if c.production { confirmDeploy = (t, c) } else { git("deploy", "\(t.id)|\(c.label)") } }) }
                        }
                    }
                }
            }
            Text("Commands run in a terminal tab on the Mac; the agents list shows it running.").font(.caption2).foregroundStyle(.secondary)
        }.card()
    }

    func serversCard(_ d: ProjectDetail) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Dev servers").font(.headline)
            ForEach(d.servers) { s in
                HStack(spacing: 10) {
                    Image(systemName: "network").foregroundStyle(.green)
                    VStack(alignment: .leading, spacing: 1) { Text(":\(s.port)  \(s.name)").font(.subheadline.monospaced()); Text(s.command).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                    Spacer()
                    Text(uptime(s.uptime)).font(.caption).foregroundStyle(.secondary)
                    Button(role: .destructive) { git("stop_server", "\(s.pid)") } label: { Image(systemName: "stop.fill") }.buttonStyle(.bordered).controlSize(.small)
                }
            }
        }.card()
    }

    func uptime(_ s: Int) -> String { s < 60 ? "\(s)s" : s < 3600 ? "\(s / 60)m" : s < 86400 ? "\(s / 3600)h" : "\(s / 86400)d" }

    func commitsCard(_ d: ProjectDetail) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack { Text("Commits").font(.headline); Spacer(); if let u = d.web_url, let url = URL(string: u) { SwiftUI.Link(destination: url) { Image(systemName: "arrow.up.right.square").foregroundStyle(.secondary) } } }
            if d.commits.isEmpty { Text("No commits yet.").font(.subheadline).foregroundStyle(.secondary) }
            ForEach(d.commits) { c in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: c.pushed ? "circle.fill" : "arrow.up.circle").font(.caption2).foregroundStyle(c.pushed ? Color.secondary : Color.orange).padding(.top, 4)
                    VStack(alignment: .leading, spacing: 1) { Text(c.subject).font(.subheadline).lineLimit(2); HStack { Text(c.short).font(.caption.monospaced()); Text(c.when) }.font(.caption).foregroundStyle(.secondary) }
                }
            }
        }.card()
    }
}


/// One deploy command as a button: the primary one filled, production ones orange.
struct DeployButton: View {
    let target: DeployInfo
    let command: DeployCommand
    let run: () -> Void
    var body: some View {
        let tint: Color = command.production ? .orange : .accentColor
        if command.primary {
            Button(action: run) { Text(command.label).font(.caption) }.buttonStyle(.borderedProminent).controlSize(.small).tint(tint)
        } else {
            Button(action: run) { Text(command.label).font(.caption) }.buttonStyle(.bordered).controlSize(.small).tint(tint)
        }
    }
}
