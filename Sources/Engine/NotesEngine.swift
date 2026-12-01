import Foundation
import Observation
import SwiftUI
import UIKit
import CryptoKit

/// Exports Notes the way ExportEngine exports a conversation: the app starts a
/// Shortcut, the Shortcut reads what Apple lets only it read and posts it to this
/// iPhone's loopback address, and the app keeps it. Nothing leaves the phone.
///
/// The Shortcut is Unbubble Notes Export 2 (unbubble-publish/notes-shortcut/
/// build-notes-export-2.py), the same Shortcut and request format the Notes and Lect
/// web pages use: one POST per note, newest change first, to /shortcut/notes/v1/note
/// with {title, body, folder, created, modified, total}, then /shortcut/notes/v1/done.
/// Given a second input line it posts to 127.0.0.1:47822, here, instead of the web.
/// A reply with "stop": 1 ends the run at that note.
@Observable
@MainActor
final class NotesEngine {

    enum Phase: Equatable { case idle, opening, reading, paused, finished }

    /// Its own port: the Messages receiver keeps 47821. Fixed in the Shortcut.
    static let port: UInt16 = 47822
    /// Each version has its own name: a second copy under one name stops Shortcuts
    /// running either, and a new name is a fresh Add Shortcut for everyone.
    static let shortcutName = "Unbubble Notes Export 2"
    /// The iCloud link of the signed "Unbubble Notes Export 2": it opens Apple's Add
    /// Shortcut screen. A hosted .shortcut file only downloads to Files.
    static let shortcutLink = URL(string: "https://www.icloud.com/shortcuts/bd708b3860df4a0495001e88e7ff8bea")!
    /// With no note for this long, the run is taken to have stopped.
    static let quietLimit: TimeInterval = 90

    private(set) var phase: Phase = .idle
    private(set) var progress = NotesProgress()
    private(set) var lastDelivery = Date.distantPast
    var errorLine: String?
    var shortcutAdded: Bool {
        didSet { UserDefaults.standard.set(shortcutAdded, forKey: Self.addedKey) }
    }

    /// One note per request; a very long note can still be tens of megabytes.
    private let receiver = LocalReceiver(port: NotesEngine.port, maxBody: 96 << 20)
    private let run = BackgroundRun()
    /// The notes already stored, by content. A run started again sends every note
    /// again from the newest; the ones already here are recognised and not kept twice.
    private var stored: Set<SHA256Digest> = []
    private var preload: Task<Set<SHA256Digest>, Never>?
    private var watcher: Task<Void, Never>?
    private var restartedAt: Int?
    private var background: UIBackgroundTaskIdentifier = .invalid
    private var cameBack = false
    private var startsOnReturn = false
    private var stream: FileHandle?

    /// Out of the phone's backups, like the messages export.
    nonisolated static let folder: URL = {
        var url = URL.applicationSupportDirectory.appending(path: "notes", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
        return url
    }()
    private static var notesURL: URL { folder.appending(path: "notes.jsonl") }
    private static var progressURL: URL { folder.appending(path: "progress.json") }
    private static var addedKey: String { "shortcutAdded.\(shortcutName)" }
    /// Finished files are named "Unbubble - Notes - …", so the launch sweep of
    /// "Unbubble - " files takes any left behind.
    nonisolated static let filePrefix = "Unbubble - Notes - "

    var noteCount: Int { progress.kept }
    var hasExport: Bool { noteCount > 0 }
    var isBusy: Bool { phase == .opening || phase == .reading || phase == .paused }
    var folderCount: Int { progress.folders.count }
    /// Notes Export 2 reads folder names only, so folders are never split by account.
    var manyAccounts: Bool { NotesFolders.accounts(in: progress.folders.keys).count > 1 }
    /// How far through the Shortcut's list the run has got, 0 to 1, once it has said how long the list is.
    var fraction: Double? {
        guard let total = progress.total, total > 0 else { return nil }
        return min(1, Double(progress.position) / Double(total))
    }

    init() {
        shortcutAdded = UserDefaults.standard.bool(forKey: Self.addedKey)
        if let data = try? Data(contentsOf: Self.progressURL),
           let saved = try? JSONDecoder().decode(NotesProgress.self, from: data) {
            progress = saved
            phase = saved.finished ? .finished : (saved.kept > 0 || !saved.token.isEmpty ? .paused : .idle)
            if !saved.finished { preloadStored() }
        }
        receiver.start { request in await self.handle(request) }
        receiver.allow(token: progress.finished ? "" : progress.token)
        run.onExpired = { [weak self] in self?.runStopped() }
        #if DEBUG
        // UI tests and scripts on the Mac play the Shortcut, or run its Mac copy (the
        // Simulator shares the Mac's loopback address).
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-ub-clear") {
            clear()
            UserDefaults.standard.removeObject(forKey: "ub.source")
        }
        if arguments.contains("-ub-notes-added") { shortcutAdded = true }
        if let index = arguments.firstIndex(of: "-ub-notes-token"), index + 1 < arguments.count {
            clear()
            progress.token = arguments[index + 1]
            receiver.allow(token: progress.token)
            phase = .opening
            UserDefaults.standard.set(ExportSource.notes.rawValue, forKey: "ub.source")
            watch()
        }
        if arguments.contains("-ub-write-notes") { writeTestFiles() }
        #endif
    }

