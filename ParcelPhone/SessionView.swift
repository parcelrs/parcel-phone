import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

/// One agent: its conversation as chat (from the agent's own log), or the raw terminal; the agent's questions
/// as cards with their choices; a composer with dictation.
struct SessionView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var link: Link
    @StateObject private var dictation = Dictation()
    /// The session on screen: a sideways swipe or the session overview changes it in place.
    @State private var id: String
    init(id: String) { _id = State(initialValue: id) }
    /// The sessions a swipe steps through, in the Mac's order as it was when this screen opened (or when one was
    /// picked from the overview): watching a session may make it the "last used" on the Mac, and a list that
    /// reordered under the finger would bounce between two sessions.
    @State private var order: [String] = []
    @State private var showSwitcher = false
    /// The session's horizontal offset while it is swiped aside or snaps back; the finger's own part is `swipe`.
    @State private var pageX: CGFloat = 0
    @GestureState private var drag = Drag()
    /// The drag in progress: the axis it locked to after its first points, and the horizontal offset it gives.
    struct Drag { var axis: Axis? = nil; var dx: CGFloat = 0 }
    var swipe: CGFloat { drag.axis == .horizontal ? drag.dx : 0 }
    @State private var pageWidth: CGFloat = 390
    @State private var tracker = SwipeTracker()
    /// Set while a switch loads the next session's draft into the field, so that change is not taken for typing.
    @State private var loadingDraft = false
    @State private var text = ""
    /// Photos and files to go with the next prompt.
    @State private var files: [PickedFile] = []
    @State private var photoPicks: [PhotosPickerItem] = []
    @State private var showPhotos = false
    @State private var showFiles = false
    @State private var terminal = false
    @State private var languageTick = 0
    /// Bumped on every send: the chat jumps to its end and the phone taps.
    @State private var sendTick = 0
    /// Set by the newline chip, so the Return-sends check lets that one newline stay.
    @State private var keepNewline = false
    /// Which recent prompt ↑/↓ put in the field (index into the history, newest first).
    @State private var recalled: Int?
    /// What the field held when dictation started.
    @State private var dictationBase = ""
    /// The last permission mode read from the screen; kept while the CLI redraws its footer.
    @State private var lastMode: (String, String, Color)?
    @FocusState private var focused: Bool
    /// The composer as a drawer: a slim bar until it is needed, open while writing. Pinned, it stays open.
    @AppStorage("composer-pinned") private var pinned = false
    @State private var drawerOpen = false
    /// The software keyboard is up (it follows the system's own notifications, animated with it).
    @State private var keyboardUp = false
    /// Whether the key bar shows, remembered per view: hidden over the chat, shown over the terminal by default.
    @AppStorage("keybar-chat") private var keyBarChat = false
    @AppStorage("keybar-terminal") private var keyBarTerminal = true
    /// Return sends the prompt (a newline then comes from the ↵ chip); off: Return breaks the line.
    @AppStorage("return-sends") private var returnSends = true
    var keyBar: Bool { terminal ? keyBarTerminal : keyBarChat }

    var agent: AgentInfo? { link.state.agents.first { $0.id == id } }
    var languageName: String { Dictation.languages.first { Dictation.languageId.hasPrefix(String($0.0.prefix(2))) }?.1 ?? Dictation.languageId }
    /// The keys an agent's TUI takes that a phone keyboard lacks. (label, key sent, spoken name); "newline" is
    /// local: it breaks the line in the field.
    let allKeys: [(String, String, String)] = [("Enter", "enter", "Enter"), ("Esc", "escape", "Escape"), ("⇧Tab", "shift-tab", "Shift Tab"), ("↑", "up", "Up arrow"), ("↓", "down", "Down arrow"), ("Tab", "tab", "Tab"), ("⌃C", "ctrl-c", "Control C"), ("y", "y", "y"), ("n", "n", "n"), ("1", "1", "1"), ("2", "2", "2"), ("3", "3", "3"), ("↵ Line", "newline", "New line in the message")]
    /// Enter is spelled out (a ⏎ beside a ↵ read as the same key). The line break only makes sense in the
    /// chat's field; on the terminal every chip is a key for the agent.
    var keys: [(String, String, String)] { terminal ? allKeys.filter { $0.1 != "newline" } : allKeys }
    /// A question of the agent's waiting for its answer, if the conversation ends on one.
    var liveQuestion: ChatMsg? { link.chatKnown ? ChatRow.liveQuestion(link.chat) : nil }
    var working: Bool { link.agentWorking(id) }

    var index: Int? { order.firstIndex(of: id) }
    /// The session before (-1) or after (+1) this one in the swipe order.
    func neighbour(_ step: Int) -> AgentInfo? {
        guard let i = index, order.indices.contains(i + step) else { return nil }
        let nid = order[i + step]
        return link.state.agents.first { $0.id == nid }
    }
    var offset: CGFloat { pageX + swipe }
    var toolAccounts: ToolAccounts? {
        let t = tool
        return link.state.accounts.first { a in let n = a.tool.lowercased(); return !n.isEmpty && (t.hasPrefix(n) || n.hasPrefix(t)) }
    }

    var body: some View {
        ZStack {
            if offset != 0, let p = neighbour(offset < 0 ? 1 : -1) {
                SessionPeek(agent: p).offset(x: offset < 0 ? offset + pageWidth : offset - pageWidth)
            }
            pane.offset(x: offset)
        }
        .clipped()
        .background(GeometryReader { g in Color.clear.onAppear { pageWidth = g.size.width }.onChange(of: g.size.width) { _, w in pageWidth = w } })
        .onPreferenceChange(NoSwipeZones.self) { tracker.zones = $0 }
        .simultaneousGesture(swipeGesture)
        // Simultaneous, so it never takes a tap from a button in the list.
        .simultaneousGesture(TapGesture().onEnded { if focused { focused = false } })
        // The composer rides the bottom safe area: right above the home indicator, right on the keyboard.
        .safeAreaInset(edge: .bottom, spacing: 0) { composer }
        .background(Color(.systemGroupedBackground))
        .navigationBarTitleDisplayMode(.inline)
        // Back is the chevron with the agent's badge: it says which agent this is and never stands alone as a
        // bare dot, and the previous screen's name doesn't take the title's room. The edge swipe still goes back.
        .navigationBarBackButtonHidden(true)
        .scrollDismissesKeyboard(.interactively)
        .sensoryFeedback(.impact(weight: .light), trigger: sendTick)
        .sensoryFeedback(.selection, trigger: id)
        .sensoryFeedback(.impact(weight: .medium), trigger: showSwitcher) { _, on in on }
        .toolbar {
            // The project on the left, as plain text (the session picker); every button in one group on the right.
            // A principal item that takes all the room the group leaves: a leading item was sized to the group's
            // leftovers and the name shrank to "…".
            if #available(iOS 26.0, *) {
                ToolbarItem(placement: .principal) { titleView }.sharedBackgroundVisibility(.hidden)
            } else {
                ToolbarItem(placement: .principal) { titleView }
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { dismiss() } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left").font(.callout.weight(.semibold))
                        ToolBadge(tool: agent?.agent, size: 18)
                    }
                    .contentShape(Rectangle())
                }
                .accessibilityLabel("Back to agents")
                // One button that goes to the other view: its icon is where it takes you.
                Button { withAnimation(.easeOut(duration: 0.2)) { terminal.toggle() } } label: {
                    Image(systemName: terminal ? "bubble.left.and.text.bubble.right" : "terminal").font(.callout)
                }
                .accessibilityLabel(terminal ? "Show chat" : "Show terminal")
                if let acc = toolAccounts { AccountMenu(tool: acc) }
            }
        }
        .sheet(isPresented: $showSwitcher) { SessionSwitcher(current: id) { picked in order = link.state.agents.map(\.id); switchTo(picked) } }
        .onAppear { link.watch(id); text = link.drafts[id] ?? ""; if order.isEmpty { order = link.state.agents.map(\.id) }; askAgainIfEmpty() }
        .photosPicker(isPresented: $showPhotos, selection: $photoPicks, maxSelectionCount: 6, matching: .images)
        .onChange(of: photoPicks) { _, picks in
            guard !picks.isEmpty else { return }
            photoPicks = []
            Task { for p in picks { if let f = await PickedFile.photo(p) { files.append(f) } } }
        }
        .fileImporter(isPresented: $showFiles, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            for url in (try? result.get()) ?? [] { if let f = PickedFile.file(url) { files.append(f) } else { link.note = "\(url.lastPathComponent) is too large to send (10 MB at most)" } }
        }
        .onDisappear { if link.watching == id { link.watch(nil) }; dictation.stop() }
        .onChange(of: id) { old, new in
            link.setDraft(old, text)
            dictation.stop(); recalled = nil; lastMode = nil
            link.watch(new)
            askAgainIfEmpty()
            let d = link.drafts[new] ?? ""
            if d != text { loadingDraft = true; text = d }
        }
        .onChange(of: link.state.agents.map(\.id)) { _, ids in syncOrder(ids) }
        // Dictation adds to what was typed: the field's text when it started stays, the transcript follows it.
        .onChange(of: dictation.listening) { _, on in if on { dictationBase = text } }
        .onChange(of: dictation.text) { _, t in
            guard dictation.listening else { return }
            let base = dictationBase.trimmingCharacters(in: .whitespacesAndNewlines)
            text = base.isEmpty ? t : (t.isEmpty ? dictationBase : base + " " + t)
        }
        .onChange(of: link.chatKnown) { _, known in if known { terminal = false } }
        .onChange(of: text) { old, new in textChanged(old, new) }
    }

    /// The project and the session's state; "2 of 5" when there are others to swipe to. Tap or hold for the
    /// overview; VoiceOver swipes up and down to step through the sessions.
    var titleView: some View {
        let pos = index.map { order.count > 1 ? "\($0 + 1) of \(order.count)" : "" } ?? ""
        return Button { showSwitcher = true } label: {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 3) {
                    Text(agent?.project ?? "Agent").font(.headline).foregroundStyle(.primary).lineLimit(1).truncationMode(.middle).minimumScaleFactor(0.85)
                    Image(systemName: "chevron.down").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                }
                HStack(spacing: 5) {
                    StateDot(state: agent?.state ?? 2)
                    Text(agent.map { stateName($0.state) } ?? "").font(.caption).foregroundStyle(.secondary)
                    if !pos.isEmpty { Text("· " + pos).font(.caption).monospacedDigit().foregroundStyle(.secondary) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .simultaneousGesture(LongPressGesture(minimumDuration: 0.35).onEnded { _ in showSwitcher = true })
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(agent.map(sessionSpoken) ?? "Agent")
        .accessibilityValue(pos)
        .accessibilityHint("Shows all sessions. Swipe up or down to change session.")
        .accessibilityAddTraits(.isButton)
        .accessibilityAdjustableAction { d in
            switch d { case .increment: step(1); case .decrement: step(-1); default: break }
        }
        .accessibilityAction(named: "Next session") { step(1) }
        .accessibilityAction(named: "Previous session") { step(-1) }
    }

    /// Sideways: the session follows the finger once the drag is clearly horizontal (vertical drags stay the
    /// chat's), then snaps to the neighbour past a third of the width or on a flick, else back. The left edge
    /// stays the back swipe; code blocks and tables keep their own sideways scrolling.
    var swipeGesture: some Gesture {
        DragGesture(minimumDistance: 14, coordinateSpace: .global)
            .updating($drag) { v, s, _ in
                if s.axis == nil {
                    let dx = v.translation.width, dy = v.translation.height
                    let fromEdge = v.startLocation.x < 28
                    let inZone = tracker.zones.contains { $0.contains(v.startLocation) }
                    s.axis = order.count > 1 && !fromEdge && !inZone && abs(dx) > abs(dy) * 1.4 ? .horizontal : .vertical
                    tracker.horizontal = s.axis == .horizontal
                }
                if s.axis == .horizontal { s.dx = resisted(v.translation.width) }
            }
            .onEnded { v in
                guard tracker.horizontal else { return }
                tracker.horizontal = false
                let dx = v.translation.width, flick = v.predictedEndTranslation.width
                let step = dx < 0 ? 1 : -1
                pageX = resisted(dx)
                if let t = neighbour(step), abs(dx) > pageWidth * 0.3 || (abs(flick) > pageWidth * 0.55 && (flick < 0) == (dx < 0)) {
                    withAnimation(.easeOut(duration: 0.2)) { pageX = dx < 0 ? -pageWidth : pageWidth } completion: {
                        switchTo(t.id); pageX = 0
                    }
                } else {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) { pageX = 0 }
                }
            }
    }

    /// Past the first or last session the page only gives a little.
    func resisted(_ dx: CGFloat) -> CGFloat { neighbour(dx < 0 ? 1 : -1) == nil ? dx * 0.25 : dx }

    /// One step through the sessions, sliding like a swipe (VoiceOver, accessibility actions).
    func step(_ by: Int) {
        guard let t = neighbour(by) else { return }
        withAnimation(.easeOut(duration: 0.18)) { pageX = by > 0 ? -pageWidth : pageWidth } completion: { switchTo(t.id); pageX = 0 }
        UIAccessibility.post(notification: .announcement, argument: sessionSpoken(t))
    }

    func switchTo(_ next: String) {
        guard next != id else { return }
        var tr = Transaction(); tr.disablesAnimations = true
        withTransaction(tr) { id = next }
    }

    /// Keeps the swipe order as it was, dropping sessions that closed and putting new ones first (the Mac lists
    /// the one used last first); the session on screen keeps its place even if it closed, so the swipe goes on.
    func syncOrder(_ ids: [String]) {
        let live = Set(ids)
        var next = order.filter { live.contains($0) || $0 == id }
        let known = Set(next)
        next.insert(contentsOf: ids.filter { !known.contains($0) }, at: 0)
        if next != order { order = next }
    }

    /// The session's chat or terminal. Which one shows is decided by the toggle and `chatKnown` only: a message
    /// sent before the log is known must not swap it.
    var pane: some View {
        Group {
            if terminal { TerminalPane(feed: link.feed, online: link.macOnline) }
            else if !link.chatKnown && link.chatLoading {
                // The conversation is on its way: say so rather than show a half-empty screen.
                LoadingOrEmpty(loading: link.macOnline ? "Loading the conversation…" : "Waiting for your Mac…", empty: "No conversation yet", after: 6) {
                    Button("Show terminal", systemImage: "terminal") { terminal = true }.buttonStyle(.bordered).controlSize(.small)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            else if !link.chatKnown {
                // No conversation log (yet): the live screen, never a waiting screen with nothing behind it.
                VStack(spacing: 0) {
                    HStack(spacing: 6) { Image(systemName: "bubble.left.and.text.bubble.right").accessibilityHidden(true); Text("Chat appears once the agent writes its log") }
                        .font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.top, 6)
                    TerminalPane(feed: link.feed, online: link.macOnline)
                }
            }
            else { ChatPane(messages: link.chat, id: id, sendTick: sendTick, agentBusy: link.macOnline && link.agentWorking(id), chatMax: link.chatMax, keyBar: keyBar) { terminal = true }.equatable().id(id) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    var canSend: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !files.isEmpty }
    /// Typing (or something attached): the row keeps what sending needs and hides the rest until the field is empty.
    var typing: Bool { canSend }

    /// The conversation didn't come (a read on the Mac that missed): asked for again a few times, so the chat
    /// never sits empty with the log right there.
    func askAgainIfEmpty() {
        let watched = id
        Task { @MainActor in
            for wait in [2.5, 5.0, 10.0] {
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                guard link.watching == watched, link.chat.isEmpty, !terminal else { return }
                link.send(.watch(id: watched))
            }
        }
    }

    /// The composer as one card in the app's card style: quick replies or slash commands when they apply, the
    /// growing text field, the key bar when it is on, and a control row (mode, key bar, dictation, history,
    /// send or stop).
    /// Open when pinned, asked for, written in, dictating, carrying files, or when the agent waits with choices.
    var drawerShown: Bool {
        pinned || drawerOpen || focused || canSend || dictation.listening
    }

    /// The field is always there, so focusing it is immediate: the keyboard rises and the drawer's rows come
    /// with it, on the keyboard's own animation (nothing else animates the screen's layout).
    func openDrawer(focus: Bool = true) {
        drawerOpen = true
        if focus { focused = true }
    }

    func closeDrawer() {
        focused = false
        drawerOpen = false
    }

    /// The drawer's handle: drag down (or tap) to fold it, the pin to keep it open.
    var drawerHandle: some View {
        ZStack {
            Capsule().fill(Color(.tertiaryLabel)).frame(width: 36, height: 5)
                .frame(maxWidth: .infinity, minHeight: 18).contentShape(Rectangle())
                .onTapGesture { if !pinned { closeDrawer() } }
                .accessibilityLabel("Fold the composer").accessibilityAddTraits(.isButton)
            HStack {
                Spacer()
                Button { pinned.toggle(); if !pinned { drawerOpen = focused || canSend } } label: {
                    Image(systemName: pinned ? "pin.fill" : "pin").font(.caption).foregroundStyle(pinned ? Color.accentColor : .secondary)
                        .frame(width: 32, height: 22).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(pinned ? "Unpin the composer" : "Pin the composer open")
            }
            .padding(.trailing, 8)
        }
        .padding(.top, 4)
        .gesture(DragGesture(minimumDistance: 8).onEnded { v in if v.translation.height > 24 && !pinned { closeDrawer() } })
    }

    /// The folded drawer's handle: a tap or an upward drag opens it (without the keyboard).
    var foldedGrabber: some View {
        Capsule().fill(Color(.tertiaryLabel)).frame(width: 36, height: 5)
            .frame(maxWidth: .infinity, minHeight: 14).contentShape(Rectangle())
            .padding(.top, 4)
            .onTapGesture { openDrawer(focus: false) }
            .gesture(DragGesture(minimumDistance: 6).onEnded { v in if v.translation.height < -12 { openDrawer(focus: false) } })
            .accessibilityLabel("Open the composer").accessibilityAddTraits(.isButton)
    }

    var foldedActions: some View {
        HStack(spacing: 6) {
            Button { dictation.toggle() } label: {
                Image(systemName: "mic.fill").font(.callout).foregroundStyle(.secondary).frame(width: 32, height: 32).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dictate")
            if working {
                Button { link.send(.key(id: id, key: "escape")); sendTick += 1 } label: {
                    Image(systemName: "stop.fill").font(.footnote.weight(.bold)).foregroundStyle(.white).frame(width: 32, height: 32).background(Color.accentColor, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Stop the agent")
            }
        }
    }

    var composer: some View {
        VStack(spacing: 4) {
            if let r = agent?.review {
                ReviewBar(review: r, act: { link.send(.review(id: id, action: $0)); sendTick += 1 }, openOther: { if let o = r.other { switchTo(o) } })
                    .padding(.horizontal, 12).padding(.top, 6)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            composerCard
            if dictation.denied { Text("Allow the microphone and speech recognition in Settings to dictate.").font(.caption).foregroundStyle(.secondary).padding(.horizontal, 12).padding(.bottom, 4) }
        }
        .background(Color(.secondarySystemGroupedBackground).ignoresSafeArea(edges: .bottom))
        // Without the keyboard the control row sits down by the home indicator instead of a bar's height above
        // it: the indicator's own strip is mostly empty space.
        .padding(.bottom, keyboardUp ? 0 : -max(0, homeInset - 8))
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { n in
            withAnimation(.easeOut(duration: Self.keyboardDuration(n))) { keyboardUp = true }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { n in
            withAnimation(.easeOut(duration: Self.keyboardDuration(n))) { keyboardUp = false }
        }
        .animation(.easeOut(duration: 0.2), value: keyBar)
        .animation(.easeOut(duration: 0.2), value: agent?.review)
        .onChange(of: link.screenInfo) { if let m = screenMode { lastMode = m } }
        // The keyboard went away with nothing written: the drawer folds (unless pinned).
        .onChange(of: focused) { _, on in if !on && !canSend && !dictation.listening && drawerOpen { drawerOpen = false } }
        .onChange(of: dictation.listening) { _, on in if !on && !focused && !canSend { drawerOpen = false } }
        // Choices the agent offers: the drawer opens once when they appear, and folds like any other (they must
        // never keep it open for good: a numbered list on a terminal screen looks like choices).
        .onChange(of: quickReplies.map(\.id)) { old, new in if old.isEmpty && !new.isEmpty && agent?.state == 1 { drawerOpen = true } }
        .onAppear { if let m = screenMode { lastMode = m } }
    }

    private static func keyboardDuration(_ n: Notification) -> Double { (n.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double) ?? 0.25 }

    private var homeInset: CGFloat {
        (UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).first { $0.isKeyWindow })?.safeAreaInsets.bottom ?? 0
    }

    /// Edge to edge at the bottom, like Messages: the card's ground runs under the home indicator and only
    /// its top corners are rounded, so nothing sits below it.
    private var cardShape: UnevenRoundedRectangle { UnevenRoundedRectangle(topLeadingRadius: 14, bottomLeadingRadius: 0, bottomTrailingRadius: 0, topTrailingRadius: 14) }

    var composerCard: some View {
            VStack(alignment: .leading, spacing: 0) {
                if drawerShown { drawerHandle } else { foldedGrabber }
                let commands = drawerShown ? slashMatches : []
                let replies = quickReplies
                if !commands.isEmpty {
                    chipRow {
                        ForEach(commands, id: \.0) { c in
                            Button { text = c.0; focused = true } label: { Text(c.0).font(.caption).monospaced() }
                                .buttonStyle(.bordered).tint(.secondary).controlSize(.small)
                                .accessibilityLabel("Command \(c.0)").accessibilityHint(c.1)
                        }
                    }
                    .padding(.top, 8)
                } else if let rest = completion {
                    // The rest of what is being typed: tap to take it.
                    chipRow {
                        Button { text += rest; focused = true } label: { Label("…" + rest.trimmingCharacters(in: .whitespacesAndNewlines), systemImage: "text.append").font(.caption).lineLimit(1) }
                            .buttonStyle(.bordered).tint(.secondary).controlSize(.small)
                            .accessibilityLabel("Complete with \(rest)")
                    }
                    .padding(.top, 8)
                } else if drawerShown && !nextSteps.isEmpty {
                    // What one would likely say next: tap sends it.
                    chipRow {
                        ForEach(nextSteps, id: \.self) { s in
                            Button { sendText(s) } label: { Text(s).font(.caption).lineLimit(1) }
                                .buttonStyle(.bordered).tint(.secondary).controlSize(.small)
                                .accessibilityLabel("Send \(s)")
                        }
                    }
                    .padding(.top, 8)
                } else if !replies.isEmpty {
                    chipRow {
                        ForEach(replies) { r in
                            Button { link.sendKeys(id, r.keys); sendTick += 1 } label: { Text(r.label).font(.caption).lineLimit(1) }
                                .buttonStyle(.bordered).controlSize(.small)
                                .accessibilityLabel("Answer \(r.label)")
                        }
                    }
                    .padding(.top, 8)
                }
                if !files.isEmpty {
                    chipRow {
                        ForEach(files) { f in
                            HStack(spacing: 5) {
                                if let t = f.thumb { Image(uiImage: t).resizable().scaledToFill().frame(width: 22, height: 22).clipShape(RoundedRectangle(cornerRadius: 4)) }
                                else { Image(systemName: "doc").font(.caption) }
                                Text(f.name).font(.caption).lineLimit(1).frame(maxWidth: 120)
                                Button { files.removeAll { $0.id == f.id } } label: { Image(systemName: "xmark.circle.fill").font(.caption).foregroundStyle(.secondary) }
                                    .buttonStyle(.plain).accessibilityLabel("Remove \(f.name)")
                            }
                            .padding(.leading, 4).padding(.trailing, 6).padding(.vertical, 4)
                            .background(Color(.tertiarySystemFill), in: Capsule())
                        }
                    }
                    .padding(.top, 8)
                }
                HStack(spacing: 6) {
                TextField(placeholder, text: $text, axis: .vertical)
                    .lineLimit(1...6).font(.body).focused($focused)
                    .submitLabel(returnSends ? .send : .return)
                    .padding(.leading, 20).padding(.trailing, text.isEmpty ? 20 : 40).padding(.top, 11).padding(.bottom, 6)
                    .overlay(alignment: .topTrailing) {
                        if !text.isEmpty {
                            Button { text = ""; recalled = nil } label: {
                                Image(systemName: "xmark.circle.fill").font(.callout).foregroundStyle(.tertiary).frame(width: 32, height: 32).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).padding(.top, 4).padding(.trailing, 8)
                            .accessibilityLabel("Clear the message")
                        }
                    }
                    // Folded, the field's own line carries the microphone and stop.
                    if !drawerShown { foldedActions.padding(.trailing, 18).padding(.top, 5) }
                }
                if drawerShown && keyBar {
                    chipRow {
                        ForEach(keys, id: \.1) { k in
                            Button { press(k.1) } label: { Text(k.0).font(.caption).monospaced().frame(minWidth: 18) }
                                .buttonStyle(.bordered).tint(.secondary).controlSize(.small)
                                .accessibilityLabel(k.1 == "newline" ? k.2 : "Send key \(k.2)")
                        }
                    }
                    .padding(.vertical, 2)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
                if drawerShown { controlRow.padding(.horizontal, 18).padding(.bottom, 10).padding(.top, 2) }
                else { Color.clear.frame(height: 8) }
            }
            .background(cardShape.fill(Color(.secondarySystemGroupedBackground)).ignoresSafeArea(edges: .bottom))
    }

    /// Mode, key bar toggle, dictation; history and send (stop while the agent works) at the end.
    var controlRow: some View {
        HStack(spacing: 6) {
            if let m = mode {
                Button { link.send(.key(id: id, key: "shift-tab")) } label: {
                    Label(m.0, systemImage: m.1).font(.caption).labelStyle(.titleAndIcon).lineLimit(1)
                }
                .buttonStyle(.bordered).tint(m.2).controlSize(.small)
                .accessibilityLabel("Mode: \(m.0)").accessibilityHint("Switches to the next mode")
            }
            // Attach a photo or a file.
            Menu {
                Button("Photos", systemImage: "photo.on.rectangle") { showPhotos = true }
                Button("Files", systemImage: "folder") { showFiles = true }
            } label: {
                Image(systemName: "paperclip").font(.callout).foregroundStyle(.secondary).frame(width: 32, height: 32).contentShape(Rectangle())
            }
            .accessibilityLabel("Attach a photo or file")
            if !models.isEmpty && !typing {
                Menu {
                    ForEach(models, id: \.0) { m in Button(m.1) { chooseModel(m.0) } }
                    Divider()
                    Button("Open the model picker…") { chooseModel("") }
                } label: {
                    Image(systemName: "cpu").font(.callout).foregroundStyle(.secondary).frame(width: 32, height: 32).contentShape(Rectangle())
                }
                .accessibilityLabel("Model")
            }
            if !typing || keyBar {
            Button {
                if terminal { keyBarTerminal.toggle() } else { keyBarChat.toggle() }
            } label: {
                Image(systemName: keyBar ? "keyboard.chevron.compact.down" : "keyboard").font(.callout).foregroundStyle(.secondary).frame(width: 32, height: 32).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(keyBar ? "Hide the key bar" : "Show the key bar")
            }
            // Dictation: the language in the open (tap to change), then the microphone.
            HStack(spacing: 2) {
                let showLanguage = !typing || dictation.listening
                if showLanguage {
                Menu { ForEach(Dictation.languages, id: \.0) { l in Button { Dictation.languageId = l.0; languageTick += 1 } label: { if Dictation.languageId.hasPrefix(String(l.0.prefix(2))) { Label(l.1, systemImage: "checkmark") } else { Text(l.1) } } } } label: {
                    Text(String(Dictation.languageId.prefix(2)).uppercased()).font(.caption2.bold()).foregroundStyle(.secondary).padding(.leading, 9).padding(.trailing, 2).frame(height: 28)
                }
                .id(languageTick)
                .accessibilityLabel("Dictation language, \(languageName)")
                }
                Button { dictation.toggle(); if !dictation.listening { focused = true } } label: {
                    Image(systemName: dictation.listening ? "stop.circle.fill" : "mic.fill").font(.callout).foregroundStyle(dictation.listening ? .red : .secondary).padding(.leading, showLanguage ? 0 : 9).padding(.trailing, 9).frame(height: 28).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(dictation.listening ? "Stop dictation" : "Dictate")
            }
            .background(Color(.tertiarySystemFill), in: Capsule())
            Spacer(minLength: 0)
            if !typing {
            Button { showSwitcher = true } label: {
                Image(systemName: "square.stack").font(.callout).foregroundStyle(.secondary).frame(width: 32, height: 32).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("All sessions")
            .accessibilityValue(index.map { "\($0 + 1) of \(order.count)" } ?? "")
            if !link.history.isEmpty {
            Menu {
                ForEach(Array(link.history.prefix(50).enumerated()), id: \.offset) { i, p in
                    Button { text = p; recalled = i; focused = true } label: { Text(p.split(separator: "\n").first.map(String.init) ?? p).lineLimit(1) }
                }
                if !link.history.isEmpty { Divider(); Button("Clear history", role: .destructive) { link.clearHistory() } }
            } label: {
                Image(systemName: "clock.arrow.circlepath").font(.callout).foregroundStyle(.secondary).frame(width: 32, height: 32).contentShape(Rectangle())
            }
            .accessibilityLabel("Recent prompts")
            }
            }
            if working && !canSend {
                // Esc interrupts Claude Code; a long press offers ⌃C.
                Menu {
                    Button("Interrupt (Esc)", systemImage: "stop") { link.send(.key(id: id, key: "escape")) }
                    Button("Send Control C", systemImage: "xmark.octagon") { link.send(.key(id: id, key: "ctrl-c")) }
                } label: {
                    Image(systemName: "stop.fill").font(.footnote.weight(.bold)).foregroundStyle(.white)
                        .frame(width: 32, height: 32).background(Color.accentColor, in: Circle())
                } primaryAction: {
                    link.send(.key(id: id, key: "escape")); sendTick += 1
                }
                .accessibilityLabel("Stop the agent").accessibilityHint("Sends Escape; long press for Control C")
            } else {
                Button { sendText() } label: {
                    Image(systemName: "arrow.up").font(.callout.weight(.bold)).foregroundStyle(canSend ? Color.white : Color.secondary)
                        .frame(width: 32, height: 32).background(canSend ? Color.accentColor : Color(.tertiarySystemFill), in: Circle())
                }
                .buttonStyle(.plain)
                .disabled(!canSend)
                .accessibilityLabel("Send")
            }
        }
    }

    func chipRow<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 6) { content() }.padding(.horizontal, 18) }
    }

    var placeholder: String {
        if dictation.listening { return "Listening (\(languageName))…" }
        if !terminal && liveQuestion != nil { return "Your own answer…" }
        if working { return "Queue a message…" }
        return "Message the agent…"
    }

    /// Choices read off the screen: always over the terminal; over the chat only while the agent waits and no
    /// question card already offers them.
    var quickReplies: [QuickReply] {
        if terminal { return link.screenInfo.replies }
        guard agent?.state == 1, liveQuestion == nil else { return [] }
        return link.screenInfo.replies
    }

    var tool: String { (agent?.agent ?? "claude").lowercased() }

    /// The rest of what is being typed (earlier prompts, the conversation), when something fits.
    var completion: String? {
        guard !text.isEmpty, focused else { return nil }
        return Suggest.complete(text, history: link.history, vocab: link.chat.suffix(40).filter { $0.role != "thinking" }.map(\.text))
    }

    /// Likely next prompts once the agent is done and nothing is typed.
    var nextSteps: [String] {
        guard text.isEmpty, !terminal, agent?.state == 2, liveQuestion == nil else { return [] }
        let reply = link.chat.last(where: { $0.role == "assistant" })?.text ?? ""
        return Suggest.nextSteps(reply, turkish: Suggest.prefersTurkish(link.history))
    }

    /// The tool's slash commands. (command, what it does)
    var slashCommands: [(String, String)] {
        if tool.hasPrefix("codex") { return [("/model", "Choose the model"), ("/new", "Start a new chat"), ("/diff", "Show the git diff"), ("/status", "Session settings and usage"), ("/quit", "Quit Codex")] }
        if tool.hasPrefix("gemini") { return [("/help", "Help"), ("/clear", "Clear the screen and context"), ("/theme", "Change the theme"), ("/stats", "Session statistics"), ("/quit", "Quit Gemini")] }
        return [("/clear", "Clear the conversation"), ("/compact", "Compact the conversation"), ("/model", "Choose the model"), ("/resume", "Resume a conversation"), ("/status", "Status"), ("/help", "Help"), ("/review", "Review a pull request"), ("/init", "Write CLAUDE.md"), ("/cost", "Cost of the session"), ("/config", "Settings"), ("/memory", "Edit memory files"), ("/doctor", "Check the installation"), ("/exit", "Quit Claude Code")]
    }

    /// Commands matching what is typed, while the field holds a lone "/word"; none once it is a whole command.
    var slashMatches: [(String, String)] {
        guard text.hasPrefix("/"), !text.contains(where: { $0 == " " || $0 == "\n" }) else { return [] }
        let q = text.lowercased()
        let m = slashCommands.filter { $0.0.hasPrefix(q) }
        return m.count == 1 && m[0].0 == q ? [] : m
    }

    /// Claude Code's permission mode, from its footer. (label, symbol, tint)
    var screenMode: (String, String, Color)? {
        let s = link.screenInfo
        if s.bypass { return ("Bypass", "exclamationmark.shield", .red) }
        if s.acceptEdits { return ("Accept edits", "forward.fill", .purple) }
        if s.plan { return ("Plan", "pause.fill", .teal) }
        if tool.hasPrefix("claude") && s.shortcuts { return ("Default", "circle.dashed", .secondary) }
        return nil
    }
    var mode: (String, String, Color)? { screenMode ?? lastMode }

    /// The models the tool can switch to: (what to send after /model, label).
    var models: [(String, String)] {
        if tool.hasPrefix("codex") { return [("gpt-5.1-codex-max", "GPT-5.1 Codex Max"), ("gpt-5.1-codex", "GPT-5.1 Codex"), ("gpt-5.1", "GPT-5.1")] }
        if tool.hasPrefix("gemini") { return [("gemini-2.5-pro", "Gemini 2.5 Pro"), ("gemini-2.5-flash", "Gemini 2.5 Flash")] }
        if tool.hasPrefix("claude") { return [("opus", "Opus 5.5"), ("sonnet", "Sonnet 5.5"), ("haiku", "Haiku 5.5"), ("claude-fable-5-2", "Fable 5.2"), ("opusplan", "Opus plan, Sonnet work")] }
        return []
    }

    /// `/model <id>` as a prompt; an empty id opens the tool's own picker.
    func chooseModel(_ id: String) {
        link.sendPrompt(self.id, id.isEmpty ? "/model" : "/model \(id)")
        sendTick += 1
    }

    func press(_ key: String) {
        let h = link.history
        switch key {
        case "newline":
            keepNewline = true
            text += "\n"
            focused = true
        case "up" where (text.isEmpty || recalled.map { $0 < h.count && h[$0] == text } == true) && !h.isEmpty:
            // ↑ in an empty field (or on a recalled prompt): the previous prompt, here, not sent.
            let next = min((recalled ?? -1) + 1, h.count - 1)
            recalled = next; text = h[next]
        case "down" where recalled.map { $0 < h.count && h[$0] == text } == true:
            let next = recalled! - 1
            if next < 0 { recalled = nil; text = "" } else { recalled = next; text = h[next] }
        default:
            link.send(.key(id: id, key: key))
        }
    }

    /// Keeps the draft, forgets a recall once the text is edited, and with Return-sends on takes a typed
    /// newline as the send (a vertical TextField never calls onSubmit).
    func textChanged(_ old: String, _ new: String) {
        // Another session's draft loaded by a switch: not typing, and already saved.
        if loadingDraft { loadingDraft = false; return }
        link.setDraft(id, new)
        if let r = recalled, r >= link.history.count || link.history[r] != new { recalled = nil }
        if keepNewline { keepNewline = false; return }
        guard returnSends, !dictation.listening, new.count == old.count + 1 else { return }
        let o = Array(old), n = Array(new)
        var i = 0
        while i < o.count && o[i] == n[i] { i += 1 }
        guard n[i] == "\n" || n[i] == "\r\n", Array(n[..<i] + n[(i + 1)...]) == o else { return }
        text = old
        sendText(old)
    }

    func sendText(_ value: String? = nil) {
        let t = (value ?? text).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty || (value == nil && !files.isEmpty) else { return }
        let sending = value == nil ? files : []
        if value == nil { files = [] }
        dictation.stop()
        // A free-text answer to a live question goes in like any prompt: typed into the agent's screen.
        // While the agent works it goes in all the same: the CLI queues it.
        link.sendPrompt(id, t, files: sending)
        if !t.isEmpty { link.remember(t) }
        text = ""
        recalled = nil
        link.setDraft(id, "")
        sendTick += 1
    }
}

/// What the chat list shows: turns, with consecutive tool calls folded into one row. Ids stay put as turns
/// arrive and as the log's window slides (they come from the turn, not its position), so scrolling holds.
enum ChatRow: Identifiable {
    case user(String, ChatMsg)
    case assistant(String, ChatMsg)
    case question(String, ChatMsg, live: Bool)
    /// A run of tool calls: row id, lines, and the members' keys (call ids when the Mac sends them).
    case tools(String, [String], [String])
    /// A quiet, folded row: the agent's thinking, or a subagent (its task, its own tool lines, its result).
    case fold(String, title: String, lines: [String], text: String)

    var id: String {
        switch self { case .user(let i, _), .assistant(let i, _), .question(let i, _, _), .tools(let i, _, _), .fold(let i, _, _, _): return i }
    }

    /// The last question, when nothing but tool calls came after it and it has no answer yet.
    static func liveQuestion(_ messages: [ChatMsg]) -> ChatMsg? {
        let real = messages.filter { !$0.pending }
        guard let q = real.lastIndex(where: { $0.role == "question" }), !real[q].answered,
              real[(q + 1)...].allSatisfy({ $0.role == "tool" }) else { return nil }
        return real[q]
    }

    static func build(_ messages: [ChatMsg]) -> [ChatRow] {
        var seen: [String: Int] = [:]
        func key(_ m: ChatMsg) -> String {
            let base: String
            // The Mac's id keeps a turn's row while its text still grows (a reply streams in parts); without
            // one, the text itself.
            if m.pending { base = "p|\(m.sentAt?.timeIntervalSince1970 ?? 0)|\(m.text.hashValue)" }
            else if let c = m.callId { base = m.role == "question" ? "q|\(c)|\(m.text.hashValue)" : "c|\(c)" }
            else { base = "\(m.role)|\(m.text.hashValue)" }
            let n = seen[base, default: 0]; seen[base] = n + 1
            return n == 0 ? base : "\(base)#\(n)"
        }
        let live = liveQuestion(messages)
        let liveIndex = live == nil ? nil : messages.lastIndex { !$0.pending && $0.role == "question" }
        var out: [ChatRow] = []
        var tools: [String] = []
        var toolKeys: [String] = []
        var toolsId = ""
        func flushTools() { if !tools.isEmpty { out.append(.tools(toolsId, tools, toolKeys)); tools = []; toolKeys = [] } }
        for (i, m) in messages.enumerated() {
            let k = key(m)
            if m.role == "tool" { if tools.isEmpty { toolsId = "g|" + k }; tools.append(m.text); toolKeys.append(k); continue }
            flushTools()
            switch m.role {
            case "user": out.append(.user(k, m))
            case "question": out.append(.question(k, m, live: i == liveIndex))
            case "thinking": out.append(.fold(k, title: "Thinking", lines: [], text: m.text))
            case "subagent":
                let state = m.answer ?? (m.answered ? "" : "Working…")
                out.append(.fold(k, title: "Subagent · " + m.text, lines: m.options, text: state))
            default: out.append(.assistant(k, m))
            }
        }
        flushTools()
        return out
    }
}

/// The conversation: the person's turns on the right, the agent's on the left, tool calls as quiet lines,
/// questions as cards whose choices answer with one tap.
struct ChatPane: View, Equatable {
    /// Only what changes what it shows: a redraw of the session around it (a swipe moves it every frame) leaves
    /// it alone. Its own `link` changes still redraw it.
    static func == (a: ChatPane, b: ChatPane) -> Bool { a.messages == b.messages && a.id == b.id && a.sendTick == b.sendTick && a.keyBar == b.keyBar && a.agentBusy == b.agentBusy && a.chatMax == b.chatMax }
    /// Not observed: the pane redraws for what it is given, never for every change of the link (the actions go
    /// through the shared one).
    private var link: Link { Link.shared }
    let messages: [ChatMsg]
    let id: String
    let sendTick: Int
    /// The Mac is there and the agent is at work.
    let agentBusy: Bool
    /// How many turns the Mac sends; a full window means there are earlier ones.
    let chatMax: Int
    /// The key bar above the composer; its coming and going changes this view's height.
    let keyBar: Bool
    var showTerminal: () -> Void = {}
    /// Whether the end of the conversation is in view: new content then follows; when the person has
    /// scrolled up to read, it stays put and a button offers the way down.
    @State private var atBottom = true
    @State private var unseen = false
    /// Open tool groups, by their members' call ids: a group stays open when a call joins it or its first
    /// call slides out of the log's window, and a refresh never closes it.
    @State private var expanded: Set<String> = []
    @State private var endY: CGFloat = 0
    @State private var viewHeight: CGFloat = 0

    var body: some View {
        // Worked out once per redraw, not at every use.
        let rows = ChatRow.build(messages)
        let waitingForAnswer = ChatRow.liveQuestion(messages) != nil
        let working = agentBusy && !waitingForAnswer
        return ScrollViewReader { proxy in
            ScrollView {
                // The end marker sits outside the lazy stack so it is always laid out and its position is real.
                VStack(alignment: .leading, spacing: 10) {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        // The log's window is full: the conversation goes on above it.
                        if messages.filter({ !$0.pending }).count >= chatMax {
                            Button { link.earlier(id) } label: { Label("Show earlier messages", systemImage: "chevron.up") }
                                .buttonStyle(.bordered).controlSize(.small).frame(maxWidth: .infinity).padding(.bottom, 6)
                        }
                        if messages.isEmpty {
                            LoadingOrEmpty(loading: "Loading the conversation…", empty: "No messages in the agent's log yet.", after: 8) {
                                Button("Show terminal", systemImage: "terminal", action: showTerminal).buttonStyle(.bordered).controlSize(.small)
                            }
                            .frame(maxWidth: .infinity).padding(.top, 40)
                        }
                        ForEach(rows) { row in rowView(row) }
                    }
                    if working { TypingDots().padding(.leading, 4).accessibilityLabel("The agent is working") }
                    else if waitingForAnswer {
                        HStack(spacing: 6) { Circle().fill(Color.orange).frame(width: 6, height: 6); Text("Waiting for your answer").font(.caption).foregroundStyle(.secondary) }
                            .padding(.leading, 6).accessibilityElement(children: .combine)
                    }
                    GeometryReader { g in Color.clear.preference(key: EndOffset.self, value: g.frame(in: .named("chat")).maxY) }.frame(height: 1).id("end")
                }
                .padding(.horizontal, 12).padding(.vertical, 10)
            }
            .scrollDismissesKeyboard(.interactively)
            .keepEndOnResize()
            .coordinateSpace(name: "chat")
            .background(GeometryReader { g in Color.clear.preference(key: ViewHeight.self, value: g.size.height) })
            .onPreferenceChange(EndOffset.self) { y in endY = y; settle() }
            .onPreferenceChange(ViewHeight.self) { h in
                // The view changed height (keyboard, composer drawer, key bar) while the end was in view: it stays
                // in view. From iOS 18 the scroll view does that itself, in step with the animation; older systems
                // are told to.
                let changed = viewHeight > 0 && abs(h - viewHeight) > 1
                let wasAtEnd = atBottom || endY <= viewHeight + 60
                viewHeight = h
                if changed && wasAtEnd && !KeepEnd.native { toEnd(proxy, animated: false) } else { settle() }
            }
            .onChange(of: keyBar) { _, _ in if atBottom && !KeepEnd.native { toEnd(proxy, after: 250) } }
            .onChange(of: messages) { _, _ in if atBottom { toEnd(proxy, after: 50) } else { unseen = true } }
            .onChange(of: working) { _, _ in if atBottom { toEnd(proxy) } }
            .onChange(of: waitingForAnswer) { _, _ in if atBottom { toEnd(proxy) } }
            .onChange(of: sendTick) { _, _ in atBottom = true; unseen = false; toEnd(proxy, after: 50) }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
                // Taken before the keyboard shrinks the view: if the end was in view, keep it there.
                if atBottom && !KeepEnd.native { toEnd(proxy, after: 300) }
            }
            .onAppear { toEnd(proxy, after: 150, animated: false) }
            .overlay(alignment: .bottomTrailing) {
                Group { if !atBottom {
                    Button { toEnd(proxy); unseen = false } label: {
                        Label(unseen ? "New" : "Latest", systemImage: "arrow.down").font(.caption.bold()).padding(.horizontal, 10).padding(.vertical, 6).background(.regularMaterial, in: Capsule())
                    }
                    .accessibilityLabel(unseen ? "New messages, scroll to the latest" : "Scroll to the latest")
                    .padding(12).transition(.scale.combined(with: .opacity))
                } }
                .animation(.easeOut(duration: 0.2), value: atBottom)
            }
        }
    }

    func settle() {
        guard viewHeight > 0 else { return }
        let bottom = endY <= viewHeight + 60
        if bottom != atBottom { atBottom = bottom }
        if bottom { unseen = false }
    }

    func toEnd(_ proxy: ScrollViewProxy, after ms: UInt64 = 0, animated: Bool = true) {
        Task {
            if ms > 0 { try? await Task.sleep(nanoseconds: ms * 1_000_000) }
            if animated { withAnimation { proxy.scrollTo("end", anchor: .bottom) } } else { proxy.scrollTo("end", anchor: .bottom) }
        }
    }

    @ViewBuilder func rowView(_ row: ChatRow) -> some View {
        switch row {
        case .user(_, let m):
            HStack { Spacer(minLength: 50); UserBubble(message: m, resend: { link.resend(id, m) }) }
        case .assistant(_, let m):
            HStack(alignment: .top) {
                MarkdownText(text: m.text, selectable: false)
                    .font(.body)
                    .padding(.horizontal, 12).padding(.vertical, 9)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
                    .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 12))
                    .contextMenu { Button { UIPasteboard.general.string = m.text } label: { Label("Copy", systemImage: "doc.on.doc") } }
                Spacer(minLength: 24)
            }
        case .question(_, let m, let live):
            QuestionCard(message: m, live: live, id: id)
        case .tools(_, let lines, let keys):
            ToolRow(lines: lines, expanded: Binding(
                get: { keys.contains { expanded.contains($0) } },
                set: { open in var t = Transaction(); t.disablesAnimations = true; withTransaction(t) { if open { expanded.formUnion(keys) } else { expanded.subtract(keys) } } }))
        case .fold(let k, let title, let lines, let text):
            FoldRow(title: title, lines: lines, text: text, expanded: Binding(
                get: { expanded.contains(k) },
                set: { open in var t = Transaction(); t.disablesAnimations = true; withTransaction(t) { if open { expanded.insert(k) } else { expanded.remove(k) } } }))
        }
    }
}

/// The person's turn: tinted, on the right; `[image]` markers become photo chips; a sent one waits faded
/// until the log has it.
struct UserBubble: View {
    let message: ChatMsg
    var resend: () -> Void = {}
    static let imageMark = try! NSRegularExpression(pattern: #"\[(?:image|Image #?\d+)\]"#, options: [.caseInsensitive])
    var body: some View {
        let ns = message.text as NSString
        let images = UserBubble.imageMark.numberOfMatches(in: message.text, range: NSRange(location: 0, length: ns.length))
        let rest = UserBubble.imageMark.stringByReplacingMatches(in: message.text, range: NSRange(location: 0, length: ns.length), withTemplate: "").trimmingCharacters(in: .whitespacesAndNewlines)
        VStack(alignment: .trailing, spacing: 6) {
            if images > 0 {
                HStack(spacing: 4) {
                    ForEach(0..<images, id: \.self) { _ in
                        Label("Image", systemImage: "photo").font(.caption).padding(.horizontal, 8).padding(.vertical, 3).background(Color.white.opacity(0.2), in: Capsule())
                    }
                }
                .accessibilityElement(children: .ignore).accessibilityLabel(images == 1 ? "An image" : "\(images) images")
            }
            if !rest.isEmpty { Text(rest).font(.body).fixedSize(horizontal: false, vertical: true) }
            if message.pending && message.failed {
                Label("Not delivered · tap to send again", systemImage: "exclamationmark.circle").font(.caption).foregroundStyle(.white.opacity(0.9))
            } else if message.pending && message.unconfirmed {
                Label("No confirmation from the Mac · tap to send again", systemImage: "questionmark.circle").font(.caption).foregroundStyle(.white.opacity(0.9))
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .foregroundStyle(.white)
        .background(message.pending && message.failed ? Color.red.opacity(0.75) : message.pending && message.unconfirmed ? Color.orange.opacity(0.8) : Color.accentColor, in: RoundedRectangle(cornerRadius: 12))
        .opacity(message.pending && !message.failed && !message.unconfirmed ? 0.55 : 1)
        .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 12))
        .onTapGesture { if message.pending && (message.failed || message.unconfirmed) { resend() } }
        .contextMenu { Button { UIPasteboard.general.string = message.text } label: { Label("Copy", systemImage: "doc.on.doc") } }
        .accessibilityHint(message.pending ? (message.failed ? "Not delivered, double-tap to send again" : "Sending") : "")
    }
}

/// Tool calls in a row: one shows as a quiet line; several fold into "5 tool calls" that opens to their lines.
/// The whole row is the tap target; only the chevron animates, so the list never jumps.
/// Thinking and subagents: one quiet line that opens to the text, like a run of tool calls.
struct FoldRow: View {
    let title: String
    let lines: [String]
    let text: String
    @Binding var expanded: Bool
    var body: some View {
        Button { expanded.toggle() } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: title == "Thinking" ? "brain" : "person.2").font(.caption2)
                    Text(title).font(.caption.weight(.medium)).lineLimit(1)
                    if !expanded, !text.isEmpty { Text("· \(text.split(separator: "\n").first ?? "")").font(.caption).lineLimit(1) }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.caption2.weight(.semibold))
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                        .animation(.easeOut(duration: 0.15), value: expanded)
                }
                if expanded {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(Array(lines.enumerated()), id: \.offset) { _, l in
                            Text(l).font(.caption).monospaced().multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        if !text.isEmpty {
                            Text(text).font(.caption).multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(.leading, 18)
                }
            }
            .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }
}

struct ToolRow: View {
    let lines: [String]
    @Binding var expanded: Bool
    var body: some View {
        if lines.count == 1 {
            HStack(spacing: 6) { Image(systemName: "wrench.and.screwdriver").font(.caption2); Text(lines[0]).font(.caption).monospaced().lineLimit(1) }
                .foregroundStyle(.secondary).padding(.leading, 6)
                .accessibilityElement(children: .combine)
        } else {
            Button { expanded.toggle() } label: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Image(systemName: "wrench.and.screwdriver").font(.caption2)
                        Text("\(lines.count) tool calls").font(.caption.weight(.medium))
                        if !expanded, let last = lines.last { Text("· \(last)").font(.caption).lineLimit(1) }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.caption2.weight(.semibold))
                            .rotationEffect(.degrees(expanded ? 90 : 0))
                            .animation(.easeOut(duration: 0.15), value: expanded)
                    }
                    if expanded {
                        VStack(alignment: .leading, spacing: 3) {
                            ForEach(Array(lines.enumerated()), id: \.offset) { _, l in
                                Text(l).font(.caption).monospaced().multilineTextAlignment(.leading)
                                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .padding(.leading, 18)
                    }
                }
                .foregroundStyle(.secondary)
                .padding(.vertical, 4).padding(.horizontal, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(lines.count) tool calls")
            .accessibilityValue(expanded ? "Expanded" : "Collapsed")
            .accessibilityHint(expanded ? "Collapses the list" : "Shows each call")
        }
    }
}

/// The scroll view keeps what was at its bottom edge at the bottom when its size changes (the keyboard, the
/// composer's drawer): no scrolling code runs while the layout animates.
enum KeepEnd { static var native: Bool { if #available(iOS 18.0, *) { true } else { false } } }
extension View {
    @ViewBuilder func keepEndOnResize() -> some View {
        if #available(iOS 18.0, *) { defaultScrollAnchor(.bottom, for: .sizeChanges) } else { self }
    }
}

struct EndOffset: PreferenceKey { static var defaultValue: CGFloat = 0; static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() } }
struct ViewHeight: PreferenceKey { static var defaultValue: CGFloat = 0; static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() } }

/// Three dots breathing while the agent works. Driven by the clock, not by an implicit repeating animation:
/// a `repeatForever` animation on a row inside a scrolling list leaks into the row's layout, so the dots
/// would fly in from outside the pane whenever the list moved.
struct TypingDots: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            HStack(spacing: 4) {
                ForEach(0..<3) { i in
                    let phase = (t * 1.4 - Double(i) * 0.3) * 2 * Double.pi
                    Circle().fill(Color.secondary).frame(width: 6, height: 6).opacity(0.3 + 0.7 * (0.5 + 0.5 * sin(phase)))
                }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10).background(Color(.secondarySystemGroupedBackground), in: Capsule())
        .transaction { $0.animation = nil }
    }
}

/// An AskUserQuestion. The live one (the last, unanswered) takes a tap per option; an answered one is muted,
/// its choice marked; older unanswered ones are history.
struct QuestionCard: View {
    private var link: Link { Link.shared }
    let message: ChatMsg
    let live: Bool
    let id: String
    /// The option tapped here, until the log tells the answer: no second tap meanwhile.
    @State private var tapped: Int?

    /// Which option the log's answer names: the same text, else the longest option the answer contains.
    var chosen: Int? {
        if let t = tapped { return t }
        guard let a = message.answer?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !a.isEmpty else { return nil }
        let opts = message.options.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        if let i = opts.firstIndex(of: a) { return i }
        return opts.enumerated().filter { !$0.element.isEmpty && a.contains($0.element) }.max { $0.element.count < $1.element.count }?.offset
    }
    var actionable: Bool { live && tapped == nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: message.answered ? "checkmark.circle.fill" : "questionmark.circle.fill").foregroundStyle(message.answered ? Color.green : live ? Color.orange : Color.secondary)
                Text(message.answered ? "Answered" : "The agent asks").font(.caption).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            Text(message.text).font(.body).foregroundStyle(live ? .primary : .secondary).fixedSize(horizontal: false, vertical: true)
            ForEach(Array(message.options.enumerated()), id: \.offset) { i, o in
                let picked = chosen == i
                Button {
                    tapped = i
                    link.sendKeys(id, [String(i + 1), "enter"])
                    // If the log never shows the answer (keys lost), the options come back.
                    Task { try? await Task.sleep(nanoseconds: 10_000_000_000); if !message.answered { tapped = nil } }
                } label: {
                    HStack(alignment: .firstTextBaseline) {
                        Text("\(i + 1)").font(.caption).monospacedDigit().foregroundStyle(.secondary).frame(width: 16)
                        Text(o).font(.callout).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        if picked { Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(Color.accentColor) }
                    }
                    .padding(.vertical, live ? 6 : 3)
                    .padding(.horizontal, live ? 0 : 8)
                    .foregroundStyle(picked ? Color.accentColor : live ? Color.primary : Color.secondary)
                    .background(!live && picked ? Color.accentColor.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 8))
                }
                .modifier(OptionStyle(live: live))
                .disabled(!actionable)
                .accessibilityLabel("Option \(i + 1), \(o)")
                .accessibilityAddTraits(picked ? .isSelected : [])
            }
            if message.answered, chosen == nil, let a = message.answer {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "arrowshape.turn.up.left").font(.caption2)
                    Text(a).font(.callout).fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(Color.accentColor)
            }
            if live && tapped == nil { Text("Or write your own answer below.").font(.caption).foregroundStyle(.secondary) }
        }
        .card()
        .opacity(message.answered ? 0.8 : 1)
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(live ? Color.orange.opacity(0.6) : .clear, lineWidth: 1.5))
        .onChange(of: message.answered) { _, done in if done { tapped = nil } }
    }
}

