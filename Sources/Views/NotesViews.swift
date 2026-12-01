import StoreKit
import SwiftUI

/// What the reader is exporting. Remembered between launches.
enum ExportSource: String {
    case messages, notes
}

/// Messages or Notes: two squares side by side, the chosen one lit.
struct SourcePicker: View {
    @Binding var source: ExportSource

    var body: some View {
        HStack(spacing: 0) {
            segment(.messages, "Messages")
            Rectangle().fill(Theme.line).frame(width: 1)
            segment(.notes, "Notes")
        }
        .fixedSize(horizontal: false, vertical: true)
        .overlay(Rectangle().strokeBorder(Theme.line))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("What to export")
    }

    private func segment(_ value: ExportSource, _ title: String) -> some View {
        let chosen = source == value
        return Button {
            withAnimation(.easeOut(duration: 0.15)) { source = value }
        } label: {
            Text(title.uppercased()).actionFont().kerning(1.4)
                .foregroundStyle(chosen ? Theme.ground : Theme.ink)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 8).padding(.vertical, 10)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(chosen ? Theme.signal : Color.clear)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(title)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

/// A numbered step, read as one: "Step 1, title, detail", or "Done" once it is.
struct StepRow: View {
    let number: String
    let title: String
    let detail: String
    var done = false
    @ScaledMetric(relativeTo: .caption2) private var numberWidth: CGFloat = 22

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text(done ? "OK" : number).labelFont().foregroundStyle(done ? Theme.signal : Theme.dim)
                .fixedSize().frame(minWidth: numberWidth, alignment: .leading)
                .accessibilityLabel(done ? "Done" : "Step \(Int(number) ?? 0)")
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail).font(.footnote).foregroundStyle(Theme.soft).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }
}

// MARK: Home

struct NotesHomeView: View {
    @Environment(NotesEngine.self) private var notes

    var body: some View {
        PixelMark(alive: true).frame(height: 208).frame(maxWidth: .infinity).padding(.top, 6)
        Text("Get your notes out, all at once.")
            .modifier(ScaledFont(38, weight: .semibold, relativeTo: .largeTitle)).tracking(-0.7)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
        Text("Export your notes as Markdown files in their folders, a printable PDF or a spreadsheet, with the day each one was made. No computer, and it all stays on your iPhone.")
            .foregroundStyle(Theme.soft).fixedSize(horizontal: false, vertical: true)
        SmallLabel(text: "From the makers of The Grey Mirror", color: Theme.signal)
        VStack(spacing: 0) {
            Seam()
            StepRow(number: "01", title: "Add the Notes Shortcut",
                    detail: "Apple only lets Shortcuts read Notes. Tap Start notes export: Shortcuts opens. Tap the blue Add Shortcut button at the bottom, then tap ◀ Unbubble at the top left to come back. You only do this once.",
                    done: notes.shortcutAdded)
            Seam()
            StepRow(number: "02", title: "Allow access",
                    detail: "Tap Always Allow whenever iPhone asks, never Don't Allow. The Shortcut reads every note it is allowed to, in every folder.")
            Seam()
            StepRow(number: "03", title: "Keep this screen open",
                    detail: "Unlocked and plugged in while Unbubble reads. Shortcuts may flash up now and then and brings you back.")
            Seam()
        }
        LoopbackNotice()
        PrimaryButton(title: "Start notes export") { Task { await notes.start() } }
        if notes.shortcutAdded {
            QuietButton(title: "Add the Notes Shortcut again") { Task { await notes.addShortcut() } }
        }
    }
}

// MARK: Reading

