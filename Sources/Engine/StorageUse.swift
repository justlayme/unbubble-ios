import Foundation

/// How much of the phone each part of an export takes up.
struct StorageUse: Equatable, Sendable {
    /// The messages themselves, with their place, their log and how files were last made.
    var messages = 0
    var photos = 0
    /// Files that were made and are waiting in the app, whether or not a copy was shared.
    var files = 0
    var notes = 0
    var notesFiles = 0
    var exhibits = 0
    /// The words of every chat, for search. Made again when it is gone.
    var search = 0

    var total: Int { messages + photos + files + notes + notesFiles + exhibits + search }

    /// What one chat takes up.
    struct Chat: Equatable, Sendable {
        var messages = 0
        var photos = 0
        var total: Int { messages + photos }

        init(_ folder: URL) {
            photos = size(folder.appending(path: "attachments", directoryHint: .isDirectory))
            messages = size(folder) - photos
        }
    }

    /// Every chat's folder, by name. One an earlier version made and that could not be moved is among them.
    static func folders(root: URL = ChatLibrary.usualRoot, old: URL = ChatLibrary.usualOld) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []) + [old]
    }

    /// Goes through every file there is. Call off the main thread.
    static func measure(chats: [URL] = folders(), notes: URL = NotesEngine.folder, exhibits: URL = ExhibitList.usualURL, search: URL = SearchIndex.usualFolder) -> StorageUse {
        let each = chats.map(Chat.init)
        return StorageUse(messages: each.reduce(0) { $0 + $1.messages }, photos: each.reduce(0) { $0 + $1.photos }, files: [TemporaryFiles.messages, TemporaryFiles.incoming, TemporaryFiles.checking, TemporaryFiles.handedOver].map(size).reduce(0, +),
                          notes: size(notes), notesFiles: size(TemporaryFiles.notes), exhibits: size(exhibits), search: size(search))
    }

    /// A file's size, or that of everything in a folder, hidden files too.
    static func size(_ url: URL) -> Int {
        func bytes(_ url: URL) -> Int { (try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])).flatMap { $0.isRegularFile == true ? $0.fileSize : nil } ?? 0 }
        guard let inside = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey]) else { return bytes(url) }
        var total = bytes(url)
        for case let file as URL in inside { total += bytes(file) }
        return total
    }

    static func words(_ bytes: Int) -> String { bytes == 0 ? "Nothing" : ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file) }
}