    // MARK: Starting

    func addShortcut() async {
        shortcutAdded = true
        await UIApplication.shared.open(Self.shortcutLink)
    }

    /// The first export needs the Shortcut, and only the reader can add it, so this
    /// opens Apple's add screen and carries on when they come back.
    func start() async {
        guard shortcutAdded else {
            startsOnReturn = true
            await addShortcut()
            return
        }
        clear()
        progress.token = UUID().uuidString
        save()
        await launch()
    }

    /// Runs the Shortcut again. It starts from the newest note again; the notes
    /// already here are passed over, so only the time is spent twice.
    func resume() async {
        if progress.token.isEmpty { progress.token = UUID().uuidString }
        progress.finished = false
        progress.stoppedEarly = false
        progress.position = 0
        save()
        await launch()
    }

    private func launch() async {
        guard !progress.token.isEmpty else { return }
        receiver.allow(token: progress.token)
        errorLine = nil
        phase = .opening
        receiver.restart()
        run.start(title: "Exporting notes")
        guard let link = Self.runLink(token: progress.token) else { return }
        guard UIApplication.shared.canOpenURL(link) else {
            errorLine = "Shortcuts isn't on this iPhone. Install it from the App Store, then try again."
            phase = hasExport ? .paused : .idle
            return
        }
        // iOS only opens another app for one that's on screen.
        if await UIApplication.shared.open(link) == false { phase = .paused }
        updateIdleTimer()
        watch()
    }

