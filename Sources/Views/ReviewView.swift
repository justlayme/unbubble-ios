import SwiftUI

/// What a file will leave out, shown before it is made: once after each change to it, and never
/// for a chat with nothing redacted.
struct ReviewView: View {
    @Environment(ExportEngine.self) private var engine
    @Environment(Pages.self) private var pages
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var textSize
    let options: ExportOptions
    let handOff: FileMaker.HandOff?
    @State private var review: RedactionReview?
    @State private var failure: String?

    var body: some View {
        SheetPage(title: "Before it is made") {
            if let review {
                Text(heading(review)).pageHeading().accessibilityIdentifier("review-heading")
                Note("This is how those messages will read in the \(options.format.title). They are not hidden under a black box: the words are not in the file. You see this once after each change.")
                if !review.isClean {
                    Text("Still in it somewhere: \(review.still.map { "“\($0)”" }.joined(separator: ", ")). Look for it before you make the file.")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                }
                if review.filesKept > 0 {
                    Note("\(review.filesKept == 1 ? "1 photo or file stays" : "\(review.filesKept.formatted()) photos and files stay") in. Unbubble can't tell what is to be seen in them, so look through them yourself.")
                }
                if !textSize.pinsStart { foot }
                LazyVStack(alignment: .leading, spacing: 0) {
                    Seam()
                    ForEach(review.rows) { row($0); Seam() }
                }
            } else if let failure {
                Text(failure).font(.subheadline.weight(.semibold)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            } else {
                ProgressView().tint(Theme.signal).frame(maxWidth: .infinity).accessibilityLabel("Looking at what is left out")
            }
        } foot: { if textSize.pinsStart, review != nil { Foot { foot } } }
        .task {
            do { review = try await engine.review(options) } catch is CancellationError {} catch { failure = error.localizedDescription }
        }
    }

    private var foot: some View {
        Group {
            PrimaryButton(title: "Make the \(options.format.title)") {
                if let review { engine.reviewed(review) }
                pages.order = .make(options, handOff)
                dismiss()
            }
            .accessibilityIdentifier("make-reviewed")
            QuietButton(title: "Change what is left out") { pages.page = .redactions }
        }
    }

    private func heading(_ review: RedactionReview) -> String {
        var parts: [String] = []
        if review.messages > 0 { parts.append(review.messages == 1 ? "1 message" : "\(review.messages.formatted()) messages") }
        if review.passages > 0 { parts.append(review.passages == 1 ? "1 passage" : "\(review.passages.formatted()) passages") }
        if review.files > 0 { parts.append(review.files == 1 ? "1 photo or file" : "\(review.files.formatted()) photos and files") }
        if parts.isEmpty { return "Nothing you redacted is in this file" }
        return "\(ListFormatter.localizedString(byJoining: parts)) left out"
    }

    private func row(_ row: RedactionReview.Row) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            SmallLabel(text: "Message \(row.number.formatted())", color: .orange)
            Text(row.text.isEmpty ? "Photo or file" : row.text.clipped(to: 600)).font(.subheadline)
            Text("\(row.sender), \(row.date.formatted(date: .abbreviated, time: .shortened))").font(.footnote).foregroundStyle(Theme.soft)
        }
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
