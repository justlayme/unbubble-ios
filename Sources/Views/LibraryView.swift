import SwiftUI

/// Every chat that was read, and a search through all of them, as a page over an open chat.
struct LibraryView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ChatList(style: .page)
                .navigationTitle("Saved chats")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .preferredColorScheme(.dark)
    }
}

/// The way to the other chats, where there are any.
struct SavedChatsLink: View {
    @Environment(ExportEngine.self) private var engine
    @Environment(Pages.self) private var pages

    var body: some View {
        let entries = engine.library.entries, others = entries.filter { $0.id != engine.id || !engine.isSaved }
        if !others.isEmpty, !pages.isWide {
            VStack(spacing: 0) {
                Seam()
                LinkRow(title: "Saved chats", detail: "\(ListFormatter.localizedString(byJoining: engine.library.list().filter { entry in others.contains { $0.id == entry.id } }.prefix(3).map(\.title)))\(others.count > 3 ? " and more" : ""). Open, search and update them.") { pages.page = .library }
                Seam()
            }
        }
    }
}

/// What was deleted last can still come back.
struct UndoDelete: View {
    @Environment(ExportEngine.self) private var engine

    var body: some View {
        let gone = engine.library.deleted
        if !gone.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(gone.count == 1 ? "\(gone[0].title) is deleted." : "\(gone.count.formatted()) chats are deleted.").font(.subheadline.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                HStack {
                    QuietButton(title: "Undo") { engine.undoDelete() }
                    QuietButton(title: "Delete for good") { engine.library.finishDelete() }
                }
                Note("Undo works until you close Unbubble or delete something else.")
            }
            .accessibilityElement(children: .contain)
        }
    }
}

/// The saved chats: the first screen once there are any, a column beside the open chat on a wide
/// iPad, and a page over it anywhere else.
struct ChatList<Head: View, Tail: View>: View {
    enum Style { case home, column, page }

    @Environment(ExportEngine.self) private var engine
    @Environment(Pages.self) private var pages
    @Environment(\.dynamicTypeSize) private var textSize
    let style: Style
    var top: CGFloat = 14
    @ViewBuilder let head: Head
    @ViewBuilder let tail: Tail
    @State private var query = SearchIndex.Query()
    @State private var results: SearchIndex.Results?
    @State private var place = Place.all
    /// Nil while nothing is being picked.
    @State private var picked: Set<String>?
    @State private var about: ChatLibrary.Entry?
    @State private var said: String?
    @State private var asksToDelete: [ChatLibrary.Entry]?
    @State private var asksForFolder = false
    @State private var folderName = ""
    @State private var filed: [String] = []
    @State private var renames: ChatLibrary.Folder?

    enum Place: Hashable { case all, folder(ChatLibrary.Folder), archived }

    init(style: Style, top: CGFloat = 14, @ViewBuilder head: () -> Head, @ViewBuilder tail: () -> Tail) {
        (self.style, self.top, self.head, self.tail) = (style, top, head(), tail())
    }

    private var library: ChatLibrary { engine.library }

    private var shown: [ChatLibrary.Entry] {
        switch place {
        case .all: library.list()
        case .folder(let folder): library.list(in: folder)
        case .archived: library.list(archived: true)
        }
    }

    /// Those of the picked ones that can be seen, in the order they are in.
    private var chosen: [ChatLibrary.Entry] { shown.filter { picked?.contains($0.id) == true } }

