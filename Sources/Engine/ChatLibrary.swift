import Foundation
import Observation

/// The chats kept on this phone, side by side. Each has a folder of its own, with the same
/// files in it that the one saved export of 1.4 and earlier had: its messages, its photos and
/// files, its place, its log and how its files were last made. What the reader says about a
/// chat (its name here, a note, where it is filed) is beside those, in `about.json`, so
/// nothing they do here can change what was read.
///
/// A chat is never deleted, moved or written over here but by the reader's own choice.
@Observable
@MainActor
final class ChatLibrary {
    /// What the reader says about a chat. None of it came from the phone.
    struct About: Codable, Equatable, Sendable {
        /// Their own name for the chat, and for each sender by `Sides.normalized` label. What
        /// Messages calls them stays on every message.
        var title = ""
        var names: [String: String] = [:]
        var note = ""
        var folder: Folder?
        var isPinned = false
        var isArchived = false
        /// When the chat came to be on this list, and when something about it last changed.
        var added: TimeInterval = 0
        var changed: TimeInterval = 0

        init() {}

        /// One thing that can't be read is not worth the rest.
        init(from decoder: any Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            title = values.lenient(.title, "")
            names = values.lenient(.names, [:])
            note = values.lenient(.note, "")
            folder = values.lenient(.folder, nil)
            isPinned = values.lenient(.isPinned, false)
            isArchived = values.lenient(.isArchived, false)
            added = values.lenient(.added, 0)
            changed = values.lenient(.changed, 0)
        }
    }

    /// A folder the reader made. A chat carries its folder's name too, so it can be put back
    /// should the list of folders ever be lost.
    struct Folder: Codable, Equatable, Hashable, Identifiable, Sendable {
        var id = UUID().uuidString
        var name: String
    }

    /// What a row on the list says. Worked out from the chat's own files, and kept so that a
    /// long list opens without going through them all: `stamp` says which place it is of.
    struct Summary: Codable, Equatable, Sendable {
        var chat = ""
        var messages = 0
        var first: TimeInterval?
        var last: TimeInterval?
        var readAt: TimeInterval?
        var isFinished = false
        var isWhole = false
        var files = 0
        var stamp: Stamp?

        struct Stamp: Codable, Equatable, Sendable {
            var at: TimeInterval
            var bytes: Int
        }

        init() {}

        init(_ progress: ExportProgress, files: Int) {
            chat = progress.chat
            messages = progress.labels.values.reduce(0, +)
            (first, last, readAt) = (progress.oldest, progress.newest, progress.readAt)
            (isFinished, isWhole, self.files) = (progress.finished, progress.isWhole, files)
        }
    }

    struct Entry: Identifiable, Equatable, Sendable {
        let id: String
        var about: About
        var summary: Summary
        /// Its place is there and can't be read: the phone was locked, or the file is damaged.
        /// The chat stays on the list, and nothing of it is touched.
        var isShut = false

        /// The reader's name for it, or else the one Messages has.
        var title: String { about.title.isEmpty ? (summary.chat.isEmpty ? "Chat" : summary.chat) : about.title }
        var isRenamed: Bool { !about.title.isEmpty && about.title != summary.chat }
    }

    enum Order: String, Codable, CaseIterable, Sendable { case latest, name, added, messages }

    private struct Index: Codable {
        var folders: [Folder] = []
        var order: Order = .latest
        /// The chat on the screen. "" is none, by choice; nil is a library that never had one.
        var open: String?

        init() {}
        init(from decoder: any Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            folders = values.lenient(.folders, [])
            order = values.lenient(.order, .latest)
            open = values.lenient(.open, nil)
        }
    }

    let root: URL
    /// Where 1.4 and earlier kept their one chat. The chat is known by this name for as long as
    /// it can't be moved, and works where it is.
    let old: URL
    static let oldID = "export"

    private(set) var entries: [Entry] = []
    private(set) var folders: [Folder] = []
    var order: Order { didSet { if order != oldValue { saveIndex() } } }
    private(set) var openID: String?
    /// The chats that were deleted last, together, until their folders are gone for good.
    private(set) var deleted: [Entry] = []

