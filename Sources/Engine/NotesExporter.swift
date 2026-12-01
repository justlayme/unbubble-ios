import Foundation
import UIKit
import CryptoKit

/// Turns a finished notes export into a file. Runs on the phone; nothing is uploaded.
enum NotesExporter {
    static let noText = "[No text]"

    static func base(_ record: NotesRecord) -> String {
        let day = Exporter.fixed("yyyy-MM-dd")
        guard let first = record.firstCreated, let last = record.lastCreated else {
            return NotesEngine.filePrefix + day.string(from: Date())
        }
        return NotesEngine.filePrefix + "\(day.string(from: Date(timeIntervalSince1970: first))) to \(day.string(from: Date(timeIntervalSince1970: last)))"
    }

    // MARK: CSV

    /// One row per note, in folder order.
    static func csv(_ record: NotesRecord) throws -> URL {
        let url = Exporter.destination(base(record), "csv")
        FileManager.default.createFile(atPath: url.path, contents: Data([0xEF, 0xBB, 0xBF]), attributes: [.protectionKey: FileProtectionType.completeUnlessOpen])
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        _ = try handle.seekToEnd()
        // Columns for what the Shortcut reads. Notes doesn't hand Shortcuts a note's
        // account or whether it is pinned, so there are no columns for those.
        try handle.write(contentsOf: Data("Title,Folder,Created,Modified,Attachments,Words,Text\r\n".utf8))
        var chunk = ""
        for note in record.notes {
            let text = note.shownText.trimmingCharacters(in: .whitespacesAndNewlines)
            let row = [note.shownTitle, NotesFolders.parts(note.folderKey).folder, note.createdStamp, note.modifiedStamp,
                       String(note.attachmentCount), String(note.words), text.isEmpty ? noText : text]
            chunk += row.map(Exporter.cell).joined(separator: ",") + "\r\n"
            if chunk.utf8.count > 1 << 18 { try handle.write(contentsOf: Data(chunk.utf8)); chunk = "" }
        }
        try handle.write(contentsOf: Data(chunk.utf8))
        return url
    }

    // MARK: Markdown

