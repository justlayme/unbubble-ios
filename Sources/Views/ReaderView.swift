import SwiftUI

/// The open chat, to be read here: all of its messages as bubbles, a jump to any day, a search
/// through them one result after another, bookmarks, and what files are to leave out.
struct ReaderView: View {
    @Environment(ExportEngine.self) private var engine
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(Pages.self) private var pages
    let opensAt: Marks.Message?
    /// Beside the list of chats, as a part of the main screen, and not a page over it.
    var isBeside = false
    @State private var reader = ChatReader()
    @State private var failure: String?
    @State private var mode = Mode.chat
    @State private var query = SearchIndex.Query()
    @State private var results: SearchIndex.Results?
    @State private var show = Show.all
    @State private var up: Up?
    @State private var ask: MessageAsk?
    @State private var opened: MediaViewer.Opening?
    @State private var said: String?
    @State private var isStepping = false

    private enum Mode { case chat, search, bookmarks }
    private enum Show: Hashable { case all, label(String) }

    /// A page over this one.
    private enum Up: Identifiable, Hashable {
        case details(Int), calendar, gallery, statistics
        var id: Self { self }
    }

    var body: some View {
        Group {
            if isBeside { stage } else {
                NavigationStack {
                    stage
                        .navigationTitle(engine.title)
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                            if reader.count > 0 { ToolbarItem(placement: .topBarLeading) { places } }
                        }
                }
                .preferredColorScheme(.dark)
                .presentationSizing(.page)
            }
        }
        // A file opened from Files needs the room that this chat's own pages take up.
        .onChange(of: up != nil || opened != nil || ask != nil) { _, isUp in if isBeside { pages.isCovered = isUp } }
        .onChange(of: pages.uncovers) { _, _ in if isBeside { (up, opened, ask) = (nil, nil, nil) } }
        .onDisappear { if isBeside { pages.isCovered = false } }
        .sheet(item: $up) { up in
            switch up {
            case .details(let index): MessageDetailsView(reader: reader, index: index)
            case .calendar: if let days = reader.days { CalendarView(days: days, at: reader.dayInSight, bookmarks: reader.marked.map(\.index)) { reader.jump(to: $0.first); mode = .chat } }
            case .gallery: GalleryView { reader.jump(to: $0); mode = .chat }
            case .statistics: StatisticsView()
            }
        }
        .fullScreenCover(item: $opened) { MediaViewer(opening: $0, reader: reader) { reader.jump(to: $0); mode = .chat } }
        .asks($ask, about: reader.record, kept: check)
        .sensoryFeedback(.success, trigger: engine.marks.marks.bookmarks.count)
        .task { await load() }
        .task(id: query) { await look() }
        .task(id: reader.landed) {
            guard reader.landed != nil else { return }
            try? await Task.sleep(for: .seconds(1.6))
            if !Task.isCancelled { reader.settle() }
        }
        .onChange(of: engine.marks.marks) { _, marks in reader.take(marks) }
    }

    private var stage: some View {
        VStack(spacing: 0) {
            if reader.record != nil {
                top
                ZStack {
                    // Kept under the other pages, so that the place in it is kept too.
                    chat.accessibilityHidden(mode != .chat)
                    if mode == .search { page { search } }
                    if mode == .bookmarks { page { bookmarks } }
                }
                if mode == .chat, let find = reader.find { FindBar(find: find, isBusy: isStepping, step: step, list: { mode = .search }, end: { reader.endFind(); query = .init() }) }
            } else {
                page { opening }
            }
        }
        .background(Theme.ground.ignoresSafeArea())
        .foregroundStyle(Theme.ink)
    }

    // MARK: The chat

    private var chat: some View {
        ReaderTable(reader: reader, count: reader.count + 1, goal: reader.goal, version: reader.version) { index in
            if index == reader.count { end } else {
                ReaderRow(reader: reader, index: index, open: { up = .details(index) }, openFile: { opened = .init(id: $0.id) }) { row in
                    MessageActions(engine: engine, row: row, details: { up = .details(index) }, ask: { ask = $0 }, kept: check)
                }
            }
        }
        .ignoresSafeArea(.container, edges: reader.find == nil ? .bottom : [])
    }

    /// Under the last message, once, how to do more with one.
    private var end: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let scheduled = reader.record?.scheduled.count, scheduled > 0 {
                Note("\(scheduled.formatted()) scheduled \(scheduled == 1 ? "message" : "messages") not sent yet \(scheduled == 1 ? "is" : "are") kept with this chat, and not shown here.")
            }
            Note("Tap a message for its exact time and who sent it. Hold it to copy, bookmark, label or leave it out of files.")
        }
        .frame(maxWidth: 640, alignment: .leading)
        .padding(.horizontal, 18).padding(.top, 24)
        .frame(maxWidth: .infinity)
    }

    /// The day that is in sight, which opens the calendar, and the search.
    private var top: some View {
        let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 12))
        return VStack(spacing: 0) {
            layout {
                if isBeside, reader.count > 0 { places.frame(minHeight: 44) }
                if mode == .chat {
                    Button { up = .calendar } label: {
                        Text(reader.dayInSight?.start.formatted(date: .abbreviated, time: .omitted) ?? "Pick a day").underline(color: Theme.dim)
                            .frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel("Go to a day")
                    .accessibilityValue(reader.dayInSight?.start.formatted(date: .complete, time: .omitted) ?? "")
                    .accessibilityIdentifier("reader-day")
                    if !textSize.isAccessibilitySize { Spacer(minLength: 8) }
                    Button { mode = .search } label: { FootnoteLabel(text: "Search this chat") }
                        .keyboardShortcut("f")
                        .accessibilityIdentifier("reader-search")
                } else {
                    Button { mode = .chat } label: { FootnoteLabel(text: "Back to the chat") }.accessibilityIdentifier("reader-back")
                    if !textSize.isAccessibilitySize { Spacer(minLength: 8) }
                }
            }
            .font(.subheadline.weight(.semibold))
            .buttonStyle(PressStyle())
            .frame(maxWidth: 640, alignment: .leading)
            .padding(.horizontal, 18)
            if let said { Text(said).font(.footnote.weight(.semibold)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 18).padding(.bottom, 10) }
            Seam()
        }
    }

    private var places: some View {
        Menu("Go to") {
            Button("First message") { go(to: 0) }
            Button("Last message") { go(to: reader.count - 1) }
            Button("A day") { up = .calendar }
            Section {
                if !reader.marked.isEmpty {
                    if let next = reader.bookmark(after: nil) { Button("Next bookmark") { go(to: next) } }
                    if let last = reader.bookmark(before: nil) { Button("Bookmark before this") { go(to: last) } }
                }
                Button("Bookmarks") { mode = .bookmarks }
            }
            Section {
                Button("Photos and files") { up = .gallery }
                Button("Statistics") { up = .statistics }
            }
        }
        .accessibilityIdentifier("reader-places")
    }

    private func go(to index: Int) {
        mode = .chat
        reader.jump(to: index)
    }

    private func check(_ isKept: Bool) { said = isKept ? nil : "That could not be kept. Try again with the \(deviceName) unlocked." }

    // MARK: The pages over it

    private func page<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) { content() }
                .frame(maxWidth: 600, alignment: .leading)
                .padding(22)
                .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Theme.ground)
    }

    @ViewBuilder private var opening: some View {
        if let failure {
            Text(failure).font(.subheadline.weight(.semibold)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
        } else {
            ProgressView().tint(Theme.signal).frame(maxWidth: .infinity).accessibilityLabel("Opening the chat")
        }
    }

    @ViewBuilder private var bookmarks: some View {
        let labels = engine.marks.marks.labels
        let list = reader.marked.filter { if case .label(let label) = show { $0.bookmark.label == label } else { true } }
        Text(list.count == 1 ? "1 bookmark" : "\(list.count.formatted()) bookmarks").pageHeading()
        if !labels.isEmpty { ChoiceRow(title: "Show", values: [(Show.all, "Every bookmark")] + labels.map { (.label($0), $0) }, value: $show) }
        if !list.isEmpty {
            ExcerptButton(title: list.count == 1 ? "Put it in a file" : "Put these in a file") {
                let label: String = if case .label(let label) = show { label } else { "" }
                pages.page = .export(Excerpt(bookmarks: list.map(\.bookmark), label: label))
            }
        }
        if list.isEmpty { Note("Hold a message and choose Bookmark or Label, and it is listed here. Your files stay as they are.") }
        ForEach(list) { item in
            if let row = reader.row(item.index) {
                VStack(spacing: 0) {
                    HitRow(message: row.message, side: row.side, mark: [item.bookmark.label, item.bookmark.note].filter { !$0.isEmpty }.joined(separator: ": ").nonEmpty) { go(to: item.index) }
                    Seam()
                }
            }
        }
        if case .label(let label) = show {
            Button { engine.removeLabel(label); show = .all } label: { FootnoteLabel(text: "Remove this label") }.font(.footnote).foregroundStyle(Theme.dim)
                .accessibilityHint("The messages stay bookmarked.")
        }
    }

    @ViewBuilder private var search: some View {
        SearchFields(query: $query, prompt: "Search this chat", startsTyping: query.isEmpty)
        if query.isEmpty { Note("Every message in this chat is searched, on this \(deviceName).") }
        else if let results {
            Text(results.total == 0 ? "No messages found" : results.total == 1 ? "1 message" : "\(results.total.formatted()) messages")
                .font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader).accessibilityIdentifier("search-count")
            if results.total > 0 {
                ExcerptButton(title: results.total == 1 ? "Put it in a file" : "Put these in a file") {
                    let asked = here(query), hits = await engine.library.everything(asked)
                    if here(query) == asked, !hits.isEmpty { pages.page = .export(Excerpt(search: asked, hits: hits)) }
                }
            }
            ForEach(Array(results.hits.enumerated()), id: \.element.id) { place, hit in
                VStack(spacing: 0) {
                    HitRow(message: hit.message, side: hit.side, looked: query.text) {
                        guard reader.begin(query, results, at: place) else { return said = "That one was scheduled and not sent, so it isn't in the chat." }
                        (said, mode) = (nil, .chat)
                    }
                    Seam()
                }
            }
            if let next = results.next {
                QuietButton(title: "Show more") {
                    Task {
                        let found = await more(query, next)
                        if self.results?.next == next { self.results?.hits += found.hits; self.results?.next = found.next }
                    }
                }
            }
        } else { ProgressView().tint(Theme.signal).accessibilityLabel("Searching") }
    }

    // MARK: Finding

    private func look() async {
        guard !query.isEmpty else { return results = nil }
        try? await Task.sleep(for: .milliseconds(200))
        guard !Task.isCancelled else { return }
        await engine.library.refreshIndex()
        let found = await engine.library.search(here(query))
        if !Task.isCancelled { results = found }
    }

    private func here(_ query: SearchIndex.Query) -> SearchIndex.Query {
        var query = query
        query.chats = [engine.id]
        return query
    }

    private func more(_ query: SearchIndex.Query, _ place: SearchIndex.Place) async -> SearchIndex.Results { await engine.library.search(here(query), after: place) }

    /// One result on, or back.
    private func step(earlier: Bool) {
        guard !isStepping else { return }
        isStepping = true
        Task {
            await reader.go(earlier: earlier, more: more)
            // The list has what was fetched on the way.
            if let find = reader.find, find.query == query { results = find.results }
            isStepping = false
            if let find = reader.find { AccessibilityNotification.Announcement("\(find.number.formatted()) of \(find.results.total.formatted())").post() }
        }
    }

    private func load() async {
        guard reader.record == nil else { return }
        do {
            await reader.open(try await engine.whole(), marks: engine.marks.marks, at: opensAt)
        } catch is CancellationError {
        } catch { failure = "This chat can't be opened just now: \(error.localizedDescription)" }
    }
}

