import SwiftUI

/// The page that is up over the main screen. There is one sheet for all of them: two that
/// come up at once cancel each other, and a file opened from Files can arrive at any moment.
@Observable
@MainActor
final class Pages {
    enum Page: Identifiable {
        case library, reader(Marks.Message?), gallery, statistics, redactions, about(String)
        case export(Excerpt?), several(SeveralChats.Order), review(ExportOptions, FileMaker.HandOff?)
        case people, exhibits, storage, lock, package(ExportFile), check(UUID, URL?)

        var id: String {
            switch self {
            case .library: "library"
            case .reader: "reader"
            case .gallery: "gallery"
            case .statistics: "statistics"
            case .redactions: "redactions"
            case .about(let chat): "about \(chat)"
            case .export: "export"
            case .several: "several"
            case .review: "review"
            case .lock: "lock"
            case .people: "people"
            case .exhibits: "exhibits"
            case .storage: "storage"
            case .package(let file): "package \(file.url.path)"
            case .check(let visit, _): "check \(visit)"
            }
        }
    }

    var page: Page?
    /// What to do once the page has closed, so that a share sheet, or Shortcuts, has somewhere to open.
    enum Order { case make(ExportOptions, FileMaker.HandOff?), several(SeveralChats.Order), fetchPhotos }
    var order: Order?

    /// What the finished chat shows beside the list, where the window has room for both.
    enum Side: Equatable { case files, messages(Marks.Message?, UUID) }
    var side = Side.files
    /// The saved chats are beside the open one, so its messages open there and not over them.
    var isWide = false
    /// Chats are being picked in the list that is the first screen, and what to do with them is at its foot.
    var isPicking = false
    /// A chat that is read beside the list has a page of its own up, which no other can open over.
    var isCovered = false
    /// Counts up to ask that page to close.
    private(set) var uncovers = 0

    func uncover() { uncovers += 1 }

    /// The messages of the open chat, at one of them if there is one to go to.
    func read(_ message: Marks.Message? = nil) {
        if isWide { (side, page) = (.messages(message, UUID()), nil) } else { page = .reader(message) }
    }

    /// Makes a file. Where something is left out of it, the reader sees what first, once after each
    /// change to it.
    func make(_ options: ExportOptions, for handOff: FileMaker.HandOff? = nil, with engine: ExportEngine) {
        if engine.needsReview(options) { page = .review(options, handOff) } else { engine.make(options, for: handOff) }
    }

    /// Opens the check, on a file another app handed over if there is one. The page takes the
    /// file into its own keeping, and deletes it when it closes.
    func check(_ url: URL? = nil) { page = .check(UUID(), url.map(TemporaryFiles.claim)) }

    /// Shows what a finished package has to say, unless another page is up: that one stays, with
    /// what is typed in it, and this follows when it closes.
    func showFinished(_ maker: FileMaker) {
        guard page == nil, let file = maker.showing else { return }
        maker.showing = nil
        page = .package(file)
    }
}

struct PageView: View {
    let page: Pages.Page

    var body: some View {
        switch page {
        case .library: LibraryView()
        case .reader(let message): ReaderView(opensAt: message)
        case .gallery: GalleryView()
        case .statistics: StatisticsView()
        case .redactions: RedactionsView()
        case .about(let chat): AboutChatView(chat: chat)
        case .export(let excerpt): ExportView(excerpt: excerpt)
        case .several(let order): SeveralView(order: order)
        case .review(let options, let handOff): ReviewView(options: options, handOff: handOff)
        case .lock: LockSettings()
        case .people: PeopleView()
        case .exhibits: ExhibitsView()
        case .storage: StorageView()
        case .package(let file): PackageResult(file: file)
        case .check(let visit, let url): CheckView(opened: url).id(visit)
        }
    }
}

/// A page of its own over the main screen: one readable column, a title and Done.
struct SheetPage<Content: View, Foot: View>: View {
    let title: String
    /// Goes back to the top whenever this changes: something new is there.
    let topped: Bool
    @ViewBuilder let content: Content
    @ViewBuilder let foot: Foot
    @State private var scroll = ScrollPosition(edge: .top)
    @Environment(\.dismiss) private var dismiss

    init(title: String, topped: Bool = false, @ViewBuilder content: () -> Content, @ViewBuilder foot: () -> Foot = { EmptyView() }) {
        (self.title, self.topped, self.content, self.foot) = (title, topped, content(), foot())
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) { content }
                    .frame(maxWidth: 600, alignment: .leading)
                    .padding(22)
                    .frame(maxWidth: .infinity)
            }
            .scrollPosition($scroll)
            .onChange(of: topped) { _, on in if on { scroll.scrollTo(edge: .top) } }
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom, spacing: 0) { foot }
            .background(Theme.ground.ignoresSafeArea())
            .foregroundStyle(Theme.ink)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .preferredColorScheme(.dark)
    }
}

/// What stays at the foot of a page, under a seam.
struct Foot<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            Seam()
            VStack(alignment: .leading, spacing: 10) { content }
                .frame(maxWidth: 600, alignment: .leading)
                .padding(.horizontal, 22)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity)
        }
        .background(Theme.ground)
    }
}

extension View {
    /// A heading the app draws itself, wrapped and announced as one.
    func pageHeading() -> some View {
        font(.title2.weight(.semibold)).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
    }

    /// The box around something to type in.
    func fieldBox() -> some View {
        padding(12).frame(minHeight: 48).overlay(Rectangle().strokeBorder(Theme.line)).contentShape(Rectangle())
    }
}

/// A named choice, with what is chosen now. The whole row opens the menu.
struct ChoiceRow<Value: Hashable>: View {
    let title: String
    let values: [(value: Value, name: String)]
    @Binding var value: Value
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        Menu {
            Picker(title, selection: $value) { ForEach(values, id: \.value) { Text($0.name).tag($0.value) } }
        } label: {
            RowLabel(title: title, value: values.first { $0.value == value }?.name ?? "")
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(values.first { $0.value == value }?.name ?? "")
    }
}

/// A row's name, and what it is set to beside it or, at the largest text sizes, under it.
struct RowLabel: View {
    let title: String
    let value: String
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
        layout {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(value).font(.subheadline).foregroundStyle(Theme.signal)
                .multilineTextAlignment(textSize.isAccessibilitySize ? .leading : .trailing)
        }
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
        .contentShape(Rectangle())
        .overlay(alignment: .bottom) { Seam() }
    }
}

struct SwitchRow: View {
    let title: String
    var detail: String?
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                if let detail { Text(detail).font(.footnote).foregroundStyle(Theme.soft) }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .tint(Theme.signal)
        .padding(.vertical, 10)
        .frame(minHeight: 48)
        .overlay(alignment: .bottom) { Seam() }
    }
}

/// A line of the page that opens another, smaller than an `OptionRow`.
struct LinkRow: View {
    let title: String
    let detail: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                    Text(detail).font(.footnote).foregroundStyle(Theme.soft)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                PixelGlyph(shape: .arrow, color: Theme.dim).frame(width: 12).padding(.top, 4)
            }
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(title)
        .accessibilityHint(detail)
    }
}

/// Copies a few words on this phone only, and says so.
struct CopyButton: View {
    let title: String
    let text: String
    @State private var isCopied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            QuietButton(title: isCopied ? "Copied" : title) {
                Clipboard.copy(text)
                isCopied = true
                AccessibilityNotification.Announcement("Copied. You can paste on this \(deviceName) only.").post()
            }
            if isCopied { Note("You can paste it on this \(deviceName) only.") }
        }
        .onChange(of: text) { _, _ in isCopied = false }
    }
}