    /// A name a file can have on iPhone, Mac and Windows.
    static func safeName(_ name: String, fallback: String, limit: Int = 100) -> String {
        let cleaned = name.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>").union(.controlCharacters).union(.newlines))
            .joined(separator: " ")
            .split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: " .").union(.whitespaces))
        let short = String(cleaned.prefix(limit)).trimmingCharacters(in: CharacterSet(charactersIn: " .").union(.whitespaces))
        return short.isEmpty ? fallback : short
    }

    /// Text YAML reads back exactly: double-quoted, on one line.
    static func yaml(_ value: String) -> String {
        let flat = value.replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\n", with: " ")
        return "\"" + flat.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    /// A note as a Markdown file: its details at the top (front matter, which Obsidian,
    /// Bear and most Markdown apps read), its title as a heading, then its text.
    static func markdownText(_ note: ExportedNote, folder: String) -> String {
        var lines = ["---", "title: \(yaml(note.shownTitle))", "folder: \(yaml(folder))"]
        if !note.account.isEmpty { lines.append("account: \(yaml(note.account))") }
        lines.append("created: \(note.createdStamp)")
        if !note.modifiedStamp.isEmpty { lines.append("modified: \(note.modifiedStamp)") }
        if note.pinned { lines.append("pinned: true") }
        // Photos, drawings and files stay in Notes; this says how many the note has.
        if note.attachmentCount > 0 { lines.append("attachments: \(note.attachmentCount)") }
        lines += ["---", "", "# \(note.shownTitle)"]
        let body = note.body
        if !body.isEmpty { lines += ["", body] }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Where each note goes in the zip: a folder per Notes folder (inside one per
    /// account when there are several), one file per note. Names that would clash,
    /// even only in capitals, are numbered.
    static func markdownPaths(_ record: NotesRecord) -> [String] {
        var taken: [String: Set<String>] = [:]
        return record.notes.map { note in
            let (account, folder) = NotesFolders.parts(note.folderKey)
            var directory = safeName(folder, fallback: NotesFolders.defaultName)
            if record.manyAccounts { directory = safeName(account, fallback: "Notes account") + "/" + directory }
            let stem = safeName(note.shownTitle, fallback: "Untitled")
            var name = stem + ".md"
            var number = 2
            while taken[directory.lowercased(), default: []].contains(name.lowercased()) {
                name = "\(stem) \(number).md"
                number += 1
            }
            taken[directory.lowercased(), default: []].insert(name.lowercased())
            return directory + "/" + name
        }
    }

    /// A .zip of Markdown files in their folders, each dated as its note was made and
    /// last changed.
    static func markdown(_ record: NotesRecord) throws -> URL {
        let name = base(record)
        let fileManager = FileManager.default
        let work = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? fileManager.removeItem(at: work) }
        let root = work.appending(path: name, directoryHint: .isDirectory)
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        let paths = markdownPaths(record)
        for (note, path) in zip(record.notes, paths) {
            try autoreleasepool {
                let target = root.appending(path: path)
                try fileManager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data(markdownText(note, folder: record.folderName(of: note)).utf8).write(to: target)
                var dates: [FileAttributeKey: Any] = [.creationDate: Date(timeIntervalSince1970: note.created)]
                dates[.modificationDate] = Date(timeIntervalSince1970: note.modified ?? note.created)
                try? fileManager.setAttributes(dates, ofItemAtPath: target.path)
            }
        }
        let url = Exporter.destination(name, "zip")
        try? fileManager.removeItem(at: url)
        var failure: NSError?
        var moved: Error?
        NSFileCoordinator().coordinate(readingItemAt: root, options: [.forUploading], error: &failure) { zipped in
            do { try fileManager.copyItem(at: zipped, to: url) } catch { moved = error }
        }
        if let error = failure ?? moved { throw error }
        Exporter.protect(url)
        return url
    }

    // MARK: PDF

    private static let titleFont = UIFont.systemFont(ofSize: 14, weight: .bold)
    private static let folderFont = UIFont.systemFont(ofSize: 11, weight: .bold)

    /// One line of the layout. Only kinds, positions and heights are kept for the
    /// whole export; each note's words are laid out again when its page is drawn.
    private struct Row {
        enum Kind: UInt8 { case folder, heading, piece, gap }
        let kind: Kind
        let note: Int32
        let piece: Int32
        let height: Float
        /// A folder's name and a note's title never end a page.
        var keepsWithNext: Bool { kind == .folder || kind == .heading }
    }

    static func pdf(_ record: NotesRecord, progress: @escaping @Sendable (Double) -> Void) throws -> URL {
        let page = Exporter.page, margin = Exporter.margin
        let url = Exporter.destination(base(record), "pdf")
        let width = page.width - margin * 2
        var reported = -1.0
        func report(_ value: Double) {
            guard value - reported >= 0.005 else { return }
            reported = value
            progress(value)
        }
        let long = DateFormatter(); long.dateStyle = .medium; long.timeStyle = .short
        let bodyAttributes: [NSAttributedString.Key: Any] = [.font: Exporter.bodyFont, .foregroundColor: UIColor.black]

        func height(_ text: String, _ font: UIFont = Exporter.bodyFont) -> CGFloat {
            guard !text.isEmpty else { return 0 }
            let box = (text as NSString).boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude),
                                                      options: [.usesLineFragmentOrigin], attributes: [.font: font], context: nil)
            return ceil(box.height)
        }

        // A note longer than a page goes on in page-sized pieces. Measured a paragraph
        // at a time, so a very long note costs about one pass over its text; only a
        // single paragraph longer than a page is cut by halving.
        let pieceHeight = page.height - margin * 2 - 16 - 40
        func pieces(_ text: String) -> [String] {
            guard !text.isEmpty else { return [noText] }
            var out: [String] = []
            var current: [Substring] = []
            var used: CGFloat = 0
            func flush() {
                if !current.isEmpty { out.append(current.joined(separator: "\n")) }
                current = []
                used = 0
            }
            for paragraph in text.split(separator: "\n", omittingEmptySubsequences: false) {
                let tall = height(paragraph.isEmpty ? " " : String(paragraph))
                if tall > pieceHeight {
                    flush()
                    var rest = paragraph
                    while height(String(rest)) > pieceHeight {
                        var low = 1, high = rest.count
                        while low < high {
                            let middle = (low + high + 1) / 2
                            if height(String(rest.prefix(middle))) <= pieceHeight { low = middle } else { high = middle - 1 }
                        }
                        var cut = rest.index(rest.startIndex, offsetBy: low)
                        if let space = rest[..<cut].lastIndex(where: \.isWhitespace), rest.distance(from: rest.startIndex, to: space) > low / 2 {
                            cut = rest.index(after: space)
                        }
                        out.append(String(rest[..<cut]))
                        rest = rest[cut...]
                    }
                    current = [rest]
                    used = height(rest.isEmpty ? " " : String(rest))
                    continue
                }
                if used + tall > pieceHeight { flush() }
                current.append(paragraph)
                used += tall
            }
            flush()
            return out
        }

        func meta(_ note: ExportedNote) -> String {
            var parts = [record.folderName(of: note), "Made \(long.string(from: Date(timeIntervalSince1970: note.created)))"]
            if let modified = note.modified, abs(modified - note.created) >= 60 {
                parts.append("Changed \(long.string(from: Date(timeIntervalSince1970: modified)))")
            }
            if note.pinned { parts.append("Pinned") }
            let attachments = note.attachmentCount
            if attachments > 0 { parts.append(attachments == 1 ? "1 attachment, kept in Notes" : "\(attachments) attachments, kept in Notes") }
            return parts.joined(separator: " · ")
        }
        func headingHeight(_ note: ExportedNote) -> CGFloat {
            height(note.shownTitle, titleFont) + 3 + height(meta(note), Exporter.metaFont) + 8
        }

        var rows: [Row] = []
        rows.reserveCapacity(record.notes.count * 3)
        var lastFolder = ""
        for (index, note) in record.notes.enumerated() {
            autoreleasepool {
                let folder = record.folderName(of: note)
                if folder != lastFolder {
                    rows.append(Row(kind: .folder, note: Int32(index), piece: 0, height: Float(height(folder.uppercased(), folderFont) + 14)))
                    lastFolder = folder
                }
                rows.append(Row(kind: .heading, note: Int32(index), piece: 0, height: Float(headingHeight(note))))
                for (part, piece) in pieces(note.body).enumerated() {
                    rows.append(Row(kind: .piece, note: Int32(index), piece: Int32(part), height: Float(height(piece) + 2)))
                }
                rows.append(Row(kind: .gap, note: Int32(index), piece: 0, height: 22))
            }
            if index % 50 == 0 { report(0.5 * Double(index) / Double(max(record.notes.count, 1))) }
        }

        // The first pass settles the page breaks, so every page can say "of N". A
        // folder's name and a note's title move to the next page with what follows them.
        let bottom = page.height - margin - 16
        var breaks: [Int] = [0]
        var y = margin
        for (index, row) in rows.enumerated() {
            let needed = min(CGFloat(row.height), bottom - margin)
            var together = needed
            if row.keepsWithNext, index + 1 < rows.count {
                together += min(CGFloat(rows[index + 1].height), 60)
                if rows[index + 1].keepsWithNext, index + 2 < rows.count { together += min(CGFloat(rows[index + 2].height), 60) }
            }
            if row.kind == .gap, y + needed > bottom {
                // A gap at the foot of a page is simply dropped there.
                y = bottom
                continue
            }
            if y > margin, y + together > bottom { breaks.append(index); y = margin }
            y += needed
        }
        let total = breaks.count + 1
        let fingerprint = digest(record)

        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [kCGPDFContextTitle as String: "Notes", kCGPDFContextCreator as String: "Unbubble"]
        let renderer = UIGraphicsPDFRenderer(bounds: page, format: format)
        var cached: (note: Int, pieces: [String]) = (-1, [])
        func piece(_ note: Int, _ part: Int) -> String {
            if cached.note != note { cached = (note, pieces(record.notes[note].body)) }
            return part < cached.pieces.count ? cached.pieces[part] : ""
        }
        try renderer.writePDF(to: url) { context in
            context.beginPage()
            cover(record, pages: total, fingerprint: fingerprint)
            footer(number: 1, of: total)
            for (pageIndex, start) in breaks.enumerated() {
                autoreleasepool {
                    context.beginPage()
                    let end = pageIndex + 1 < breaks.count ? breaks[pageIndex + 1] : rows.count
                    var y = margin
                    for row in rows[start..<end] {
                        let index = Int(row.note)
                        let note = record.notes[index]
                        let rowHeight = min(CGFloat(row.height), bottom - margin)
                        switch row.kind {
                        case .folder:
                            let name = record.folderName(of: note).uppercased() as NSString
                            name.draw(with: CGRect(x: margin, y: y + 4, width: width, height: rowHeight), options: [.usesLineFragmentOrigin],
                                      attributes: [.font: folderFont, .foregroundColor: UIColor.darkGray, .kern: 1.2], context: nil)
                            UIColor(white: 0, alpha: 0.25).setFill()
                            UIRectFill(CGRect(x: margin, y: y + rowHeight - 5, width: width, height: 0.75))
                        case .heading:
                            let titleHeight = height(note.shownTitle, titleFont)
                            (note.shownTitle as NSString).draw(with: CGRect(x: margin, y: y, width: width, height: titleHeight), options: [.usesLineFragmentOrigin],
                                                               attributes: [.font: titleFont, .foregroundColor: UIColor.black], context: nil)
                            let info = meta(note)
                            (info as NSString).draw(with: CGRect(x: margin, y: y + titleHeight + 3, width: width, height: height(info, Exporter.metaFont)),
                                                    options: [.usesLineFragmentOrigin],
                                                    attributes: [.font: Exporter.metaFont, .foregroundColor: UIColor.darkGray], context: nil)
                        case .piece:
                            let text = piece(index, Int(row.piece))
                            let room = CGRect(x: margin, y: y, width: width, height: max(0, bottom - y))
                            (text as NSString).draw(with: room, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                                                    attributes: text == noText ? [.font: Exporter.bodyFont, .foregroundColor: UIColor.gray] : bodyAttributes,
                                                    context: nil)
                        case .gap:
                            break
                        }
                        y += rowHeight
                    }
                    footer(number: pageIndex + 2, of: total)
                    report(0.5 + 0.5 * Double(pageIndex) / Double(max(breaks.count, 1)))
                }
            }
        }
        Exporter.protect(url)
        return url
    }

    /// A fingerprint of the exact notes in this file, so anyone can tell whether two
    /// copies of this export hold the same content.
    static func digest(_ record: NotesRecord) -> String {
        var hash = SHA256()
        for note in record.notes {
            hash.update(data: Data("\(note.createdStamp)\u{1F}\(note.title)\u{1F}\(note.folderKey)\u{1F}\(note.text)\u{1E}".utf8))
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private static func cover(_ record: NotesRecord, pages: Int, fingerprint: String) {
        let page = Exporter.page, margin = Exporter.margin
        let width = page.width - margin * 2
        Exporter.mark(at: CGPoint(x: margin, y: margin), pitch: 3.2)
        var y = margin + 84
        func line(_ text: String, _ font: UIFont, gap: CGFloat, color: UIColor = .black) {
            let box = (text as NSString).boundingRect(with: CGSize(width: width, height: 400), options: [.usesLineFragmentOrigin], attributes: [.font: font], context: nil)
            (text as NSString).draw(with: CGRect(x: margin, y: y, width: width, height: ceil(box.height)), options: [.usesLineFragmentOrigin],
                                    attributes: [.font: font, .foregroundColor: color], context: nil)
            y += ceil(box.height) + gap
        }
        let long = DateFormatter(); long.dateStyle = .long; long.timeStyle = .short
        let folders = record.folders
        line("Notes", .systemFont(ofSize: 26, weight: .bold), gap: 8)
        line("\(record.notes.count.formatted()) \(record.notes.count == 1 ? "note" : "notes") in \(folders.count.formatted()) \(folders.count == 1 ? "folder" : "folders")",
             .systemFont(ofSize: 15), gap: 28)
        var rows: [(String, String)] = []
        let shown = folders.prefix(14).map { "\($0.name) (\($0.count.formatted()))" }.joined(separator: ", ")
        rows.append(("Folders", folders.count > 14 ? shown + ", and \((folders.count - 14).formatted()) more" : shown))
        if let first = record.firstCreated { rows.append(("First note made", long.string(from: Date(timeIntervalSince1970: first)))) }
        if let last = record.lastCreated { rows.append(("Last note made", long.string(from: Date(timeIntervalSince1970: last)))) }
        rows.append(("Words", record.words.formatted()))
        // What is not in this file, so the count can be checked.
        if record.missing > 0 { rows.append(("Not included", "\(record.missing.formatted()) notes iPhone listed but did not hand over")) }
        if record.unread > 0 { rows.append(("Unreadable", "\(record.unread.formatted()) notes came back in a form that could not be read")) }
        if record.attachmentCount > 0 { rows.append(("Attachments", "\(record.attachmentCount.formatted()) photos, drawings and files, which stay in Notes")) }
        rows += [
            ("Pages", pages.formatted()),
            ("Exported", long.string(from: Date())),
            ("Time zone", TimeZone.current.identifier),
            ("SHA-256 of contents", fingerprint),
        ]
        for (label, value) in rows {
            line(label, Exporter.metaFont, gap: 2, color: .darkGray)
            line(value, Exporter.bodyFont, gap: 12)
        }
        y += 14
        line("Exported by the Unbubble app from Notes on this iPhone, through Apple's Shortcuts.", .systemFont(ofSize: 9.5), gap: 0, color: .darkGray)
    }

    private static func footer(number: Int, of total: Int) {
        let page = Exporter.page, margin = Exporter.margin
        let text = "Notes · Page \(number) of \(total)" as NSString
        let attributes: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 8), .foregroundColor: UIColor.gray]
        let size = text.size(withAttributes: attributes)
        text.draw(at: CGPoint(x: (page.width - size.width) / 2, y: page.height - margin + 6), withAttributes: attributes)
    }
}
