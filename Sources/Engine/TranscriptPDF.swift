import ImageIO
import UIKit

/// The numbered transcript as a PDF, in three steps that can be used apart: measuring every
/// message, breaking them into pages, and drawing a page. A preview needs only the first two
/// to say how many pages there are, and draws the one it shows.
///
/// With nothing chosen, every page comes out as it did before there was anything to choose:
/// The Grey Mirror reads this file (`grey-mirror-unbubble-pdf.js`).
struct TranscriptPDF {
    let document: ExportDocument
    private let style: Style
    private let dayFormat = DateFormatter()
    private let timeFormat = DateFormatter()
    private let footerDay = DateFormatter()

    init(_ document: ExportDocument) {
        self.document = document
        style = Style(document.options)
        if document.options.clock != .phone { timeFormat.locale = document.options.clock.locale }
        dayFormat.dateStyle = .full
        timeFormat.setLocalizedDateFormatFromTemplate("jmmss")
        footerDay.dateStyle = .medium
        if document.options.timeZone != nil { for format in [dayFormat, timeFormat, footerDay] { format.timeZone = document.zone } }
    }

    /// Sizes and colours, all from the options.
    private struct Style {
        let page: CGRect
        let scale: CGFloat
        let isGray: Bool
        let margin = Exporter.margin
        let bodyFont, metaFont, dayFont: UIFont
        /// How much a message's own line, a day's heading and the space after a message take.
        let metaLine, dayLine, dayDrop, gap: CGFloat

        init(_ options: ExportOptions) {
            page = CGRect(origin: .zero, size: options.paper.size)
            let scale = options.textSize.scale
            self.scale = scale
            isGray = options.ink == .blackAndWhite
            bodyFont = scale == 1 ? Exporter.bodyFont : .systemFont(ofSize: 10.5 * scale)
            metaFont = scale == 1 ? Exporter.metaFont : .systemFont(ofSize: 8.5 * scale, weight: .semibold)
            dayFont = .systemFont(ofSize: 11 * scale, weight: .bold)
            (metaLine, dayLine, dayDrop, gap) = (ceil(13 * scale), ceil(26 * scale), 6 * scale, 7)
        }

        var width: CGFloat { page.width - margin * 2 }
        /// Where the messages end and the foot of the page begins.
        var bottom: CGFloat { page.height - margin - 16 }
        /// The tallest piece of one message's text.
        var pieceHeight: CGFloat { page.height - margin * 2 - 16 - metaLine - gap - 40 }
    }

    // MARK: Measured

    struct Picture {
        let url: URL
        let size: CGSize
    }

    /// One line of the layout. Only positions and heights are kept for the whole
    /// chat; each row's words are made again when its page is drawn, so a long chat
    /// costs a few bytes a message here instead of a copy of every message.
    struct Row {
        /// The message's position in the document, or -1 for a day heading
        /// (whose day is that of the message after it).
        let message: Int32
        /// Which page-sized piece of a long message this is, or which of its photos or
        /// file names: each has a row of its own, so it can go on the next page.
        let piece: Int32
        /// How many pieces the text has; 0 for a photo, -1 for a file's name.
        let pieces: Int32
        let height: Float

        static let photo: Int32 = 0, file: Int32 = -1

        /// A photo or file name that opens a page gets its message's number over it again.
        var carriesOn: Bool { message >= 0 && pieces <= 0 }
    }

    struct Measured {
        let rows: [Row]
        let pictures: [Int: [Picture]]
        let nameHeight: CGFloat
    }

    /// Everything a page needs to be drawn, and how many there are.
    struct Pages {
        let measured: Measured
        /// The first row of each page of messages.
        let breaks: [Int]
        /// How many pages the cover takes: one, unless a lot was asked for on it.
        let covers: Int
        let fingerprint: String

        var count: Int { covers + breaks.count }
    }

    private static let pictureBox: CGFloat = 230
    private static let pictureGap: CGFloat = 6
    private static let pictureKinds: Set<String> = ["jpg", "jpeg", "png", "heic", "heif", "gif", "tiff", "webp"]

