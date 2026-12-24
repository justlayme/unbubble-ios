import SwiftUI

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
