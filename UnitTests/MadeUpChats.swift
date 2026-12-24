import Foundation
@testable import Unbubble

/// Finished chats in a library of their own, as reads left them. Nobody in them is real.
@MainActor
final class MadeUpChats {
    let root = URL.applicationSupportDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    static let start = 1_780_000_000.0
    var chats: URL { root.appending(path: "chats", directoryHint: .isDirectory) }

    struct Line {
        var label: String, text: String
        var kind = "Message"
        /// Hours after the first message. Nil is one after another.
        var hour: Double?
        var file: String?
    }

    /// Puts a chat with "Me" and one other person in the library's folder, and says what it is called there.
    @discardableResult
    func add(_ name: String, _ lines: [Line], isFinished: Bool = true, about: (inout ChatLibrary.About) -> Void = { _ in }) throws -> String {
        let id = UUID().uuidString, folder = chats.appending(path: id, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder.appending(path: "attachments"), withIntermediateDirectories: true)
        let stamp = Exporter.fixed("yyyy-MM-dd'T'HH:mm:ssxxx")
        var messages = Data(), files = Data(), progress = ExportProgress()
        progress.chat = name
        for (index, line) in lines.enumerated() {
            let time = Self.start + (line.hour ?? Double(index)) * 3_600
            messages += try JSONEncoder().encode(ExportedMessage(time: time, stamp: stamp.string(from: Date(timeIntervalSince1970: time)), label: line.label, text: line.text, kind: line.kind)) + Data([10])
            let label = Sides.normalized(line.label)
            progress.labels[label, default: 0] += 1
            progress.shown[label] = line.label
            progress.days[String(stamp.string(from: Date(timeIntervalSince1970: time)).prefix(10)), default: 0] += 1
            (progress.oldest, progress.newest) = (min(progress.oldest ?? time, time), max(progress.newest ?? time, time))
            if let file = line.file {
                try Data("the bytes of \(file)".utf8).write(to: folder.appending(path: "attachments/\(file)"))
                files += try JSONEncoder().encode(SavedAttachment(time: time, file: file, bytes: 13 + file.utf8.count, name: file)) + Data([10])
            }
        }
        try messages.write(to: folder.appending(path: "messages.jsonl"))
        if !files.isEmpty { try files.write(to: folder.appending(path: "attachments.jsonl")) }
        (progress.read, progress.finished, progress.isWhole, progress.readAt) = (lines.count, isFinished, isFinished, Self.start + 10_000_000)
        var store = ProgressStore(folder: folder)
        store.save(progress)
        let log = ExportLog(url: folder.appending(path: "log.jsonl"))
        log.add(.init(.began, note: name))
        if isFinished { log.add(.init(.finished, kept: lines.count)) }
        var said = ChatLibrary.About()
        said.added = Self.start
        about(&said)
        ChatLibrary.write(said, folder.appending(path: "about.json"))
        return id
    }

    /// Forty messages between two people, an hour apart: "word 0" to "word 39".
    static func talk(_ name: String, _ count: Int = 40) -> [Line] { (0..<count).map { Line(label: $0 % 2 == 0 ? name : "Me", text: "word \($0)") } }

    func engine() -> ExportEngine {
        ExportEngine.testToken = nil
        return ExportEngine(library: ChatLibrary(root: chats, old: root.appending(path: "none")))
    }

    func marks(_ id: String) throws -> Marks { try JSONDecoder().decode(Marks.self, from: Data(contentsOf: chats.appending(path: "\(id)/marks.json"))) }
    func log(_ id: String) -> [ExportLog.Entry] { ExportLog.entries(chats.appending(path: "\(id)/log.jsonl")) }

    /// A folder for the files a test makes.
    var out: URL {
        let url = root.appending(path: "out", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Everything in a zip, by its name without the zip's own folder.
    func unzipped(_ url: URL) throws -> [String: Data] {
        var found: [String: Data] = [:]
        let zip = try ZipReader(url)
        for entry in zip.entries {
            var data = Data()
            try zip.read(entry) { data.append($0) }
            found[entry.name.split(separator: "/", maxSplits: 1).last.map(String.init) ?? entry.name] = data
        }
        return found
    }

    func clear() { try? FileManager.default.removeItem(at: root) }
}