    var body: some View {
        List {
            block {
                if Head.self != EmptyView.self { head }
                UndoDelete()
                if !library.entries.isEmpty { heading }
                if !library.entries.isEmpty { SearchFields(query: $query, prompt: "Search your chats") }
                if let said { Text(said).font(.footnote.weight(.semibold)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
                if query.isEmpty { choices }
            }
            .padding(.top, top)
            .padding(.bottom, 14)
            .modifier(ListLine(inset: inset, hasSeam: query.isEmpty && !shown.isEmpty))
            if query.isEmpty { chats } else { found }
            if Tail.self != EmptyView.self, query.isEmpty {
                block { tail }.padding(.top, 22).modifier(ListLine(inset: inset))
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 1)
        // A plain button in a list row answers to a tap anywhere on the row.
        .buttonStyle(.borderless)
        .background(Theme.ground.ignoresSafeArea())
        .foregroundStyle(Theme.ink)
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom, spacing: 0) { if picked != nil, !textSize.isAccessibilitySize { Foot { bulk } } }
        .task(id: query) {
            guard !query.isEmpty else { return results = nil }
            picked = nil
            // The reader is still typing.
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
            let first = await library.search(query)
            guard !Task.isCancelled else { return }
            results = first
            await library.refreshIndex()
            let whole = await library.search(query)
            if !Task.isCancelled { results = whole }
        }
        .task { library.rescan(); await library.refreshIndex() }
        .onChange(of: picked != nil) { _, isPicking in if style == .home { pages.isPicking = isPicking } }
        .onChange(of: place) { _, _ in if picked != nil { picked = [] } }
        .onDisappear { if style == .home { pages.isPicking = false } }
        .sheet(item: $about) { AboutChatView(chat: $0.id) }
        .confirmationDialog(deleteTitle, isPresented: Binding(get: { asksToDelete != nil }, set: { if !$0 { asksToDelete = nil } }), titleVisibility: .visible, presenting: asksToDelete) { entries in
            Button(deleteTitle, role: .destructive) { delete(entries) }
            Button("Keep", role: .cancel) {}
        } message: { entries in
            Text("\(entries.count == 1 ? "It goes" : "They go") from Unbubble only, with \(entries.count == 1 ? "its" : "their") photos and files. Nothing in Messages changes. You can undo it until you close Unbubble or delete something else.")
        }
        .alert(renames == nil ? "New folder" : "Rename the folder", isPresented: $asksForFolder) {
            TextField("Name", text: $folderName)
            Button("Cancel", role: .cancel) { renames = nil }
            Button(renames == nil ? "Make it" : "Rename") { keepFolder() }
        }
    }

    private var inset: CGFloat { style == .column ? 18 : 22 }

    private func block(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 18) { content() }
    }

    // MARK: The list

    /// Picking is beside the heading, so that on a small phone the first chat is in sight.
    private var heading: some View {
        let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
        return layout {
            Text(style == .page ? (library.entries.count == 1 ? "1 chat" : "\(library.entries.count.formatted()) chats") : "Saved chats")
                .font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader).accessibilityIdentifier("library")
            if !textSize.isAccessibilitySize { Spacer(minLength: 0) }
            if picked == nil, query.isEmpty, shown.count > 1 {
                Button { picked = [] } label: { FootnoteLabel(text: "Pick several") }.font(.subheadline.weight(.semibold)).foregroundStyle(Theme.signal)
            }
        }
    }

    /// What is over the chats: which are shown, in what order, and picking several.
    @ViewBuilder private var choices: some View {
        @Bindable var library = library
        if library.entries.isEmpty {
            Text("No saved chats yet").pageHeading()
            Note("Every chat you export stays here until you delete it.")
        } else {
            // With a few chats there is nothing to sort out, and they come first.
            if library.entries.count > 4 || !library.folders.isEmpty || library.entries.contains(where: { $0.about.isArchived }) {
                VStack(spacing: 0) {
                    Seam()
                    ChoiceRow(title: "Show", values: [(Place.all, "All chats")] + library.folders.map { (.folder($0), $0.name) } + [(.archived, "Archived")], value: $place)
                    ChoiceRow(title: "Sort by", values: [(.latest, "Newest message"), (.name, "Name"), (.added, "Date added"), (.messages, "Most messages")], value: $library.order)
                }
            }
            if picked != nil || isInFolder {
                HStack {
                    if picked != nil {
                        QuietButton(title: chosen.count == shown.count ? "Pick none" : "Pick all") { picked = chosen.count == shown.count ? [] : Set(shown.map(\.id)) }
                        QuietButton(title: "Done picking") { picked = nil }
                    } else {
                        if case .folder(let folder) = place { folderMenu(folder) }
                    }
                }
            }
            if picked != nil, textSize.isAccessibilitySize { bulk }
            if shown.isEmpty { Note(place == .archived ? "Nothing is archived. An archived chat is kept, out of the way." : place == .all ? "Every chat is archived. Choose Archived above to see them." : "Nothing here yet. Move a chat here from its menu.") }
        }
    }

