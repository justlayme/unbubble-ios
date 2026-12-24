import XCTest
@testable import Unbubble

/// Many saved chats side by side, the move of the one that 1.3.2 and 1.4 kept, and reading on in a saved chat.
@MainActor
final class ChatLibraryTests: XCTestCase {
    private var root: URL!
    private var old: URL!
    private let files = FileManager.default
    private let added = "shortcutAdded.\(ExportEngine.shortcutName)"
    private let now = Date().timeIntervalSince1970.rounded(.down)

    override func setUp() async throws {
        // Not the folder for temporary files, which the engine empties when it starts.
        let place = URL.applicationSupportDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        (root, old) = (place.appending(path: "chats", directoryHint: .isDirectory), place.appending(path: "export", directoryHint: .isDirectory))
        UserDefaults.standard.set(true, forKey: added)
        ExportEngine.testToken = "plan"
    }

    override func tearDown() async throws {
        try? files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.deletingLastPathComponent().path)
        try? files.removeItem(at: root.deletingLastPathComponent())
        ExportEngine.testToken = nil
        UserDefaults.standard.removeObject(forKey: added)
    }

    private func library() -> ChatLibrary { ChatLibrary(root: root, old: old) }

    /// The app, started. A run for tests would begin at once if its token were set by then.
    private func start() -> ExportEngine {
        ExportEngine.testToken = nil
        defer { ExportEngine.testToken = "plan" }
        return ExportEngine(library: library())
    }

    /// What a version before 1.5 left behind, finished or half read.
    @discardableResult
    private func leaveOldExport(_ chat: String = "Alex Rivera", finished: Bool = true, version: String = "1.4") throws -> [String: Data] {
        try files.createDirectory(at: old.appending(path: "attachments"), withIntermediateDirectories: true)
        var lines = Data()
        for index in 0..<40 {
            lines += try JSONEncoder().encode(ExportedMessage(time: now - 9e5 + Double(index), stamp: "2026-12-0\(index % 9 + 1)T10:00:00-06:00", label: index % 2 == 0 ? chat : "Jo", text: "message \(index)", kind: "Message")) + Data([10])
        }
        try lines.write(to: old.appending(path: "messages.jsonl"))
        try Data("photo".utf8).write(to: old.appending(path: "attachments/a.jpg"))
        try (JSONEncoder().encode(SavedAttachment(time: now - 9e5, file: "a.jpg", bytes: 5)) + Data([10])).write(to: old.appending(path: "attachments.jsonl"))
        // Only fields 1.3.2 knew.
        let place: [String: Any] = ["chat": chat, "read": 40, "finished": finished, "labels": [chat.lowercased(): 20, "jo": 20], "days": ["2026-12-01": 40], "endMs": (now - 9e5) * 1000, "lowMs": (now - 9e5) * 1000,
                                    "topMs": now * 1000, "readAt": now - 8e5, "isWhole": finished, "oldest": now - 9e5, "newest": now - 9e5 + 39, "token": "x", "shown": [chat.lowercased(): chat, "jo": "Jo"]]
        try JSONSerialization.data(withJSONObject: place).write(to: old.appending(path: "progress.json"))
        if version == "1.4" { try Data(#"{"format":"csv","caseName":"A v. B"}"#.utf8).write(to: old.appending(path: "options.json")) }
        return try contents(old)
    }

    private func contents(_ folder: URL) throws -> [String: Data] {
        var found: [String: Data] = [:]
        for name in try files.subpathsOfDirectory(atPath: folder.path) { if let data = try? Data(contentsOf: folder.appending(path: name)) { found[name] = data } }
        return found
    }

    // MARK: The chat of 1.3.2 and 1.4

    func testTheOldExportMovesInWhole() async throws {
        for (finished, version) in [(true, "1.4"), (true, "1.3.2"), (false, "1.4"), (false, "1.3.2")] {
            let before = try leaveOldExport(finished: finished, version: version)
            let engine = start(), chat = try XCTUnwrap(engine.library.open)
            XCTAssertFalse(files.fileExists(atPath: old.path))
            XCTAssertEqual(engine.library.entries.count, 1)
            XCTAssertEqual([chat.title, "\(chat.summary.messages)", "\(chat.summary.files)"], ["Alex Rivera", "40", "1"])
            XCTAssertEqual(chat.summary.isFinished, finished)
            XCTAssertEqual(engine.messageCount, 40)
            XCTAssertEqual(engine.savedFiles, 1)
            if version == "1.4" { XCTAssertEqual(engine.options.caseName, "A v. B", "what was chosen for it is still chosen") }
            let after = try contents(engine.library.folder(chat.id))
            for name in ["messages.jsonl", "attachments.jsonl", "attachments/a.jpg"] { XCTAssertEqual(after[name], before[name], name) }
            let record = try await engine.record()
            XCTAssertEqual(record.messages.count, 40)
            XCTAssertEqual(record.attachments.values.flatMap { $0 }.map { try? Data(contentsOf: $0.url) }, [Data("photo".utf8)])
            // Started again, it is there again, once.
            XCTAssertEqual(start().messageCount, 40)
            XCTAssertEqual(library().entries.count, 1)
            try files.removeItem(at: root)
        }
    }

    /// iOS can stop the app between any two steps: the rename is one, and each thing written after
    /// it is made again from the chat itself.
    func testTheMoveCanStopAnywhere() throws {
        // Before the rename: the library is there, and empty.
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        let before = try leaveOldExport()
        XCTAssertEqual(library().entries.map(\.summary.messages), [40])
        let id = try XCTUnwrap(library().entries.first?.id), folder = root.appending(path: id)
        // Right after it, with nothing more written; with only a part; and with parts cut short.
        for step in 0..<5 {
            for name in ["library.json", "\(id)/about.json", "\(id)/summary.json"] { try? files.removeItem(at: root.appending(path: name)) }
            if step == 1 { try Data("{".utf8).write(to: root.appending(path: "library.json")) }
            if step == 2 { try Data("{\"ti".utf8).write(to: folder.appending(path: "about.json")) }
            if step == 3 { try Data().write(to: folder.appending(path: "summary.json")) }
            // Its old place, made again and empty.
            if step == 4 { try files.createDirectory(at: old, withIntermediateDirectories: true) }
            let found = library()
            XCTAssertEqual(found.entries.map(\.id), [id], "step \(step)")
            XCTAssertEqual(found.open?.summary.messages, 40, "step \(step): it is the chat on the screen")
        }
        let after = try contents(folder)
        for (name, data) in before { XCTAssertEqual(after[name], data, name) }
    }

    /// The chat is used where it is when it can't be moved, and moves the next time.
    func testAMoveThatFailsLeavesTheChatWhereItWas() async throws {
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        let before = try leaveOldExport(), above = root.deletingLastPathComponent().path
        try files.setAttributes([.posixPermissions: 0o555], ofItemAtPath: above)
        let engine = start()
        XCTAssertEqual(engine.id, ChatLibrary.oldID)
        XCTAssertEqual(engine.messageCount, 40)
        let record = try await engine.record()
        XCTAssertEqual(record.messages.count, 40)
        XCTAssertTrue(engine.rename("Al"))
        let after = try contents(old)
        for (name, data) in before where name != "progress.json" { XCTAssertEqual(after[name], data, name) }
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: above)
        let next = library()
        XCTAssertEqual(next.entries.map(\.title), ["Al"])
        XCTAssertNotEqual(next.entries.first?.id, ChatLibrary.oldID)
        XCTAssertFalse(files.fileExists(atPath: old.path))
    }

    /// Going back to 1.4 for a while and then on again: its chat joins the ones here.
    func testAnotherOldExportJoinsTheRest() throws {
        try leaveOldExport()
        _ = library()
        try leaveOldExport("Sam")
        let found = library()
        XCTAssertEqual(Set(found.entries.map(\.title)), ["Alex Rivera", "Sam"])
        XCTAssertEqual(found.open?.title, "Sam")
    }

    func testADamagedPlaceIsMadeAgainFromTheMessages() async throws {
        try leaveOldExport()
        let id = try XCTUnwrap(library().entries.first?.id), place = root.appending(path: "\(id)/progress.json")
        ExportLog(url: root.appending(path: "\(id)/log.jsonl")).add(.init(.began, note: "Alex Rivera, from 2026-01-01 on, as was asked for"))
        try Data("not a place".utf8).write(to: place)
        let engine = start()
        XCTAssertEqual(engine.phase, .finished)
        XCTAssertEqual([engine.progress.chat, "\(engine.messageCount)", "\(engine.progress.isCut)"], ["Alex Rivera", "40", "true"])
        let document = try await engine.document(ExportOptions())
        XCTAssertTrue(document.facts(fingerprint: "").contains { $0.label == "Read back to" }, "nothing says that more was looked for")
        // One that can't be opened at all is kept, and said to be shut.
        try files.setAttributes([.posixPermissions: 0], ofItemAtPath: place.path)
        try? files.removeItem(at: root.appending(path: "\(id)/summary.json"))
        let shut = library()
        XCTAssertEqual(shut.entries.map(\.isShut), [true])
        XCTAssertTrue(files.fileExists(atPath: root.appending(path: "\(id)/messages.jsonl").path))
        try files.setAttributes([.posixPermissions: 0o644], ofItemAtPath: place.path)
        shut.rescan()
        XCTAssertEqual(shut.entries.map(\.summary.messages), [40])
    }

    /// iOS can start the app while the phone is locked: nothing is written over what can't be read.
    func testAChatThatCannotBeReadYetIsLeftAlone() throws {
        try leaveOldExport()
        let id = try XCTUnwrap(library().entries.first?.id), place = root.appending(path: "\(id)/progress.json"), before = try Data(contentsOf: place)
        for name in ["messages.jsonl", "progress.json"] { try files.setAttributes([.posixPermissions: 0], ofItemAtPath: root.appending(path: "\(id)/\(name)").path) }
        try? files.removeItem(at: root.appending(path: "\(id)/summary.json"))
        let engine = start()
        XCTAssertEqual([engine.phase == .idle, engine.library.entries.first?.isShut], [true, true])
        engine.close()
        let again = start()
        for name in ["messages.jsonl", "progress.json"] { try files.setAttributes([.posixPermissions: 0o644], ofItemAtPath: root.appending(path: "\(id)/\(name)").path) }
        XCTAssertEqual(try Data(contentsOf: place), before)
        engine.sceneChanged(to: .active)
        again.library.rescan()
        XCTAssertTrue(again.open(id))
        XCTAssertEqual(again.messageCount, 40)
    }

    /// The one that was open comes back by itself once the phone is unlocked.
    func testAShutChatOpensWithThePhone() throws {
        try leaveOldExport()
        let id = try XCTUnwrap(library().entries.first?.id), names = ["messages.jsonl", "progress.json"].map { root.appending(path: "\(id)/\($0)").path }
        for name in names { try files.setAttributes([.posixPermissions: 0], ofItemAtPath: name) }
        try? files.removeItem(at: root.appending(path: "\(id)/summary.json"))
        let engine = start()
        XCTAssertEqual([engine.id, "\(engine.messageCount)"], [id, "0"])
        for name in names { try files.setAttributes([.posixPermissions: 0o644], ofItemAtPath: name) }
        engine.sceneChanged(to: .active)
        XCTAssertEqual([engine.phase == .finished, engine.messageCount == 40], [true, true])
    }

    // MARK: Many chats

    private func phone(_ chat: String, days: Int = 30) -> MadeUpPhone {
        let phone = MadeUpPhone()
        phone.chat = chat
        for day in 0..<days {
            phone.sent.append(.init(time: now - 3_600 - Double(day) * 86_400, sender: chat, text: "\(chat) \(day)", chat: chat))
            phone.sent.append(.init(time: now - 3_540 - Double(day) * 86_400, sender: "Jo Park", text: "yes \(day)", chat: chat))
        }
        return phone
    }

    private func texts(_ engine: ExportEngine) async throws -> [String] { try await engine.record().messages.map(\.text) }

    func testChatsAreKeptSideBySide() async throws {
        let engine = start()
        let alex = phone("Alex Rivera"), sam = phone("Sam", days: 12)
        await engine.start()
        try await alex.run(engine)
        let first = engine.id, alone = try await texts(engine)
        engine.options.caseName = "One"
        XCTAssertEqual(alone.count, 60)
        // A second one, stopped halfway.
        await engine.start()
        XCTAssertNotEqual(engine.id, first)
        XCTAssertEqual(engine.options.caseName, "")
        sam.stopsAt = 1
        let isDone = try await sam.run(engine)
        XCTAssertFalse(isDone)
        engine.pauseReading()
        let second = engine.id, half = engine.messageCount
        XCTAssertGreaterThan(half, 0)
        // Back to the first, as it was, and on with the second.
        XCTAssertTrue(engine.open(first))
        XCTAssertEqual(engine.phase, .finished)
        XCTAssertEqual(engine.options.caseName, "One")
        let again = try await texts(engine)
        XCTAssertEqual(again, alone)
        XCTAssertTrue(engine.open(second))
        XCTAssertEqual([engine.phase == .paused, engine.messageCount == half], [true, true])
        sam.stopsAt = nil
        await engine.resume()
        try await sam.run(engine)
        let read = try await texts(engine)
        XCTAssertEqual(read, sam.sent.sorted { $0.time < $1.time }.map(\.text))
        // And after a restart of the app.
        let later = start()
        XCTAssertEqual(later.id, second)
        XCTAssertEqual(Set(later.library.entries.map(\.summary.messages)), [60, 24])
        later.close()
        XCTAssertEqual(later.phase, .idle)
        XCTAssertFalse(later.isSaved)
        XCTAssertEqual(start().phase, .idle, "the first screen stays the first screen")
        XCTAssertEqual(library().entries.count, 2)
    }

    func testACopyIsItsOwnChat() async throws {
        try leaveOldExport()
        let engine = start(), first = engine.id
        engine.redact(.phrase("message 3", in: nil))
        let copy = try engine.duplicate(first)
        XCTAssertEqual(engine.library[copy]?.title, "Alex Rivera copy")
        let third = try engine.duplicate(copy)
        XCTAssertEqual(engine.library[third]?.title, "Alex Rivera copy 2")
        engine.delete(first)
        engine.library.finishDelete()
        XCTAssertTrue(engine.open(copy))
        let record = try await engine.whole()
        XCTAssertEqual(record.messages.count, 40)
        XCTAssertEqual(record.attachments.values.flatMap { $0 }.map { try? Data(contentsOf: $0.url) }, [Data("photo".utf8)], "its photo is its own")
        XCTAssertEqual(engine.marks.marks.redactions.count, 1)
        XCTAssertTrue(ExportLog.entries(engine.library.folder(copy).appending(path: "log.jsonl")).contains { $0.event == ExportLog.Event.duplicated.rawValue })
        // A copy that was cut short is never on the list.
        try files.createDirectory(at: root.appending(path: ".copy-\(UUID().uuidString)"), withIntermediateDirectories: true)
        XCTAssertEqual(library().entries.count, 2)
    }

    func testDeletingAndTakingItBack() async throws {
        try leaveOldExport()
        let engine = start(), first = engine.id, second = try engine.duplicate(first)
        engine.delete(first)
        XCTAssertEqual(engine.phase, .idle)
        XCTAssertEqual(engine.library.entries.map(\.id), [second])
        engine.undoDelete()
        XCTAssertEqual(engine.id, first)
        XCTAssertEqual(engine.messageCount, 40)
        // One that isn't on the screen comes back to the list, and not to the screen.
        engine.close()
        engine.delete(second)
        engine.undoDelete()
        XCTAssertEqual(engine.phase, .idle)
        XCTAssertEqual(engine.library.entries.count, 2)
        engine.delete(second)
        XCTAssertEqual(library().entries.map(\.id), [first], "gone for good once the app starts again")
        XCTAssertEqual(try files.contentsOfDirectory(atPath: root.path).filter { $0.hasPrefix(".deleted") }, [])
    }

    /// A read that comes to nothing never takes a saved chat with it.
    func testNothingPickedLeavesTheSavedChatsAlone() async throws {
        try leaveOldExport()
        let engine = start(), first = engine.id
        await engine.start()
        let nobody = MadeUpPhone()
        nobody.chat = ""
        try await nobody.run(engine)
        XCTAssertNotNil(engine.errorLine)
        // A group, whose messages are not kept.
        await engine.start()
        let group = MadeUpPhone()
        group.chat = "Friends"
        for index in 0..<90 { group.sent.append(.init(time: now - 3_600 - Double(index) * 60, sender: ["Al", "Bo", "Cy"][index % 3], text: "hi", chat: "Friends")) }
        try await group.run(engine)
        XCTAssertEqual(engine.errorLine, ExportEngine.groupMessage)
        XCTAssertEqual(engine.library.entries.map(\.id), [first])
        XCTAssertEqual(library().entries.map(\.summary.messages), [40])
    }

    func testFoldersOrderAndNames() async throws {
        try leaveOldExport()
        let engine = start(), first = engine.id, second = try engine.duplicate(first), library = engine.library
        let work = try XCTUnwrap(library.makeFolder(" Work  chats "))
        XCTAssertEqual(work.name, "Work chats")
        XCTAssertEqual(library.makeFolder("work chats"), work)
        library.edit(second) { ($0.folder, $0.isPinned) = (work, true) }
        XCTAssertEqual(library.list().map(\.id), [second, first])
        XCTAssertEqual(library.list(in: work).map(\.id), [second])
        library.rename(work, to: "Court")
        library.edit(first) { ($0.isArchived, $0.note) = (true, "a note") }
        XCTAssertEqual(library.list().map(\.id), [second])
        XCTAssertEqual(library.list(archived: true).map(\.about.note), ["a note"])
        library.order = .name
        // The list of folders is lost: the chats still know theirs.
        try files.removeItem(at: root.appending(path: "library.json"))
        let found = self.library()
        XCTAssertEqual(found.folders.map(\.name), ["Court"])
        found.remove(try XCTUnwrap(found.folders.first))
        XCTAssertEqual(found.entries.count, 2, "its chats stay")
        // Messages' own names stay as they were.
        XCTAssertTrue(engine.rename("Dad"))
        XCTAssertTrue(engine.name(.them, "Robert"))
        XCTAssertEqual(engine.title, "Dad")
        XCTAssertEqual(engine.progress.chat, "Alex Rivera")
        let plain = try await engine.document(ExportOptions())
        XCTAssertEqual([plain.record.chat, plain[0].sender], ["Alex Rivera", "Alex Rivera"])
        var options = ExportOptions()
        options.usesOwnNames = true
        let own = try await engine.document(options)
        XCTAssertEqual([own.record.chat, own[0].sender, own[0].phoneSender, own.chatInMessages ?? ""], ["Dad", "Robert", "Alex Rivera", "Alex Rivera"])
        XCTAssertTrue(own.facts(fingerprint: "").contains { $0.label == "Names" && $0.value.contains("\"Robert\" is \"Alex Rivera\"") })
        XCTAssertEqual(try Exporter.digest(own), try Exporter.digest(plain), "the spreadsheet keeps to Messages' names")
    }

    // MARK: Newer messages

    func testNewerMessagesJoinTheSameChat() async throws {
        let engine = start(), alex = phone("Alex Rivera", days: 60)
        await engine.start()
        try await alex.run(engine)
        let id = engine.id
        XCTAssertEqual(engine.messageCount, 120)
        // As if it had been read ten days ago.
        try rewind(engine, days: 10, alex)
        let old = start()
        XCTAssertEqual(old.messageCount, 100)
        let file = old.library.folder(id).appending(path: "messages.jsonl"), before = try Data(contentsOf: file)
        await old.readNewer()
        // One that came late, sent before the last read.
        alex.sent.append(.init(time: now - 10.5 * 86_400, sender: "Alex Rivera", text: "late", chat: "Alex Rivera"))
        try await alex.run(old)
        XCTAssertEqual(old.phase, .finished)
        XCTAssertEqual(old.id, id)
        XCTAssertEqual(old.messageCount, 121)
        XCTAssertGreaterThan(alex.windows.map(\.from).min() ?? 0, now - 13 * 86_400, "only what is new is asked for")
        let read = try await texts(old)
        XCTAssertEqual(read, alex.sent.sorted { $0.time < $1.time }.map(\.text))
        XCTAssertTrue(try Data(contentsOf: file).starts(with: before), "what was stored is as it was")
        XCTAssertEqual(old.readNote, "21 new messages were added to this chat.")
        XCTAssertTrue(old.progress.isWhole)
        XCTAssertFalse(old.progress.isCut)
        let facts = try await old.document(ExportOptions()).facts(fingerprint: "")
        XCTAssertTrue(facts.contains { $0.label == "First read on" })
        XCTAssertFalse(facts.contains { ["Skipped", "Read back to", "Not read"].contains($0.label) })
        // Nothing new.
        await old.readNewer()
        try await alex.run(old)
        XCTAssertEqual(old.messageCount, 121)
        XCTAssertTrue(old.readNote?.hasPrefix("Nothing newer") == true)
    }

    /// Stopped on the way, what lies between is said, and can be gone back for.
    func testAnUpdateThatIsStoppedSaysWhatIsMissing() async throws {
        let engine = start(), alex = phone("Alex Rivera", days: 200)
        await engine.start()
        try await alex.run(engine)
        try rewind(engine, days: 150, alex)
        let old = start(), had = old.messageCount
        XCTAssertEqual(had, 100)
        // Never answered: the chat is as it was.
        await old.readNewer()
        old.finishNow()
        XCTAssertEqual([old.messageCount, old.missedMessages], [had, 0])
        await old.readNewer()
        alex.stopsAt = 2
        let isDone = try await alex.run(old)
        XCTAssertFalse(isDone)
        // The app is closed in the middle, and the reader makes do with what is there.
        let later = start()
        XCTAssertEqual(later.phase, .paused)
        later.finishNow()
        XCTAssertGreaterThan(later.messageCount, had)
        XCTAssertEqual(later.missedMessages, 1)
        let facts = try await later.document(ExportOptions()).facts(fingerprint: "")
        XCTAssertTrue(facts.contains { $0.label == "Skipped" })
        alex.stopsAt = nil
        await later.trySkippedAgain()
        try await alex.run(later)
        XCTAssertEqual(later.missedMessages, 0)
        let read = try await texts(later)
        XCTAssertEqual(read, alex.sent.sorted { $0.time < $1.time }.map(\.text))
    }

    /// One set to be sent later is not said to have gone out until it has been seen sent.
    func testAScheduledMessageThatWasCancelledStaysUnsent() async throws {
        let engine = start(), alex = phone("Alex Rivera", days: 5)
        alex.sent.append(.init(time: now + 3_600, sender: "Jo Park", text: "goes out", kind: "Scheduled"))
        alex.sent.append(.init(time: now + 3_700, sender: "Jo Park", text: "is cancelled", kind: "Scheduled"))
        await engine.start()
        try await alex.run(engine)
        XCTAssertEqual([engine.messageCount, engine.progress.scheduled], [10, 2])
        // Read as if a day ago: both times have come since.
        try shift(engine, by: -86_400)
        alex.sent = alex.sent.compactMap { sent in
            guard sent.kind == "Scheduled" else { return sent }
            return sent.text == "goes out" ? .init(time: sent.time - 86_400, sender: sent.sender, text: sent.text) : nil
        }
        let old = start()
        XCTAssertEqual(old.progress.scheduled, 2)
        await old.readNewer()
        try await alex.run(old)
        XCTAssertEqual(old.progress.scheduled, 1)
        let record = try await old.record()
        XCTAssertTrue(record.messages.contains { $0.text == "goes out" })
        XCTAssertEqual(record.scheduled.map(\.message.text), ["is cancelled"])
        XCTAssertFalse(record.messages.contains { $0.text == "is cancelled" })
    }

    /// Takes the last days out of what is stored, as if nobody had sent them yet.
    private func rewind(_ engine: ExportEngine, days: Double, _ phone: MadeUpPhone) throws {
        let folder = engine.library.folder(engine.id), edge = now - days * 86_400
        try change(folder) { $0.time < edge ? $0 : nil }
        try changePlace(folder) { progress in
            (progress.readAt, progress.topMs, progress.newest) = (edge, (edge + 2 * 86_400) * 1000, edge)
            let kept = phone.sent.filter { $0.time < edge }
            progress.labels = Dictionary(kept.map { (Sides.normalized($0.sender), 1) }, uniquingKeysWith: +)
        }
    }

    private func shift(_ engine: ExportEngine, by seconds: TimeInterval) throws {
        let folder = engine.library.folder(engine.id), stamp = Exporter.fixed("yyyy-MM-dd'T'HH:mm:ssxxx")
        try change(folder) { message in
            guard message.type == .scheduled else { return message }
            let time = message.time + seconds
            return .init(time: time, stamp: stamp.string(from: Date(timeIntervalSince1970: time)), label: message.label, text: message.text, kind: message.kind)
        }
        try changePlace(folder) { $0.readAt = $0.readAt.map { $0 + seconds } }
    }

    private func change(_ folder: URL, _ keep: (ExportedMessage) -> ExportedMessage?) throws {
        let file = folder.appending(path: "messages.jsonl")
        var lines = Data()
        try MessageFile.forEach(in: file) { if let kept = keep($0) { lines += try JSONEncoder().encode(kept) + Data([10]) } }
        try lines.write(to: file)
    }

    private func changePlace(_ folder: URL, _ change: (inout ExportProgress) -> Void) throws {
        var store = ProgressStore(folder: folder), progress = try XCTUnwrap(store.load())
        change(&progress)
        store.save(progress)
    }

    // MARK: Storage

    func testStorageCountsEveryChat() throws {
        try leaveOldExport()
        let engine = start()
        _ = try engine.duplicate(engine.id)
        let use = StorageUse.measure(chats: StorageUse.folders(root: root, old: old), notes: old, exhibits: old, search: old)
        XCTAssertEqual(use.photos, 10)
        XCTAssertGreaterThan(use.messages, 2 * StorageUse.size(root.appending(path: "\(engine.id)/messages.jsonl")))
        XCTAssertEqual(StorageUse.Chat(engine.library.folder(engine.id)).photos, 5)
    }
}