    func measure(_ report: (Double) -> Void = { _ in }) throws -> Measured {
        // Measured once: a photo that can't be read again later still has its place.
        let pictures = document.options.attachments != .shown ? [:] : document.record.attachments.mapValues { saved in
            saved.compactMap { item -> Picture? in
                let file = ExportEngine.attachmentsFolder.appending(path: item.file)
                return Self.pictureSize(file).map { Picture(url: file, size: $0) }
            }
        }
        var rows: [Row] = []
        rows.reserveCapacity(document.count + document.count / 20)
        var lastDay = ""
        let nameHeight = textHeight("Attachment")
        for item in document.items {
            let index = item.index
            try Task.checkCancellation()
            autoreleasepool {
                let day = dayFormat.string(from: item.date)
                if day != lastDay { rows.append(Row(message: -1, piece: 0, pieces: 1, height: Float(style.dayLine))); lastDay = day }
                let parts = pieces(item.body), photos = pictures[index] ?? [], names = files(item)
                var own: [Row] = []
                func add(_ piece: Int, _ pieces: Int32, _ height: CGFloat) {
                    own.append(Row(message: Int32(index), piece: Int32(piece), pieces: pieces, height: Float(height)))
                }
                for (part, piece) in parts.enumerated() { add(part, Int32(parts.count), style.metaLine + textHeight(piece)) }
                for (part, photo) in photos.enumerated() { add(part, Row.photo, photo.size.height + Self.pictureGap) }
                for part in names.indices { add(part, Row.file, nameHeight) }
                // The space under a message belongs to the last thing in it.
                if let last = own.popLast() { own.append(Row(message: last.message, piece: last.piece, pieces: last.pieces, height: last.height + Float(style.gap))) }
                rows += own
            }
            if index % 500 == 0 { report(Double(index) / Double(max(document.count, 1))) }
        }
        return Measured(rows: rows, pictures: pictures, nameHeight: nameHeight)
    }

    private func textHeight(_ text: String) -> CGFloat {
        guard !text.isEmpty else { return 0 }
        return height(text, style.bodyFont, style.width, most: .greatestFiniteMagnitude)
    }

    private func height(_ text: String, _ font: UIFont, _ width: CGFloat, most: CGFloat = 400) -> CGFloat {
        ceil((text as NSString).boundingRect(with: CGSize(width: width, height: most), options: [.usesLineFragmentOrigin],
                                             attributes: [.font: font], context: nil).height)
    }

    /// A message taller than a page would be cut off at its foot, so it is
    /// split into page-sized pieces, each after the first marked continued.
    private func pieces(_ text: String) -> [String] {
        var rest = Substring(text)
        var out: [String] = []
        while textHeight(String(rest)) > style.pieceHeight {
            // The most characters that fit, found by halving; text with no
            // spaces (Chinese, Japanese, a long link) splits there too.
            var low = 1, high = rest.count
            while low < high {
                let middle = (low + high + 1) / 2
                if textHeight(String(rest.prefix(middle))) <= style.pieceHeight { low = middle } else { high = middle - 1 }
            }
            var cut = rest.index(rest.startIndex, offsetBy: low)
            if let space = rest[..<cut].lastIndex(where: \.isWhitespace),
               rest.distance(from: rest.startIndex, to: space) > low / 2 {
                cut = rest.index(after: space)
            }
            out.append(String(rest[..<cut]))
            rest = rest[cut...]
        }
        out.append(String(rest))
        return out
    }

    private func files(_ item: ExportDocument.Item) -> [String] {
        let saved = item.attachments
        if saved.isEmpty { return item.lacksAttachment ? ["Attachment: \(Exporter.notIncluded)"] : [] }
        return saved.map { "Attachment: \($0.file)" }
    }

