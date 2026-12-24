import SwiftUI

/// The photos, videos, sound, files and links of the chat, by kind, to look at, to pick from and
/// to take away in one zip.
struct GalleryView: View {
    @Environment(ExportEngine.self) private var engine
    @Environment(Pages.self) private var pages
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var textSize
    /// Goes to a message in the chat behind this. Without one, the chat is opened there.
    var show: ((Int) -> Void)?
    @State private var reader = ChatReader()
    @State private var gallery: Gallery?
    @State private var kind = Gallery.Kind.photo
    /// The ones that are picked, while some are being picked.
    @State private var picked: Set<String>?
    @State private var opened: MediaViewer.Opening?
    @State private var maker = FileMaker(name: "gallery")
    @State private var failure: String?

    /// Changing what is shown lets go of what was picked: a zip has only what can be seen.
    private var shown: Binding<Gallery.Kind> { Binding(get: { kind }, set: { (kind, picked) = ($0, nil) }) }
    private var hasBar: Bool { maker.isBusy || maker.failure != nil || maker.ready != nil }

    var body: some View {
        SheetPage(title: "Photos and files", topped: hasBar && !FileBar.isPinned(textSize)) {
            if hasBar, !FileBar.isPinned(textSize) { FileBar(maker: maker) }
            if let gallery { content(gallery) }
            else if let failure { Text(failure).font(.subheadline.weight(.semibold)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
            else { ProgressView().tint(Theme.signal).frame(maxWidth: .infinity).accessibilityLabel("Looking for photos and files") }
        } foot: {
            if hasBar, FileBar.isPinned(textSize) { Foot { FileBar(maker: maker) } }
        }
        .shares(maker)
        .fullScreenCover(item: $opened) { MediaViewer(opening: $0, reader: reader, show: goTo) }
        .task { await load() }
        .onDisappear { maker.cancel() }
    }

    @ViewBuilder private func content(_ gallery: Gallery) -> some View {
        if gallery.kinds.isEmpty {
            Text("Nothing here yet").pageHeading()
            Note("No photos or files are saved with this chat, and there are no links in it. Add photos and files, on the page of this export, goes back for them.")
        } else {
            Text(gallery.words(kind)).pageHeading()
            if gallery.kinds.count > 1 { ChoiceRow(title: "Show", values: gallery.kinds.map { ($0, "\($0.title), \(gallery.count($0).formatted())") }, value: shown).accessibilityIdentifier("gallery-kind") }
            if kind == .link { links(gallery) } else { files(gallery) }
        }
    }

    // MARK: Files

    @ViewBuilder private func files(_ gallery: Gallery) -> some View {
        let items = gallery.items(kind), count = picked?.count ?? items.count
        // Over the pictures: there can be thousands of them.
        PrimaryButton(title: picked == nil ? "Zip of \(count == 1 ? "this" : "all") \(kind.words(count))" : "Zip of \(count.formatted()) picked") { zip(picked ?? Set(items.map(\.id))) }
            .disabled(count == 0 || maker.isBusy).opacity(count == 0 ? 0.5 : 1)
            .accessibilityIdentifier("gallery-zip")
        HStack {
            if let picked {
                QuietButton(title: picked.count == items.count ? "Pick none" : "Pick all") { self.picked = picked.count == items.count ? [] : Set(items.map(\.id)) }
                QuietButton(title: "Stop picking") { self.picked = nil }
            } else {
                QuietButton(title: "Pick some") { picked = [] }
                if gallery.kinds.filter({ $0 != .link }).count > 1 { QuietButton(title: "Zip everything") { zip(nil) }.disabled(maker.isBusy) }
            }
        }
        if kind == .photo || kind == .video {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: textSize.isAccessibilitySize ? 150 : 96), spacing: 4)], spacing: 4) {
                ForEach(items) { item in Tile(item: item, name: name(item), isPicked: picked.map { $0.contains(item.id) }) { tap(item) } }
            }
        } else {
            LazyVStack(alignment: .leading, spacing: 0) {
                Seam()
                ForEach(items) { item in FileLine(item: item, name: name(item), isPicked: picked.map { $0.contains(item.id) }) { tap(item) } }
            }
        }
        Note("Each file is named by its date and sender. A list in the zip says when it was sent, by whom, in which message, and its SHA-256."
             + (engine.marks.marks.redactions.isEmpty ? "" : " What you left out of files is not in it."))
    }

    private func tap(_ item: Gallery.Item) {
        guard picked != nil else { return opened = .init(id: item.id) }
        if picked?.remove(item.id) == nil { picked?.insert(item.id) }
    }

    private func name(_ item: Gallery.Item) -> String {
        guard let message = reader.record?.messages[item.index] else { return "" }
        return "\(reader.name(message)), \(Date(timeIntervalSince1970: message.time).formatted(date: .abbreviated, time: .shortened))"
    }

    private func zip(_ only: Set<String>?) {
        let engine = engine, what = only == nil ? "Photos and files" : picked == nil ? kind.title : "\(kind.title) picked"
        engine.make("zip", in: maker) { progress in try await engine.galleryFile(only: only, named: what, progress: progress) }
    }

    // MARK: Links

    private func links(_ gallery: Gallery) -> some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            Note("Opening one leaves Unbubble, and asks whoever runs that website for it.").padding(.bottom, 12)
            Seam()
            ForEach(gallery.links) { link in
                VStack(alignment: .leading, spacing: 2) {
                    Link(destination: link.url) {
                        Text(link.text).font(.subheadline.weight(.semibold)).multilineTextAlignment(.leading).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                    }
                    .tint(Theme.signal)
                    Button { goTo(link.index) } label: {
                        Text("\(sentBy(link.index)). Show it in the chat").font(.footnote).foregroundStyle(Theme.soft).multilineTextAlignment(.leading).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                    }
                    .buttonStyle(PressStyle())
                    .contextMenu { Button("Copy the link") { Clipboard.copy(link.url.absoluteString) } }
                    .accessibilityHint("Shows the message it is in")
                }
                .padding(.vertical, 6)
                .overlay(alignment: .bottom) { Seam() }
            }
        }
    }

    private func sentBy(_ index: Int) -> String {
        guard let message = reader.record?.messages[index] else { return "" }
        return "\(reader.name(message)), \(Date(timeIntervalSince1970: message.time).formatted(date: .abbreviated, time: .shortened))"
    }

    // MARK: Places

    private func goTo(_ index: Int) {
        if let show {
            dismiss()
            show(index)
        } else if let messages = reader.record?.messages, messages.indices.contains(index) {
            let page = Pages.Page.reader(ChatReader.refs(messages, in: index..<(index + 1)).first), wait = opened == nil ? 0 : 600
            opened = nil
            // A page that is on its way out would take the next one with it.
            Task {
                try? await Task.sleep(for: .milliseconds(wait))
                pages.page = page
            }
        }
    }

    private func load() async {
        guard gallery == nil else { return }
        do {
            let record = try await engine.whole()
            await reader.open(record, marks: engine.marks.marks)
            let work = Task.detached(priority: .userInitiated) { Gallery(record) }
            let found = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
            guard !Task.isCancelled else { return }
            kind = found.kinds.first ?? .photo
            gallery = found
        } catch is CancellationError {
        } catch { failure = "This chat can't be opened just now: \(error.localizedDescription)" }
    }
}

