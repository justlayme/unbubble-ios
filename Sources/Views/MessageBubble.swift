import SwiftUI

/// One message as a bubble, square as everything here is, with the day over the first of one.
/// It is given what it shows, and looks nothing up: a page draws a dozen of them at a time.
struct MessageBubble<Actions: View>: View {
    let row: ChatReader.Row
    /// Jumped to a moment ago.
    var isLanded = false
    /// What was searched for, to stand out in it.
    var looked = ""
    let open: () -> Void
    let openFile: (SavedAttachment) -> Void
    @ViewBuilder let actions: Actions
    @Environment(\.accessibilityReduceMotion) private var holdsStill
    @Environment(\.dynamicTypeSize) private var textSize

    private var isMine: Bool { row.side == .me }
    private var side: HorizontalAlignment { isMine ? .trailing : .leading }
    private var edge: Alignment { isMine ? .trailing : .leading }
    private var time: String { row.date.formatted(date: .omitted, time: .shortened) }

    var body: some View {
        VStack(spacing: 0) {
            if let day = row.day {
                SmallLabel(text: day.formatted(date: .complete, time: .omitted), color: Theme.soft)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 22).padding(.bottom, 8)
                    .accessibilityAddTraits(.isHeader)
            }
            VStack(alignment: side, spacing: 4) {
                if row.begins {
                    Text(row.sender).font(.caption.weight(.semibold)).foregroundStyle(Theme.soft).accessibilityHidden(true)
                }
                if row.message.type != .scheduled { content }
                marks
                if row.ends { Text(time).font(.caption2.monospacedDigit()).foregroundStyle(Theme.dim).accessibilityHidden(true) }
            }
            .frame(maxWidth: .infinity, alignment: edge)
            .padding(isMine ? .leading : .trailing, textSize.isAccessibilitySize ? 0 : 44)
            .padding(.top, row.begins ? 10 : 0)
            .padding(.bottom, row.ends ? 4 : 3)
        }
        .frame(maxWidth: 640)
        .padding(.horizontal, 18)
        .frame(maxWidth: .infinity)
        .foregroundStyle(Theme.ink)
    }

    @ViewBuilder private var content: some View {
        ForEach(row.files, id: \.id) { file in
            Button { openFile(file) } label: { FileThumbnail(file: file, isStruck: row.isGone || row.filesGone.contains(file.id)).overlay { landing } }
                .buttonStyle(PressStyle())
                .contextMenu { actions }
                .accessibilityLabel("\(row.sender), \(Gallery.Kind(file: file.file).words(1)), \(file.givenName ?? ""), \(time)")
                .accessibilityHint("Opens it")
                .accessibilityIdentifier("message-file")
        }
        let text = row.text
        if !text.isEmpty || row.files.isEmpty {
            Button(action: open) {
                Text(text.isEmpty ? AttributedString(row.absent > 1 ? "\(row.absent) photos or files, not saved here" : row.absent == 1 ? "Photo or file, not saved here" : "Empty message") : drawn)
                    .font(row.message.isReaction || text.isEmpty ? .subheadline : .body)
                    .foregroundStyle(row.message.isReaction || text.isEmpty ? Theme.soft : Theme.ink)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 12).padding(.vertical, 9)
                    .background(fill)
                    .overlay { if row.message.isReaction { Rectangle().strokeBorder(Theme.line) } }
                    .overlay { landing }
                    .overlay(alignment: isMine ? .bottomTrailing : .bottomLeading) { if row.ends, !row.message.isReaction { tail } }
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            .contextMenu { actions }
            .accessibilityLabel("\(row.sender), \(text.isEmpty ? "photo or file, not saved here" : text), \(time)\(row.isGone ? ", left out of files" : row.struck.isEmpty ? "" : ", partly left out of files")\(row.bookmark == nil ? "" : ", bookmarked")")
            .accessibilityHint("Opens its details. Hold for more.")
            .accessibilityIdentifier("message")
        }
    }

    private var fill: Color { row.message.isReaction ? .clear : isMine ? Color(red: 10 / 255, green: 48 / 255, blue: 55 / 255) : Color(red: 27 / 255, green: 28 / 255, blue: 29 / 255) }

    /// Around the message that was jumped to, for a moment.
    private var landing: some View { Rectangle().strokeBorder(Theme.signal, lineWidth: 2).opacity(isLanded ? 1 : 0).animation(holdsStill ? nil : .easeOut(duration: 0.5), value: isLanded) }

    /// The corner that points at whoever said it, in two squares.
    private var tail: some View {
        HStack(alignment: .bottom, spacing: 0) {
            if isMine { square(6); square(3) } else { square(3); square(6) }
        }
        .offset(x: isMine ? 9 : -9)
        .accessibilityHidden(true)
    }

    private func square(_ side: CGFloat) -> some View { Rectangle().fill(fill).frame(width: side == 6 ? 6 : 3, height: side) }

    @ViewBuilder private var marks: some View {
        if row.isGone || !row.struck.isEmpty || !row.filesGone.isEmpty {
            SmallLabel(text: row.isGone ? "Left out of files" : row.struck.isEmpty ? row.filesGone.count == 1 ? "Photo or file left out of files" : "Photos left out of files" : "Partly left out of files", color: .orange)
        }
        if let bookmark = row.bookmark {
            SmallLabel(text: bookmark.label.isEmpty ? "Bookmarked" : bookmark.label, color: Theme.signal)
            if !bookmark.note.isEmpty { Text(bookmark.note).font(.footnote).multilineTextAlignment(isMine ? .trailing : .leading).fixedSize(horizontal: false, vertical: true) }
        }
    }

    private var drawn: AttributedString { Self.drawn(row, looked: looked) }

    /// What files leave out is still read here, with a line through it, and what was searched
    /// for stands out.
    static func drawn(_ row: ChatReader.Row, looked: String = "") -> AttributedString {
        let text = row.message.text
        var line = AttributedString(text)
        func each(_ ranges: [Range<String.Index>], _ change: (inout AttributedSubstring) -> Void) {
            for range in ranges { if let place = Range(range, in: line) { change(&line[place]) } }
        }
        if row.isGone { (line.strikethroughStyle, line.foregroundColor) = (.single, .orange) }
        each(row.struck) { ($0.strikethroughStyle, $0.foregroundColor) = (.single, .orange) }
        if !looked.isEmpty { each(SearchIndex.ranges(of: looked, in: text)) { ($0.backgroundColor, $0.foregroundColor) = (Theme.signal, Theme.ground) } }
        while let place = line.range(of: "\u{FFFC}") { line.removeSubrange(place) }
        return line
    }
}