/// Live options are bordered buttons; history ones plain rows.
private struct OptionStyle: ViewModifier {
    let live: Bool
    func body(content: Content) -> some View {
        if live { content.buttonStyle(.bordered) } else { content.buttonStyle(.plain) }
    }
}

/// The raw screen as a terminal in the system appearance: monospace text on the plain background, the last lines of what the agent drew.
/// Prompts, tool lines and the agent's own lines get their tones; long lines wrap.
struct TerminalPane: View {
    @ObservedObject var feed: ScreenFeed
    let online: Bool
    var lines: [String] { feed.lines }
    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if lines.isEmpty { LoadingOrEmpty(loading: online ? "Loading the screen…" : "Your Mac is offline.", empty: online ? "Nothing on screen yet." : "Your Mac is offline.", after: online ? 4 : 0).frame(maxWidth: .infinity).padding(.top, 40) }
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, l in
                        Text(l).font(.caption).monospaced().foregroundStyle(tone(l)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Color.clear.frame(height: 1).id("end")
                }.padding(.horizontal, 14).padding(.vertical, 12)
            }
            .keepEndOnResize()
            .background(Color(.systemBackground))
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color(.separator), lineWidth: 0.5))
            .padding(.horizontal, 10).padding(.top, 6).padding(.bottom, 10)
            .onChange(of: lines) { _, _ in proxy.scrollTo("end", anchor: .bottom) }
        }
        .background(Color(.systemGroupedBackground))
    }
    /// Light emphasis only, in system colours that follow the appearance: the person's prompts in the accent,
    /// tool output muted, errors red; everything else plain.
    func tone(_ l: String) -> Color {
        let t = l.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix(">") || t.hasPrefix("❯") { return .accentColor }
        if t.hasPrefix("⎿") || t.hasPrefix("│") || t.hasPrefix("└") { return .secondary }
        if t.lowercased().contains("error") || t.contains("✗") { return .red }
        return .primary
    }
}