    private var isInFolder: Bool { if case .folder = place { true } else { false } }

    @ViewBuilder private var chats: some View {
        ForEach(shown) { entry in
            row(entry)
                .modifier(ListLine(inset: inset, hasSeam: true))
                .swipeActions(edge: .leading) {
                    if picked == nil {
                        Button(entry.about.isPinned ? "Unpin" : "Pin") { library.edit(entry.id) { $0.isPinned.toggle() } }.tint(Theme.swipe)
                    }
                }
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    if picked == nil {
                        // Without the destructive role, which takes the row away before the reader has answered.
                        Button("Delete") { asksToDelete = [entry] }.tint(Theme.swipeDelete)
                        Button(entry.about.isArchived ? "Unarchive" : "Archive") { library.edit(entry.id) { $0.isArchived.toggle() } }.tint(Theme.swipeQuiet)
                    }
                }
        }
    }

    private func folderMenu(_ folder: ChatLibrary.Folder) -> some View {
        Menu {
            Button("Rename the folder") { (renames, folderName, asksForFolder) = (folder, folder.name, true) }
            Button("Remove the folder", role: .destructive) {
                library.remove(folder)
                place = .all
            }
        } label: { MenuLabel(text: "Folder") }
        .accessibilityHint("Its chats stay when a folder is removed.")
    }

    private func row(_ entry: ChatLibrary.Entry) -> some View {
        let isOpen = entry.id == engine.id && engine.isSaved, isPicked = picked?.contains(entry.id) == true
        return HStack(alignment: .top, spacing: 8) {
            Button { tap(entry) } label: {
                HStack(alignment: .top, spacing: 12) {
                    if picked != nil {
                        Rectangle().fill(isPicked ? Theme.signal : .clear).overlay(Rectangle().strokeBorder(isPicked ? Theme.signal : Theme.dim)).frame(width: 14, height: 14).padding(.top, 4)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        if entry.about.isPinned || isOpen { SmallLabel(text: [isOpen ? "Open now" : nil, entry.about.isPinned ? "Pinned" : nil].compactMap { $0 }.joined(separator: ", "), color: Theme.signal) }
                        Text(entry.title).font(.headline)
                        Text(detail(entry)).font(.footnote).foregroundStyle(Theme.soft)
                        if !entry.about.note.isEmpty { Text(entry.about.note).font(.footnote).foregroundStyle(Theme.ink).lineLimit(2) }
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(isPicked ? [.isButton, .isSelected] : .isButton)
            .accessibilityIdentifier("chat-row")
            if picked == nil {
                Menu { actions(entry) } label: {
                    Text("•••").font(.footnote.weight(.bold)).foregroundStyle(Theme.soft).frame(width: 44, height: 48).contentShape(Rectangle())
                }
                .accessibilityLabel("More for \(entry.title)")
            }
        }
        .contextMenu { if picked == nil { actions(entry) } }
    }

    private func detail(_ entry: ChatLibrary.Entry) -> String {
        let summary = entry.summary
        if entry.isShut { return "This chat can't be read just now. It is kept as it is: try again with the \(deviceName) unlocked." }
        var parts = ["\(summary.messages == 1 ? "1 message" : "\(summary.messages.formatted()) messages")"]
        if let first = summary.first, let last = summary.last {
            func day(_ time: TimeInterval) -> String { Date(timeIntervalSince1970: time).formatted(date: .abbreviated, time: .omitted) }
            parts.append(day(first) == day(last) ? day(first) : "\(day(first)) to \(day(last))")
        }
        if !summary.isFinished { parts.append("not finished") }
        if entry.isRenamed, !summary.chat.isEmpty { parts.append("\(summary.chat) in Messages") }
        if place == .all, let folder = entry.about.folder { parts.append("in \(folder.name)") }
        return parts.joined(separator: ", ")
    }

    private func tap(_ entry: ChatLibrary.Entry) {
        guard picked != nil else { return open(entry) }
        if picked?.remove(entry.id) == nil { picked?.insert(entry.id) }
    }

    /// Opens a chat, and then a page of it if there is one to go to.
    private func open(_ entry: ChatLibrary.Entry, then act: (() -> Void)? = nil) {
        guard engine.canSwitch || (entry.id == engine.id && engine.isSaved) else {
            return say(engine.canLeave ? "Pause the chat that is being read first." : "Wait for the file that is being made, or cancel it.")
        }
        guard engine.open(entry.id) else { return say("\(entry.title) can't be read just now. Try again with the \(deviceName) unlocked.") }
        said = nil
        // The place in the chat that was beside the list is no place in this one.
        if case .messages = pages.side { pages.side = .messages(nil, UUID()) }
        pages.page = nil
        act?()
    }

    private func say(_ text: String) {
        said = text
        AccessibilityNotification.Announcement(text).post()
    }

    // MARK: What can be done with one

    @ViewBuilder private func actions(_ entry: ChatLibrary.Entry) -> some View {
        Button("Open") { open(entry) }
        Button("Read and search it") { open(entry) { pages.read() } }
        if entry.summary.isFinished {
            Button("Read newer messages") {
                open(entry)
                if engine.id == entry.id { Task { await engine.readNewer() } }
            }
        }
        Button(entry.about.isPinned ? "Unpin" : "Pin") { library.edit(entry.id) { $0.isPinned.toggle() } }
        if entry.summary.isFinished { Button("Pick it, to export several") { picked = [entry.id] } }
        Button("Name and note") { about = entry }
        folders([entry])
        Button(entry.about.isArchived ? "Take out of the archive" : "Archive") { library.edit(entry.id) { $0.isArchived.toggle() } }
        Button("Duplicate") {
            do { _ = try engine.duplicate(entry.id) } catch { say("It could not be copied: \(error.localizedDescription)") }
        }
        Button("Delete", role: .destructive) { asksToDelete = [entry] }
    }

    private func folders(_ entries: [ChatLibrary.Entry]) -> some View {
        Menu("Move to a folder") {
            ForEach(library.folders) { folder in Button(folder.name) { for entry in entries { library.edit(entry.id) { $0.folder = folder } } } }
            if entries.contains(where: { $0.about.folder != nil }) { Button("No folder") { for entry in entries { library.edit(entry.id) { $0.folder = nil } } } }
            Button("New folder") { (filed, renames, folderName, asksForFolder) = (entries.map(\.id), nil, "", true) }
        }
    }

    private func keepFolder() {
        defer { (filed, renames) = ([], nil) }
        if let renames {
            library.rename(renames, to: folderName)
            if let folder = library.folders.first(where: { $0.id == renames.id }) { place = .folder(folder) }
        } else if let folder = library.makeFolder(folderName) {
            for id in filed { library.edit(id) { $0.folder = folder } }
        }
    }

    /// What can be done with the picked ones, at the foot where the hand already is.
    private var bulk: some View {
        let entries = chosen
        return VStack(alignment: .leading, spacing: 10) {
            Text(entries.isEmpty ? "Tap the chats you want" : "\(entries.count.formatted()) picked").font(.subheadline.weight(.semibold)).accessibilityIdentifier("picked")
            PrimaryButton(title: entries.count > 1 ? "Export \(entries.count.formatted()) chats" : "Export") {
                pages.page = .several(.init(chats: entries.map(\.id), paper: engine.options.paper))
                picked = nil
            }
            .disabled(entries.isEmpty || engine.maker.isBusy)
            .accessibilityIdentifier("export-picked")
            HStack {
                QuietButton(title: place == .archived ? "Unarchive" : "Archive") {
                    for entry in entries { library.edit(entry.id) { $0.isArchived = place != .archived } }
                    picked = nil
                }
                Menu {
                    folders(entries)
                    Button("Pin") { for entry in entries { library.edit(entry.id) { $0.isPinned = true } }; picked = nil }
                    Button("Delete", role: .destructive) { asksToDelete = entries }
                } label: { MenuLabel(text: "More") }
                .accessibilityIdentifier("more-picked")
            }
            .disabled(entries.isEmpty)
        }
    }

    private var deleteTitle: String {
        guard let entries = asksToDelete else { return "" }
        return entries.count == 1 ? "Delete \(entries[0].title)" : "Delete \(entries.count.formatted()) chats"
    }

    private func delete(_ entries: [ChatLibrary.Entry]) {
        // The one being read, or that a file is being made of, stays.
        let kept = engine.canSwitch ? nil : entries.first { $0.id == engine.id }
        engine.delete(entries.map(\.id).filter { $0 != kept?.id })
        if let kept { say("\(kept.title) is in use, and was kept.") }
        picked = nil
    }

    // MARK: Results

    @ViewBuilder private var found: some View {
        if let results {
            let names = Dictionary(library.entries.map { ($0.id, $0.title) }, uniquingKeysWith: { a, _ in a })
            let named = library.entries.filter { !query.text.isEmpty && !SearchIndex.ranges(of: query.text, in: "\($0.title) \($0.summary.chat) \($0.about.note)").isEmpty }
            ForEach(named) { row($0).modifier(ListLine(inset: inset, hasSeam: true)) }
            block {
                Text(results.total == 0 ? "No messages found" : results.total == 1 ? "1 message" : "\(results.total.formatted()) messages")
                    .font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader).accessibilityIdentifier("search-count")
                if library.isIndexing { Note("Still going through your chats. More may turn up.") }
                if results.total > 0 { ExcerptButton(title: results.total == 1 ? "Put it in a file" : "Put these in a file") { await export(query) } }
            }
            .padding(.vertical, 14)
            .modifier(ListLine(inset: inset, hasSeam: true))
            ForEach(results.hits) { hit in
                HitRow(message: hit.message, side: hit.side, chat: names[hit.chat], looked: query.text) {
                    if let entry = library[hit.chat] { open(entry) { pages.read(.init(id: Marks.key(hit.message), time: hit.message.time)) } }
                }
                .modifier(ListLine(inset: inset, hasSeam: true))
            }
            if let next = results.next {
                QuietButton(title: "Show more") {
                    Task {
                        let asked = query, more = await library.search(asked, after: next)
                        if asked == query, self.results?.next == next { self.results?.hits += more.hits; self.results?.next = more.next }
                    }
                }
                .padding(.vertical, 14)
                .modifier(ListLine(inset: inset))
            }
        } else {
            ProgressView().tint(Theme.signal).accessibilityLabel("Searching").padding(.vertical, 14).modifier(ListLine(inset: inset))
        }
    }

    /// All that was found and not only what is listed yet: as an excerpt of the one chat it is in,
    /// or of each of several.
    private func export(_ query: SearchIndex.Query) async {
        let hits = await library.everything(query)
        guard self.query == query, !hits.isEmpty else { return }
        let found = Dictionary(grouping: hits, by: \.chat).mapValues { Excerpt(search: query, hits: $0) }
        let entries = library.list(archived: false) + library.list(archived: true), chats = entries.map(\.id).filter { found[$0] != nil }
        if chats.count == 1, let entry = library[chats[0]], entry.summary.isFinished {
            open(entry) { pages.page = .export(found[entry.id]) }
        } else {
            pages.page = .several(.init(chats: chats, paper: engine.options.paper, excerpts: found))
        }
    }
}

extension ChatList where Head == EmptyView, Tail == EmptyView {
    init(style: Style, top: CGFloat = 14) { self.init(style: style, top: top, head: { EmptyView() }, tail: { EmptyView() }) }
}

/// One line of the list, in the same column as every other page and without the system's own lines.
private struct ListLine: ViewModifier {
    let inset: CGFloat
    var hasSeam = false

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) { if hasSeam { Seam() } }
            .frame(maxWidth: 600, alignment: .leading)
            .frame(maxWidth: .infinity)
            .listRowInsets(EdgeInsets(top: 0, leading: inset, bottom: 0, trailing: inset))
            .listRowSeparator(.hidden)
            .listRowBackground(Theme.ground)
    }
}

