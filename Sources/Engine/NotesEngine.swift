import Foundation
import Observation
import SwiftUI
import UIKit
import CryptoKit

/// Exports Notes the way ExportEngine exports a conversation: the app starts a
/// Shortcut, the Shortcut reads what Apple lets only it read and posts it to this
/// iPhone's loopback address, and the app keeps it. Notes is simpler than Messages:
/// the Shortcut first reads every note's creation date, so the app knows how many
/// notes there are and plans windows that hold a few dozen each.
///
/// Requests, in order: begin → probe (count and creation dates) → batch (one window
/// of notes, columns joined with U+241E as Messages does) … → finalize. A run hands
/// over to a fresh one (hop) every few hundred notes, because only the end of a
/// Shortcut run frees its memory.
@Observable
@MainActor
final class NotesEngine {

    enum Phase: Equatable { case idle, opening, reading, paused, finished }

    /// Its own port: the Messages receiver keeps 47821.
    static let port: UInt16 = 47822
    /// Each version has its own name: a second copy under one name stops Shortcuts
    /// running either, and a new name is a fresh Add Shortcut for everyone.
    static let shortcutName = "Unbubble Notes 1"
    /// The iCloud link of the signed "Unbubble Notes 1" Shortcut
    /// (Shortcut/published/unbubble-notes-1.build.plist): it opens Apple's Add Shortcut
    /// screen. A hosted .shortcut file only downloads to Files. Nil until the owner
    /// publishes it from Shortcuts on the Mac (Share, Copy iCloud Link).
    static let shortcutLink: URL? = nil
    static let quietLimit: TimeInterval = 90

    private enum Run {
        /// A run hands over after this many notes, this much text or this many windows.
        static let hopNotes = 300
        static let hopBytes = 48 << 20
        static let passes = 150
        /// Runs that may start a window without finishing it before it is split, or
        /// passed over if it can't be.
        static let tries = 3
        /// The Shortcut's Find stops at this many notes.
        static let ceiling = 1000
    }

    private(set) var phase: Phase = .idle
    private(set) var progress = NotesProgress()
    private(set) var lastDelivery = Date.distantPast
    var errorLine: String?
    var shortcutAdded: Bool {
        didSet { UserDefaults.standard.set(shortcutAdded, forKey: Self.addedKey) }
    }

    /// Forty long notes can be more than a batch of messages ever is.
    private let receiver = LocalReceiver(port: NotesEngine.port, maxBody: 96 << 20)
    private let run = BackgroundRun()
    /// How many of each note are stored, by content. A note on a window's edge comes
    /// back in the next window too; two notes alike in one window both stay.
    private var stored: [SHA256Digest: Int] = [:]
    private var preload: Task<[SHA256Digest: Int], Never>?
    private var watcher: Task<Void, Never>?
    private var restartedAt: Int?
    private var background: UIBackgroundTaskIdentifier = .invalid
    private var cameBack = false
    private var startsOnReturn = false
    private var stream: FileHandle?
    private var probeTimes: [TimeInterval]?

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
    private static var probeURL: URL { folder.appending(path: "probe.json") }
    private static var addedKey: String { "shortcutAdded.\(shortcutName)" }
    /// Finished files are named "Unbubble - Notes - …", so the launch sweep of
    /// "Unbubble - " files takes any left behind.
    nonisolated static let filePrefix = "Unbubble - Notes - "

    var noteCount: Int { progress.kept }
    var hasExport: Bool { noteCount > 0 }
    var isBusy: Bool { phase == .opening || phase == .reading || phase == .paused }
    var folderCount: Int { progress.folders.count }
    var manyAccounts: Bool { NotesFolders.accounts(in: progress.folders.keys).count > 1 }

