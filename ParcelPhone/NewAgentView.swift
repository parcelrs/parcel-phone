import SwiftUI

/// Start an agent: pick the project from a searchable list, the tool, write the first prompt, go.
struct NewAgentView: View {
    @EnvironmentObject var link: Link
    @Environment(\.dismiss) var dismiss
    var preset: ProjectInfo?
    var opened: (AgentInfo) -> Void
    @State private var project: ProjectInfo?
    @State private var tool = ""
    @State private var text = ""
    @State private var query = ""
    @FocusState private var promptFocused: Bool

    var projects: [ProjectInfo] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let all = link.state.projects.sorted { $0.name.lowercased() < $1.name.lowercased() }
        return q.isEmpty ? all : all.filter { $0.name.lowercased().contains(q) || $0.root.lowercased().contains(q) }
    }

    var body: some View {
        NavigationStack {
            Group {
                if project == nil {
                    List(projects) { p in
                        Button { project = p; promptFocused = true } label: {
                            HStack { Image(systemName: "folder").foregroundStyle(.secondary); VStack(alignment: .leading) { Text(p.name).foregroundStyle(.primary); Text(shortPath(p.root)).font(.caption).foregroundStyle(.secondary).lineLimit(1) } }
                        }
                    }
                    .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search projects")
                    .overlay { if projects.isEmpty { ContentUnavailableView.search(text: query) } }
                } else {
                    Form {
                        Section {
                            Button { project = nil } label: { HStack { Image(systemName: "folder"); Text(project!.name).foregroundStyle(.primary); Spacer(); Text("Change").font(.caption).foregroundStyle(.secondary) } }
                            Picker("Agent", selection: $tool) { ForEach(link.state.tools, id: \.self) { t in Text(t).tag(t) } }
                        }
                        Section("First prompt") { TextField("What should it do?", text: $text, axis: .vertical).lineLimit(4...10).focused($promptFocused) }
                    }
                }
            }
            .navigationTitle(project == nil ? "Project" : "New agent")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Start") { start() }.disabled(project == nil || tool.isEmpty).fontWeight(.semibold) }
            }
            .onAppear { if project == nil { project = preset }; if tool.isEmpty { tool = link.state.tools.first { $0.hasPrefix("claude") } ?? link.state.tools.first ?? "" }; if preset != nil { promptFocused = true } }
        }
    }

    func start() {
        guard let p = project else { return }
        let before = Set(link.state.agents.map(\.id))
        link.send(.new(root: p.root, tool: tool, text: text))
        link.note = "Starting \(tool) in \(p.name)…"
        dismiss()
        // The new agent shows up in the list within a few seconds; open it then.
        Task { @MainActor in
            for _ in 0..<20 {
                try? await Task.sleep(nanoseconds: 500_000_000)
                if let a = link.state.agents.first(where: { !before.contains($0.id) && $0.project == p.name }) { opened(a); return }
            }
        }
    }
}