    @ObservationIgnored let index: SearchIndex
    /// The words of every chat are being gone through for the first time, or for new ones.
    private(set) var isIndexing = false
    @ObservationIgnored private var indexing: Task<Void, Never>?
    @ObservationIgnored private var indexesAgain = false

    private static let deletedPrefix = ".deleted-", copyPrefix = ".copy-"

    nonisolated static let usualRoot = URL.applicationSupportDirectory.appending(path: "chats", directoryHint: .isDirectory)
    nonisolated static let usualOld = URL.applicationSupportDirectory.appending(path: "export", directoryHint: .isDirectory)

    init(root: URL = ChatLibrary.usualRoot, old: URL = ChatLibrary.usualOld, index: SearchIndex? = nil) {
        (self.root, self.old) = (root, old)
        self.index = index ?? SearchIndex(folder: root == ChatLibrary.usualRoot ? SearchIndex.usualFolder : root.appending(path: ".search", directoryHint: .isDirectory))
        Self.make(root)
        let index = Self.read(Index.self, root.appending(path: "library.json")) ?? Index()
        (folders, order, openID) = (index.folders, index.order, index.open)
        sweep()
        let moved = moveIn()
        scan()
        if let moved { open(moved) } else if openID == nil { openID = entries.max { $0.about.changed < $1.about.changed }?.id }
        if let openID, !openID.isEmpty, self[openID] == nil, !FileManager.default.fileExists(atPath: folder(openID).path) { self.openID = "" }
    }