/// A menu's own button, drawn as the quiet ones are.
struct MenuLabel: View {
    let text: String

    var body: some View {
        Text(text.uppercased()).actionFont().kerning(1.2).foregroundStyle(Theme.ink)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 52)
            .overlay(Rectangle().strokeBorder(Theme.line))
            .contentShape(Rectangle())
            .accessibilityLabel(text)
    }
}

/// What to look for: words, and who, when and what beside them.
struct SearchFields: View {
    @Binding var query: SearchIndex.Query
    let prompt: String
    /// Opened to be typed in at once.
    var startsTyping = false
    @State private var isOpen = false
    @FocusState private var isTyping: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                TextField(prompt, text: $query.text).autocorrectionDisabled().submitLabel(.search)
                    .focused($isTyping)
                    .onAppear { if startsTyping { isTyping = true } }
                    .accessibilityIdentifier("search-field")
                if !query.text.isEmpty {
                    Button { query.text = "" } label: { FootnoteLabel(text: "Clear") }.font(.footnote.weight(.semibold)).foregroundStyle(Theme.soft)
                        .accessibilityLabel("Clear the search")
                }
            }
            .fieldBox()
            Button { isOpen.toggle() } label: { FootnoteLabel(text: isOpen ? "Fewer choices" : "Who, when and photos\(isNarrowed ? ", chosen" : "")") }
                .font(.footnote).foregroundStyle(isNarrowed ? Theme.signal : Theme.soft)
            if isOpen {
                Seam()
                ChoiceRow(title: "Sent by", values: [(nil, "Anyone"), (.me, "Me"), (.them, "The other person")], value: $query.side)
                SwitchRow(title: "Only with a photo or file", isOn: $query.hasAttachment)
                SwitchRow(title: "Only some dates", isOn: Binding(get: { query.from != nil }, set: { on in
                    let today = Calendar.current.startOfDay(for: Date())
                    (query.from, query.to) = on ? (Calendar.current.date(byAdding: .month, value: -1, to: today)?.timeIntervalSince1970, today.timeIntervalSince1970 + 86_400) : (nil, nil)
                }))
                if let from = query.from, let to = query.to {
                    DatePicker("From", selection: day(from) { query.from = $0; query.to = max(to, Self.after($0)) }, displayedComponents: .date).frame(minHeight: 48)
                    DatePicker("To", selection: day(Self.before(to)) { query.to = Self.after($0); query.from = min(from, $0) }, displayedComponents: .date).frame(minHeight: 48)
                }
                Note("Words in quotes are found in that order: \"see you\".").padding(.top, 10)
            }
        }
        .font(.subheadline)
        .tint(Theme.signal)
    }

    private var isNarrowed: Bool { query.side != nil || query.hasAttachment || query.from != nil }

    private func day(_ time: TimeInterval, _ set: @escaping (TimeInterval) -> Void) -> Binding<Date> {
        Binding(get: { Date(timeIntervalSince1970: time) }, set: { set(Calendar.current.startOfDay(for: $0).timeIntervalSince1970) })
    }
    /// The start of the day after this one, whatever the clocks do in between.
    private static func after(_ day: TimeInterval) -> TimeInterval { (Calendar.current.date(byAdding: .day, value: 1, to: Date(timeIntervalSince1970: day)) ?? .distantFuture).timeIntervalSince1970 }
    private static func before(_ end: TimeInterval) -> TimeInterval { (Calendar.current.date(byAdding: .day, value: -1, to: Date(timeIntervalSince1970: end)) ?? .distantPast).timeIntervalSince1970 }
}