    /// The line over a message. "No. ", " · Reaction" and "(continued)" are what Grey Mirror looks for.
    private func meta(_ item: ExportDocument.Item, piece: Int) -> String {
        let number = item.number.formatted()
        guard piece == 0 else { return "No. \(number) (continued)" }
        let kind = item.message.isReaction ? " · Reaction" : item.isPending ? " · Scheduled, not sent yet" : ""
        var sender = item.sender
        if item.isShared { sender = item.message.label.isEmpty ? "Unknown" : "Unknown (iPhone's name: \(sender))" }
        return "No. \(number) · \(timeFormat.string(from: item.date)) · \(sender)\(kind)"
    }

    /// The size a photo is drawn at, read without decoding it.
    private static func pictureSize(_ url: URL) -> CGSize? {
        guard pictureKinds.contains(url.pathExtension.lowercased()),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              var width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
              var height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue,
              width > 0, height > 0 else { return nil }
        if ((properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1) >= 5 { swap(&width, &height) }
        let scale = min(pictureBox / width, pictureBox / height, 1)
        return CGSize(width: ceil(width * scale), height: ceil(height * scale))
    }

    // MARK: Pages

    /// Settled before anything is drawn, so every page can say "of N".
    func paginate(_ measured: Measured) throws -> Pages {
        let rows = measured.rows, room = style.bottom - style.margin
        var breaks: [Int] = [0]
        var y = style.margin
        for (index, row) in rows.enumerated() {
            let needed = min(CGFloat(row.height), room)
            // A day heading goes to the next page with the message under it.
            let next = row.message < 0 && index + 1 < rows.count ? min(CGFloat(rows[index + 1].height), room - needed) : 0
            if y + needed + next > style.bottom { breaks.append(index); y = style.margin + (row.carriesOn ? style.metaLine : 0) }
            y += needed
        }
        let fingerprint = try Exporter.digest(document)
        return Pages(measured: measured, breaks: breaks, covers: coverPages(pages: breaks.count + 1, fingerprint: fingerprint).count, fingerprint: fingerprint)
    }

    func laidOut(_ report: (Double) -> Void = { _ in }) throws -> Pages { try paginate(measure(report)) }

    // MARK: Drawing

    func write(to url: URL, progress: @escaping @Sendable (Double) -> Void) throws -> URL {
        // Progress goes to the screen in half-percent steps, not once a page.
        var reported = -1.0
        func report(_ value: Double) {
            guard value - reported >= 0.005 else { return }
            reported = value
            progress(value)
        }
        let pages = try laidOut { report(0.5 * $0) }
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [kCGPDFContextTitle as String: "Messages with \(document.record.chat)", kCGPDFContextCreator as String: "Unbubble"]
        try UIGraphicsPDFRenderer(bounds: style.page, format: format).writePDF(to: url) { context in
            for page in 0..<pages.count where !Task.isCancelled {
                autoreleasepool {
                    context.beginPage()
                    draw(page, of: pages, in: context.cgContext)
                    if page >= pages.covers { report(0.5 + 0.5 * Double(page - pages.covers) / Double(max(pages.breaks.count, 1))) }
                }
            }
        }
        try Exporter.check(url, pages: pages.count)
        Exporter.protect(url)
        return url
    }

    var pageSize: CGSize { style.page.size }

    /// One page, the cover being 0, into UIKit's current context.
    func draw(_ page: Int, of pages: Pages, in context: CGContext) {
        // A page's emoji are pictures in colour. Over white, a layer that takes the colour out
        // of what is under it leaves the words as words.
        if style.isGray { UIColor.white.setFill(); context.fill(style.page) }
        defer {
            if style.isGray {
                context.saveGState()
                context.setBlendMode(.saturation)
                context.setFillColor(gray: 0.5, alpha: 1)
                context.fill(style.page)
                context.restoreGState()
            }
        }
        if page < pages.covers {
            cover(page, pages: pages)
            edges(page, of: pages, days: "")
        } else {
            let at = page - pages.covers
            let rows = pages.breaks[at]..<(at + 1 < pages.breaks.count ? pages.breaks[at + 1] : pages.measured.rows.count)
            messages(rows, pages.measured)
            edges(page, of: pages, days: days(pages.measured.rows[rows]))
        }
    }

    private func messages(_ range: Range<Int>, _ measured: Measured) {
        let rows = measured.rows, margin = style.margin, bottom = style.bottom
        var y = margin
        func write(_ text: String, at top: CGFloat, _ color: UIColor) {
            let room = CGRect(x: margin, y: top, width: style.width, height: max(0, bottom - top))
            (text as NSString).draw(with: room, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                                    attributes: [.font: style.bodyFont, .foregroundColor: color], context: nil)
        }
        func heading(_ text: String) {
            (text as NSString).draw(at: CGPoint(x: margin, y: y), withAttributes: [.font: style.metaFont, .foregroundColor: UIColor.darkGray])
        }
        for at in range {
            let row = rows[at]
            if row.message < 0 {
                // A heading names the day of the message that follows it.
                let next = rows[(at + 1)...].first { $0.message >= 0 }.map { Int($0.message) } ?? 0
                let day = dayFormat.string(from: document[next].date)
                (day as NSString).draw(at: CGPoint(x: margin, y: y + style.dayDrop), withAttributes: [.font: style.dayFont, .foregroundColor: UIColor.black])
                y += style.dayLine
                continue
            }
            let item = document[Int(row.message)], part = Int(row.piece)
            if at == range.lowerBound, row.carriesOn {
                heading(meta(item, piece: 1))
                y += style.metaLine
            }
            switch row.pieces {
            case Row.photo:
                if let picture = measured.pictures[item.index]?[part], let photo = photo(picture.url) {
                    photo.draw(in: CGRect(origin: CGPoint(x: margin, y: y + Self.pictureGap / 2), size: picture.size))
                } else {
                    write("[This photo could not be opened]", at: y + Self.pictureGap / 2, .darkGray)
                }
            case Row.file:
                // One line: what wraps would read as part of the message.
                let line = NSMutableParagraphStyle()
                line.lineBreakMode = .byTruncatingMiddle
                (files(item)[part] as NSString).draw(in: CGRect(x: margin, y: y, width: style.width, height: measured.nameHeight),
                                                     withAttributes: [.font: style.bodyFont, .foregroundColor: UIColor.darkGray, .paragraphStyle: line])
            default:
                heading(meta(item, piece: part))
                let text = row.pieces == 1 ? item.body : pieces(item.body)[part]
                if !text.isEmpty { write(text, at: y + style.metaLine, .black) }
            }
            y += min(CGFloat(row.height), bottom - margin)
        }
    }

    private func photo(_ url: URL) -> UIImage? {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: 720]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              var picture = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        if style.isGray, let context = CGContext(data: nil, width: picture.width, height: picture.height, bitsPerComponent: 8, bytesPerRow: 0,
                                                 space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) {
            let whole = CGRect(x: 0, y: 0, width: picture.width, height: picture.height)
            context.setFillColor(gray: 1, alpha: 1)
            context.fill(whole)
            context.draw(picture, in: whole)
            picture = context.makeImage() ?? picture
        }
        // As JPEG data, which a PDF keeps as it is instead of storing every pixel.
        return UIImage(cgImage: picture).jpegData(compressionQuality: 0.75).flatMap(UIImage.init(data:))
    }