    /// Out of the phone's backups, as each chat always was: it is the reader's until they share it.
    private static func make(_ folder: URL) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var url = folder, values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }

    // MARK: The chat of 1.4 and earlier

    /// Moves the one chat an earlier version kept in with the rest. The folder is renamed, which
    /// happens whole or not at all: stopped at any moment, the chat is in the old place or the
    /// new one, complete, and the next start carries on from there. When it can't be moved it
    /// is listed, opened and read on where it is.
    private func moveIn() -> String? {
        guard Self.holdsChat(old) else { return nil }
        let id = UUID().uuidString
        do { try FileManager.default.moveItem(at: old, to: folder(id)) } catch { return Self.oldID }
        return id
    }

    /// Whether anything was read into a folder. A place that is there and can't be read counts.
    nonisolated static func holdsChat(_ folder: URL) -> Bool {
        if size(folder.appending(path: "messages.jsonl")) > 0 || size(folder.appending(path: "attachments.jsonl")) > 0 { return true }
        let place = folder.appending(path: "progress.json")
        guard size(place) > 0 else { return false }
        guard let data = try? Data(contentsOf: place), let progress = try? JSONDecoder().decode(ExportProgress.self, from: data) else { return true }
        return progress.read > 0
    }

    nonisolated private static func size(_ url: URL) -> Int {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
    }

    // MARK: Reading the list

    func folder(_ id: String) -> URL { id == Self.oldID ? old : root.appending(path: id, directoryHint: .isDirectory) }

    /// What a stopped delete or copy left, and folders nothing was ever read into.
    private func sweep() {
        for name in (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? [] {
            let url = root.appending(path: name, directoryHint: .isDirectory)
            if name.hasPrefix(Self.deletedPrefix) || name.hasPrefix(Self.copyPrefix) { try? FileManager.default.removeItem(at: url) }
            // The one on the screen may be on its way: iOS can close the app while a chat is picked.
            else if UUID(uuidString: name) != nil, name != openID, !Self.holdsChat(url) { try? FileManager.default.removeItem(at: url) }
        }
    }

    private func scan() {
        var ids = ((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []).filter { UUID(uuidString: $0) != nil && Self.holdsChat(folder($0)) }
        if Self.holdsChat(old) { ids.append(Self.oldID) }
        entries = ids.map(read)
        // A folder whose name only its chats still know.
        for entry in entries { if let folder = entry.about.folder, !folders.contains(where: { $0.id == folder.id }) { folders.append(folder) } }
    }

    /// Chats that could not be read while the phone was locked.
    func rescan() {
        for (index, entry) in entries.enumerated() where entry.isShut { entries[index] = read(entry.id) }
    }

    private func read(_ id: String) -> Entry {
        let folder = folder(id), place = folder.appending(path: "progress.json")
        var about = Self.read(About.self, folder.appending(path: "about.json")) ?? About()
        let stamp = Self.stamp(place)
        var entry = Entry(id: id, about: about, summary: Summary())
        if let kept = Self.read(Summary.self, folder.appending(path: "summary.json")), kept.stamp == stamp, stamp != nil {
            entry.summary = kept
        } else {
            var store = ProgressStore(folder: folder)
            if let progress = store.load() ?? ProgressStore.rebuilt(folder) {
                entry.summary = Summary(progress, files: Self.lines(folder.appending(path: "attachments.jsonl")))
                entry.summary.stamp = stamp
                Self.write(entry.summary, folder.appending(path: "summary.json"))
            } else {
                entry.summary = Self.read(Summary.self, folder.appending(path: "summary.json")) ?? Summary()
                entry.isShut = true
            }
        }
        if about.added == 0 {
            about.added = entry.summary.readAt ?? stamp?.at ?? Date().timeIntervalSince1970
            about.changed = max(about.changed, stamp?.at ?? about.added)
            entry.about = about
        }
        return entry
    }

    nonisolated private static func stamp(_ url: URL) -> Summary.Stamp? {
        guard let found = try? FileManager.default.attributesOfItem(atPath: url.path), let at = found[.modificationDate] as? Date else { return nil }
        return .init(at: at.timeIntervalSince1970, bytes: found[.size] as? Int ?? 0)
    }

    nonisolated private static func lines(_ url: URL) -> Int {
        var count = 0
        try? MessageFile.lines(in: url) { _ in count += 1 }
        return count
    }

    subscript(_ id: String) -> Entry? { entries.first { $0.id == id } }

    var open: Entry? { openID.flatMap { self[$0] } }

    /// The list as it is shown: pinned first, then in the reader's order.
    func list(in folder: Folder? = nil, archived: Bool = false) -> [Entry] {
        entries.filter { $0.about.isArchived == archived && (folder == nil || $0.about.folder?.id == folder?.id) }.sorted { a, b in
            if a.about.isPinned != b.about.isPinned { return a.about.isPinned }
            switch order {
            case .latest where a.summary.last != b.summary.last: return (a.summary.last ?? 0) > (b.summary.last ?? 0)
            case .added where a.about.added != b.about.added: return a.about.added > b.about.added
            case .messages where a.summary.messages != b.summary.messages: return a.summary.messages > b.summary.messages
            default:
                let order = a.title.localizedStandardCompare(b.title)
                return order == .orderedSame ? a.id < b.id : order == .orderedAscending
            }
        }
    }

    // MARK: Kept up to date by the read

    /// The chat on the screen, or "" for none.
    func open(_ id: String) {
        guard openID != id else { return }
        openID = id
        saveIndex()
    }

    /// A read has got somewhere: its row says so. `isSaved` once its place is on disk as it is.
    func update(_ id: String, with progress: ExportProgress, files: Int, isSaved: Bool) {
        var summary = Summary(progress, files: files)
        if isSaved {
            summary.stamp = Self.stamp(folder(id).appending(path: "progress.json"))
            Self.write(summary, folder(id).appending(path: "summary.json"))
        }
        if let index = entries.firstIndex(where: { $0.id == id }) {
            guard entries[index].summary != summary || entries[index].isShut else { return }
            entries[index].summary = summary
            entries[index].isShut = false
        } else {
            var about = About()
            about.added = Date().timeIntervalSince1970
            about.changed = about.added
            entries.append(Entry(id: id, about: about, summary: summary))
            Self.write(about, folder(id).appending(path: "about.json"))
        }
    }

    // MARK: What the reader says about a chat

    /// Changes what is said about a chat. False when it could not be kept, and then it is as it was.
    @discardableResult
    func edit(_ id: String, _ change: (inout About) -> Void) -> Bool {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return false }
        var about = entries[index].about
        change(&about)
        guard about != entries[index].about else { return true }
        about.changed = Date().timeIntervalSince1970
        guard Self.write(about, folder(id).appending(path: "about.json")) else { return false }
        entries[index].about = about
        return true
    }

    static func tidy(_ name: String) -> String {
        String(name.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(80))
    }

    // MARK: Folders

    /// The folder of this name, made if there is none.
    @discardableResult
    func makeFolder(_ name: String) -> Folder? {
        let name = Self.tidy(name)
        guard !name.isEmpty else { return nil }
        if let there = folders.first(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) { return there }
        let folder = Folder(name: name)
        folders.append(folder)
        saveIndex()
        return folder
    }

    func rename(_ folder: Folder, to name: String) {
        let name = Self.tidy(name)
        guard !name.isEmpty, let index = folders.firstIndex(where: { $0.id == folder.id }) else { return }
        folders[index].name = name
        saveIndex()
        for entry in entries where entry.about.folder?.id == folder.id { edit(entry.id) { $0.folder?.name = name } }
    }

    /// Takes the folder away and leaves its chats where they are, in no folder.
    func remove(_ folder: Folder) {
        for entry in entries where entry.about.folder?.id == folder.id { edit(entry.id) { $0.folder = nil } }
        folders.removeAll { $0.id == folder.id }
        saveIndex()
    }

    func moveFolders(from: IndexSet, to: Int) {
        var left = folders.enumerated().filter { !from.contains($0.offset) }.map(\.element)
        left.insert(contentsOf: from.map { folders[$0] }, at: to - from.count { $0 < to })
        folders = left
        saveIndex()
    }

    // MARK: Copying and deleting

    /// A second copy of a chat, with everything in it. It is made out of sight and then put on
    /// the list, so one that was cut short is never on it. Call once what is read has been saved.
    func duplicate(_ id: String) throws -> String {
        guard let entry = self[id], !entry.isShut else { throw CocoaError(.fileReadNoPermission) }
        let copy = UUID().uuidString, draft = root.appending(path: Self.copyPrefix + copy, directoryHint: .isDirectory)
        do {
            try FileManager.default.copyItem(at: folder(id), to: draft)
            var store = ProgressStore(folder: draft)
            // The run that may be going on is the first one's.
            if var progress = store.load() { progress.token = ""; store.save(progress) }
            ExportLog(url: draft.appending(path: "log.jsonl")).add(.init(.duplicated))
            var about = entry.about
            (about.title, about.isPinned) = (freeTitle(entry.title), false)
            about.added = Date().timeIntervalSince1970
            about.changed = about.added
            guard Self.write(about, draft.appending(path: "about.json")) else { throw CocoaError(.fileWriteUnknown) }
            try FileManager.default.moveItem(at: draft, to: folder(copy))
        } catch {
            try? FileManager.default.removeItem(at: draft)
            throw error
        }
        entries.append(read(copy))
        return copy
    }

    /// "Alex copy", then "Alex copy 2".
    private func freeTitle(_ title: String) -> String {
        let base = title.replacing(#/ copy( \d+)?$/#, with: "") + " copy", taken = Set(entries.map(\.title))
        return ([base] + (2...max(2, entries.count + 2)).map { "\(base) \($0)" }).first { !taken.contains($0) } ?? base
    }

    /// Takes chats off the list with everything in them. Their folders are put out of sight whole, so
    /// a delete that is cut short leaves no half a chat, and `undoDelete` can bring them all back until
    /// something else is deleted, `finishDelete` is called or the app starts again.
    @discardableResult
    func delete(_ ids: [String]) -> Bool {
        finishDelete()
        var isDone = true
        for id in ids {
            guard let index = entries.firstIndex(where: { $0.id == id }) else { isDone = false; continue }
            let entry = entries[index]
            if (try? FileManager.default.moveItem(at: folder(id), to: hidden(id))) != nil { deleted.append(entry) }
            // It can't be renamed. The reader asked for it to go, so it goes for good.
            else if (try? FileManager.default.removeItem(at: folder(id))) == nil { isDone = false; continue }
            entries.remove(at: index)
            if openID == id { open("") }
        }
        followIndex()
        return isDone
    }

    @discardableResult
    func delete(_ id: String) -> Bool { delete([id]) }

    /// Brings back what was deleted last, and says which chats those are.
    @discardableResult
    func undoDelete() -> [String] {
        let back = deleted.filter { (try? FileManager.default.moveItem(at: hidden($0.id), to: folder($0.id))) != nil }
        deleted.removeAll { entry in back.contains { $0.id == entry.id } }
        entries += back
        if !back.isEmpty { followIndex() }
        return back.map(\.id)
    }

    /// The deleted chats are gone for good.
    func finishDelete() {
        for entry in deleted { try? FileManager.default.removeItem(at: hidden(entry.id)) }
        deleted = []
    }

    private func hidden(_ id: String) -> URL { root.appending(path: Self.deletedPrefix + id, directoryHint: .isDirectory) }

    /// Lets go of a folder that never came to hold a chat.
    func drop(_ id: String) {
        entries.removeAll { $0.id == id }
        try? FileManager.default.removeItem(at: folder(id))
        if openID == id { open("") }
        followIndex()
    }

    /// The words of a chat that is gone leave the index at once, and new ones join it, if there is one.
    func followIndex() {
        if FileManager.default.fileExists(atPath: index.url.path) { Task { await refreshIndex() } }
    }

    // MARK: Search

    /// Brings the search index up to the chats as they are on disk, off the main thread. Asked
    /// for again while it is at work, it goes round once more. Returns when all of it is in.
    func refreshIndex() async {
        if let indexing {
            indexesAgain = true
            return await indexing.value
        }
        isIndexing = true
        let work = Task { [weak self] in
            repeat {
                guard let self else { return }
                indexesAgain = false
                let chats = entries.map { (id: $0.id, folder: self.folder($0.id), isShut: $0.isShut) }, index = index
                await Task.detached(priority: .utility) {
                    var sources: [SearchIndex.Source] = [], keeping: Set<String> = []
                    for chat in chats {
                        var store = ProgressStore(folder: chat.folder)
                        // One that can't be read just now keeps what the index has of it.
                        guard !chat.isShut, let progress = store.load() ?? ProgressStore.rebuilt(chat.folder) else { keeping.insert(chat.id); continue }
                        sources.append(.init(id: chat.id, messages: chat.folder.appending(path: "messages.jsonl"), sides: progress.sides))
                    }
                    try? await index.update(sources, keeping: keeping)
                }.value
            } while self?.indexesAgain == true
        }
        indexing = work
        await work.value
        indexing = nil
        isIndexing = false
    }

    /// Finds messages in the saved chats, archived ones too.
    func search(_ query: SearchIndex.Query, after place: SearchIndex.Place? = nil, limit: Int = 50) async -> SearchIndex.Results {
        let files = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, folder($0.id).appending(path: "messages.jsonl")) })
        var query = query
        if query.chats == nil { query.chats = entries.map(\.id) }
        return (try? await index.search(query, files: files, limit: limit, after: place)) ?? .init()
    }

    /// Everything a search finds, and not only its first page: for a file of it.
    func everything(_ query: SearchIndex.Query) async -> [SearchIndex.Hit] {
        await refreshIndex()
        var hits: [SearchIndex.Hit] = [], place: SearchIndex.Place?
        repeat {
            let found = await search(query, after: place, limit: 500)
            hits += found.hits
            place = found.hits.isEmpty ? nil : found.next
        } while place != nil && !Task.isCancelled
        return hits
    }

    // MARK: On disk

    private func saveIndex() {
        var index = Index()
        (index.folders, index.order, index.open) = (folders, order, openID)
        Self.write(index, root.appending(path: "library.json"))
    }

    nonisolated static func read<T: Decodable>(_ type: T.Type, _ url: URL) -> T? {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }

    @discardableResult
    nonisolated static func write(_ value: some Encodable, _ url: URL) -> Bool {
        guard let data = try? JSONEncoder().encode(value) else { return false }
        return (try? data.write(to: url, options: [.atomic, .completeFileProtectionUnlessOpen])) != nil
    }
}
