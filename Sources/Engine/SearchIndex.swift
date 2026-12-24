import Foundation
import SQLite3

/// Finds messages by their words, in one chat or all of them. The index is a file of its own on
/// this phone, made from the chats' messages and never the other way round: when it is
/// missing, damaged or from another version it is made again, and nothing is lost with it.
///
/// It holds each message's words and where the message is in its chat's file, and not the
/// message. SQLite and its text search come with iOS.
actor SearchIndex {
    struct Query: Equatable, Sendable {
        /// What was typed. Words are all looked for, the last letters of each may be missing, and
        /// words in quotes are looked for in that order.
        var text = ""
        /// Nil is every chat.
        var chats: [String]?
        var side: Sides.Side?
        /// From this moment, and before that one.
        var from: TimeInterval?
        var to: TimeInterval?
        /// Only messages that show a photo or file.
        var hasAttachment = false

        var isEmpty: Bool { text.allSatisfy(\.isWhitespace) && side == nil && from == nil && to == nil && !hasAttachment }
    }

    struct Hit: Identifiable, Equatable, Sendable {
        let id: Int64
        let chat: String
        let message: ExportedMessage
        let side: Sides.Side
        static func == (a: Hit, b: Hit) -> Bool { a.id == b.id && a.chat == b.chat }
    }

    struct Results: Sendable {
        var hits: [Hit] = []
        /// How many there are in all, and in each chat.
        var total = 0
        var perChat: [String: Int] = [:]
        /// Where the next page starts.
        var next: Place?
    }

    struct Place: Equatable, Sendable {
        let time: Double
        let row: Int64
    }

    /// A chat as the index is to have it.
    struct Source: Sendable {
        let id: String
        let messages: URL
        let sides: Sides
    }

    enum Failure: Error { case shut(Int32), damaged }

    private static let version = 1
    private let folder: URL
    private var database: OpaquePointer?

    nonisolated static let usualFolder = URL.applicationSupportDirectory.appending(path: "search", directoryHint: .isDirectory)
    nonisolated let url: URL

    init(folder: URL = SearchIndex.usualFolder) {
        self.folder = folder
        url = folder.appending(path: "index.sqlite")
    }

    deinit { sqlite3_close_v2(database) }

    // MARK: Opening

    private func open() throws -> OpaquePointer {
        if let database { return database }
        do { return try openOnce() } catch Failure.damaged {
            removeFiles()
            return try openOnce()
        }
    }

    private func openOnce() throws -> OpaquePointer {
        // What iOS lets a file do while the phone is locked goes by the folder it is made in.
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.completeUnlessOpen])
        var place = folder, values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? place.setResourceValues(values)
        var opened: OpaquePointer?
        let result = sqlite3_open_v2(url.path, &opened, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil)
        guard result == SQLITE_OK, let opened else {
            sqlite3_close_v2(opened)
            throw result == SQLITE_NOTADB || result == SQLITE_CORRUPT ? Failure.damaged : Failure.shut(result)
        }
        do {
            // A deleted chat's words are written over, not only let go of.
            for line in ["PRAGMA secure_delete = ON", "PRAGMA journal_mode = TRUNCATE", "PRAGMA synchronous = NORMAL", "PRAGMA cache_size = -8000"] { try run(opened, line) }
            let found = try number(opened, "PRAGMA user_version")
            if found != 0, found != Self.version { throw Failure.damaged }
            if found == 0 {
                try run(opened, """
                    BEGIN;
                    CREATE TABLE IF NOT EXISTS chats (n INTEGER PRIMARY KEY, id TEXT NOT NULL UNIQUE, bytes INTEGER NOT NULL);
                    CREATE TABLE IF NOT EXISTS labels (n INTEGER PRIMARY KEY, chat INTEGER NOT NULL, label TEXT NOT NULL, side INTEGER NOT NULL, UNIQUE (chat, label));
                    CREATE TABLE IF NOT EXISTS messages (n INTEGER PRIMARY KEY, chat INTEGER NOT NULL, label INTEGER NOT NULL, time REAL NOT NULL, photo INTEGER NOT NULL, at INTEGER NOT NULL, bytes INTEGER NOT NULL);
                    CREATE INDEX IF NOT EXISTS by_time ON messages (time, n);
                    CREATE INDEX IF NOT EXISTS by_chat ON messages (chat, time, n);
                    CREATE VIRTUAL TABLE IF NOT EXISTS words USING fts5 (text, content = '', contentless_delete = 1, tokenize = 'ascii');
                    INSERT INTO words (words, rank) VALUES ('secure-delete', 1);
                    PRAGMA user_version = \(Self.version);
                    COMMIT;
                    """)
            }
        } catch {
            sqlite3_close_v2(opened)
            if case Failure.shut(let code) = error, code == SQLITE_NOTADB || code == SQLITE_CORRUPT || code == SQLITE_ERROR { throw Failure.damaged }
            throw error
        }
        database = opened
        return opened
    }

    private func removeFiles() {
        sqlite3_close_v2(database)
        database = nil
        for name in ["index.sqlite", "index.sqlite-journal", "index.sqlite-wal", "index.sqlite-shm"] { try? FileManager.default.removeItem(at: folder.appending(path: name)) }
    }

    /// Lets go of the file, and deletes it: it is made again when it is next needed.
    func reset(keepingFile: Bool = false) {
        guard keepingFile else { return removeFiles() }
        sqlite3_close_v2(database)
        database = nil
    }

    /// Runs `work`, and once more on a new index when the file turns out to be damaged.
    private func mended<T>(_ work: (OpaquePointer) throws -> T) throws -> T {
        do { return try work(open()) } catch Failure.shut(let code) where code == SQLITE_CORRUPT || code == SQLITE_NOTADB {
            removeFiles()
            throw Failure.damaged
        }
    }

    // MARK: Keeping it up to date

    /// Brings the index up to the chats as they are: what was added to each is read in, and
    /// chats that are gone are taken out, but for those named in `keeping`. Cheap when there is nothing to do. Answers searches in between.
    func update(_ sources: [Source], keeping: Set<String> = []) async throws {
        do { try await bringUp(sources, keeping) } catch Failure.damaged { try await bringUp(sources, keeping) }
    }

    private func bringUp(_ sources: [Source], _ keeping: Set<String>) async throws {
        let ids = keeping.union(sources.map(\.id))
        for id in try mended(known) where !ids.contains(id) { try remove(id) }
        for source in sources {
            while try mended({ try readOn($0, source) }) {
                try Task.checkCancellation()
                // Somebody may be waiting with a search.
                await Task.yield()
            }
        }
    }

    private func known(_ database: OpaquePointer) throws -> [String] {
        var ids: [String] = []
        try each(database, "SELECT id FROM chats", []) { ids.append(text($0, 0)) }
        return ids
    }

    func remove(_ id: String) throws {
        try mended { database in
            try transaction(database) {
                try run(database, "DELETE FROM words WHERE rowid IN (SELECT n FROM messages WHERE chat = (SELECT n FROM chats WHERE id = ?))", [.text(id)])
                try run(database, "DELETE FROM messages WHERE chat = (SELECT n FROM chats WHERE id = ?)", [.text(id)])
                try run(database, "DELETE FROM labels WHERE chat = (SELECT n FROM chats WHERE id = ?)", [.text(id)])
                try run(database, "DELETE FROM chats WHERE id = ?", [.text(id)])
            }
        }
    }

    /// How much of a chat's file is read in at a time.
    private static let piece = 2 << 20

    /// Reads one more piece of a chat's file in. False once there is no more.
    private func readOn(_ database: OpaquePointer, _ source: Source) throws -> Bool {
        let size = StorageUse.size(source.messages)
        var chat: Int64?, done = 0
        try each(database, "SELECT n, bytes FROM chats WHERE id = ?", [.text(source.id)]) { (chat, done) = (sqlite3_column_int64($0, 0), Int(sqlite3_column_int64($0, 1))) }
        if done > size {
            // Another file than the one that was read in.
            try remove(source.id)
            return size > 0
        }
        try settle(database, source, chat)
        guard done < size else { return false }
        let handle = try FileHandle(forReadingFrom: source.messages)
        defer { try? handle.close() }
        try handle.seek(toOffset: UInt64(done))
        var data = try handle.read(upToCount: Self.piece) ?? Data()
        // Whole lines only. The last one may still be being written.
        while data.lastIndex(of: 0x0A) == nil {
            guard let more = try handle.read(upToCount: Self.piece), !more.isEmpty else { return false }
            data.append(more)
        }
        guard let last = data.lastIndex(of: 0x0A) else { return false }
        try transaction(database) {
            if chat == nil {
                try run(database, "INSERT INTO chats (id, bytes) VALUES (?, 0)", [.text(source.id)])
                chat = sqlite3_last_insert_rowid(database)
            }
            let number = chat!
            var labels: [String: Int64] = [:]
            try each(database, "SELECT label, n FROM labels WHERE chat = ?", [.number(number)]) { labels[text($0, 0)] = sqlite3_column_int64($0, 1) }
            let message = try prepare(database, "INSERT INTO messages (chat, label, time, photo, at, bytes) VALUES (?, ?, ?, ?, ?, ?)")
            defer { sqlite3_finalize(message) }
            let words = try prepare(database, "INSERT INTO words (rowid, text) VALUES (?, ?)")
            defer { sqlite3_finalize(words) }
            let decoder = JSONDecoder()
            var start = data.startIndex
            while start <= last, let end = data[start...].firstIndex(of: 0x0A) {
                defer { start = data.index(after: end) }
                try autoreleasepool {
                    guard end > start, let found = try? decoder.decode(ExportedMessage.self, from: data[start..<end]) else { return }
                    let label = Sides.normalized(found.label)
                    if labels[label] == nil {
                        try run(database, "INSERT INTO labels (chat, label, side) VALUES (?, ?, ?)", [.number(number), .text(label), .number(Self.code(source.sides.side(of: label)))])
                        labels[label] = sqlite3_last_insert_rowid(database)
                    }
                    try step(database, message, [.number(number), .number(labels[label]!), .real(found.time), .number(found.showsAttachment ? 1 : 0),
                                                 .number(Int64(done + data.distance(from: data.startIndex, to: start))), .number(Int64(data.distance(from: start, to: end)))])
                    let row = sqlite3_last_insert_rowid(database), split = TextFold.words(found.text)
                    if !split.isEmpty { try step(database, words, [.number(row), .text(split.joined(separator: " "))]) }
                }
            }
            try run(database, "UPDATE chats SET bytes = ? WHERE n = ?", [.number(Int64(done + data.distance(from: data.startIndex, to: last) + 1)), .number(number)])
        }
        return done + data.count < size
    }

    /// Who sent what can change after a chat was read: the reader says which name is theirs.
    private func settle(_ database: OpaquePointer, _ source: Source, _ chat: Int64?) throws {
        guard let chat else { return }
        var changed: [(Int64, Int64)] = []
        try each(database, "SELECT n, label, side FROM labels WHERE chat = ?", [.number(chat)]) {
            let side = Self.code(source.sides.side(of: text($0, 1)))
            if side != sqlite3_column_int64($0, 2) { changed.append((sqlite3_column_int64($0, 0), side)) }
        }
        for (label, side) in changed { try run(database, "UPDATE labels SET side = ? WHERE n = ?", [.number(side), .number(label)]) }
    }

    private static func code(_ side: Sides.Side) -> Int64 { side == .me ? 1 : side == .them ? 2 : 0 }

    // MARK: Searching

    /// The newest first, a page at a time. `files` says where each chat's messages are.
    func search(_ query: Query, files: [String: URL], limit: Int = 50, after place: Place? = nil) throws -> Results {
        do { return try mended { try find($0, query, files, limit, place) } } catch Failure.damaged { return Results() }
    }

    private func find(_ database: OpaquePointer, _ query: Query, _ files: [String: URL], _ limit: Int, _ place: Place?) throws -> Results {
        let match = Self.match(query.text)
        // Only signs, which no index holds: nothing is found, rather than everything.
        if match.isEmpty, query.text.contains(where: { !$0.isWhitespace }) { return Results() }
        var joins = " JOIN chats c ON c.n = m.chat", wheres: [String] = [], values: [Value] = []
        if !match.isEmpty {
            joins += " JOIN words w ON w.rowid = m.n"
            wheres.append("words MATCH ?")
            values.append(.text(match))
        }
        if let chats = query.chats {
            wheres.append("c.id IN (\(chats.map { _ in "?" }.joined(separator: ",")))")
            values += chats.map(Value.text)
        }
        if let side = query.side {
            wheres.append("m.label IN (SELECT n FROM labels WHERE side = ?)")
            values.append(.number(Self.code(side)))
        }
        if let from = query.from { wheres.append("m.time >= ?"); values.append(.real(from)) }
        if let to = query.to { wheres.append("m.time < ?"); values.append(.real(to)) }
        if query.hasAttachment { wheres.append("m.photo = 1") }

        var results = Results()
        let all = wheres.isEmpty ? "" : " WHERE " + wheres.joined(separator: " AND ")
        if place == nil {
            try each(database, "SELECT c.id, COUNT(*) FROM messages m\(joins)\(all) GROUP BY m.chat", values) {
                results.perChat[text($0, 0)] = Int(sqlite3_column_int64($0, 1))
            }
            results.total = results.perChat.values.reduce(0, +)
            guard results.total > 0 else { return results }
        }
        if let place {
            wheres.append("(m.time < ? OR (m.time = ? AND m.n < ?))")
            values += [.real(place.time), .real(place.time), .number(place.row)]
        }
        var rows: [(row: Int64, chat: String, time: Double, side: Int64, at: Int64, bytes: Int64)] = []
        try each(database, "SELECT m.n, c.id, m.time, (SELECT side FROM labels WHERE n = m.label), m.at, m.bytes FROM messages m\(joins)"
                 + (wheres.isEmpty ? "" : " WHERE " + wheres.joined(separator: " AND ")) + " ORDER BY m.time DESC, m.n DESC LIMIT ?", values + [.number(Int64(limit))]) {
            rows.append((sqlite3_column_int64($0, 0), text($0, 1), sqlite3_column_double($0, 2), sqlite3_column_int64($0, 3), sqlite3_column_int64($0, 4), sqlite3_column_int64($0, 5)))
        }
        var handles: [String: FileHandle] = [:]
        defer { for handle in handles.values { try? handle.close() } }
        let decoder = JSONDecoder()
        for row in rows {
            if handles[row.chat] == nil { handles[row.chat] = files[row.chat].flatMap { try? FileHandle(forReadingFrom: $0) } }
            guard let handle = handles[row.chat], (try? handle.seek(toOffset: UInt64(row.at))) != nil, let line = try? handle.read(upToCount: Int(row.bytes)),
                  let message = try? decoder.decode(ExportedMessage.self, from: line) else { continue }
            results.hits.append(Hit(id: row.row, chat: row.chat, message: message, side: row.side == 1 ? .me : row.side == 2 ? .them : .unknown))
        }
        if rows.count == limit, let last = rows.last { results.next = Place(time: last.time, row: last.row) }
        return results
    }

    /// What was typed, as SQLite's text search takes it. Only words get in, each in quotes, so
    /// nothing that is typed can mean anything else to it.
    static func match(_ text: String) -> String {
        terms(text).map { term in "\"" + term.words.joined(separator: " ") + "\"" + (term.isWhole ? "" : " *") }.joined(separator: " ")
    }

    struct Term: Equatable, Sendable {
        let words: [String]
        /// In quotes: the last word is the whole word.
        let isWhole: Bool
    }

    static func terms(_ text: String) -> [Term] {
        var terms: [Term] = [], isQuoted = false
        let marks: Set<Character> = ["\"", "“", "”", "„", "«", "»"]
        for part in text.split(omittingEmptySubsequences: false, whereSeparator: marks.contains) {
            if isQuoted { terms.append(Term(words: TextFold.words(String(part)), isWhole: true)) }
            else { terms += part.split(whereSeparator: \.isWhitespace).map { Term(words: TextFold.words(String($0)), isWhole: false) } }
            isQuoted.toggle()
        }
        return terms.filter { !$0.words.isEmpty }
    }

    /// Where what was looked for is in a message, to show it.
    static func ranges(of text: String, in message: String) -> [Range<String.Index>] {
        let marks = CharacterSet(charactersIn: "\"“”„«»")
        let isQuoted = text.unicodeScalars.contains(where: marks.contains)
        let parts = isQuoted ? text.components(separatedBy: marks) : text.split(whereSeparator: \.isWhitespace).map(String.init)
        let mapped = TextFold.Mapped(message)
        return TextFold.merged(parts.map { TextFold.Phrase($0.trimmingCharacters(in: .whitespacesAndNewlines)) }.filter { !$0.units.isEmpty }.flatMap { TextFold.ranges(of: $0, in: mapped) })
    }

    /// A message as a line on a list of results: the words around the first place, and which of
    /// them were looked for.
    static func snippet(_ message: String, for text: String, length: Int = 180) -> [(text: String, isFound: Bool)] {
        let found = ranges(of: text, in: message)
        var start = message.startIndex
        if let first = found.first, message.distance(from: start, to: first.lowerBound) > length / 2 { start = message.index(first.lowerBound, offsetBy: -length / 4) }
        let end = message.index(start, offsetBy: length, limitedBy: message.endIndex) ?? message.endIndex
        var parts: [(text: String, isFound: Bool)] = start > message.startIndex ? [("…", false)] : [], at = start
        for range in found where range.lowerBound >= at && range.upperBound <= end {
            if range.lowerBound > at { parts.append((String(message[at..<range.lowerBound]), false)) }
            parts.append((String(message[range]), true))
            at = range.upperBound
        }
        if at < end { parts.append((String(message[at..<end]), false)) }
        if end < message.endIndex { parts.append(("…", false)) }
        return parts
    }

    // MARK: SQLite

    private enum Value { case text(String), number(Int64), real(Double) }

    private func text(_ row: OpaquePointer, _ column: Int32) -> String { sqlite3_column_text(row, column).map { String(cString: $0) } ?? "" }

    private func check(_ database: OpaquePointer, _ code: Int32) throws {
        guard code == SQLITE_OK || code == SQLITE_ROW || code == SQLITE_DONE else { throw Failure.shut(code & 0xFF) }
    }

    private func prepare(_ database: OpaquePointer, _ sql: String) throws -> OpaquePointer {
        var statement: OpaquePointer?
        try check(database, sqlite3_prepare_v2(database, sql, -1, &statement, nil))
        guard let statement else { throw Failure.shut(SQLITE_ERROR) }
        return statement
    }

    private func bind(_ statement: OpaquePointer, _ values: [Value]) {
        for (index, value) in values.enumerated() {
            let at = Int32(index + 1)
            switch value {
            case .text(let text): sqlite3_bind_text(statement, at, text, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            case .number(let number): sqlite3_bind_int64(statement, at, number)
            case .real(let real): sqlite3_bind_double(statement, at, real)
            }
        }
    }

    private func step(_ database: OpaquePointer, _ statement: OpaquePointer, _ values: [Value]) throws {
        sqlite3_reset(statement)
        bind(statement, values)
        try check(database, sqlite3_step(statement))
    }

    private func each(_ database: OpaquePointer, _ sql: String, _ values: [Value], _ row: (OpaquePointer) -> Void) throws {
        let statement = try prepare(database, sql)
        defer { sqlite3_finalize(statement) }
        bind(statement, values)
        while true {
            let code = sqlite3_step(statement)
            try check(database, code)
            guard code == SQLITE_ROW else { return }
            row(statement)
        }
    }

    private func run(_ database: OpaquePointer, _ sql: String) throws { try check(database, sqlite3_exec(database, sql, nil, nil, nil)) }
    private func run(_ database: OpaquePointer, _ sql: String, _ values: [Value]) throws { try each(database, sql, values) { _ in } }

    private func number(_ database: OpaquePointer, _ sql: String) throws -> Int {
        var found = 0
        try each(database, sql, []) { found = Int(sqlite3_column_int64($0, 0)) }
        return found
    }

    private func transaction(_ database: OpaquePointer, _ work: () throws -> Void) throws {
        try run(database, "BEGIN IMMEDIATE")
        do {
            try work()
            try run(database, "COMMIT")
        } catch {
            sqlite3_exec(database, "ROLLBACK", nil, nil, nil)
            throw error
        }
    }
}