/// A page that comes up over a message: a note or a label to type, or something to leave out.
enum MessageAsk: Identifiable {
    case note(ChatReader.Row), label(ChatReader.Row), redact(RedactView.Target)

    var id: String {
        switch self {
        case .note(let row): "note \(row.id)"
        case .label(let row): "label \(row.id)"
        case .redact(let target): target.id.uuidString
        }
    }
}

/// Everything that can be done with one message: on the menu a long press opens, and as
/// buttons under its details, for anybody who doesn't or can't press long.
struct MessageActions: View {
    let engine: ExportEngine
    let row: ChatReader.Row
    /// Left out where the details are already open.
    var details: (() -> Void)?
    let ask: (MessageAsk) -> Void
    /// Hears whether a change was kept.
    let kept: (Bool) -> Void

    var body: some View {
        if !row.text.isEmpty { Button("Copy") { Clipboard.copy(row.text); AccessibilityNotification.Announcement("Copied").post() } }
        if row.bookmark == nil { Button("Bookmark") { kept(engine.bookmark(row.ref)) } } else { Button("Take the bookmark off") { kept(engine.removeBookmark(row.ref)) } }
        Menu("Label") {
            ForEach(engine.marks.marks.labels, id: \.self) { label in Button(label) { kept(engine.mark(row, label: label)) } }
            if row.bookmark?.label.isEmpty == false { Button("No label") { kept(engine.mark(row, label: "")) } }
            Button("New label") { ask(.label(row)) }
        }
        Button("Note") { ask(.note(row)) }
        if let details { Button("Details", action: details) }
        Section {
            if row.isGone {
                Button("Put the message back in files") { putBack(.message(row.ref)) }
            } else {
                Button("Leave this message out of files") { ask(.redact(.init(what: .message(row.ref), text: row.message.text))) }
                if !row.text.isEmpty { Button("Leave out some words") { ask(.redact(.init(what: .words(row.ref), text: row.message.text))) } }
            }
            ForEach(row.files, id: \.id) { file in
                let name = file.givenName ?? file.file
                if row.filesGone.contains(file.id) { Button("Put \(name) back in files") { putBack(.file(file.id)) } }
                else { Button("Leave out \(name)") { ask(.redact(.init(what: .file(file.id), text: name))) } }
            }
        }
    }

    private func putBack(_ what: Marks.Redaction.What) {
        if let found = engine.marks.marks.redactions.first(where: { $0.what == what }) { kept(engine.unredact(found.id)) }
    }
}

extension ExportEngine {
    /// Changes a message's label or note, and leaves the other as it is.
    func mark(_ row: ChatReader.Row, label: String? = nil, note: String? = nil) -> Bool {
        bookmark(row.ref, label: label ?? row.bookmark?.label ?? "", note: note ?? row.bookmark?.note ?? "")
    }
}

extension View {
    func asks(_ ask: Binding<MessageAsk?>, about record: ExportRecord?, kept: @escaping (Bool) -> Void) -> some View { modifier(MessageAsks(ask: ask, record: record, kept: kept)) }
}