/// One message that was found.
struct HitRow: View {
    let message: ExportedMessage
    let side: Sides.Side
    var chat: String?
    var looked = ""
    var mark: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                if let chat { Text(chat).font(.subheadline.weight(.semibold)) }
                if let mark { SmallLabel(text: mark, color: Theme.signal) }
                words.font(.subheadline)
                Text("\(side == .me ? "You" : message.label.isEmpty || message.label == Sides.noSender ? "Unknown" : message.label), \(Date(timeIntervalSince1970: message.time).formatted(date: .abbreviated, time: .shortened))\(message.type == .scheduled ? ", scheduled" : "")")
                    .font(.footnote).foregroundStyle(Theme.soft)
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("hit")
    }

    /// What was looked for stands out by weight and a line, not by its color alone.
    private var words: Text {
        let text = message.text.replacingOccurrences(of: "\u{FFFC}", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return Text("Photo or file").foregroundStyle(Theme.soft) }
        var line = AttributedString()
        for part in SearchIndex.snippet(text, for: looked) {
            var piece = AttributedString(part.text)
            if part.isFound { (piece.foregroundColor, piece.underlineStyle, piece.inlinePresentationIntent) = (Theme.signal, .single, .stronglyEmphasized) }
            line += piece
        }
        return Text(line)
    }
}