struct NotesReadingView: View {
    @Environment(NotesEngine.self) private var notes
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        Wordmark()
        VStack(alignment: .leading, spacing: 8) {
            SmallLabel(text: title, color: notes.phase == .paused ? .orange : Theme.signal)
                .accessibilityAddTraits(.isHeader)
            if notes.noteCount > 0 {
                VStack(alignment: .leading, spacing: 8) {
                    PixelText(text: notes.noteCount.formatted(), live: notes.phase == .reading)
                    Text(unit).font(.subheadline).foregroundStyle(Theme.soft)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.updatesFrequently)
            } else {
                PixelMark(alive: true).frame(height: 180).frame(maxWidth: .infinity).padding(.vertical, 6)
            }
        }
        if let fraction = notes.fraction {
            ZStack {
                Color.clear.frame(height: 44)
                ProgressView(value: fraction).tint(Theme.signal)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title)
            .accessibilityValue("\(notes.progress.position.formatted()) of \((notes.progress.total ?? 0).formatted()) notes sent")
            .accessibilityAddTraits(.updatesFrequently)
        }
        if notes.noteCount > 0 {
            HistoryGrid(days: notes.progress.days, noun: ("note", "notes"))
            figures {
                figure("Folders", notes.folderCount.formatted())
                figure("Words", notes.progress.words.formatted())
            }
        }
        Text(detail).font(.footnote).foregroundStyle(Theme.soft).fixedSize(horizontal: false, vertical: true)
        // iPhone asks to allow 127.0.0.1 while the run is opening.
        if notes.phase == .opening { LoopbackNotice() }
        if notes.phase == .paused {
            PrimaryButton(title: "Resume in Shortcuts") { Task { await notes.resume() } }
        }
        if notes.hasExport {
            QuietButton(title: "Stop and use the \(notes.noteCount.formatted()) that arrived") { notes.finishNow() }
        }
        if notes.phase == .opening {
            QuietButton(title: "Add the Notes Shortcut again") { Task { await notes.addShortcut() } }
        }
        Button { notes.clear() } label: { FootnoteLabel(text: "Cancel and delete") }.font(.footnote).foregroundStyle(Theme.dim)
    }

    private var title: String {
        switch notes.phase {
        case .opening: "Opening Shortcuts"
        case .paused: "Paused"
        default: "Reading your notes"
        }
    }

    private var unit: String {
        let found = notes.noteCount == 1 ? "note found" : "notes found"
        guard let total = notes.progress.total, total > 0 else { return found }
        return "\(found), of \(total.formatted())"
    }

    private var detail: String {
        switch notes.phase {
        case .opening: "Tap Always Allow whenever iPhone asks."
        case .paused: "Nothing is lost: every note that arrived is saved on this iPhone. Resume to run the Shortcut again (it passes over the notes already here), or use what arrived."
        default: "Shortcuts sends your notes newest first, one at a time, to Unbubble on this iPhone. Keep the phone unlocked; Shortcuts brings you back when it's done. Your notes never leave this iPhone."
        }
    }

    /// Side by side, or one above the other at the accessibility text sizes.
    private func figures(@ViewBuilder _ content: () -> some View) -> some View {
        let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout())
        return layout(content)
    }

    private func figure(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            SmallLabel(text: label)
            Text(value).font(.system(.title3, design: .monospaced).weight(.medium))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

// MARK: Finished

struct NotesFinishedView: View {
    @Environment(NotesEngine.self) private var notes
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.requestReview) private var requestReview
    @State private var file: ExportFile?
    @State private var working: Double?
    @State private var failure: String?
    @State private var making = ""
    /// The reader's own choice of folders. Every folder unless they choose.
    @State private var someFolders = false
    @State private var chosen: Set<String> = []

    var body: some View {
        Wordmark()
        if notes.hasExport {
            VStack(alignment: .leading, spacing: 8) {
                SmallLabel(text: "Your notes", color: Theme.signal).accessibilityAddTraits(.isHeader)
                VStack(alignment: .leading, spacing: 8) {
                    PixelText(text: notes.noteCount.formatted())
                    Text(span).font(.subheadline).foregroundStyle(Theme.soft).fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
            HistoryGrid(days: notes.progress.days, noun: ("note", "notes"))
            figures {
                figure("Folders", notes.folderCount.formatted())
                figure("Words", notes.progress.words.formatted())
            }
            if notes.folderCount > 1 { folderChoice }
            VStack(spacing: 0) {
                Seam()
                option(.folder, "Markdown", "A .zip with one Markdown file per note, in its folders, each with its title and dates. Ready for Obsidian, Bear, Notion or any text editor.",
                       tag: "Best for moving your notes") { export(.markdown) }
                Seam()
                option(.page, "PDF", "A printable book of your notes: each one with its title, folder and dates, numbered pages and a fingerprint of its contents.") { export(.pdf) }
                Seam()
                option(.table, "CSV", "A spreadsheet with one row per note: title, folder, the day it was made and last changed, and its text.") { export(.csv) }
                Seam()
            }
            if notes.progress.stoppedEarly {
                note(stoppedLine)
            } else if notes.progress.unread > 0 || missing > 0 {
                note(notMovedLine)
            }
            note("Photos, drawings and files inside notes stay in Notes. Each file says how many a note has.")
            if let working {
                ProgressView(value: working).tint(Theme.signal).accessibilityLabel(making)
            }
            if let failure {
                Text(failure).font(.footnote).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                    .onAppear { AccessibilityNotification.Announcement(failure).post() }
            }
            Button { notes.clear() } label: { FootnoteLabel(text: "Delete this notes export and start over") }
                .font(.footnote).foregroundStyle(Theme.dim)
                .sheet(item: $file) { item in
                    ShareSheet(url: item.url) {
                        ReviewAsk.once("ub.shareReviewVersion", after: 1) { requestReview() }
                    }
                }
        } else {
            Text("No notes came through").font(.title.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text("Shortcuts didn't hand over any notes. Check that you tapped Always Allow when iPhone asked about Notes, and that the Notes app on this iPhone shows your notes, then try again.")
                .foregroundStyle(Theme.soft).fixedSize(horizontal: false, vertical: true)
            PrimaryButton(title: "Start again") { notes.clear() }
        }
    }

    private var missing: Int {
        guard let total = notes.progress.total else { return 0 }
        return max(0, total - notes.noteCount - notes.progress.unread)
    }

    private var notMovedLine: String {
        let count = max(missing, notes.progress.unread)
        return "\(count.formatted()) of the notes iPhone listed didn't come through, so they aren't in these files. Locked notes keep their text to themselves."
    }

    private var stoppedLine: String {
        guard let total = notes.progress.total, total > notes.noteCount else { return "You stopped the export early. These files hold the notes that arrived." }
        return "You stopped the export early, with \(notes.noteCount.formatted()) of \(total.formatted()) notes. These files hold the ones that arrived, newest changes first. Delete and start again for all of them."
    }

    private var span: String {
        let unit = notes.noteCount == 1 ? "note" : "notes"
        guard let oldest = notes.progress.oldest, let newest = notes.progress.newest else { return unit }
        let day = { (time: TimeInterval) in Date(timeIntervalSince1970: time).formatted(date: .abbreviated, time: .omitted) }
        return Calendar.current.isDate(Date(timeIntervalSince1970: oldest), inSameDayAs: Date(timeIntervalSince1970: newest))
            ? "\(unit), made \(day(oldest))" : "\(unit), made \(day(oldest)) to \(day(newest))"
    }

    /// Folders, largest first, each with its count.
    private var folders: [(key: String, name: String, count: Int)] {
        let many = notes.manyAccounts
        return notes.progress.folders.map { ($0.key, NotesFolders.name($0.key, manyAccounts: many), $0.value) }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private var folderChoice: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(isOn: $someFolders.animation()) {
                Text("Only export some folders").font(.headline).foregroundStyle(Theme.ink)
            }
            .tint(Theme.signal)
            .onChange(of: someFolders) { _, on in
                if on { chosen = Set(notes.progress.folders.keys) }
            }
            if someFolders {
                ForEach(folders, id: \.key) { folder in
                    Toggle(isOn: Binding(get: { chosen.contains(folder.key) },
                                         set: { on in if on { chosen.insert(folder.key) } else { chosen.remove(folder.key) } })) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(folder.name).font(.subheadline).foregroundStyle(Theme.ink)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 8)
                            Text(folder.count.formatted()).font(.subheadline.monospacedDigit()).foregroundStyle(Theme.soft)
                        }
                    }
                    .tint(Theme.signal)
                    .accessibilityValue(chosen.contains(folder.key) ? "Included, \(folder.count) notes" : "Left out, \(folder.count) notes")
                }
                note(chosenLine)
            }
        }
        .disabled(working != nil)
    }

    private var chosenLine: String {
        let count = notes.progress.folders.filter { chosen.contains($0.key) }.values.reduce(0, +)
        return count == 0 ? "Choose at least one folder." : "Every file below holds the \(count.formatted()) \(count == 1 ? "note" : "notes") in these folders."
    }

    private enum Format { case markdown, pdf, csv }

    private func export(_ format: Format) {
        if someFolders, chosen.isEmpty {
            failure = "Choose at least one folder first."
            return
        }
        making = switch format { case .markdown: "Markdown"; case .pdf: "PDF"; case .csv: "CSV" }
        working = 0
        failure = nil
        let folders = someFolders ? chosen : nil
        Task {
            do {
                var record = try await notes.record()
                if let folders { record = record.only(folders: folders) }
                let made = record
                let url: URL = try await Task.detached(priority: .userInitiated) {
                    switch format {
                    case .markdown: return try NotesExporter.markdown(made)
                    case .csv: return try NotesExporter.csv(made)
                    case .pdf: return try NotesExporter.pdf(made) { value in
                        Task { @MainActor in working = value }
                    }
                    }
                }.value
                working = nil
                file = ExportFile(url: url)
            } catch {
                working = nil
                failure = "Couldn't make the file: \(error.localizedDescription)"
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.footnote).foregroundStyle(Theme.soft).fixedSize(horizontal: false, vertical: true)
    }

    private func figures(@ViewBuilder _ content: () -> some View) -> some View {
        let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout())
        return layout(content)
    }

    private func figure(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            SmallLabel(text: label)
            Text(value).font(.system(.title3, design: .monospaced).weight(.medium))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func option(_ glyph: PixelGlyph.Shape, _ title: String, _ detail: String, tag: String? = nil,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 16) {
                PixelGlyph(shape: glyph).frame(width: 27).padding(.top, 2)
                VStack(alignment: .leading, spacing: 4) {
                    if let tag { SmallLabel(text: tag, color: Theme.signal) }
                    Text(title).font(.headline).foregroundStyle(Theme.ink)
                    Text(detail).font(.footnote).foregroundStyle(Theme.soft).multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                PixelGlyph(shape: .arrow, color: tag == nil ? Theme.dim : Theme.signal).frame(width: 14).padding(.top, 4)
            }
            .padding(.vertical, 16)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .disabled(working != nil)
        .accessibilityLabel(title)
        .accessibilityValue(tag ?? "")
        .accessibilityHint(detail)
    }
}
