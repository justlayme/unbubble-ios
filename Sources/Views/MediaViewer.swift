import AVKit
import ImageIO
import QuickLook
import QuickLookThumbnailing
import SwiftUI

/// Small pictures of saved files, made once and kept while there is room.
enum Thumbnails {
    private final class Box: Sendable {
        let picture: CGImage
        init(_ picture: CGImage) { self.picture = picture }
    }
    nonisolated(unsafe) private static let pictures: NSCache<NSString, Box> = {
        let cache = NSCache<NSString, Box>()
        cache.totalCostLimit = 80_000_000
        return cache
    }()
    nonisolated(unsafe) private static let shapes = NSCache<NSString, NSValue>()

    static func ready(_ file: SavedAttachment, _ side: Int) -> CGImage? { pictures.object(forKey: "\(side) \(file.url.path)" as NSString)?.picture }

    /// The first look at a photo, a film or a page, no longer than `side` pixels.
    static func make(_ file: SavedAttachment, _ side: Int) async -> CGImage? {
        if let ready = ready(file, side) { return ready }
        let url = file.url, kind = Gallery.Kind(file: file.file)
        var picture: CGImage?
        if kind == .photo { picture = await Task.detached(priority: .utility) { read(url, side) }.value }
        if picture == nil, kind != .audio, !Task.isCancelled {
            let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: side, height: side), scale: 1, representationTypes: .thumbnail)
            picture = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).cgImage
        }
        if let picture { pictures.setObject(Box(picture), forKey: "\(side) \(url.path)" as NSString, cost: picture.bytesPerRow * picture.height) }
        return picture
    }

    /// A photo made smaller as it is read, so that a big one never is in memory whole.
    nonisolated static func read(_ url: URL, _ side: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                                               kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: side] as CFDictionary)
    }

    /// How a photo is shaped, from the first bytes of its file. Known before it is drawn, so a
    /// row has its height from the start and nothing on the page jumps when the photo comes.
    static func shape(_ file: SavedAttachment) -> CGSize? {
        let key = file.url.path as NSString
        if let known = shapes.object(forKey: key) { return known.cgSizeValue == .zero ? nil : known.cgSizeValue }
        var size = CGSize.zero
        if let source = CGImageSourceCreateWithURL(file.url as CFURL, nil), let facts = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let width = facts[kCGImagePropertyPixelWidth] as? CGFloat, let height = facts[kCGImagePropertyPixelHeight] as? CGFloat, width > 0, height > 0 {
            size = (facts[kCGImagePropertyOrientation] as? Int ?? 1) > 4 ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
        }
        shapes.setObject(NSValue(cgSize: size), forKey: key)
        return size == .zero ? nil : size
    }
}

/// A file in the chat: a photo or a film small, or the name of anything else.
struct FileThumbnail: View {
    let file: SavedAttachment
    /// Left out of files, which is still seen here.
    var isStruck = false
    @State private var picture: CGImage?

    var body: some View {
        let kind = Gallery.Kind(file: file.file)
        Group {
            if kind == .photo || kind == .video {
                let box = Self.box(kind == .photo ? Thumbnails.shape(file) : nil)
                Color.white.opacity(0.06)
                    .frame(width: box.width, height: box.height)
                    .overlay { if let picture { Image(decorative: picture, scale: 1).resizable().scaledToFill().opacity(isStruck ? 0.35 : 1) } }
                    .clipped()
                    .overlay(alignment: .bottomLeading) { if kind == .video { SmallLabel(text: "Video", color: Theme.ink).padding(6).background(Theme.ground.opacity(0.8)).padding(6) } }
            } else {
                HStack(spacing: 10) {
                    PixelGlyph(shape: .page, color: Theme.soft).frame(width: 18)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(file.givenName ?? (kind == .audio ? "Sound" : "File")).font(.subheadline).strikethrough(isStruck, color: .orange)
                        Text(StorageUse.words(file.bytes)).font(.caption).foregroundStyle(Theme.soft)
                    }
                    .multilineTextAlignment(.leading)
                }
                .padding(12).frame(minHeight: 48).overlay(Rectangle().strokeBorder(Theme.line))
            }
        }
        .contentShape(Rectangle())
        .task(id: file.id) { if kind == .photo || kind == .video { picture = await Thumbnails.make(file, 720) } }
    }

    /// As it is shaped, and no larger than it takes to see what it is.
    private static func box(_ shape: CGSize?) -> CGSize {
        guard let shape else { return CGSize(width: 220, height: 160) }
        let scale = min(240 / shape.width, 300 / shape.height)
        return CGSize(width: max(60, shape.width * scale), height: max(48, shape.height * scale))
    }
}