    init() {
        shortcutAdded = UserDefaults.standard.bool(forKey: Self.addedKey)
        if let data = try? Data(contentsOf: Self.progressURL),
           let saved = try? JSONDecoder().decode(NotesProgress.self, from: data) {
            progress = saved
            phase = saved.finished ? .finished : (saved.plan != nil ? .paused : .idle)
            if !saved.finished { preloadStored() }
        }
        receiver.start { request in await self.handle(request) }
        run.onExpired = { [weak self] in self?.runStopped() }
        #if DEBUG
        // UI tests and scripts on the Mac play the Shortcut (the Simulator shares the
        // Mac's loopback address).
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-ub-clear") {
            clear()
            UserDefaults.standard.removeObject(forKey: "ub.source")
        }
        if arguments.contains("-ub-notes-added") { shortcutAdded = true }
        if let index = arguments.firstIndex(of: "-ub-notes-token"), index + 1 < arguments.count {
            progress.token = arguments[index + 1]
            phase = .opening
            watch()
        }
        if arguments.contains("-ub-write-notes") { writeTestFiles() }
        #endif
    }

    // MARK: Starting

    func addShortcut() async {
        guard let link = Self.shortcutLink else {
            errorLine = "The Notes Shortcut isn't ready to add yet. Please try again after the next update."
            return
        }
        shortcutAdded = true
        await UIApplication.shared.open(link)
    }

    /// The first export needs the Shortcut, and only the reader can add it, so this
    /// opens Apple's add screen and carries on when they come back.
    func start() async {
        guard shortcutAdded else {
            startsOnReturn = Self.shortcutLink != nil
            await addShortcut()
            return
        }
        clear()
        progress.token = UUID().uuidString
        await launch()
    }

    func resume() async {
        await launch()
    }

    private func launch() async {
        guard !progress.token.isEmpty else { return }
        errorLine = nil
        phase = .opening
        receiver.restart()
        run.start(title: "Exporting notes")
        guard let link = Self.runLink(token: progress.token) else { return }
        guard UIApplication.shared.canOpenURL(link) else {
            errorLine = "Shortcuts isn't on this iPhone. Install it from the App Store, then try again."
            phase = .idle
            return
        }
        // iOS only opens another app for one that's on screen.
        if await UIApplication.shared.open(link) == false { phase = .paused }
        updateIdleTimer()
        watch()
    }

    private static func runLink(token: String) -> URL? {
        var link = URLComponents()
        link.scheme = "shortcuts"
        link.host = "run-shortcut"
        link.queryItems = [URLQueryItem(name: "name", value: shortcutName), URLQueryItem(name: "input", value: "text"),
                           URLQueryItem(name: "text", value: token)]
        return link.url
    }

    /// Stops reading and keeps what has arrived. A run still going is told so at its
    /// next request, by the token no longer matching.
    func finishNow() {
        progress.finished = true
        progress.token = ""
        phase = .finished
        run.finish()
        updateIdleTimer()
        try? stream?.synchronize()
        save()
    }

    func clear() {
        watcher?.cancel()
        run.finish()
        try? stream?.close()
        stream = nil
        for url in [Self.notesURL, Self.progressURL, Self.probeURL] {
            try? FileManager.default.removeItem(at: url)
        }
        let temporary = URL.temporaryDirectory
        for name in (try? FileManager.default.contentsOfDirectory(atPath: temporary.path)) ?? [] where name.hasPrefix(Self.filePrefix) {
            try? FileManager.default.removeItem(at: temporary.appending(path: name))
        }
        stored.removeAll()
        preload?.cancel()
        preload = nil
        probeTimes = nil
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

    private func endBackground() {
        if background != .invalid { UIApplication.shared.endBackgroundTask(background) }
        background = .invalid
    }

    private func runStopped() {
        guard phase == .reading || phase == .opening else { return }
        phase = .paused
        save()
    }

    /// A run iOS ended leaves nothing to restart it, so this screen does, once per
    /// stopping point.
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
                let place = self.progress.index * 1000 + self.progress.tries
                if UIApplication.shared.applicationState == .active, self.restartedAt != place {
                    self.restartedAt = place
                    await self.launch()
                }
            }
        }
    }

    // MARK: Requests from the Shortcut

    nonisolated private func handle(_ request: LocalReceiver.Request) async -> Data {
        await receive(request)
    }

    private func receive(_ request: LocalReceiver.Request) async -> Data {
        let path = request.path
        guard request.token == progress.token, !progress.token.isEmpty else {
            // Not this export: nothing is kept, and the run is walked to its end.
            return Self.json(path.hasSuffix("/finalize") ? Self.done : ["next": "finalize", "hop": 0])
        }
        lastDelivery = Date()
        let body = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any] ?? [:]
        switch path {
        case let path where path.hasSuffix("/begin"): return begin()
        case let path where path.hasSuffix("/probe"): return probe(body)
        case let path where path.hasSuffix("/batch"): return await batch(body, bytes: request.body.count)
        case let path where path.hasSuffix("/finalize"):
            finishNow()
            return Self.json(Self.done)
        default: return Self.json(["error": "Unknown request."])
        }
    }

    private static let done: [String: Any] = ["next": "", "returnUrl": "unbubble://notes"]

    private func begin() -> Data {
        phase = .reading
        updateIdleTimer()
        progress.runRead = 0
        progress.runPasses = 0
        progress.runBytes = 0
        guard var plan = progress.plan else {
            save()
            return Self.json(["next": "probe", "hop": 0])
        }
        progress.tries += 1
        if progress.tries > Run.tries, progress.index < plan.count {
            // This window has started several runs and finished none: too much for one
            // run, or a note iOS can't hand over. Read it in two; one that can't be
            // split is passed over and said so on the record.
            let window = plan[progress.index]
            if let halves = NotesPlan.split(window, times: loadProbe()) {
                plan.replaceSubrange(progress.index...progress.index, with: halves)
            } else {
                progress.skipped += window.count
                progress.index += 1
            }
            progress.plan = plan
            progress.tries = 1
        }
        save()
        return Self.json(next())
    }

    /// The first look: how many notes there are, and when each was made.
    private func probe(_ body: [String: Any]) -> Data {
        let count = Int("\(body["n"] ?? 0)") ?? 0
        let times = Self.list(body, "t").compactMap { Self.date($0.trimmingCharacters(in: .whitespaces))?.timeIntervalSince1970 }
        progress.total = count
        guard count > 0, !times.isEmpty else {
            finishNow()
            return Self.json(["next": "finalize", "hop": 0])
        }
        progress.plan = NotesPlan.windows(times: times)
        progress.index = 0
        progress.tries = 0
        probeTimes = times
        if let data = try? JSONEncoder().encode(times) {
            try? data.write(to: Self.probeURL, options: [.atomic, .completeFileProtectionUnlessOpen])
        }
        save()
        return Self.json(next())
    }

    private func batch(_ body: [String: Any], bytes: Int) async -> Data {
        await loadStored()
        // A newer request may have cleared or finished this export while the file loaded.
        guard !progress.token.isEmpty, var plan = progress.plan, progress.index < plan.count else {
            return Self.json(["next": "finalize", "hop": 0])
        }
        let n = Int("\(body["n"] ?? 0)") ?? 0
        progress.runRead += n
        progress.runPasses += 1
        progress.runBytes += bytes
        phase = .reading
        let columns = ["h", "b", "f", "a", "c", "m", "p"].map { Self.list(body, $0) }
        let aligned = n == 0 || columns.allSatisfy { $0.count == n }
        if !aligned, let halves = NotesPlan.split(plan[progress.index], times: loadProbe()) {
            // A column with more or fewer items than notes: read again in halves, down
            // to one note, which always lines up.
            plan.replaceSubrange(progress.index...progress.index, with: halves)
            progress.plan = plan
            save()
            return Self.json(next())
        }
        if aligned, n > 0 {
            keep(titles: columns[0], texts: columns[1], folders: columns[2], accounts: columns[3],
                 created: columns[4], modified: columns[5], pinned: columns[6])
        } else if !aligned {
            progress.unread += n
        }
        if n >= Run.ceiling { progress.capped += 1 }
        progress.index += 1
        progress.tries = 0
        let fraction = Double(progress.index) / Double(max(plan.count, 1))
        run.report(fraction: fraction, title: "Exporting notes", subtitle: "\(noteCount.formatted()) notes")
        save()
        return Self.json(next())
    }

    private func next() -> [String: Any] {
        guard let plan = progress.plan, progress.index < plan.count else { return ["next": "finalize", "hop": 0] }
        let window = plan[progress.index]
        let hop = progress.runRead >= Run.hopNotes || progress.runBytes >= Run.hopBytes || progress.runPasses >= Run.passes
        return ["next": "batch", "wf": Self.stamp(window.from, widen: -1), "wt": Self.stamp(window.to, widen: 1), "hop": hop ? 1 : 0]
    }

    private func keep(titles: [String], texts: [String], folders: [String], accounts: [String],
                      created: [String], modified: [String], pinned: [String]) {
        openStream()
        let encoder = JSONEncoder()
        var inWindow: [SHA256Digest: Int] = [:]
        for index in titles.indices {
            let stamp = created[index].trimmingCharacters(in: .whitespaces)
            guard let date = Self.date(stamp) else { progress.unread += 1; continue }
            let changed = modified[index].trimmingCharacters(in: .whitespaces)
            let note = ExportedNote(title: titles[index], text: texts[index], folder: folders[index], account: accounts[index],
                                   created: date.timeIntervalSince1970, createdStamp: stamp,
                                   modified: Self.date(changed)?.timeIntervalSince1970, modifiedStamp: changed,
                                   pinned: Self.truthy(pinned[index]))
            let key = Self.key(note)
            inWindow[key, default: 0] += 1
            guard inWindow[key, default: 0] > stored[key, default: 0] else { continue }
            guard var line = try? encoder.encode(note) else { continue }
            stored[key] = inWindow[key]
            line.append(0x0A)
            try? stream?.write(contentsOf: line)
            progress.folders[note.folderKey, default: 0] += 1
            progress.days[String(stamp.prefix(10)), default: 0] += 1
            progress.words += note.words
            progress.oldest = min(progress.oldest ?? note.created, note.created)
            progress.newest = max(progress.newest ?? note.created, note.created)
        }
    }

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
            var keys: [SHA256Digest: Int] = [:]
            let decoder = JSONDecoder()
            try? MessageFile.lines(in: url) { line in
                if let note = try? decoder.decode(ExportedNote.self, from: line) { keys[NotesEngine.key(note), default: 0] += 1 }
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
        if stored.isEmpty { stored = keys }
    }

    private func loadProbe() -> [TimeInterval] {
        if let probeTimes { return probeTimes }
        let times = (try? Data(contentsOf: Self.probeURL)).flatMap { try? JSONDecoder().decode([TimeInterval].self, from: $0) } ?? []
        probeTimes = times
        return times
    }

    // MARK: Files

    private func save() {
        if let data = try? JSONEncoder().encode(progress) {
            try? data.write(to: Self.progressURL, options: [.atomic, .completeFileProtectionUnlessOpen])
        }
    }

    func recordSource() -> NotesRecord.Source {
        try? stream?.synchronize()
        return NotesRecord.Source(notesURL: Self.notesURL, total: progress.total, unread: progress.unread, skipped: progress.skipped)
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
            try? Data("\(made.count)".utf8).write(to: target.appending(path: "done"))
        }
    }
    #endif

    // MARK: Helpers

    private static func list(_ body: [String: Any], _ key: String) -> [String] {
        String(describing: body[key] ?? "").components(separatedBy: "\u{241E}")
    }

    private static func truthy(_ value: String) -> Bool {
        ["yes", "true", "1"].contains(value.trimmingCharacters(in: .whitespaces).lowercased())
    }

    private static let isoFormatter = ISO8601DateFormatter()
    private static let isoFractional: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    static func date(_ value: String?) -> Date? {
        guard let value, !value.isEmpty else { return nil }
        return isoFormatter.date(from: value) ?? isoFractional.date(from: value)
    }

    /// Wall-clock text, which the Shortcut's Get Dates reads as local time. In the
    /// hour a clock goes back, that text names two moments; the window is widened by
    /// the hour on that side (`widen` -1 for its start, +1 for its end) so whichever
    /// one Shortcuts takes, no note falls outside it.
    static func stamp(_ ms: Double, widen: Double, zone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = zone
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let date = Date(timeIntervalSince1970: ms / 1000)
        let text = formatter.string(from: date)
        let twice = formatter.string(from: date.addingTimeInterval(3600)) == text || formatter.string(from: date.addingTimeInterval(-3600)) == text
        return twice ? formatter.string(from: date.addingTimeInterval(widen * 3600)) : text
    }

    private static func json(_ value: [String: Any]) -> Data {
        (try? JSONSerialization.data(withJSONObject: value)) ?? Data("{}".utf8)
    }
}
