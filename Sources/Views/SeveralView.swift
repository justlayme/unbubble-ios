import SwiftUI

/// Several chats in one zip: what each is made as, and what will be in it.
struct SeveralView: View {
    @Environment(ExportEngine.self) private var engine
    @Environment(Pages.self) private var pages
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var textSize
    @State var order: SeveralChats.Order
    @State private var from = Date()
    @State private var to = Date()
    /// How many things each chat leaves out of its files. Nil where that can't be read.
    @State private var redactions: [String: Int?] = [:]

    private var entries: [ChatLibrary.Entry] { order.chats.compactMap { engine.library[$0] } }

    var body: some View {
        SheetPage(title: "Several chats") {
            Text(heading).pageHeading()
            Note(order.excerpts.isEmpty ? "One zip with a file for each chat and an index: names, dates, how many messages, and what is missing."
                 : "One zip with a file for each chat, holding only the messages your search found, and an index. The first page of each says that it is an excerpt.")
            if !textSize.pinsStart { foot }
            VStack(alignment: .leading, spacing: 0) {
                Seam()
                ChoiceRow(title: "Each chat as", values: SeveralChats.Order.Kind.allCases.map { ($0, $0.title) }, value: $order.kind)
                if let span {
                    SwitchRow(title: "Only some dates", detail: "The same days for every chat.", isOn: Binding(get: { order.days != nil }, set: { on in
                        (from, to) = (span.lowerBound, span.upperBound)
                        order.days = on ? .init(from: from, to: to) : nil
                    }))
                    if order.days != nil {
                        Group {
                            DatePicker("From", selection: $from, in: span, displayedComponents: .date)
                            DatePicker("To", selection: $to, in: span, displayedComponents: .date)
                        }
                        .font(.subheadline).frame(minHeight: 48).tint(Theme.signal)
                        .onChange(of: from) { _, _ in order.days = .init(from: from, to: max(from, to)) }
                        .onChange(of: to) { _, _ in order.days = .init(from: min(from, to), to: to) }
                    }
                }
                if entries.contains(where: { $0.isRenamed }) {
                    SwitchRow(title: "Use your own names", detail: "In the files, beside what Messages calls each chat. A spreadsheet keeps to Messages' names.", isOn: $order.usesOwnNames)
                }
            }
            if order.kind == .csv { Note("The usual columns, which The Grey Mirror reads.") }
            VStack(alignment: .leading, spacing: 0) {
                SmallLabel(text: "In the zip").accessibilityAddTraits(.isHeader).padding(.bottom, 10)
                Seam()
                LazyVStack(alignment: .leading, spacing: 0) { ForEach(entries) { row($0); Seam() } }
            }
        } foot: { if textSize.pinsStart { Foot { foot } } }
        .task {
            for id in order.chats { redactions[id] = (try? engine.saved(id)?.marks())?.redactions.count }
        }
    }

    private var heading: String {
        let count = order.chats.count == 1 ? "1 chat" : "\(order.chats.count.formatted()) chats"
        guard !order.excerpts.isEmpty else { return count }
        let messages = order.excerpts.values.reduce(0) { $0 + $1.messages.count }
        return "\(messages == 1 ? "1 message" : "\(messages.formatted()) messages") from \(count)"
    }

    private var span: ClosedRange<Date>? {
        guard let first = entries.compactMap(\.summary.first).min(), let last = entries.compactMap(\.summary.last).max(), first < last else { return nil }
        return Date(timeIntervalSince1970: first)...Date(timeIntervalSince1970: last)
    }

    private var foot: some View {
        PrimaryButton(title: "Make the zip") {
            pages.order = .several(order)
            dismiss()
        }
        .disabled(engine.maker.isBusy || order.chats.isEmpty)
        .accessibilityIdentifier("make-several")
    }

    private func row(_ entry: ChatLibrary.Entry) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(entry.title).font(.subheadline.weight(.semibold))
                Text(what(entry)).font(.footnote).foregroundStyle(Theme.soft)
                if let left = left(entry) { Text(left).font(.footnote.weight(.semibold)).foregroundStyle(.orange) }
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            if order.chats.count > 1 {
                Button { order.chats.removeAll { $0 == entry.id }; order.excerpts[entry.id] = nil } label: { FootnoteLabel(text: "Take out") }
                    .font(.footnote.weight(.semibold))
                    .accessibilityLabel("Take \(entry.title) out")
            }
        }
        .padding(.vertical, 12)
    }

    private func what(_ entry: ChatLibrary.Entry) -> String {
        let count = order.excerpts[entry.id]?.messages.count ?? entry.summary.messages
        var words = count == 1 ? "1 message" : "\(count.formatted()) messages"
        if case .some(.some(let left)) = redactions[entry.id], left > 0 { words += left == 1 ? ". 1 redaction is left out" : ". \(left.formatted()) redactions are left out" }
        return words + "."
    }

    /// Why it will not be among them, known before anything is made.
    private func left(_ entry: ChatLibrary.Entry) -> String? {
        if entry.isShut { return SavedChat.Left.shut.words }
        if !entry.summary.isFinished { return SavedChat.Left.unfinished.words }
        if case .some(.none) = redactions[entry.id] { return SavedChat.Left.redactionsShut.words }
        return nil
    }
}

extension SeveralChats.Order.Kind {
    var title: String {
        switch self {
        case .pdf: "PDF"
        case .csv: "CSV"
        case .both: "PDF and CSV"
        case .text: "Plain text"
        case .html: "Web page"
        case .json: "JSON"
        case .bundle: "CSV with attachments"
        case .package: "Evidence package"
        }
    }
}