    /// The token, then "local": the second line sends the notes to this iPhone's
    /// loopback address, never to the web. Shortcuts brings the reader back here when
    /// the run ends, however it ends.
    static func runLink(token: String) -> URL? {
        let back = "unbubble://notes"
        let params = [("name", shortcutName), ("input", "text"), ("text", token + "\nlocal"),
                      ("x-success", back + "?result=success"), ("x-cancel", back + "?result=cancel"), ("x-error", back + "?result=error")]
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let query = params.map { "\($0.0)=\($0.1.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }.joined(separator: "&")
        return URL(string: "shortcuts://x-callback-url/run-shortcut?" + query)
    }

    /// Stops reading and keeps what has arrived. A run still going is told to stop
    /// at its next note, by the token no longer matching.
    func finishNow() {
        progress.stoppedEarly = progress.total.map { progress.position < $0 } ?? !progress.doneReceived
        progress.finished = true
        progress.token = ""
        receiver.allow(token: "")
        phase = .finished
        run.finish()
        updateIdleTimer()
        try? stream?.synchronize()
        save()
    }

    func clear() {
        receiver.allow(token: "")
        watcher?.cancel()
        run.finish()
        try? stream?.close()
        stream = nil
        for url in [Self.notesURL, Self.progressURL] {
            try? FileManager.default.removeItem(at: url)
        }
        let temporary = URL.temporaryDirectory
        for name in (try? FileManager.default.contentsOfDirectory(atPath: temporary.path)) ?? [] where name.hasPrefix(Self.filePrefix) {
            try? FileManager.default.removeItem(at: temporary.appending(path: name))
        }
        stored.removeAll()
        preload?.cancel()
        preload = nil
        progress = NotesProgress()
        phase = .idle
        restartedAt = nil
        errorLine = nil
        updateIdleTimer()
    }

    private func updateIdleTimer() {
        IdleTimer.hold("notes", UIApplication.shared.applicationState == .active && (phase == .opening || phase == .reading))
    }

    func sceneChanged(to scene: ScenePhase) {
        switch scene {
        case .background:
            // Shortcuts is on screen while it reads; stay able to answer it.
            cameBack = true
            if isBusy, background == .invalid {
                background = UIApplication.shared.beginBackgroundTask { [weak self] in self?.endBackground() }
            }
        case .active:
            endBackground()
            if cameBack {
                receiver.restart()
                if startsOnReturn {
                    startsOnReturn = false
                    Task { await start() }
                }
            }
            cameBack = false
        default: break
        }
        updateIdleTimer()
    }

    /// Shortcuts came back through the run link: the run is over, whole or not.
    func returned(result: String?) {
        guard phase == .opening || phase == .reading else { return }
        if progress.doneReceived { return }
        phase = .paused
        if result == "error" {
            errorLine = "Shortcuts stopped before every note arrived. Check that you tapped Always Allow, then resume, or use what arrived."
        }
        updateIdleTimer()
        save()
    }

    private func endBackground() {
        if background != .invalid { UIApplication.shared.endBackgroundTask(background) }
        background = .invalid
    }

    private func runStopped() {
        guard phase == .reading || phase == .opening else { return }
        phase = .paused
        save()
    }

    /// A run iOS ended leaves nothing to start it again, so this screen does, once
    /// per stopping point.
    private func watch() {
        watcher?.cancel()
        watcher = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard let self else { return }
                guard self.phase == .reading, Date().timeIntervalSince(self.lastDelivery) > Self.quietLimit else { continue }
                self.phase = .paused
                self.updateIdleTimer()
                self.save()
                let place = self.noteCount
                if UIApplication.shared.applicationState == .active, self.restartedAt != place {
                    self.restartedAt = place
                    await self.resume()
                }
            }
        }
    }

    // MARK: Requests from the Shortcut

    nonisolated private func handle(_ request: LocalReceiver.Request) async -> Data {
        await receive(request)
    }

    private static let stop: [String: Any] = ["ok": false, "stop": 1]

    private func receive(_ request: LocalReceiver.Request) async -> Data {
        let path = request.path
        guard request.token == progress.token, !progress.token.isEmpty, !progress.finished else {
            // Not this export, or one the reader has finished: nothing is kept, and
            // the run ends at this note.
            return Self.json(Self.stop)
        }
        lastDelivery = Date()
        let body = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any] ?? [:]
        if path.hasSuffix("/shortcut/notes/v1/note") { return await note(body) }
        if path.hasSuffix("/shortcut/notes/v1/done") {
            progress.doneReceived = true
            finishNow()
            return Self.json(["ok": true, "received": noteCount])
        }
        return Self.json(["ok": false, "error": "Unknown request."])
    }

    private func note(_ body: [String: Any]) async -> Data {
        await loadStored()
        // The reader may have finished or cleared this export while the file loaded.
        guard !progress.token.isEmpty, !progress.finished else { return Self.json(Self.stop) }
        if phase != .reading {
            phase = .reading
            updateIdleTimer()
        }
        progress.position += 1
        if let total = Int("\(body["total"] ?? "")".trimmingCharacters(in: .whitespaces)), total > 0 {
            progress.total = max(total, progress.position)
        }
        if let note = Self.note(from: body) { keep(note) } else { progress.unread += 1 }
        run.report(fraction: fraction ?? 0, title: "Exporting notes", subtitle: "\(noteCount.formatted()) notes")
        save()
        return Self.json(["ok": true])
    }

    /// A note as Notes Export 2 posts it: title, body, folder, and ISO 8601 created
    /// and modified dates. Nil for a request with nothing in it.
    nonisolated static func note(from body: [String: Any]) -> ExportedNote? {
        func text(_ key: String) -> String {
            guard let value = body[key], !(value is NSNull) else { return "" }
            return value as? String ?? "\(value)"
        }
        let title = text("title"), content = text("body").replacingOccurrences(of: "\r\n", with: "\n")
        guard !title.isEmpty || !content.isEmpty else { return nil }
        let createdStamp = text("created").trimmingCharacters(in: .whitespaces)
        let modifiedStamp = text("modified").trimmingCharacters(in: .whitespaces)
        let modified = date(modifiedStamp)?.timeIntervalSince1970
        // Notes always has a creation date; if one ever fails to read, the note is
        // kept under its last change rather than lost.
        let created = date(createdStamp)?.timeIntervalSince1970 ?? modified ?? 0
        return ExportedNote(title: title, text: content, folder: text("folder").trimmingCharacters(in: .whitespacesAndNewlines),
                            account: "", created: created, createdStamp: createdStamp,
                            modified: modified, modifiedStamp: modifiedStamp, pinned: false)
    }

    private func keep(_ note: ExportedNote) {
        let key = Self.key(note)
        guard stored.insert(key).inserted else { return }
        openStream()
        guard var line = try? JSONEncoder().encode(note) else { return }
        line.append(0x0A)
        try? stream?.write(contentsOf: line)
        progress.folders[note.folderKey, default: 0] += 1
        if note.created > 0 {
            progress.days[Self.dayFormat.string(from: Date(timeIntervalSince1970: note.created)), default: 0] += 1
            progress.oldest = min(progress.oldest ?? note.created, note.created)
            progress.newest = max(progress.newest ?? note.created, note.created)
        }
        progress.words += note.words
    }

    private static let dayFormat = Exporter.fixed("yyyy-MM-dd")

    nonisolated static func key(_ note: ExportedNote) -> SHA256Digest {
        SHA256.hash(data: Data("\(note.createdStamp)\u{1F}\(note.title)\u{1F}\(note.folderKey)\u{1F}\(note.text)".utf8))
    }

    private func openStream() {
        guard stream == nil else { return }
        let path = Self.notesURL.path
        if !FileManager.default.fileExists(atPath: path) {
            FileManager.default.createFile(atPath: path, contents: nil, attributes: [.protectionKey: FileProtectionType.completeUnlessOpen])
        }
        stream = try? FileHandle(forWritingTo: Self.notesURL)
        _ = try? stream?.seekToEnd()
    }

    /// After a restart of the app, what is already on disk still counts.
    private func preloadStored() {
        guard preload == nil else { return }
        let url = Self.notesURL
        preload = Task.detached(priority: .userInitiated) {
            var keys: Set<SHA256Digest> = []
            let decoder = JSONDecoder()
            try? MessageFile.lines(in: url) { line in
                if let note = try? decoder.decode(ExportedNote.self, from: line) { keys.insert(NotesEngine.key(note)) }
            }
            return keys
        }
    }

    private func loadStored() async {
        guard stored.isEmpty else { return }
        if preload == nil, FileManager.default.fileExists(atPath: Self.notesURL.path) {
            try? stream?.synchronize()
            preloadStored()
        }
        guard let preload else { return }
        let keys = await preload.value
        self.preload = nil
        if stored.isEmpty { stored = keys } else { stored.formUnion(keys) }
    }

    // MARK: Files

    private func save() {
        if let data = try? JSONEncoder().encode(progress) {
            try? data.write(to: Self.progressURL, options: [.atomic, .completeFileProtectionUnlessOpen])
        }
    }

    func recordSource() -> NotesRecord.Source {
        try? stream?.synchronize()
        return NotesRecord.Source(notesURL: Self.notesURL, total: progress.stoppedEarly ? nil : progress.total, unread: progress.unread)
    }

    /// The finished export, read from disk off the main thread.
    func record() async throws -> NotesRecord {
        let source = recordSource()
        return try await Task.detached(priority: .userInitiated) { try NotesRecord.load(source) }.value
    }

    #if DEBUG
    private func writeTestFiles() {
        Task {
            guard let record = try? await record() else { return }
            let target = URL.documentsDirectory.appending(path: "test-notes", directoryHint: .isDirectory)
            try? FileManager.default.removeItem(at: target)
            try? FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
            let made = await Task.detached { () -> [URL] in
                [try? NotesExporter.csv(record), try? NotesExporter.markdown(record), try? NotesExporter.pdf(record) { _ in }].compactMap { $0 }
            }.value
            for url in made {
                try? FileManager.default.copyItem(at: url, to: target.appending(path: url.lastPathComponent))
            }
            try? Data("\(made.count) \(record.notes.count)".utf8).write(to: target.appending(path: "done"))
        }
    }
    #endif

    // MARK: Helpers

    nonisolated(unsafe) private static let isoFormatter = ISO8601DateFormatter()
    nonisolated(unsafe) private static let isoFractional: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    nonisolated static func date(_ value: String?) -> Date? {
        guard let value, !value.isEmpty else { return nil }
        return isoFormatter.date(from: value) ?? isoFractional.date(from: value)
    }

    private static func json(_ value: [String: Any]) -> Data {
        (try? JSONSerialization.data(withJSONObject: value)) ?? Data("{}".utf8)
    }
}
