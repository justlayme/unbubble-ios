import Foundation
import UIKit
import CryptoKit

extension StringProtocol {
    /// Cut to what fits in a file's name, which iOS counts in UTF-16 units, 255 at most: a
    /// flag or a skin tone takes four.
    func clipped(to units: Int) -> String {
        var text = String(self)
        while text.utf16.count > units { text.removeLast() }
        return text
    }
}

/// Turns a finished read into a file. Runs on the phone; nothing is uploaded.
enum Exporter {
    static let noText = "[No text: photo, file or other attachment]"
    /// Beside a message whose photo or file was never fetched, or didn't come through.
    static let notIncluded = "not included"

    enum Failure: LocalizedError {
        case nothing, noSpace

        var errorDescription: String? {
            switch self {
            case .nothing: "There are no messages on those dates."
            case .noSpace: "There isn't enough free space on this \(deviceName) for the whole file. Free some space and try again."
            }
        }
    }

    /// A fixed machine format. Without the POSIX locale a Buddhist or Japanese
    /// calendar prints another year, and iOS's 12/24-hour setting can change it.
    static func fixed(_ format: String, zone: TimeZone? = nil) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        if let zone { formatter.timeZone = zone }
        formatter.dateFormat = format
        return formatter
    }

    /// The file the reader asked for.
    static func file(_ document: ExportDocument, progress: @escaping @Sendable (Double) -> Void = { _ in }) throws -> ExportFile {
        switch document.options.format {
        case .pdf: try paged(document, progress: progress)
        case .csv: ExportFile(url: try csv(document))
        case .bundle: ExportFile(url: try bundle(document))
        case .text: ExportFile(url: try text(document))
        case .html: ExportFile(url: try html(document, progress: progress))
        case .json: ExportFile(url: try json(document))
        case .package: try package(document, progress: progress)
        }
    }

    // As every file was made before there was anything to choose.
    static func csv(_ record: ExportRecord) throws -> URL { try csv(ExportDocument(record)) }
    static func bundle(_ record: ExportRecord) throws -> URL { try bundle(ExportDocument(record)) }
    static func pdf(_ record: ExportRecord, progress: @escaping @Sendable (Double) -> Void) throws -> URL {
        try pdf(ExportDocument(record), progress: progress)
    }

    static func base(_ document: ExportDocument) -> String {
        let record = document.record
        let safe = plainName(record.chat).clipped(to: 150)
        let day = fixed("yyyy-MM-dd", zone: document.zone)
        let from = record.messages.first.map { day.string(from: Date(timeIntervalSince1970: $0.time)) } ?? ""
        let to = record.messages.last.map { day.string(from: Date(timeIntervalSince1970: $0.time)) } ?? ""
        return "Unbubble - \(safe) - \(from) to \(to)"
    }

    /// A name every computer can save a file under and write on one line: without what a folder's
    /// path is made of, and without characters that have no shape, or that turn the rest of the
    /// line around so a file seems to be of another kind.
    static func plainName(_ name: String) -> String {
        var plain = String.UnicodeScalarView()
        for scalar in name.unicodeScalars {
            switch scalar.value {
            case 0...0x1F, 0x7F...0x9F, 0x2028, 0x2029, 0x202A...0x202E, 0x2066...0x2069: plain.append(" ")
            case _ where "/\\:?%*|\"<>".unicodeScalars.contains(scalar): plain.append(" ")
            default: plain.append(scalar)
            }
        }
        return String(plain)
    }

    /// Where a preview writes: a finished file of the same name may be waiting to be shared.
    @TaskLocal static var place: URL?

    /// Created empty with complete-unless-open protection, which the writers keep.
    static func destination(_ name: String, _ suffix: String, in folder: URL? = nil) -> URL {
        let folder = folder ?? place ?? TemporaryFiles.messages
        let url = folder.appending(path: "\(name).\(suffix)")
        try? FileManager.default.removeItem(at: url)
        FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.protectionKey: FileProtectionType.completeUnlessOpen])
        return url
    }

    // MARK: CSV

    static func csv(_ document: ExportDocument) throws -> URL {
        let url = destination(base(document), "csv")
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try spreadsheet(document) { try handle.write(contentsOf: $0) }
        return url
    }

    /// The Grey Mirror knows this spreadsheet by its first line, and a file with one column
    /// more is not it: these eight stay as they are, and any others are asked for.
    static let columns = ["Timestamp", "Date", "Time", "Sender", "Direction", "Type", "Message", "Attachments"]
    static let moreColumns = ["Message Number", "Sender As Given", "Side Basis", "Contact Detail", "Contact Detail Source", "Type As Given", "Attachment Names"]

    private static func direction(_ item: ExportDocument.Item) -> String {
        if item.isPending { return "Not sent yet" }
        return switch item.side {
        case .me: "Sent"
        case .them: "Received"
        case .unknown: "Unknown"
        }
    }

    static func words(_ basis: Sides.Basis) -> String {
        switch basis {
        case .contact: "Contact match"
        case .picked: "Chosen in the app"
        case .inferred: "Inferred"
        case .unknown: "Unknown"
        }
    }

    static func words(_ source: PersonDetail.Source) -> String {
        switch source {
        case .messages: "From Messages"
        case .contacts: "From Contacts"
        case .typed: "Typed in the app"
        }
    }

    /// The whole CSV, a piece at a time: the PDF prints the fingerprint of the same bytes.
    static func spreadsheet(_ document: ExportDocument, _ write: (Data) throws -> Void) throws {
        guard document.count > 0 else { throw Failure.nothing }
        let hasMore = document.options.moreColumns
        try write(Data([0xEF, 0xBB, 0xBF]))
        try write(Data(((hasMore ? columns + moreColumns : columns).joined(separator: ",") + "\r\n").utf8))
        let date = fixed("yyyy-MM-dd", zone: document.zone)
        let time = fixed("HH:mm:ss", zone: document.zone)
        let quote = hasMore ? strictCell : cell
        var chunk = ""
        for item in document.items {
            let when = item.date, saved = item.attachments
            var row = [item.message.stamp, date.string(from: when), time.string(from: when), item.sender,
                       direction(item), item.isPending ? "Scheduled" : item.message.isReaction ? "Reaction" : "Message", item.body,
                       item.lacksAttachment ? notIncluded : saved.map { "attachments/\($0.file)" }.joined(separator: "; ")]
            if hasMore {
                row += [String(item.number), item.givenSender, words(item.basis), item.details.map(\.value).joined(separator: "; "),
                        item.details.map { words($0.source) }.joined(separator: "; "), item.message.kind,
                        saved.map { $0.givenName ?? "" }.joined(separator: "; ")]
            }
            chunk += row.map(quote).joined(separator: ",") + "\r\n"
            if chunk.utf8.count > 1 << 18 {
                try Task.checkCancellation()
                try write(Data(chunk.utf8))
                chunk = ""
            }
        }
        try write(Data(chunk.utf8))
    }

    /// Quoted per RFC 4180. A cell a spreadsheet would run as a formula starts
    /// with an apostrophe, so a message can never execute when the file opens. A plain
    /// number, or a phone number written in groups, is read the same without one.
    static func cell(_ value: String) -> String {
        var value = value
        if let first = value.first, "=+-@\t\r".contains(first), !isNumber(value) { value = "'" + value }
        return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    /// As `cell`, for the longer spreadsheet: also the full-width signs a Japanese or Chinese
    /// Excel takes for the plain ones, and a line break in front. A cell that began with an
    /// apostrophe and one of these gets a second, so taking one off always gives back the original.
    static func strictCell(_ value: String) -> String {
        // A list, not one string: side by side, a return and a line feed are one character.
        let marks: [Character] = ["=", "+", "-", "@", "\t", "\r", "\n", "\r\n", "\u{FF1D}", "\u{FF0B}", "\u{FF0D}", "\u{FF20}"]
        let start = value.drop { $0 == "'" }
        let isRisky = start.first.map(marks.contains) ?? false
        let guarded = isRisky && !(start.startIndex == value.startIndex && isNumber(value)) ? "'" + value : value
        return "\"" + guarded.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    private static func isNumber(_ value: String) -> Bool {
        value.wholeMatch(of: /-\d+([.,]\d+)?|\+\d{1,3}[ (][\d ().-]*\d/) != nil
    }

    // MARK: Spreadsheet and attachments together

    /// The CSV beside an attachments folder, zipped by iOS. The longer one explains itself.
    static func bundle(_ document: ExportDocument) throws -> URL {
        let name = base(document)
        let fileManager = FileManager.default
        let work = TemporaryFiles.messages.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? fileManager.removeItem(at: work) }
        let folder = work.appending(path: name, directoryHint: .isDirectory)
        let files = folder.appending(path: "attachments", directoryHint: .isDirectory)
        try fileManager.createDirectory(at: files, withIntermediateDirectories: true)
        try fileManager.moveItem(at: try csv(document), to: folder.appending(path: "Messages.csv"))
        if document.options.moreColumns { try Data(columnGuide(document).utf8).write(to: folder.appending(path: "Column guide.txt")) }
        for saved in document.record.attachments.values.joined() {
            try Task.checkCancellation()
            let source = saved.url
            let target = files.appending(path: saved.file)
            if (try? fileManager.linkItem(at: source, to: target)) == nil { try? fileManager.copyItem(at: source, to: target) }
        }
        return try zipped(folder, to: destination(name, "zip"))
    }

    /// What each column of the longer spreadsheet means, and what it can't say.
    static func columnGuide(_ document: ExportDocument) -> String {
        let numbers = document.options.numbering == .wholeChat ? "the message's number in the whole chat, as far as that had been read when this file was made" : "the message's place in this file, starting at 1"
        let guide: [(String, String)] = [
            ("Timestamp", "The date and time as \(deviceName) gave it, with its distance from UTC."),
            ("Date, Time", "The same moment in the time zone \(document.zone.identifier)."),
            ("Sender", "One name for each person, even when \(deviceName) gave several."),
            ("Direction", "Sent, Received or Unknown. \(deviceName) does not say which messages are its owner's. Unbubble works it out from the names, and Side Basis says how. Not sent yet: the message was set to be sent later, and had not gone out when the chat was read."),
            ("Type", "Message, Reaction, or Scheduled for a message that had not gone out yet."),
            ("Message", "The words. \(noText) stands for a message without any."),
            ("Attachments", "Where the photo or file is in this folder. \"\(notIncluded)\": the message shows a photo or file that is not here."),
            ("Message Number", "This is \(numbers). A PDF made with the same choices has the same numbers."),
            ("Sender As Given", "The name exactly as \(deviceName) gave it. Blank means it gave none."),
            ("Side Basis", "Contact match: the name on the message is the name of the conversation. Chosen in the app: the person who made this export said who it is. Inferred: worked out from the other names and messages. Unknown: nothing says."),
            ("Contact Detail", "Numbers and emails known for this sender. \(deviceName) does not say which of them a message went through."),
            ("Contact Detail Source", "Where each of those came from, in the same order: Messages, Contacts, or typed in the app."),
            ("Type As Given", "What \(deviceName) calls the message, such as Reaction, Sticker or Scheduled. Unspecified is an ordinary message."),
            ("Attachment Names", "The name each file had, in the same order as Attachments. In the folder the date and time come first."),
        ]
        return "Column guide for Messages.csv\r\n\r\n" + guide.map { "\($0)\r\n    \($1)" }.joined(separator: "\r\n\r\n")
            + missing(document) + "\r\n\r\nAn apostrophe stands in front of a cell a spreadsheet could run as a formula. Where a cell starts with one or more apostrophes and then =, +, -, @, a tab or a line break, take one apostrophe off to get the original.\r\n"
    }

    /// What the first page of a PDF says is not there, for a spreadsheet that has no first page.
    private static func missing(_ document: ExportDocument) -> String {
        let doubts = document.doubts
        return "\r\n\r\nWhat is missing or not sure\r\n" + (doubts.isEmpty ? "    Nothing that Unbubble knows of."
            : doubts.map { "    \($0.label): \($0.value)" }.joined(separator: "\r\n"))
    }

    /// A folder as one zip, made by iOS.
    static func zipped(_ folder: URL, to url: URL) throws -> URL {
        let fileManager = FileManager.default
        try? fileManager.removeItem(at: url)
        var failure: NSError?
        var moved: Error?
        NSFileCoordinator().coordinate(readingItemAt: folder, options: [.forUploading], error: &failure) { zipped in
            do { try fileManager.copyItem(at: zipped, to: url) } catch { moved = error }
        }
        if let error = failure ?? moved { throw error }
        try? ZipNames.markUTF8(url)
        protect(url)
        return url
    }

    // MARK: PDF

    static let page = CGRect(x: 0, y: 0, width: 612, height: 792)
    static let margin: CGFloat = 54
    static let bodyFont = UIFont.systemFont(ofSize: 10.5)
    static let metaFont = UIFont.systemFont(ofSize: 8.5, weight: .semibold)

    /// One PDF, or a zip of its volumes with their CSV and a list of them all, when it is long
    /// or that was asked for.
    static func pdf(_ document: ExportDocument, progress: @escaping @Sendable (Double) -> Void) throws -> URL {
        try paged(document, progress: progress).url
    }

    private static func paged(_ document: ExportDocument, progress: @escaping @Sendable (Double) -> Void) throws -> ExportFile {
        guard document.count > 0 else { throw Failure.nothing }
        let name = base(document)
        if !document.options.manifest, document.options.pagesPerVolume == nil {
            let made = try TranscriptPDF(document).write(progress: progress) { _, _ in destination(name, "pdf") }
            return ExportFile(url: made.files[0], pages: made.pages.count)
        }
        let work = TemporaryFiles.messages.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: work) }
        let folder = work.appending(path: name, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let made = try volumes(document, named: name, in: folder, progress: progress)
        if made.files.count == 1, !document.options.manifest {
            // Not long enough for a second volume: the one file it always was.
            let url = destination(name, "pdf")
            try FileManager.default.removeItem(at: url)
            try FileManager.default.moveItem(at: made.files[0].url, to: url)
            return ExportFile(url: url, pages: made.pages)
        }
        let sheet = folder.appending(path: "\(name).csv")
        try FileManager.default.moveItem(at: try csv(document), to: sheet)
        try Data(manifest(document, made.files + [(sheet, "The same messages as a spreadsheet. Its SHA-256 is the one printed in the PDF")]).utf8)
            .write(to: folder.appending(path: "Manifest.txt"))
        return ExportFile(url: try zipped(folder, to: destination(name, "zip")), pages: made.pages)
    }

    /// The PDF in one file or more, what each of them holds, and the pages of them all.
    static func volumes(_ document: ExportDocument, named name: String, in folder: URL,
                        progress: @escaping @Sendable (Double) -> Void) throws -> (files: [(url: URL, what: String)], pages: Int) {
        let pdf = TranscriptPDF(document)
        let made = try pdf.write(progress: progress) { pages, volume in
            let count = pages.volumes.count, digits = String(count).count
            return destination(count == 1 ? name : name + " - Volume " + String(format: "%0\(digits)d", volume + 1) + " of \(count)", "pdf", in: folder)
        }
        let files = made.files.enumerated().map { volume, url in
            let held = pdf.held(made.pages, volume), pages = made.pages.volumes[volume]
            return (url: url, what: "Pages \(pages.lowerBound + 1) to \(pages.upperBound) of \(made.pages.count), "
                + "messages No. \(document[held.first].number) to No. \(document[held.last].number)"
                + (document.options.bates.map { ", labels \($0.label(page: pages.lowerBound)) to \($0.label(page: pages.upperBound - 1))" } ?? ""))
        }
        return (files, made.pages.count)
    }

    /// The files of a record with their SHA-256, for whoever is handed them. The last lines
    /// are as shasum reads them, so all the files can be checked at once.
    static func manifest(_ document: ExportDocument, _ files: [(url: URL, what: String)]) throws -> String {
        let time = fixed("yyyy-MM-dd HH:mm:ss xxx", zone: document.zone)
        var lines = ["Manifest", "Conversation with \(document.record.chat)"]
        if !document.options.exporter.isEmpty { lines.append("Prepared by \(document.options.exporter)") }
        for (label, value) in [("Case", document.options.caseName), ("Case number", document.options.caseNumber), ("Exhibit", document.options.exhibit)] where !value.isEmpty {
            lines.append("\(label): \(value)")
        }
        if let read = document.record.readAt { lines.append("Messages read on \(time.string(from: read))") }
        lines.append("Files made on \(time.string(from: Date()))")
        for (label, value) in document.versions { lines.append("\(label) \(value)") }
        var sums: [String] = []
        for (url, what) in files {
            let sum = try fingerprint(of: url), bytes = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
            lines += ["", url.lastPathComponent, "    \(what)", "    \(bytes) bytes", "    SHA-256 \(sum)"]
            sums.append("\(sum)  \(url.lastPathComponent)")
        }
        lines += ["", ExportDocument.hashMeaning, ExportDocument.hashHowTo, "", "For shasum -a 256 -c:"] + sums
        return lines.joined(separator: "\n") + "\n"
    }

    /// iOS's PDF writer says nothing when the phone runs out of space: the file is cut off
    /// and won't open. So it is opened here, and its pages counted.
    static func check(_ url: URL, pages: Int) throws {
        if !Task.isCancelled, CGPDFDocument(url as CFURL)?.numberOfPages == pages { return }
        try? FileManager.default.removeItem(at: url)
        try Task.checkCancellation()
        throw Failure.noSpace
    }

    /// Readable only while the phone is unlocked or the file is open.
    static func protect(_ url: URL) {
        try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUnlessOpen], ofItemAtPath: url.path)
    }

    /// The SHA-256 of the CSV of the same messages: anyone with that file can check it.
    static func digest(_ document: ExportDocument) throws -> String {
        var hash = SHA256()
        try spreadsheet(document) { hash.update(data: $0) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// The SHA-256 of a finished file.
    static func fingerprint(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA256()
        while let piece = try autoreleasepool(invoking: { try handle.read(upToCount: 1 << 20) }), !piece.isEmpty { hash.update(data: piece) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// The stretches Shortcuts could not read, by date.
    static func gaps(_ gaps: [Stretch], zone: TimeZone? = nil) -> String {
        let format = DateIntervalFormatter()
        if let zone { format.timeZone = zone }
        format.dateStyle = .medium
        format.timeStyle = .short
        let shown = gaps.sorted { $0.from < $1.from }.prefix(4).map {
            format.string(from: Date(timeIntervalSince1970: $0.from / 1000), to: Date(timeIntervalSince1970: $0.to / 1000))
        }
        return shown.joined(separator: "; ") + (gaps.count > 4 ? "; and \((gaps.count - 4).formatted()) more" : "")
    }

    /// The logo in ink for a white page, its one cyan square kept.
    static func mark(at origin: CGPoint, pitch: CGFloat, isGray: Bool = false) {
        UIColor(white: 0, alpha: 0.5).setFill()
        UIRectFill(CGRect(x: origin.x + Logo.seam * pitch, y: origin.y, width: max(0.5, pitch * 0.11), height: Logo.height * pitch))
        let square = pitch * Logo.square
        for (row, line) in Logo.cells.enumerated() {
            for (column, cell) in line.enumerated() where cell != "." {
                switch cell {
                case "c" where isGray: UIColor(white: 0.72, alpha: 1).setFill()
                case "c": UIColor(red: 34 / 255, green: 211 / 255, blue: 238 / 255, alpha: 1).setFill()
                case "g": UIColor(white: 0.62, alpha: 1).setFill()
                case "s": UIColor(white: 0.35, alpha: 1).setFill()
                default: UIColor.black.setFill()
                }
                UIRectFill(CGRect(x: origin.x + CGFloat(column) * pitch, y: origin.y + (CGFloat(row) + Logo.top) * pitch, width: square, height: square))
            }
        }
    }
}