private extension Gallery {
    func words(_ kind: Kind) -> String { kind.words(count(kind)) }
}

/// Whether one is picked: a filled square, or an empty one.
private struct PickMark: View {
    let isPicked: Bool

    var body: some View {
        Rectangle().fill(isPicked ? Theme.signal : Theme.ground.opacity(0.7)).overlay(Rectangle().strokeBorder(isPicked ? Theme.ground : Theme.ink, lineWidth: 1.5)).frame(width: 20, height: 20)
    }
}

private struct Tile: View {
    let item: Gallery.Item
    let name: String
    let isPicked: Bool?
    let action: () -> Void
    @State private var picture: CGImage?

    var body: some View {
        Button(action: action) {
            Color.white.opacity(0.06)
                .aspectRatio(1, contentMode: .fit)
                .overlay { if let picture { Image(decorative: picture, scale: 1).resizable().scaledToFill() } }
                .clipped()
                .overlay(alignment: .bottomLeading) { if item.kind == .video { PixelGlyph(shape: .arrow, color: Theme.ink).frame(width: 12).padding(5).background(Theme.ground.opacity(0.8)).padding(4) } }
                .overlay(alignment: .topTrailing) { if let isPicked { PickMark(isPicked: isPicked).padding(5) } }
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .task(id: item.id) { picture = await Thumbnails.make(item.file, 360) }
        .accessibilityLabel("\(item.kind == .video ? "Video" : "Photo"), \(name)")
        .accessibilityAddTraits(isPicked == true ? .isSelected : [])
        .accessibilityIdentifier("gallery-item")
    }
}

private struct FileLine: View {
    let item: Gallery.Item
    let name: String
    let isPicked: Bool?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 12) {
                if let isPicked { PickMark(isPicked: isPicked) }
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.file.givenName ?? (item.kind == .audio ? "Sound" : "File"))
                    Text("\(name). \(StorageUse.words(item.file.bytes))").font(.footnote).foregroundStyle(Theme.soft)
                }
            }
        }
        .buttonStyle(ActionRowStyle())
        .accessibilityAddTraits(isPicked == true ? .isSelected : [])
        .accessibilityIdentifier("gallery-item")
    }
}
