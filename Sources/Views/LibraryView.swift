import SwiftUI

/// Every chat that was read, and a search through all of them.
struct LibraryView: View {
    var body: some View { SheetPage(title: "Saved chats") { ChatList() } }
}

/// The way to the other chats, where there are any.
struct SavedChatsLink: View {
    @Environment(ExportEngine.self) private var engine
    @Environment(Pages.self) private var pages

    var body: some View {
        let entries = engine.library.entries, others = entries.filter { $0.id != engine.id || !engine.isSaved }
        if !others.isEmpty {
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

struct ChatList: View {
    @Environment(ExportEngine.self) private var engine
    @Environment(Pages.self) private var pages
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

    private var library: ChatLibrary { engine.library }

    private var shown: [ChatLibrary.Entry] {
        switch place {
        case .all: library.list()
        case .folder(let folder): library.list(in: folder)
        case .archived: library.list(archived: true)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            UndoDelete()
            SearchFields(query: $query, prompt: "Search your chats")
            if let said { Text(said).font(.footnote.weight(.semibold)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
            if query.isEmpty { chats } else { found }
        }
        .foregroundStyle(Theme.ink)
        .task(id: query) {
            guard !query.isEmpty else { return results = nil }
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
        .sheet(item: $about) { AboutChatView(chat: $0.id) }
        .confirmationDialog(deleteTitle, isPresented: Binding(get: { asksToDelete != nil }, set: { if !$0 { asksToDelete = nil } }), titleVisibility: .visible, presenting: asksToDelete) { entries in
            Button(deleteTitle, role: .destructive) { delete(entries) }
            Button("Keep", role: .cancel) {}
        } message: { entries in
            Text("They go from Unbubble only, with their photos and files. Nothing in Messages changes." + (entries.count > 1 ? " Only the last one can be brought back." : " You can undo it until you close Unbubble."))
        }
        .alert(renames == nil ? "New folder" : "Rename the folder", isPresented: $asksForFolder) {
            TextField("Name", text: $folderName)
            Button("Cancel", role: .cancel) { renames = nil }
            Button(renames == nil ? "Make it" : "Rename") { keepFolder() }
        }
    }

    // MARK: The list

    @ViewBuilder private var chats: some View {
        @Bindable var library = library
        if library.entries.isEmpty {
            Text("No saved chats yet").pageHeading()
            Note("Every chat you export stays here until you delete it.")
        } else {
            VStack(spacing: 0) {
                Seam()
                ChoiceRow(title: "Show", values: [(Place.all, "All chats")] + library.folders.map { (.folder($0), $0.name) } + [(.archived, "Archived")], value: $place)
                ChoiceRow(title: "Sort by", values: [(.latest, "Newest message"), (.name, "Name"), (.added, "Date added"), (.messages, "Most messages")], value: $library.order)
            }
            HStack {
                if let picked {
                    QuietButton(title: picked.count == shown.count ? "Pick none" : "Pick all") { self.picked = picked.count == shown.count ? [] : Set(shown.map(\.id)) }
                    QuietButton(title: "Done picking") { self.picked = nil }
                } else {
                    if shown.count > 1 { QuietButton(title: "Pick several") { picked = [] } }
                    if case .folder(let folder) = place { folderMenu(folder) }
                }
            }
            if let picked, !picked.isEmpty { bulk(shown.filter { picked.contains($0.id) }) }
            if shown.isEmpty { Note(place == .archived ? "Nothing is archived. An archived chat is kept, out of the way." : "Nothing here yet. Move a chat here from its menu.") }
            LazyVStack(spacing: 0) {
                Seam()
                ForEach(shown) { entry in
                    row(entry)
                    Seam()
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

    private func open(_ entry: ChatLibrary.Entry, then page: Pages.Page? = nil) {
        guard engine.canSwitch || (entry.id == engine.id && engine.isSaved) else {
            return say(engine.canLeave ? "Pause the chat that is being read first." : "Wait for the file that is being made, or cancel it.")
        }
        guard engine.open(entry.id) else { return say("\(entry.title) can't be read just now. Try again with the \(deviceName) unlocked.") }
        said = nil
        pages.page = page
    }

    private func say(_ text: String) {
        said = text
        AccessibilityNotification.Announcement(text).post()
    }

    // MARK: What can be done with one

    @ViewBuilder private func actions(_ entry: ChatLibrary.Entry) -> some View {
        Button("Open") { open(entry) }
        Button("Read and search it") { open(entry, then: .reader(nil)) }
        if entry.summary.isFinished {
            Button("Read newer messages") {
                open(entry)
                if engine.id == entry.id { Task { await engine.readNewer() } }
            }
        }
        Button(entry.about.isPinned ? "Unpin" : "Pin") { library.edit(entry.id) { $0.isPinned.toggle() } }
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

    private func bulk(_ entries: [ChatLibrary.Entry]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("\(entries.count.formatted()) picked").font(.subheadline.weight(.semibold))
            Menu {
                folders(entries)
                Button(place == .archived ? "Take out of the archive" : "Archive") {
                    for entry in entries { library.edit(entry.id) { $0.isArchived = place != .archived } }
                    picked = nil
                }
                Button("Pin") { for entry in entries { library.edit(entry.id) { $0.isPinned = true } }; picked = nil }
                Button("Delete", role: .destructive) { asksToDelete = entries }
            } label: { MenuLabel(text: "What to do with them") }
        }
    }

    private var deleteTitle: String {
        guard let entries = asksToDelete else { return "" }
        return entries.count == 1 ? "Delete \(entries[0].title)" : "Delete \(entries.count.formatted()) chats"
    }

    private func delete(_ entries: [ChatLibrary.Entry]) {
        for entry in entries {
            // The one being read, or that a file is being made of, stays.
            if entry.id == engine.id, !engine.canSwitch { say("\(entry.title) is in use, and was kept."); continue }
            engine.delete(entry.id)
        }
        picked = nil
    }

    // MARK: Results

    @ViewBuilder private var found: some View {
        if let results {
            let names = Dictionary(library.entries.map { ($0.id, $0.title) }, uniquingKeysWith: { a, _ in a })
            let named = library.entries.filter { !query.text.isEmpty && !SearchIndex.ranges(of: query.text, in: "\($0.title) \($0.summary.chat) \($0.about.note)").isEmpty }
            ForEach(named) { entry in row(entry); Seam() }
            Text(results.total == 0 ? "No messages found" : results.total == 1 ? "1 message" : "\(results.total.formatted()) messages")
                .font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader).accessibilityIdentifier("search-count")
            if library.isIndexing { Note("Still going through your chats. More may turn up.") }
            LazyVStack(spacing: 0) {
                Seam()
                ForEach(results.hits) { hit in
                    HitRow(message: hit.message, side: hit.side, chat: names[hit.chat], looked: query.text) {
                        if let entry = library[hit.chat] { open(entry, then: .reader(.init(id: Marks.key(hit.message), time: hit.message.time))) }
                    }
                    Seam()
                }
            }
            if let next = results.next {
                QuietButton(title: "Show more") {
                    Task {
                        let asked = query, more = await library.search(asked, after: next)
                        if asked == query, self.results?.next == next { self.results?.hits += more.hits; self.results?.next = more.next }
                    }
                }
            }
        } else { ProgressView().tint(Theme.signal).accessibilityLabel("Searching") }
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
