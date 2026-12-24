import AppIntents
import UniformTypeIdentifiers

/// A saved chat, as Siri and Shortcuts know it. While Unbubble's lock is on they are told no names:
/// Shortcuts shows its lists to anybody who holds the phone.
struct ChatEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Saved chat"
    static let defaultQuery = ChatEntityQuery()

    let id: String
    let title: String
    let messages: Int

    var displayRepresentation: DisplayRepresentation {
        messages > 0 ? DisplayRepresentation(title: "\(title)", subtitle: "\(messages.formatted()) messages") : DisplayRepresentation(title: "\(title)")
    }
}

struct ChatEntityQuery: EntityStringQuery {
    @Dependency private var engine: ExportEngine
    @Dependency private var lock: AppLock

    /// A shortcut that was made before the lock was turned on still finds its chat, without its name.
    @MainActor
    func entities(for identifiers: [String]) async throws -> [ChatEntity] {
        identifiers.compactMap { id in
            engine.library[id].map { lock.isOn ? ChatEntity(id: id, title: "A saved chat", messages: 0) : ChatEntity(id: id, title: $0.title, messages: $0.summary.messages) }
        }
    }

    @MainActor
    func entities(matching string: String) async throws -> [ChatEntity] {
        try await suggestedEntities().filter { $0.title.localizedStandardContains(string) }
    }

    @MainActor
    func suggestedEntities() async throws -> [ChatEntity] {
        lock.isOn ? [] : engine.library.list().map { ChatEntity(id: $0.id, title: $0.title, messages: $0.summary.messages) }
    }
}

/// Opens a chat in the app. With the lock on it opens behind the door, which asks as it always does.
struct OpenChatIntent: OpenIntent {
    static let title: LocalizedStringResource = "Open Chat"
    static let description = IntentDescription("Opens a saved chat in Unbubble. If Unbubble's lock is on, it asks for you first.")
    static let supportedModes: IntentModes = .foreground
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    @Parameter(title: "Chat") var target: ChatEntity
    @Dependency private var engine: ExportEngine
    @Dependency private var pages: Pages

    @MainActor
    func perform() async throws -> some IntentResult {
        guard engine.library[target.id] != nil else { throw ChatIntentError.gone }
        guard engine.canSwitch || engine.id == target.id else { throw ChatIntentError.busy }
        guard engine.open(target.id) else { throw ChatIntentError.shut }
        UserDefaults.standard.set(ExportSource.messages.rawValue, forKey: "ub.source")
        (pages.page, pages.side) = (nil, .files)
        return .result()
    }
}

/// What Siri and Shortcuts can ask for. The other kinds are in the app, where they can be seen first.
enum ChatFileKind: String, AppEnum {
    case pdf, csv, text, html, json

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "File"
    static let caseDisplayRepresentations: [ChatFileKind: DisplayRepresentation] = [.pdf: "PDF", .csv: "CSV", .text: "Plain text", .html: "Web page", .json: "JSON"]

    var format: ExportOptions.Format {
        switch self {
        case .pdf: .pdf
        case .csv: .csv
        case .text: .text
        case .html: .html
        case .json: .json
        }
    }
}

/// Makes the usual file of the chat that was open last, and hands it to the next action.
struct ExportLastChatIntent: AppIntent {
    static let title: LocalizedStringResource = "Export Last Chat"
    static let description = IntentDescription("Makes a file of the finished chat you had open last. What you redacted in it is left out. If Unbubble's lock is on, it opens and asks for you first.", resultValueName: "File")
    static let supportedModes: IntentModes = [.background, .foreground(.dynamic)]
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
    /// iOS gives an action in the background about half a minute, and a PDF of more than this may need it.
    private static let mostInBackground = 15_000

    @Parameter(title: "File", default: .pdf) var kind: ChatFileKind
    @Dependency private var engine: ExportEngine
    @Dependency private var lock: AppLock

    static var parameterSummary: some ParameterSummary { Summary("Export the last chat as \(\.$kind)") }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog {
        guard let chat = engine.lastChat else { throw ChatIntentError.none }
        if lock.isOn || chat.summary.messages > Self.mostInBackground {
            try await continueInForeground(lock.isOn ? "Unbubble is locked. Open it to go on?" : "This is a long chat. Open Unbubble to make the file?", alwaysConfirm: false)
        }
        guard await lock.unlock() else { throw ChatIntentError.locked }
        let made: ExportFile
        do { made = try await engine.file(of: chat.id, as: kind.format) } catch let left as SavedChat.Left { throw ChatIntentError.left(left.words) }
        let count = made.made?.messages ?? 0, redacted = (made.made?.redacted ?? 0) > 0
        let words = "\(count == 1 ? "1 message" : "\(count.formatted()) messages") with \(chat.title)" + (redacted ? ". What you redacted is left out." : ".")
        return .result(value: IntentFile(fileURL: made.url, filename: made.url.lastPathComponent, type: UTType(filenameExtension: made.url.pathExtension)), dialog: "\(words)")
    }
}

enum ChatIntentError: Error, CustomLocalizedStringResourceConvertible {
    case none, gone, busy, shut, locked, left(String)

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .none: "There is no finished chat in Unbubble yet."
        case .gone: "That chat is no longer in Unbubble."
        case .busy: "Unbubble is reading a chat or making a file. Try again when it is done."
        case .shut: "That chat can't be read just now. Unlock the phone and try again."
        case .locked: "Unbubble stayed locked, so nothing was made."
        case .left(let words): "\(words)"
        }
    }
}

struct UnbubbleShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: ExportLastChatIntent(), phrases: ["Export my last chat with \(.applicationName)", "Export the last chat in \(.applicationName)"],
                    shortTitle: "Export Last Chat", systemImageName: "square.and.arrow.up")
        AppShortcut(intent: OpenChatIntent(), phrases: ["Open a chat in \(.applicationName)", "Open \(\.$target) in \(.applicationName)"],
                    shortTitle: "Open Chat", systemImageName: "text.bubble")
    }
}