/// Makes a file of some messages only.
struct ExcerptButton: View {
    @Environment(ExportEngine.self) private var engine
    let title: String
    let action: () async -> Void
    @State private var isBusy = false

    var body: some View {
        QuietButton(title: isBusy ? "Collecting them" : title) {
            isBusy = true
            Task {
                await action()
                isBusy = false
            }
        }
        .disabled(isBusy || engine.maker.isBusy)
        .accessibilityHint("A file with only these messages, which says that it is an excerpt.")
        .accessibilityIdentifier("make-excerpt")
    }
}

extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}

/// One row of the table. It looks at the reader itself, so a bookmark or a redaction draws
/// again only what is on the screen.
private struct ReaderRow<Actions: View>: View {
    let reader: ChatReader
    let index: Int
    let open: () -> Void
    let openFile: (SavedAttachment) -> Void
    @ViewBuilder let actions: (ChatReader.Row) -> Actions

    var body: some View {
        if let row = reader.row(index) {
            MessageBubble(row: row, isLanded: reader.landed == index, looked: reader.find?.query.text ?? "", open: open, openFile: openFile) { actions(row) }
        }
    }
}

/// At the foot of the chat while a search is gone through.
private struct FindBar: View {
    let find: ChatReader.Find
    let isBusy: Bool
    let step: (_ earlier: Bool) -> Void
    let list: () -> Void
    let end: () -> Void
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 14))
        Foot {
            layout {
                Text("\(find.number.formatted()) of \(find.results.total.formatted())").monospacedDigit().accessibilityIdentifier("find-place")
                if !textSize.isAccessibilitySize { Spacer(minLength: 0) }
                Button { step(true) } label: { FootnoteLabel(text: "Previous") }.disabled(!find.hasEarlier || isBusy).keyboardShortcut("g", modifiers: [.command, .shift])
                    .accessibilityLabel("Previous result").accessibilityHint("The one before in the chat")
                Button { step(false) } label: { FootnoteLabel(text: "Next") }.disabled(!find.hasLater || isBusy).keyboardShortcut("g")
                    .accessibilityLabel("Next result").accessibilityHint("The one after in the chat")
                Button(action: list) { FootnoteLabel(text: "All") }.accessibilityLabel("All results")
                Button(action: end) { FootnoteLabel(text: "End") }.accessibilityLabel("End the search")
            }
            .font(.subheadline.weight(.semibold))
            .tint(Theme.signal)
        }
    }
}