extension PickedFile {
    /// At most this much per file: the relay carries it inside one message.
    static let limit = 10 * 1024 * 1024

    /// A picked photo as JPEG, at most 2048 px on its long side, with a thumbnail.
    static func photo(_ item: PhotosPickerItem) async -> PickedFile? {
        guard let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) else { return nil }
        let side = max(image.size.width, image.size.height)
        let scale = side > 2048 ? 2048 / side : 1
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1
        let resized = UIGraphicsImageRenderer(size: size, format: fmt).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        guard let jpeg = resized.jpegData(compressionQuality: 0.82), jpeg.count <= limit else { return nil }
        let thumb = resized.preparingThumbnail(of: CGSize(width: 66, height: 66))
        let stamp = Int(Date().timeIntervalSince1970 * 1000) % 1_000_000
        return PickedFile(name: "photo-\(stamp).jpg", data: jpeg, thumb: thumb)
    }

    /// A file from the Files app (read while its security scope is open).
    static func file(_ url: URL) -> PickedFile? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url), data.count <= limit else { return nil }
        let thumb = UIImage(data: data)?.preparingThumbnail(of: CGSize(width: 66, height: 66))
        return PickedFile(name: url.lastPathComponent, data: data, thumb: thumb)
    }
}

/// A second opinion on the session's agent, above the composer: where it stands (tap it for the other agent)
/// and what can be done now, the same as the chip in the corner of the agent's tab on the Mac.
struct ReviewBar: View {
    let review: ReviewInfo
    let act: (String) -> Void
    let openOther: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Button(action: openOther) {
                HStack(spacing: 7) {
                    icon
                    Text(review.text).font(.caption).foregroundStyle(review.needsYou ? .primary : .secondary).lineLimit(1)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(review.other == nil)
            .accessibilityLabel(review.text)
            .accessibilityHint(review.other == nil ? "" : "Opens the other agent")
            Spacer(minLength: 4)
            ForEach(review.actions, id: \.self) { a in button(a) }
        }
        .padding(.leading, 12).padding(.trailing, 6).padding(.vertical, 5)
        .background(Color(.tertiarySystemFill), in: Capsule())
        .noSessionSwipe()
    }

    @ViewBuilder var icon: some View {
        switch review.tone {
        case "working": ProgressView().controlSize(.mini)
        case "waiting", "undecided": Circle().fill(.orange).frame(width: 7, height: 7)
        default: Image(systemName: "person.2").font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder func button(_ a: String) -> some View {
        switch a {
        case "stop", "dismiss":
            Button { act(a) } label: { Image(systemName: "xmark").font(.caption.weight(.semibold)).frame(width: 28, height: 28).contentShape(Rectangle()) }
                .buttonStyle(.plain).foregroundStyle(.secondary)
                .accessibilityLabel(a == "stop" ? "Stop the back-and-forth" : "Dismiss the review")
        default:
            let (label, prominent): (String, Bool) = switch a {
                case "start": ("Ask", true)
                case "send": ("Send", true)
                case "more": ("One more round", true)
                case "finish": ("Finish", false)
                default: (a, false)
            }
            if prominent {
                Button(label) { act(a) }.buttonStyle(.borderedProminent).controlSize(.small).font(.caption.weight(.semibold))
            } else {
                Button(label) { act(a) }.buttonStyle(.bordered).controlSize(.small).font(.caption)
            }
        }
    }
}
