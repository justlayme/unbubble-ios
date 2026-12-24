import ImageIO
import QuickLook
import SwiftUI

/// The open chat, to be read here: all of its messages, a search through them, bookmarks, and
/// what files are to leave out.
struct ReaderView: View {
    @Environment(ExportEngine.self) private var engine
    let opensAt: Marks.Message?
    @State private var record: ExportRecord?
    @State private var failure: String?
    /// The messages on the page. A chat can have a hundred thousand, so they come in parts.
    @State private var range = 0..<0
    @State private var refs: [Int: Marks.Message] = [:]
    /// The marked messages' places in the chat.
    @State private var marked: [(index: Int, bookmark: Marks.Bookmark)] = []
    @State private var query = SearchIndex.Query()
    @State private var results: SearchIndex.Results?
    @State private var show = Show.all
    @State private var goal: Int?
    @State private var redacts: RedactView.Target?
    @State private var noted: Marks.Message?
    @State private var labels: Marks.Message?
    @State private var typed = ""
    @State private var preview: URL?
    @State private var said: String?
    @Environment(\.dismiss) private var dismiss

    private enum Show: Hashable { case all, bookmarks, label(String) }
    private static let part = 200

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) { content(proxy) }
                        .frame(maxWidth: 600, alignment: .leading)
                        .padding(22)
                        .frame(maxWidth: .infinity)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: goal) { _, index in
                    guard let index else { return }
                    Task {
                        // The part it is in has to be on the page first.
                        try? await Task.sleep(for: .milliseconds(60))
                        proxy.scrollTo(index, anchor: .center)
                        goal = nil
                    }
                }
            }
            .background(Theme.ground.ignoresSafeArea())
            .foregroundStyle(Theme.ink)
            .navigationTitle(engine.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .preferredColorScheme(.dark)
        .presentationSizing(.page)
        .quickLookPreview($preview)
        .sheet(item: $redacts) { RedactView(target: $0, record: record) }
        .alert("A note on this message", isPresented: Binding(get: { noted != nil }, set: { if !$0 { noted = nil } }), presenting: noted) { ref in
            TextField("Only for you. It is in no file.", text: $typed)
            Button("Cancel", role: .cancel) {}
            Button("Keep") { mark(ref) { $0.note = typed } }
        }
        .alert("New label", isPresented: Binding(get: { labels != nil }, set: { if !$0 { labels = nil } }), presenting: labels) { ref in
            TextField("Name", text: $typed)
            Button("Cancel", role: .cancel) {}
            Button("Add") { mark(ref) { $0.label = typed } }
        }
        .task { await load() }
        .task(id: query) { await search() }
        .onChange(of: engine.marks.marks.bookmarks) { _, _ in findMarks() }
    }

    @ViewBuilder private func content(_ proxy: ScrollViewProxy) -> some View {
        if let record {
            SearchFields(query: $query, prompt: "Search this chat")
            if let said { Text(said).font(.footnote.weight(.semibold)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
            if !query.isEmpty { found(record) } else {
                if !engine.marks.marks.bookmarks.isEmpty {
                    ChoiceRow(title: "Show", values: [(Show.all, "Every message"), (.bookmarks, "Bookmarks")] + engine.marks.marks.labels.map { (.label($0), $0) }, value: $show)
                }
                if show == .all { messages(record, proxy) } else { bookmarks(record) }
            }
        } else if let failure {
            Text(failure).font(.subheadline.weight(.semibold)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
        } else {
            ProgressView().tint(Theme.signal).frame(maxWidth: .infinity).accessibilityLabel("Opening the chat")
        }
    }

    // MARK: Messages

    @ViewBuilder private func messages(_ record: ExportRecord, _ proxy: ScrollViewProxy) -> some View {
        if record.messages.count > Self.part {
            HStack {
                QuietButton(title: "Oldest") { go(to: 0) }
                QuietButton(title: "Newest") { go(to: record.messages.count - 1) }
            }
        }
        if range.lowerBound > 0 {
            QuietButton(title: "Earlier messages") {
                let top = range.lowerBound
                widen(max(0, top - Self.part)..<range.upperBound)
                goal = top
            }
        }
        let redactions = Shown(engine.marks.marks.redactions)
        ForEach(range, id: \.self) { index in
            let message = record.messages[index]
            VStack(alignment: .leading, spacing: 14) {
                if index == range.lowerBound || !Calendar.current.isDate(Date(timeIntervalSince1970: record.messages[index - 1].time), inSameDayAs: Date(timeIntervalSince1970: message.time)) {
                    SmallLabel(text: Date(timeIntervalSince1970: message.time).formatted(date: .complete, time: .omitted)).accessibilityAddTraits(.isHeader).padding(.top, 8)
                }
                row(record, index, message, redactions)
            }
            .id(index)
        }
        if range.upperBound < record.messages.count {
            QuietButton(title: "Later messages") { widen(range.lowerBound..<min(record.messages.count, range.upperBound + Self.part)) }
        }
        if !record.scheduled.isEmpty { Note("\(record.scheduled.count.formatted()) scheduled \(record.scheduled.count == 1 ? "message" : "messages") not sent yet \(record.scheduled.count == 1 ? "is" : "are") kept with this chat, and not shown here.") }
    }

    private func row(_ record: ExportRecord, _ index: Int, _ message: ExportedMessage, _ redactions: Shown) -> some View {
        let isMine = record.side(of: message) == .me, ref = refs[index], files = record.attachments[index] ?? []
        let bookmark = ref.flatMap { ref in engine.marks.marks.bookmarks.first { $0.message == ref } }
        let isGone = ref.map { redactions.messages.contains($0) } ?? false, struck = isGone ? [] : redactions.ranges(in: message.text, ref)
        return VStack(alignment: isMine ? .trailing : .leading, spacing: 6) {
            Text("\(isMine ? "You" : engine.ownName(of: record.side(of: message)) ?? (message.label.isEmpty || message.label == Sides.noSender ? "Unknown" : message.label)), \(Date(timeIntervalSince1970: message.time).formatted(date: .omitted, time: .shortened))")
                .font(.caption).foregroundStyle(Theme.soft)
            ForEach(files, id: \.id) { file in
                Button { preview = file.url } label: { FilePicture(file: file) }.buttonStyle(PressStyle())
                    .accessibilityLabel("Open \(file.name ?? file.file)")
                if redactions.files.contains(file.id) { SmallLabel(text: "Left out of files", color: .orange) }
            }
            let text = message.text.replacingOccurrences(of: "\u{FFFC}", with: "")
            if !text.isEmpty || files.isEmpty {
                Text(text.isEmpty ? AttributedString("Photo or file, not saved here") : Self.drawn(message.text, struck, all: isGone))
                    .font(.body).textSelection(.enabled)
                    .padding(12)
                    .background(isMine ? Theme.signal.opacity(0.12) : Color.white.opacity(0.06))
            }
            if isGone || !struck.isEmpty { SmallLabel(text: isGone ? "Left out of files" : "Partly left out of files", color: .orange) }
            if let bookmark {
                SmallLabel(text: bookmark.label.isEmpty ? "Bookmarked" : bookmark.label, color: Theme.signal)
                if !bookmark.note.isEmpty { Text(bookmark.note).font(.footnote).foregroundStyle(Theme.ink) }
            }
            if let ref { Menu { actions(ref, message, files, bookmark, isGone) } label: { FootnoteLabel(text: "Bookmark, copy or leave out") }.font(.caption).foregroundStyle(Theme.soft) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: isMine ? .trailing : .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("message")
    }

    /// What files leave out is still read here, with a line through it.
    private static func drawn(_ text: String, _ struck: [Range<String.Index>], all: Bool) -> AttributedString {
        var line = AttributedString(), at = text.startIndex
        func add(_ range: Range<String.Index>, _ isStruck: Bool) {
            var piece = AttributedString(text[range].replacingOccurrences(of: "\u{FFFC}", with: ""))
            if isStruck { (piece.strikethroughStyle, piece.foregroundColor) = (.single, .orange) }
            line += piece
        }
        if all { add(text.startIndex..<text.endIndex, true); return line }
        for range in struck where range.lowerBound >= at {
            add(at..<range.lowerBound, false)
            add(range, true)
            at = range.upperBound
        }
        add(at..<text.endIndex, false)
        return line
    }

    @ViewBuilder private func actions(_ ref: Marks.Message, _ message: ExportedMessage, _ files: [SavedAttachment], _ bookmark: Marks.Bookmark?, _ isGone: Bool) -> some View {
        if bookmark == nil { Button("Bookmark") { check(engine.bookmark(ref)) } } else { Button("Take the bookmark off") { check(engine.removeBookmark(ref)) } }
        Menu("Label") {
            ForEach(engine.marks.marks.labels, id: \.self) { label in Button(label) { mark(ref) { $0.label = label } } }
            if bookmark?.label.isEmpty == false { Button("No label") { mark(ref) { $0.label = "" } } }
            Button("New label") { (typed, labels) = ("", ref) }
        }
        Button("Note") { (typed, noted) = (bookmark?.note ?? "", ref) }
        if !message.text.isEmpty { Button("Copy") { Clipboard.copy(message.text) } }
        if isGone {
            Button("Put the message back in files") {
                if let found = engine.marks.marks.redactions.first(where: { $0.what == .message(ref) }) { check(engine.unredact(found.id)) }
            }
        } else {
            Button("Leave this message out of files") { redacts = .init(what: .message(ref), text: message.text) }
            Button("Leave out some words") { redacts = .init(what: .words(ref), text: message.text) }
        }
        ForEach(files, id: \.id) { file in
            if let found = engine.marks.marks.redactions.first(where: { $0.what == .file(file.id) }) { Button("Put \(file.name ?? file.file) back in files") { check(engine.unredact(found.id)) } }
            else { Button("Leave out \(file.name ?? file.file)") { redacts = .init(what: .file(file.id), text: file.name ?? file.file) } }
        }
    }

    private func mark(_ ref: Marks.Message, _ change: (inout Marks.Bookmark) -> Void) {
        var bookmark = engine.marks.marks.bookmarks.first { $0.message == ref } ?? .init(message: ref, at: 0)
        change(&bookmark)
        check(engine.bookmark(ref, label: bookmark.label, note: bookmark.note))
    }

    private func check(_ isKept: Bool) { said = isKept ? nil : "That could not be kept. Try again with the \(deviceName) unlocked." }

    // MARK: Bookmarks and results

    @ViewBuilder private func bookmarks(_ record: ExportRecord) -> some View {
        let list = marked.filter { if case .label(let label) = show { $0.bookmark.label == label } else { true } }
        if list.isEmpty { Note("Nothing here.") }
        ForEach(list, id: \.bookmark.id) { item in
            HitRow(message: record.messages[item.index], side: record.side(of: record.messages[item.index]), mark: [item.bookmark.label, item.bookmark.note].filter { !$0.isEmpty }.joined(separator: ": ")) {
                show = .all
                go(to: item.index)
            }
            Seam()
        }
        if case .label(let label) = show {
            Button { engine.removeLabel(label); show = .bookmarks } label: { FootnoteLabel(text: "Remove this label") }.font(.footnote).foregroundStyle(Theme.dim)
                .accessibilityHint("The messages stay bookmarked.")
        }
    }

    @ViewBuilder private func found(_ record: ExportRecord) -> some View {
        if let results {
            Text(results.total == 0 ? "No messages found" : results.total == 1 ? "1 message" : "\(results.total.formatted()) messages")
                .font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader).accessibilityIdentifier("search-count")
            ForEach(results.hits) { hit in
                HitRow(message: hit.message, side: hit.side, looked: query.text) {
                    guard let index = place(of: Marks.key(hit.message), hit.message.time, in: record) else { return said = "That one was scheduled and not sent, so it isn't in the chat." }
                    query = .init()
                    go(to: index)
                }
                Seam()
            }
            if let next = results.next {
                QuietButton(title: "Show more") {
                    Task {
                        var asked = query
                        asked.chats = [engine.id]
                        let more = await engine.library.search(asked, after: next)
                        if self.results?.next == next { self.results?.hits += more.hits; self.results?.next = more.next }
                    }
                }
            }
        } else { ProgressView().tint(Theme.signal).accessibilityLabel("Searching") }
    }

    private func search() async {
        guard !query.isEmpty else { return results = nil }
        try? await Task.sleep(for: .milliseconds(200))
        guard !Task.isCancelled else { return }
        await engine.library.refreshIndex()
        var asked = query
        asked.chats = [engine.id]
        let found = await engine.library.search(asked)
        if !Task.isCancelled { results = found }
    }

    // MARK: Places

    private func load() async {
        guard record == nil else { return }
        do {
            let found = try await engine.whole()
            record = found
            findMarks()
            go(to: opensAt.flatMap { place(of: $0.id, $0.time, in: found) } ?? found.messages.count - 1)
        } catch is CancellationError {
        } catch { failure = "This chat can't be opened just now: \(error.localizedDescription)" }
    }

    private func go(to index: Int) {
        guard let count = record?.messages.count, count > 0 else { return }
        let from = max(0, min(index - Self.part / 2, count - Self.part))
        widen(from..<min(count, from + Self.part))
        goal = min(max(0, index), count - 1)
    }

    private func widen(_ range: Range<Int>) {
        guard let record else { return }
        refs = Marks.refs(record.messages, at: Set(record.messages[range].map(\.time)))
        self.range = range
    }

    /// The first message with this key, `id` being the key of a mark or of a result.
    private func place(of id: String, _ time: TimeInterval, in record: ExportRecord) -> Int? {
        Marks.refs(record.messages, at: [time]).first { $0.value.id == id }?.key
    }

    private func findMarks() {
        guard let record else { return }
        let bookmarks = Dictionary(engine.marks.marks.bookmarks.map { ($0.message, $0) }, uniquingKeysWith: { a, _ in a })
        marked = Marks.refs(record.messages, at: Set(bookmarks.keys.map(\.time))).compactMap { index, ref in bookmarks[ref].map { (index, $0) } }.sorted { $0.index < $1.index }
    }
}

/// The redactions, sorted by what a row has to know.
struct Shown {
    private(set) var messages: Set<Marks.Message> = []
    private(set) var files: Set<String> = []
    private var everywhere: [TextFold.Phrase] = []
    private var within: [Marks.Message: [TextFold.Phrase]] = [:]

    init(_ redactions: [Marks.Redaction]) {
        for redaction in redactions {
            switch redaction.what {
            case .message(let message): messages.insert(message)
            case .file(let id): files.insert(id)
            case .phrase(let words, in: nil): everywhere.append(.init(words))
            case .phrase(let words, in: let message?): within[message, default: []].append(.init(words))
            }
        }
    }

    func ranges(in text: String, _ ref: Marks.Message?) -> [Range<String.Index>] {
        let phrases = everywhere + (ref.flatMap { within[$0] } ?? [])
        guard !phrases.isEmpty, !text.isEmpty else { return [] }
        let mapped = TextFold.Mapped(text)
        return TextFold.merged(phrases.flatMap { TextFold.ranges(of: $0, in: mapped) })
    }
}

/// A saved photo small, or the name of any other file.
private struct FilePicture: View {
    let file: SavedAttachment
    @State private var picture: CGImage?

    var body: some View {
        Group {
            if let picture {
                Image(decorative: picture, scale: 1).resizable().scaledToFit().frame(maxWidth: 220, maxHeight: 260)
            } else {
                HStack(spacing: 10) {
                    PixelGlyph(shape: .photo, color: Theme.soft).frame(width: 18)
                    Text(file.name ?? file.file).font(.footnote).multilineTextAlignment(.leading)
                }
                .padding(12).frame(minHeight: 48).overlay(Rectangle().strokeBorder(Theme.line)).contentShape(Rectangle())
            }
        }
        .task {
            let url = file.url
            picture = await Task.detached(priority: .utility) {
                guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
                return CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                                                       kCGImageSourceThumbnailMaxPixelSize: 660] as CFDictionary)
            }.value
        }
    }
}

/// One thing to leave out of files: what exactly, everywhere or here, and why.
struct RedactView: View {
    struct Target: Identifiable {
        enum What { case message(Marks.Message), words(Marks.Message?), file(String) }
        let id = UUID()
        let what: What
        let text: String
    }

    @Environment(ExportEngine.self) private var engine
    @Environment(\.dismiss) private var dismiss
    let target: Target
    let record: ExportRecord?
    @State private var words = ""
    @State private var reason = ""
    @State private var isEverywhere = true
    @State private var hits: (messages: Int, places: Int)?
    @State private var said: String?

    var body: some View {
        SheetPage(title: "Leave out of files") {
            switch target.what {
            case .message:
                Text("Leave out this message").pageHeading()
                quote
                Note("Its words, and every photo and file sent in the same second, are taken out of every file made from here on. Reactions that quote it lose the quote. The date and sender stay, with a mark that says something was redacted.")
            case .file:
                Text("Leave out this photo or file").pageHeading()
                quote
                Note("The file, its name and its size are taken out of every file made from here on. A mark stays in its place.")
            case .words(let message):
                Text("Leave out some words").pageHeading()
                if message != nil { quote }
                TextField("A name, number or address", text: $words, axis: .vertical).autocorrectionDisabled().fieldBox().accessibilityIdentifier("redact-words")
                if message != nil { SwitchRow(title: "Everywhere in this chat", detail: "Off: only in this message.", isOn: $isEverywhere) }
                if let hits { Note(hits.places == 0 ? "These words are not in \(isEverywhere ? "the messages" : "this message")." : "Found \(hits.places == 1 ? "once" : "\(hits.places.formatted()) times") in \(hits.messages == 1 ? "1 message" : "\(hits.messages.formatted()) messages").").accessibilityIdentifier("redact-hits") }
                Note("Capitals and accents make no difference. Names of people and files are covered too. Words inside a photo or a file are not looked at: leave out the photo or file itself.")
            }
            VStack(alignment: .leading, spacing: 8) {
                SmallLabel(text: "Reason, if you want one printed").accessibilityAddTraits(.isHeader)
                TextField("Such as: child's name", text: $reason).fieldBox().accessibilityIdentifier("redact-reason")
                Note("It stands in the mark, like this: \(Redactor.mark(ChatLibrary.tidy(reason)))")
            }
            if let said { Text(said).font(.footnote.weight(.semibold)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
            PrimaryButton(title: "Leave it out") { keep() }.accessibilityIdentifier("redact")
            Note("The messages in Unbubble stay whole, and you can put it back at any time. Files you made before still hold it. Look through a new file yourself before you share it.")
        }
        .task(id: "\(words) \(isEverywhere)") { await count() }
    }

    private var quote: some View { Text(target.text.replacingOccurrences(of: "\u{FFFC}", with: "").clipped(to: 400)).font(.subheadline).foregroundStyle(Theme.soft).fixedSize(horizontal: false, vertical: true) }

    private var scope: Marks.Message? { if case .words(let message) = target.what, !isEverywhere { message } else { nil } }

    private func keep() {
        let what: Marks.Redaction.What = switch target.what {
        case .message(let message): .message(message)
        case .file(let id): .file(id)
        case .words: .phrase(words.trimmingCharacters(in: .whitespacesAndNewlines), in: scope)
        }
        if case .phrase(let words, _) = what, TextFold.Phrase(words).units.isEmpty { return said = "Type the words to leave out." }
        guard engine.redact(what, reason: reason) else { return said = "That could not be kept. Try again with the \(deviceName) unlocked." }
        AccessibilityNotification.Announcement("Left out of every file from here on.").post()
        dismiss()
    }

    private func count() async {
        guard case .words = target.what else { return }
        let phrase = TextFold.Phrase(words.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !phrase.units.isEmpty else { return hits = nil }
        try? await Task.sleep(for: .milliseconds(250))
        guard !Task.isCancelled else { return }
        let texts = isEverywhere ? record?.messages.map(\.text) ?? [] : [target.text]
        let work = Task.detached(priority: .userInitiated) { () -> (messages: Int, places: Int) in
            var messages = 0, places = 0
            for text in texts where !text.isEmpty {
                if Task.isCancelled { break }
                let found = TextFold.ranges(of: phrase, in: TextFold.Mapped(text)).count
                if found > 0 { (messages, places) = (messages + 1, places + found) }
            }
            return (messages, places)
        }
        let found = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
        if !Task.isCancelled { hits = found }
    }
}

/// Everything that is left out, to look over and put back.
struct RedactionsView: View {
    @Environment(ExportEngine.self) private var engine
    @State private var record: ExportRecord?
    @State private var texts: [Marks.Message: String] = [:]
    @State private var adds: RedactView.Target?

    var body: some View {
        let redactions = engine.marks.marks.redactions
        SheetPage(title: "Redactions") {
            Text(redactions.isEmpty ? "Nothing is left out" : redactions.count == 1 ? "1 redaction" : "\(redactions.count.formatted()) redactions").pageHeading()
            Note("Every file you make from here on is made without these, and says how much was left out. They are not hidden under a black box: they are not in the file. The messages here stay whole.")
            VStack(alignment: .leading, spacing: 0) {
                Seam()
                ForEach(redactions) { redaction in
                    HStack(alignment: .top, spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            SmallLabel(text: kind(redaction), color: .orange)
                            Text(words(redaction)).font(.subheadline.weight(.semibold))
                            Text((redaction.reason.isEmpty ? "" : "Reason: \(redaction.reason). ") + Date(timeIntervalSince1970: redaction.at).formatted(date: .abbreviated, time: .shortened)).font(.footnote).foregroundStyle(Theme.soft)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityElement(children: .combine)
                        Spacer(minLength: 8)
                        Button { engine.unredact(redaction.id) } label: { FootnoteLabel(text: "Put back") }.font(.footnote.weight(.semibold))
                            .accessibilityLabel("Put back \(words(redaction))")
                    }
                    .padding(.vertical, 12)
                    Seam()
                }
            }
            SecondaryButton(title: "Leave out more words") { adds = .init(what: .words(nil), text: "") }
        }
        .sheet(item: $adds) { RedactView(target: $0, record: record) }
        .task {
            guard let found = try? await engine.whole() else { return }
            record = found
            let wanted: [Marks.Message] = engine.marks.marks.redactions.compactMap {
                switch $0.what { case .message(let message), .phrase(_, in: let message?): message; default: nil }
            }
            texts = Dictionary(Marks.refs(found.messages, at: Set(wanted.map(\.time))).map { ($0.value, found.messages[$0.key].text) }, uniquingKeysWith: { a, _ in a })
        }
    }

    private func kind(_ redaction: Marks.Redaction) -> String {
        switch redaction.what {
        case .message: "Message"
        case .file: "Photo or file"
        case .phrase(_, in: nil): "Words, everywhere"
        case .phrase: "Words, in one message"
        }
    }

    private func words(_ redaction: Marks.Redaction) -> String {
        switch redaction.what {
        case .message(let message):
            let text = (texts[message] ?? "").replacingOccurrences(of: "\u{FFFC}", with: "").clipped(to: 120)
            return text.isEmpty ? "From \(Date(timeIntervalSince1970: message.time).formatted(date: .abbreviated, time: .shortened))" : text
        case .file(let name): return name
        case .phrase(let words, _): return words
        }
    }
}