private struct MessageAsks: ViewModifier {
    @Environment(ExportEngine.self) private var engine
    @Binding var ask: MessageAsk?
    let record: ExportRecord?
    let kept: (Bool) -> Void
    @State private var typed = ""

    private var noted: ChatReader.Row? { if case .note(let row) = ask { row } else { nil } }
    private var labels: ChatReader.Row? { if case .label(let row) = ask { row } else { nil } }
    private var target: RedactView.Target? { if case .redact(let target) = ask { target } else { nil } }

    func body(content: Content) -> some View {
        content
            .onChange(of: ask?.id) { _, _ in typed = noted?.bookmark?.note ?? "" }
            .alert("A note on this message", isPresented: Binding(get: { noted != nil }, set: { if !$0, noted != nil { ask = nil } }), presenting: noted) { row in
                TextField("Only for you. It is in no file.", text: $typed)
                Button("Cancel", role: .cancel) {}
                Button("Keep") { kept(engine.mark(row, note: typed)) }
            }
            .alert("New label", isPresented: Binding(get: { labels != nil }, set: { if !$0, labels != nil { ask = nil } }), presenting: labels) { row in
                TextField("Name", text: $typed)
                Button("Cancel", role: .cancel) {}
                Button("Add") { kept(engine.mark(row, label: typed)) }
            }
            .sheet(item: Binding(get: { target }, set: { if $0 == nil, target != nil { ask = nil } })) { RedactView(target: $0, record: record) }
    }
}

/// All that is known of one message, and what can be done with it.
struct MessageDetailsView: View {
    @Environment(ExportEngine.self) private var engine
    let reader: ChatReader
    let index: Int
    @State private var ask: MessageAsk?
    @State private var opened: MediaViewer.Opening?
    @State private var said: String?

    var body: some View {
        SheetPage(title: "Message") {
            if let row = reader.row(index), let record = reader.record {
                Text(row.sender).pageHeading()
                if !row.text.isEmpty {
                    Text(linked(row)).font(.body).textSelection(.enabled).tint(Theme.signal)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                        .background(row.side == .me ? Theme.signal.opacity(0.12) : Color.white.opacity(0.06))
                }
                ForEach(row.files, id: \.id) { file in
                    Button { opened = .init(id: file.id) } label: { FileThumbnail(file: file, isStruck: row.isGone || row.filesGone.contains(file.id)) }.buttonStyle(PressStyle())
                        .accessibilityLabel("Open \(file.givenName ?? file.file)")
                }
                if let said { Text(said).font(.footnote.weight(.semibold)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
                VStack(alignment: .leading, spacing: 0) {
                    Seam()
                    ForEach(MessageDetails(record, at: index, name: row.sender).rows) { fact in
                        VStack(alignment: .leading, spacing: 3) {
                            SmallLabel(text: fact.title)
                            Text(fact.value).font(.subheadline).textSelection(.enabled)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.vertical, 10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .overlay(alignment: .bottom) { Seam() }
                        .accessibilityElement(children: .combine)
                    }
                }
                if let bookmark = row.bookmark {
                    VStack(alignment: .leading, spacing: 4) {
                        SmallLabel(text: bookmark.label.isEmpty ? "Bookmarked" : bookmark.label, color: Theme.signal)
                        if !bookmark.note.isEmpty { Text(bookmark.note).font(.subheadline).fixedSize(horizontal: false, vertical: true) }
                    }
                }
                VStack(alignment: .leading, spacing: 0) {
                    Seam()
                    MessageActions(engine: engine, row: row, ask: { ask = $0 }, kept: check).buttonStyle(ActionRowStyle())
                }
            }
        }
        .asks($ask, about: reader.record, kept: check)
        .fullScreenCover(item: $opened) { MediaViewer(opening: $0, reader: reader) }
        .sensoryFeedback(.success, trigger: engine.marks.marks.bookmarks.count)
    }

    private func check(_ isKept: Bool) { said = isKept ? nil : "That could not be kept. Try again with the \(deviceName) unlocked." }

    /// Links can be tapped here, where a tap has nothing else to do.
    private func linked(_ row: ChatReader.Row) -> AttributedString {
        let text = row.message.text
        var line = AttributedString(text)
        for link in PDFText.links(in: text) {
            if let range = Range(link.range, in: text), let place = Range(range, in: line) { (line[place].link, line[place].underlineStyle) = (link.url, .single) }
        }
        while let place = line.range(of: "\u{FFFC}") { line.removeSubrange(place) }
        return line
    }
}

/// A plain line that does something, one under the other with a seam between.
struct ActionRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.6 : 1)
            .overlay(alignment: .bottom) { Seam() }
            .sensoryFeedback(.impact(weight: .light), trigger: configuration.isPressed) { _, pressed in pressed }
    }
}