/// Every photo, film, sound and file of the chat on a page of its own, one after another.
struct MediaViewer: View {
    struct Opening: Identifiable { let id: String }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var textSize
    let reader: ChatReader
    /// Goes to its message. Left out where that is what is behind this.
    var show: ((Int) -> Void)?
    @State private var at: String?
    @State private var items: [Gallery.Item] = []
    @State private var shares: Shared?
    @State private var saves: Shared?

    private struct Shared: Identifiable { let id: URL }

    init(opening: Opening, reader: ChatReader, show: ((Int) -> Void)? = nil) {
        (self.reader, self.show) = (reader, show)
        _at = State(initialValue: opening.id)
        _items = State(initialValue: reader.record.map(Gallery.files) ?? [])
    }

    private var place: Int { items.firstIndex { $0.id == at } ?? 0 }

    var body: some View {
        NavigationStack {
            Group {
                if items.indices.contains(place) {
                    pages.safeAreaInset(edge: .bottom, spacing: 0) { if !textSize.isAccessibilitySize { Foot { bar(items[place]) } } }
                } else { Note("There is nothing to show.") }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.ground.ignoresSafeArea())
            .foregroundStyle(Theme.ink)
            .navigationTitle("\((place + 1).formatted()) of \(items.count.formatted())")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                // At the largest text the bar would leave no room for the photo.
                if textSize.isAccessibilitySize, items.indices.contains(place) { ToolbarItem(placement: .topBarLeading) { Menu("More") { buttons(items[place]) } } }
            }
        }
        .preferredColorScheme(.dark)
        .sheet(item: $shares) { ShareSheet(url: $0.id) }
        .sheet(item: $saves) { SaveToFiles(url: $0.id).ignoresSafeArea() }
        .onAppear { try? AVAudioSession.sharedInstance().setCategory(.playback) }
        .onDisappear { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
    }

    private var pages: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 0) {
                ForEach(items) { item in MediaPage(file: item.file, kind: item.kind, isOpen: item.id == at).containerRelativeFrame([.horizontal, .vertical]) }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $at)
        .scrollIndicators(.hidden)
    }

    @ViewBuilder private func bar(_ item: Gallery.Item) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            if let message = reader.record?.messages[item.index] {
                Text("\(reader.name(message)), \(Date(timeIntervalSince1970: message.time).formatted(date: .abbreviated, time: .shortened))").font(.subheadline.weight(.semibold))
            }
            Text("\(item.file.givenName ?? item.kind.title), \(StorageUse.words(item.file.bytes))").font(.footnote).foregroundStyle(Theme.soft)
            if isLeftOut(item) { Text("You left this out of files. Sharing it from here still sends it.").font(.footnote.weight(.semibold)).foregroundStyle(.orange) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 18) { buttons(item) }
            VStack(alignment: .leading, spacing: 0) { buttons(item) }
        }
        .font(.subheadline.weight(.semibold))
        .tint(Theme.signal)
    }

    @ViewBuilder private func buttons(_ item: Gallery.Item) -> some View {
        Button { step(-1) } label: { FootnoteLabel(text: "Previous") }.disabled(place == 0).keyboardShortcut(.leftArrow, modifiers: [])
        Button { step(1) } label: { FootnoteLabel(text: "Next") }.disabled(place + 1 >= items.count).keyboardShortcut(.rightArrow, modifiers: [])
        Button { saves = .init(id: item.file.url) } label: { FootnoteLabel(text: "Save") }.accessibilityLabel("Save to Files")
        Button { shares = .init(id: item.file.url) } label: { FootnoteLabel(text: "Share") }
        if let show {
            Button { dismiss(); show(item.index) } label: { FootnoteLabel(text: "Its message") }.accessibilityLabel("Show its message in the chat")
        }
    }

    private func isLeftOut(_ item: Gallery.Item) -> Bool { reader.row(item.index).map { $0.isGone || $0.filesGone.contains(item.id) } ?? false }

    private func step(_ by: Int) {
        let next = place + by
        guard items.indices.contains(next) else { return }
        at = items[next].id
        AccessibilityNotification.Announcement("\((next + 1).formatted()) of \(items.count.formatted())").post()
    }
}

/// One file as large as the page. Films, sound and documents wait until theirs is the page in
/// sight, so that only one plays and only one is open.
private struct MediaPage: View {
    let file: SavedAttachment
    let kind: Gallery.Kind
    let isOpen: Bool
    @State private var picture: CGImage?
    @State private var player: AVPlayer?
    @State private var isGone = false