/// What the reader calls a chat, their note on it, and where it is kept.
struct AboutChatView: View {
    @Environment(ExportEngine.self) private var engine
    let chat: String
    @State private var title = ""
    @State private var note = ""
    @State private var folder: ChatLibrary.Folder?
    @State private var newFolder = ""
    @State private var said: String?

    var body: some View {
        SheetPage(title: "Name and note") {
            if let entry = engine.library[chat] {
                VStack(alignment: .leading, spacing: 8) {
                    SmallLabel(text: "Your name for this chat").accessibilityAddTraits(.isHeader)
                    TextField(entry.summary.chat, text: $title).submitLabel(.done).fieldBox().accessibilityIdentifier("chat-title")
                    Note("Messages calls it \(entry.summary.chat.isEmpty ? "nothing" : entry.summary.chat). That name stays with the messages, and files use it unless you choose your own names under See it first.")
                }
                VStack(alignment: .leading, spacing: 8) {
                    SmallLabel(text: "Your note").accessibilityAddTraits(.isHeader)
                    TextField("Only for you. It is in no file.", text: $note, axis: .vertical).lineLimit(3...12).fieldBox().accessibilityIdentifier("chat-note")
                }
                VStack(alignment: .leading, spacing: 0) {
                    Seam()
                    ChoiceRow(title: "Folder", values: [(nil, "None")] + engine.library.folders.map { (Optional($0), $0.name) }, value: $folder)
                    TextField("Or a new folder", text: $newFolder).submitLabel(.done).fieldBox().padding(.top, 10)
                }
                if let said { Text(said).font(.footnote.weight(.semibold)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
            }
        }
        .onAppear {
            guard let about = engine.library[chat]?.about else { return }
            (title, note, folder) = (about.title, about.note, about.folder)
        }
        // Kept as it is typed: Done, a swipe or a call that comes in all end this page.
        .onChange(of: note) { _, _ in keep() }
        .onChange(of: folder) { _, _ in keep() }
        .onDisappear {
            engine.rename(title, chat: chat)
            if let made = engine.library.makeFolder(newFolder) { engine.library.edit(chat) { $0.folder = made } }
        }
    }

    private func keep() {
        said = engine.library.edit(chat) { ($0.note, $0.folder) = (note, folder) } ? nil : "That could not be kept. Try again with the \(deviceName) unlocked."
    }
}