    // MARK: Head and foot of a page

    /// The day a page's messages were sent, or its first and last.
    private func days(_ page: ArraySlice<Row>) -> String {
        let sent = [page.first { $0.message >= 0 }, page.last { $0.message >= 0 }].compactMap { $0 }
            .map { footerDay.string(from: document[Int($0.message)].date) }
        return sent.first == sent.last ? sent.first ?? "" : sent.joined(separator: " to ")
    }

    private var exhibit: String {
        let label = document.options.exhibit.trimmingCharacters(in: .whitespacesAndNewlines)
        return label.isEmpty || label.lowercased().hasPrefix("exhibit") ? label : "Exhibit \(label)"
    }

    private func edges(_ page: Int, of pages: Pages, days: String) {
        let options = document.options
        func text(_ fields: [ExportOptions.PageField]) -> String {
            fields.map { field in
                switch field {
                case .caseName: return options.caseName
                case .caseNumber: return options.caseNumber.isEmpty ? "" : "Case \(options.caseNumber)"
                case .exhibit: return exhibit
                case .conversation:
                    let chat = document.record.chat
                    return "Conversation with \(chat.count > 50 ? chat.prefix(50) + "…" : chat)"
                case .days: return days
                case .page: return "Page \(page + 1) of \(pages.count)"
                case .documentID: return "ID \(pages.fingerprint.prefix(12))"
                }
            }.filter { !$0.isEmpty }.joined(separator: " · ")
        }
        let font = UIFont.systemFont(ofSize: min(10, 8 * max(1, style.scale)))
        func line(_ text: String, at y: CGFloat, isUsual: Bool) {
            guard !text.isEmpty else { return }
            let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.gray]
            let size = (text as NSString).size(withAttributes: attributes)
            if isUsual || size.width <= style.width {
                (text as NSString).draw(at: CGPoint(x: (style.page.width - size.width) / 2, y: y), withAttributes: attributes)
            } else {
                let middle = NSMutableParagraphStyle()
                middle.lineBreakMode = .byTruncatingMiddle
                (text as NSString).draw(in: CGRect(x: style.margin, y: y, width: style.width, height: ceil(size.height)),
                                        withAttributes: attributes.merging([.paragraphStyle: middle]) { $1 })
            }
        }
        line(text(options.header), at: style.margin - 22, isUsual: false)
        line(text(options.footer), at: style.page.height - style.margin + 6, isUsual: options.footer == ExportOptions.usualFooter)
        if let bates = options.bates {
            let label = bates.label(page: page) as NSString
            let attributes: [NSAttributedString.Key: Any] = [.font: UIFont.monospacedSystemFont(ofSize: 9, weight: .semibold), .foregroundColor: UIColor.black]
            let width = label.size(withAttributes: attributes).width
            let isLeft = bates.position == .topLeft || bates.position == .bottomLeft, isTop = bates.position == .topLeft || bates.position == .topRight
            label.draw(at: CGPoint(x: isLeft ? style.margin : style.page.width - style.margin - width, y: isTop ? 18 : style.page.height - 32), withAttributes: attributes)
        }
    }

    // MARK: Cover

    /// The rows of the cover, and how many of them were asked for: without any of those the
    /// cover is the one page it always was.
    private func coverRows(pages: Int, fingerprint: String) -> (rows: [(String, String)], hasExtras: Bool) {
        let record = document.record, counts = document.counts, options = document.options
        let isOwnZone = options.timeZone != nil
        func format(_ date: DateFormatter.Style, _ time: DateFormatter.Style = .none) -> DateFormatter {
            let format = DateFormatter()
            (format.dateStyle, format.timeStyle) = (date, time)
            if isOwnZone { format.timeZone = document.zone }
            if options.clock != .phone { format.locale = options.clock.locale }
            return format
        }
        let long = format(.long, .short), day = format(.long)
        let messages = record.messages, span = document.span
        var rows: [(String, String)] = [
            ("First message", span.map { long.string(from: Date(timeIntervalSince1970: $0.first)) } ?? "None"),
            ("Last message", span.map { long.string(from: Date(timeIntervalSince1970: $0.last)) } ?? "None"),
            // Grey Mirror reads this line (`parseCover`) and nothing more may stand in it.
            ("Messages", "\(messages.count.formatted()) (\(counts.sent.formatted()) sent, \(counts.received.formatted()) received)"),
        ]
        var extras: [(String, String)] = []
        for (label, value) in [("Case", options.caseName), ("Case number", options.caseNumber), ("Exhibit", options.exhibit)]
        where !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { extras.append((label, value)) }
        if !options.people.isEmpty {
            extras += document.people.filter { $0.side != .unknown || $0.messages > 0 }.prefix(12).map { ($0.name.isEmpty ? "Unknown" : $0.name, about($0)) }
        }
        if options.people.contains(.sideBasis) {
            let parts = Sides.Basis.allCases.compactMap { basis in counts.byBasis[basis].map { "\(Exporter.words(basis)): \($0.formatted())" } }
            extras.append(("Sent or received", "\(deviceName) does not say which messages are its owner's. How each side is known: \(parts.joined(separator: "; "))"))
        }
        if options.numbering == .wholeChat, record.numbers != nil, let first = record.numbers?.min(), let last = record.numbers?.max() {
            extras.append(("Message numbers", "As in the whole chat: No. \(first.formatted()) to No. \(last.formatted())"))
        }
        if let bates = options.bates { extras.append(("Page labels", "\(bates.label(page: 0)) to \(bates.label(page: pages - 1))")) }
        if counts.scheduled > 0 { extras.append(("Scheduled", "\(counts.scheduled.formatted()) set to be sent later, which had not gone out when the chat was read")) }
        rows += extras
        if counts.unknown > 0 {
            let why = record.sides.oneName || record.oneSided == .oneName ? "\(deviceName) signs both people's messages the same way"
                : record.oneSided == .unclear ? "\(deviceName) signs every message the same way" : "nothing on \(deviceName) says which of the two people sent them"
            rows.append(("Sender unknown", "\(counts.unknown.formatted()) messages: \(why)"))
        }
        if record.oneSided == .mixed { rows.append(("Senders", "Some may be wrong: most reactions answer a message by the same person")) }
        if counts.reactions > 0 { rows.append(("Of these, reactions", counts.reactions.formatted())) }
        if let part = document.filter {
            rows.append(("Dates chosen", "\(day.string(from: part.from)) to \(day.string(from: part.to)): \(messages.count.formatted()) of the \(part.total.formatted()) messages read"))
        }
        if let floor = document.floor { rows.append(("Read from", "\(long.string(from: floor)): anything older was not asked for")) }
        if let stopped = record.stoppedAt { rows.append(("Read back to", "\(long.string(from: stopped)), where the export was stopped; anything older is not in this file")) }
        if let name = record.owedName { rows.append(("Not included", "The newest messages filed under \(name), which were not read yet when the export was stopped")) }
        // What iOS handed over that is not in this file, so the count can be checked.
        if record.unread > 0 { rows.append(("Not included", "Up to \(record.unread.formatted()) messages \(deviceName) returned in a form that could not be read, counted across all chats")) }
        let later = document.scheduledLeftOut
        if later > 0 { rows.append(("Not included", "\(later == 1 ? "1 message" : "\(later.formatted()) messages") set to be sent later, which had not gone out when the chat was read")) }
        switch record.oneSided {
        case .onlyMine: rows.append(("Not included", "The other person's messages: \(deviceName) did not hand them over under this name"))
        case .onlyTheirs: rows.append(("Not included", "The sent messages: \(deviceName) did not hand them over under this name"))
        default: break
        }
        if !document.gaps.isEmpty { rows.append(("Not read", Exporter.gaps(document.gaps, zone: isOwnZone ? document.zone : nil))) }
        let passed = document.skipped.filter { $0.what == .messages }.map { Stretch(from: $0.from, to: $0.to) }
        if !passed.isEmpty { rows.append(("Skipped", "By choice of the person exporting: " + Exporter.gaps(passed, zone: isOwnZone ? document.zone : nil))) }
        if record.capped > 0 { rows.append(("Busy stretches", "\(record.capped.formatted()) stretches reached iOS's limit per search and may be missing messages")) }
        if counts.attachments > 0 {
            let without = counts.attachmentsWithout
            rows.append(("Photos and files", "\(counts.attachments.formatted()) saved"
                + (without > 0 ? ". About \(without.formatted()) more are marked in the messages: not looked for yet, no longer on this \(deviceName), or not handed over" : "")))
        } else if counts.attachmentsShown > 0 {
            rows.append(("Photos and files", "Not in this file. About \(counts.attachmentsShown.formatted()) are marked in the messages"))
        }
        let changes = record.clockChanges(in: document.zone)
        if let change = changes.last {
            let time = format(.none, .short)
            rows.append(("Clocks went back", changes.map { day.string(from: $0.to) }.joined(separator: "; ")
                + ". \(deviceName) gives messages from the repeated hour the earlier time, so those from \(time.string(from: change.from)) to \(time.string(from: change.to.addingTimeInterval(-1))) may have been sent an hour later"))
        }
        rows.append(("Pages", pages.formatted()))
        if let read = record.readAt { rows.append(("Messages read on", long.string(from: read))) }
        rows += [
            ("File made on", long.string(from: Date())),
            ("Time zone", document.zone.identifier),
            ("SHA-256 of the CSV", fingerprint),
        ]
        return (rows, !extras.isEmpty)
    }

    /// What the reader asked the cover to say about one person.
    private func about(_ person: ExportDocument.Person) -> String {
        let fields = document.options.people
        var parts: [String] = []
        if fields.contains(.messageCount) { parts.append(person.messages == 1 ? "1 message" : "\(person.messages.formatted()) messages") }
        if fields.contains(.contact) {
            parts += person.details.isEmpty ? ["No number or email known"] : person.details.prefix(6).map { "\($0.value) (\(Exporter.words($0.source)))" }
        }
        if fields.contains(.givenNames) {
            let names = person.given.prefix(6).map { $0.label.isEmpty ? "no name" : $0.label }
            parts.append("\(deviceName)'s names: " + names.joined(separator: ", ") + (person.given.count > 6 ? " and \(person.given.count - 6) more" : ""))
        }
        if fields.contains(.sideBasis) {
            let bases = Sides.Basis.allCases.filter { basis in person.given.contains { $0.basis == basis } }.map(Exporter.words)
            parts.append((person.side == .me ? "Sent" : person.side == .them ? "Received" : "Side unknown") + (person.side == .unknown ? "" : " (\(bases.joined(separator: ", ")))"))
        }
        return parts.joined(separator: "; ")
    }

    private var noteFont: UIFont { .systemFont(ofSize: 9.5 * style.scale) }
    private var tableLeft: CGFloat { min(200, 132 * style.scale) }
    private var tableTop: CGFloat { style.margin + 84 }

    private var note: String {
        let options = document.options, hasFiles = document.counts.attachments > 0
        // "Exported by the Unbubble app" is how Grey Mirror recognises this
        // file (`grey-mirror-unbubble-pdf.js`): keep those words first.
        var note = "Exported by the Unbubble app from Messages on this \(deviceName), through Apple's Shortcuts."
        note += !hasFiles ? " Messages without text are marked."
            : options.attachments == .names ? " The photos and files \(deviceName) handed over are listed by name."
            : " Photos are shown in place, and the files \(deviceName) handed over are listed by name."
        note += options.moreColumns || options.days != nil || options.numbering != .file || options.includesScheduled
            ? " The SHA-256 above is that of the CSV made from this same export with the same choices: keep the two files together to check this record."
            : " The SHA-256 above is that of the CSV made from this same export, with the same photos and time zone: keep the two files together to check this record."
        return note
    }

    /// Which rows of the table under the first three stand on which page of the cover.
    private func coverPages(pages: Int, fingerprint: String) -> [Range<Int>] {
        let (rows, hasExtras) = coverRows(pages: pages, fingerprint: fingerprint)
        let table = rows.dropFirst(3)
        guard hasExtras || style.scale != 1 else { return [0..<table.count] }
        let heights = tableHeights(table), noteHeight = height(note, noteFont, style.width) + 12
        let first = headHeight(rows)
        if first + heights.reduce(0, +) + CGFloat(table.count) + noteHeight <= style.bottom { return [0..<table.count] }
        var ranges: [Range<Int>] = [], start = 0, y = first
        for (index, height) in heights.enumerated() {
            if y + height > style.bottom, index > start {
                ranges.append(start..<index)
                (start, y) = (index, style.margin + 40)
            }
            y += height + 7
        }
        ranges.append(start..<heights.count)
        // The note goes under the last row, on a page of its own if it must.
        if y + noteHeight > style.bottom { ranges.append(heights.count..<heights.count) }
        return ranges
    }

    private func tableHeights(_ table: ArraySlice<(String, String)>) -> [CGFloat] {
        table.map { max(height($0.0, style.metaFont, tableLeft - 10), height($0.1, style.bodyFont, style.width - tableLeft)) }
    }

    /// Where the table begins, under the title and the three lines that stand on their own.
    private func headHeight(_ rows: [(String, String)]) -> CGFloat {
        var y = tableTop
        y += height("Message record", .systemFont(ofSize: 26, weight: .bold), style.width) + 8
        y += height("Conversation with \(document.record.chat)", .systemFont(ofSize: 15 * style.scale), style.width) + 28
        for (label, value) in rows.prefix(3) { y += height(label, style.metaFont, style.width) + 2 + height(value, style.bodyFont, style.width) + 12 }
        return y + 4
    }

    private func cover(_ page: Int, pages: Pages) {
        let margin = style.margin, width = style.width
        let ranges = coverPages(pages: pages.count, fingerprint: pages.fingerprint)
        let (rows, _) = coverRows(pages: pages.count, fingerprint: pages.fingerprint)
        let table = rows.dropFirst(3)
        var y = margin
        func line(_ text: String, _ font: UIFont, gap: CGFloat, color: UIColor = .black) {
            let tall = height(text, font, width)
            (text as NSString).draw(with: CGRect(x: margin, y: y, width: width, height: tall), options: [.usesLineFragmentOrigin],
                                    attributes: [.font: font, .foregroundColor: color], context: nil)
            y += tall + gap
        }
        if page == 0 {
            Exporter.mark(at: CGPoint(x: margin, y: margin), pitch: 3.2, isGray: style.isGray)
            y = tableTop
            line("Message record", .systemFont(ofSize: 26, weight: .bold), gap: 8)
            line("Conversation with \(document.record.chat)", .systemFont(ofSize: 15 * style.scale), gap: 28)
            // The span and the count stand on their own, label above value, as Grey Mirror reads
            // them. The rest is a list of two columns: with everything there is to say, one above
            // the other would run off the page.
            for (label, value) in rows.prefix(3) {
                line(label, style.metaFont, gap: 2, color: .darkGray)
                line(value, style.bodyFont, gap: 12)
            }
            y += 4
        } else {
            line("Message record, continued", .systemFont(ofSize: 15 * style.scale, weight: .bold), gap: 0)
            y = margin + 40
        }
        guard page < ranges.count else { return }
        let range = ranges[page], left = tableLeft
        let heights = Array(tableHeights(table)[range])
        let noteHeight = style.scale == 1 ? 60 : height(note, noteFont, width) + 12
        let gap = ranges.count > 1 ? 7
            : min(7, max(1, (style.bottom - noteHeight - y - heights.reduce(0, +)) / CGFloat(max(table.count, 1))))
        for ((label, value), height) in zip(Array(table)[range], heights) {
            (label as NSString).draw(with: CGRect(x: margin, y: y + style.bodyFont.ascender - style.metaFont.ascender, width: left - 10, height: height),
                                     options: [.usesLineFragmentOrigin], attributes: [.font: style.metaFont, .foregroundColor: UIColor.darkGray], context: nil)
            (value as NSString).draw(with: CGRect(x: margin + left, y: y, width: width - left, height: height),
                                     options: [.usesLineFragmentOrigin], attributes: [.font: style.bodyFont, .foregroundColor: UIColor.black], context: nil)
            y += height + gap
        }
        guard page == ranges.count - 1 else { return }
        y += 12
        line(note, noteFont, gap: 0, color: .darkGray)
    }
}