    private var isMoving: Bool { (file.file as NSString).pathExtension.lowercased() == "gif" }

    var body: some View {
        Group {
            if isGone {
                Note("This file is not on this \(deviceName) any more, or can't be read just now.").padding(22)
            } else if kind == .photo, !isMoving {
                if let picture { ZoomedPicture(picture: picture).accessibilityElement().accessibilityLabel(file.givenName ?? "Photo").accessibilityAddTraits(.isImage) }
                else { ProgressView().tint(Theme.signal) }
            } else if kind == .video || kind == .audio {
                if let player {
                    VideoPlayer(player: player) {
                        if kind == .audio { Text(file.givenName ?? "Sound").font(.headline).padding(22).allowsHitTesting(false) }
                    }
                } else { ProgressView().tint(Theme.signal) }
            } else if isOpen { DocumentPage(url: file.url) } else { Color.clear }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: isOpen) { await load() }
        .onDisappear { player?.pause() }
    }

    private func load() async {
        let url = file.url
        guard FileManager.default.isReadableFile(atPath: url.path) else { return isGone = true }
        if kind == .photo, !isMoving, picture == nil {
            // Sharp when zoomed in, and still a tenth of the memory of the largest photos.
            picture = await Task.detached(priority: .userInitiated) { Thumbnails.read(url, 3_200) }.value
            if picture == nil, !Task.isCancelled { isGone = true }
        } else if kind == .video || kind == .audio {
            if isOpen { player = player ?? AVPlayer(url: url) } else { player?.pause() }
        }
    }
}

/// A photo that is pinched, or tapped twice, to come closer.
private struct ZoomedPicture: UIViewRepresentable {
    let picture: CGImage

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> Pane {
        let pane = Pane(UIImage(cgImage: picture))
        pane.delegate = context.coordinator
        let twice = UITapGestureRecognizer(target: pane, action: #selector(Pane.tapped))
        twice.numberOfTapsRequired = 2
        pane.addGestureRecognizer(twice)
        return pane
    }

    func updateUIView(_ pane: Pane, context: Context) {}

    final class Coordinator: NSObject, UIScrollViewDelegate {
        func viewForZooming(in view: UIScrollView) -> UIView? { (view as? Pane)?.image }
        func scrollViewDidZoom(_ view: UIScrollView) { (view as? Pane)?.center() }
    }

    final class Pane: UIScrollView {
        let image: UIImageView
        private var fitted = CGSize.zero

        init(_ picture: UIImage) {
            image = UIImageView(image: picture)
            super.init(frame: .zero)
            (minimumZoomScale, maximumZoomScale) = (1, 6)
            (showsHorizontalScrollIndicator, showsVerticalScrollIndicator, contentInsetAdjustmentBehavior) = (false, false, .never)
            image.contentMode = .scaleAspectFit
            addSubview(image)
        }
        required init?(coder: NSCoder) { nil }

        override func layoutSubviews() {
            super.layoutSubviews()
            guard bounds.size != fitted, let size = image.image?.size, size.width > 0, size.height > 0, bounds.width > 0 else { return }
            fitted = bounds.size
            zoomScale = 1
            let scale = min(bounds.width / size.width, bounds.height / size.height)
            image.frame = CGRect(x: 0, y: 0, width: size.width * scale, height: size.height * scale)
            contentSize = image.frame.size
            center()
        }

        /// In the middle for as long as it is smaller than the page.
        func center() {
            contentInset = UIEdgeInsets(top: max(0, (bounds.height - image.frame.height) / 2), left: max(0, (bounds.width - image.frame.width) / 2), bottom: 0, right: 0)
        }

        @objc func tapped(_ tap: UITapGestureRecognizer) {
            if zoomScale > 1 { return setZoomScale(1, animated: !UIAccessibility.isReduceMotionEnabled) }
            let point = tap.location(in: image), size = CGSize(width: bounds.width / 3, height: bounds.height / 3)
            zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height), animated: !UIAccessibility.isReduceMotionEnabled)
        }
    }
}

/// Whatever Apple's own preview can show: PDFs, documents, contact cards, pictures that move.
private struct DocumentPage: UIViewControllerRepresentable {
    let url: URL

    func makeCoordinator() -> Coordinator { Coordinator(url) }

    func makeUIViewController(context: Context) -> QLPreviewController {
        let preview = QLPreviewController()
        preview.dataSource = context.coordinator
        return preview
    }

    func updateUIViewController(_ preview: QLPreviewController, context: Context) {}

    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        let url: URL
        init(_ url: URL) { self.url = url }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem { url as NSURL }
    }
}
