import UIKit

/// The statistics as one page of a PDF, or as a picture to share. No name is on either unless
/// the reader asks for it, and then the PDF also has the words list, which can hold names.
struct StatisticsPage: Sendable {
    enum Shape: String, CaseIterable, Sendable {
        case tall, wide

        var size: CGSize { self == .tall ? CGSize(width: 1_080, height: 1_350) : CGSize(width: 1_920, height: 1_080) }
    }

    let statistics: ChatStatistics
    /// What the reader and the other person are called, when they are to be named.
    var names: (me: String, them: String)?
    var showsEmoji = true
    /// Something was left out of the messages these numbers are from.
    var isRedacted = false

    var me: String { names?.me ?? "Me" }
    var them: String { names?.them ?? "The other person" }

    // MARK: Facts

    /// Each number with what it is of, as the page, the picture and the screen write it.
    func facts() -> [(title: String, value: String, detail: String)] {
        let day = Date.FormatStyle(date: .abbreviated, time: .omitted, calendar: statistics.calendar, timeZone: statistics.calendar.timeZone)
        func count(_ number: Int, _ one: String) -> String { "\(number.formatted()) \(one)\(number == 1 ? "" : "s")" }
        var facts: [(String, String, String)] = []
        if let busiest = statistics.busiestDay { facts.append(("Busiest day", busiest.date.formatted(day), count(busiest.count, "message"))) }
        if let silence = statistics.silence { facts.append(("Longest silence", ChatStatistics.words(silence.length), "\(silence.from.formatted(day)) to \(silence.to.formatted(day))")) }
        if let streak = statistics.streak, streak.days > 1 { facts.append(("Most days in a row", count(streak.days, "day"), "\(streak.from.formatted(day)) to \(streak.to.formatted(day))")) }
        facts.append(("Days with messages", statistics.activeDays.formatted(), "of \(count(statistics.spanDays, "day"))"))
        let known = statistics.firsts.me + statistics.firsts.them
        if known > 0 {
            let isMe = statistics.firsts.me >= statistics.firsts.them, most = max(statistics.firsts.me, statistics.firsts.them)
            facts.append(("First message of the day", statistics.firsts.me == statistics.firsts.them ? "Even" : isMe ? me : them, "on \(most.formatted()) of \(count(known, "day"))"))
        }
        for (side, name) in [(Sides.Side.me, me), (.them, them)] {
            if let reply = statistics.replies[side] { facts.append(("\(names == nil ? side == .me ? "My" : "Their" : name == "You" ? "Your" : "\(name)'s") usual answer", ChatStatistics.words(reply.middle.rounded()), "half of \(count(reply.count, "answer")) came sooner")) }
        }
        return facts
    }

    var span: String {
        guard let first = statistics.first, let last = statistics.last else { return "" }
        let day = Date.FormatStyle(date: .long, time: .omitted, calendar: statistics.calendar, timeZone: statistics.calendar.timeZone)
        let ends = (first.formatted(day), last.formatted(day))
        return ends.0 == ends.1 ? ends.0 : "\(ends.0) to \(ends.1)"
    }

    // MARK: The picture

    func picture(_ shape: Shape) throws -> Data {
        guard statistics.messages.total > 0 else { throw Exporter.Failure.nothing }
        let format = UIGraphicsImageRendererFormat()
        (format.scale, format.opaque) = (1, true)
        let data = UIGraphicsImageRenderer(size: shape.size, format: format).pngData { _ in draw(shape) }
        try Task.checkCancellation()
        return data
    }

    private func draw(_ shape: Shape) {
        let size = shape.size, edge: CGFloat = 80, foot: CGFloat = 70
        let paint = Painter(isPaper: false, unit: 2)
        paint.ground.setFill()
        UIRectFill(CGRect(origin: .zero, size: size))
        let gap: CGFloat = 90, isWide = shape == .wide, width = isWide ? (size.width - edge * 2 - gap) / 2 : size.width - edge * 2
        paint.mark(at: CGPoint(x: edge, y: edge - 30), height: 78)
        paint.text("UNBUBBLE", at: CGPoint(x: edge + 100, y: edge - 6), width: 400, 13, .bold, paint.soft, isMono: true)
        var y = edge + (shape == .tall ? 66 : 90)
        if let names { y += paint.text("\(names.them) and \(names.me)", at: CGPoint(x: edge, y: y), width: width, 17, .semibold, paint.ink, most: 1) + 12 }
        y += paint.text(statistics.messages.total.formatted(), at: CGPoint(x: edge, y: y), width: width, 58, .bold, paint.ink, most: 1)
        y += paint.text((statistics.messages.total == 1 ? "message, " : "messages, ") + span, at: CGPoint(x: edge, y: y), width: width, 13, .regular, paint.soft, most: 2) + 34
        y += share(paint, at: CGPoint(x: edge, y: y), width: width) + 40
        let bottom = size.height - edge - foot
        /// Two to a line, for as long as there is room for them.
        func pairs(at y: CGFloat, width: CGFloat) -> CGFloat {
            let half = (width - 50) / 2
            var line = y
            for start in stride(from: 0, to: min(6, facts().count), by: 2) where line + 96 < bottom {
                line += facts()[start..<min(start + 2, facts().count)].enumerated().map { fact(paint, $1, at: CGPoint(x: edge + CGFloat($0) * (half + 50), y: line), width: half) }.max()! + 26
            }
            return line
        }
        if isWide {
            y = pairs(at: y, width: width)
            if showsEmoji, y + 40 < bottom { emoji(paint, at: CGPoint(x: edge, y: y + 6), width: width) }
            var top = edge + 10
            for (title, chart) in charts() { top += self.chart(paint, title, chart, at: CGPoint(x: edge + width + gap, y: top), width: width, most: 215) + 34 }
        } else {
            let half = (width - 50) / 2, all = charts()
            if let first = all.first { y += chart(paint, first.title, first.chart, at: CGPoint(x: edge, y: y), width: width, most: 210) + 30 }
            y += all.dropFirst().enumerated().map { chart(paint, $1.title, $1.chart, at: CGPoint(x: edge + CGFloat($0) * (half + 50), y: y), width: half, most: 170) }.max()! + 30
            y = pairs(at: y, width: width)
            if showsEmoji, y + 40 < bottom { emoji(paint, at: CGPoint(x: edge, y: y), width: width) }
        }
        paint.text("Made with Unbubble\(statistics.hasGaps ? ". Part of this chat could not be read" : "")", at: CGPoint(x: edge, y: size.height - edge - 24), width: size.width - edge * 2, 11, .regular, paint.soft, most: 1)
    }

    /// The charts, each with what it is of.
    func charts() -> [(title: String, chart: SquareChart)] {
        [("Messages by month", .months(statistics.months, calendar: statistics.calendar)), ("By day of the week", .weekdays(statistics)), ("By hour", .hours(statistics))]
    }

    private func share(_ paint: Painter, at point: CGPoint, width: CGFloat) -> CGFloat {
        guard let percents = statistics.percents else { return paint.text("Who sent which message is not known.", at: point, width: width, 11, .regular, paint.soft) }
        let unit = paint.unit, height = 9 * unit, split = Double(statistics.messages.me) / Double(statistics.messages.me + statistics.messages.them)
        let cells = 40, pitch = width / CGFloat(cells), mine = min(statistics.messages.them > 0 ? cells - 1 : cells, max(statistics.messages.me > 0 ? 1 : 0, Int((split * Double(cells)).rounded())))
        for cell in 0..<cells {
            // Theirs is half as high, so the two are told apart without their shades.
            (cell < mine ? paint.ink : paint.soft).setFill()
            UIRectFill(CGRect(x: point.x + CGFloat(cell) * pitch, y: point.y + (cell < mine ? 0 : height / 2), width: pitch * 0.76, height: cell < mine ? height : height / 2))
        }
        let top = point.y + height + 5 * unit, half = width / 2 - 8 * unit
        func side(_ name: String, _ percent: Int, _ count: Int, x: CGFloat, isRight: Bool) -> CGFloat {
            paint.text("\(name) \(percent)%, \(count.formatted())", at: CGPoint(x: x, y: top), width: half, 12, .semibold, paint.ink, most: 2, isRight: isRight)
        }
        let tall = max(side(me, percents.me, statistics.messages.me, x: point.x, isRight: false), side(them, percents.them, statistics.messages.them, x: point.x + width - half, isRight: true))
        let unknown = statistics.messages.unknown
        let more = unknown == 0 ? 0 : paint.text("\(unknown.formatted()) more could be either's.", at: CGPoint(x: point.x, y: top + tall + 2 * unit), width: width, 10, .regular, paint.soft, most: 1) + 2 * unit
        return height + 5 * unit + tall + more
    }

    private func chart(_ paint: Painter, _ title: String, _ chart: SquareChart, at point: CGPoint, width: CGFloat, most: CGFloat = .infinity) -> CGFloat {
        let unit = paint.unit
        var y = point.y + paint.text(title.uppercased(), at: point, width: width, 9, .semibold, paint.soft, most: 1, isMono: true) + 7 * unit
        let room = SquareChart.Room(width: width, most: most, labels: 14 * unit)
        for square in chart.squares(in: room) {
            (square.level == 0 ? paint.empty : square.isPeak ? paint.signal : paint.ink(square.level)).setFill()
            UIRectFill(square.rect.offsetBy(dx: point.x, dy: y))
        }
        for label in chart.labels(in: room) { paint.label(label.text, at: CGPoint(x: point.x + label.at.x, y: y + label.at.y), 8, isLeading: label.isLeading) }
        y += chart.height(in: room) + 3 * unit
        y += paint.text(chart.summary, at: CGPoint(x: point.x, y: y), width: width, 10, .regular, paint.ink, most: 1)
        return y - point.y
    }

    private func fact(_ paint: Painter, _ fact: (title: String, value: String, detail: String), at point: CGPoint, width: CGFloat) -> CGFloat {
        var y = point.y
        y += paint.text(fact.title.uppercased(), at: point, width: width, 8, .semibold, paint.soft, most: 1, isMono: true) + paint.unit * 2
        y += paint.text(fact.value, at: CGPoint(x: point.x, y: y), width: width, 14, .semibold, paint.ink, most: 1) + paint.unit
        y += paint.text(fact.detail, at: CGPoint(x: point.x, y: y), width: width, 9.5, .regular, paint.soft, most: 1)
        return y - point.y
    }

    private func emoji(_ paint: Painter, at point: CGPoint, width: CGFloat) {
        let list = statistics.topEmoji.prefix(6)
        guard !list.isEmpty else { return }
        let step = width / 6
        for (place, item) in list.enumerated() { paint.text("\(item.text) \(item.count.formatted())", at: CGPoint(x: point.x + CGFloat(place) * step, y: point.y), width: step - 8, 13, .medium, paint.ink, most: 1) }
    }

    // MARK: The PDF

    /// One page: the numbers, the charts, who is who and how it was all counted.
    func pdf(to url: URL, paper: ExportOptions.Paper = .usual(), now: Date = Date()) throws {
        guard statistics.messages.total > 0 else { throw Exporter.Failure.nothing }
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [kCGPDFContextTitle as String: "Chat statistics", kCGPDFContextCreator as String: "Unbubble"]
        try UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: paper.size), format: format).writePDF(to: url) { context in
            PDFText.$shapes.withValue(PDFText.Shapes()) {
                context.beginPage()
                drawPage(paper.size, now)
            }
        }
        try Exporter.check(url, pages: 1)
        Exporter.protect(url)
    }

    private func drawPage(_ size: CGSize, _ now: Date) {
        let edge = Exporter.margin, paint = Painter(isPaper: true, unit: 1), width = size.width - edge * 2, gap: CGFloat = 26, half = (width - gap) / 2
        Exporter.mark(at: CGPoint(x: size.width - edge - 34, y: edge - 14), pitch: 1.9)
        var y = edge - 10
        y += paint.text("Chat statistics", at: CGPoint(x: edge, y: y), width: width - 50, 20, .bold, paint.ink, most: 1) + 3
        if let names { y += paint.text("\(names.them) and \(names.me)", at: CGPoint(x: edge, y: y), width: width - 50, 11.5, .semibold, paint.ink, most: 1) + 2 }
        let kinds = [statistics.reactions.total > 0 ? "\(statistics.reactions.total.formatted()) of them reactions" : nil,
                     statistics.attachments.total > 0 ? "\(statistics.attachments.total.formatted()) photos and files" : nil, statistics.words.total > 0 ? "\(statistics.words.total.formatted()) words" : nil].compactMap { $0 }
        y += paint.text("\(statistics.messages.total.formatted()) \(statistics.messages.total == 1 ? "message" : "messages"), \(span)\(kinds.isEmpty ? "" : ". " + kinds.joined(separator: ", ")).", at: CGPoint(x: edge, y: y), width: width - 50, 10, .regular, paint.soft, most: 3) + 11
        y += share(paint, at: CGPoint(x: edge, y: y), width: width) + 14
        // How it was counted is said whatever else there is room for, so its place is kept.
        let notes = "How this was counted. " + statistics.method(isRedacted: isRedacted).filter { names != nil || !$0.hasPrefix("The words list") }.joined(separator: " ")
            + (isRedacted ? " Something was redacted from this chat by the person exporting." : "")
        let tall = paint.height(notes, width: width, 7.5), foot = size.height - edge - tall - 12
        let all = charts()
        if let first = all.first { y += chart(paint, first.title, first.chart, at: CGPoint(x: edge, y: y), width: width, most: 112) + 13 }
        var lines: CGFloat = 0
        for (place, item) in all.dropFirst().enumerated() { lines = max(lines, chart(paint, item.title, item.chart, at: CGPoint(x: edge + CGFloat(place) * (half + gap), y: y), width: half, most: 86)) }
        y += lines + 13
        let third = (width - gap * 2) / 3
        for (place, item) in facts().enumerated() where y + CGFloat(place / 3) * 50 + 40 < foot { _ = fact(paint, item, at: CGPoint(x: edge + CGFloat(place % 3) * (third + gap), y: y + CGFloat(place / 3) * 50), width: third) }
        y += CGFloat((facts().count + 2) / 3) * 50 + 2
        func list(_ title: String, _ items: [ChatStatistics.Tally]) {
            guard !items.isEmpty, y + 34 < foot else { return }
            y += paint.text(title.uppercased(), at: CGPoint(x: edge, y: y), width: width, 8, .semibold, paint.soft, most: 1, isMono: true) + 2
            y += paint.text(items.map { "\($0.text)\u{00A0}\($0.count.formatted())" }.joined(separator: "   "), at: CGPoint(x: edge, y: y), width: width, 9.5, .regular, paint.ink, most: 2) + 8
        }
        if names != nil { list("Words used most", Array(statistics.topWords.prefix(12))) }
        if showsEmoji { list("Emoji used most", Array(statistics.topEmoji.prefix(10))) }
        paint.empty.setFill()
        UIRectFill(CGRect(x: edge, y: foot + 2, width: width, height: 0.7))
        paint.text(notes, at: CGPoint(x: edge, y: foot + 8), width: width, 7.5, .regular, paint.soft)
        paint.text("Made with Unbubble on \(now.formatted(Date.FormatStyle(date: .long, time: .shortened, timeZone: statistics.calendar.timeZone)))", at: CGPoint(x: edge, y: size.height - edge + 6), width: width, 8, .regular, paint.soft, most: 1)
    }

    // MARK: Files

    func file(_ shape: Shape, now: Date = Date()) throws -> ExportFile {
        let url = Exporter.destination(name(now), "png")
        do { try picture(shape).write(to: url) } catch { try? FileManager.default.removeItem(at: url); throw error }
        Exporter.protect(url)
        return ExportFile(url: url)
    }

    func file(paper: ExportOptions.Paper = .usual(), now: Date = Date()) throws -> ExportFile {
        let url = Exporter.destination(name(now), "pdf")
        do { try pdf(to: url, paper: paper, now: now) } catch { try? FileManager.default.removeItem(at: url); throw error }
        return ExportFile(url: url, pages: 1)
    }

    /// The file's own name says who it is about only when the page does.
    private func name(_ now: Date) -> String {
        "Unbubble - Chat statistics - \(names.map { Exporter.plainName($0.them).clipped(to: 100) + " - " } ?? "")\(Exporter.fixed("yyyy-MM-dd", zone: statistics.calendar.timeZone).string(from: now))"
    }
}

/// Words and squares on a page or a picture, in the app's own colours or in ink.
private struct Painter {
    let isPaper: Bool
    /// How many points of the canvas a point of type is.
    let unit: CGFloat

    var ground: UIColor { isPaper ? .white : UIColor(red: 5 / 255, green: 6 / 255, blue: 7 / 255, alpha: 1) }
    var ink: UIColor { isPaper ? UIColor(white: 0.08, alpha: 1) : UIColor(red: 228 / 255, green: 223 / 255, blue: 210 / 255, alpha: 1) }
    var soft: UIColor { isPaper ? UIColor(white: 0.36, alpha: 1) : UIColor(red: 185 / 255, green: 181 / 255, blue: 171 / 255, alpha: 1) }
    var empty: UIColor { isPaper ? UIColor(white: 0.9, alpha: 1) : mixed(.white, 0.08) }
    /// Darker on paper, where the app's cyan is hard to see.
    var signal: UIColor { isPaper ? UIColor(red: 0, green: 125 / 255, blue: 155 / 255, alpha: 1) : UIColor(red: 34 / 255, green: 211 / 255, blue: 238 / 255, alpha: 1) }

    /// UIRectFill puts a colour down as it is, see-through or not, so shades are mixed beforehand.
    func ink(_ level: Double) -> UIColor { mixed(ink, level) }

    private func mixed(_ color: UIColor, _ level: Double) -> UIColor {
        func parts(_ color: UIColor) -> [CGFloat] {
            var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0
            color.getRed(&red, green: &green, blue: &blue, alpha: nil)
            return [red, green, blue]
        }
        let mix = zip(parts(color), parts(ground)).map { $1 + ($0 - $1) * CGFloat(level) }
        return UIColor(red: mix[0], green: mix[1], blue: mix[2], alpha: 1)
    }

    private func attributes(_ size: CGFloat, _ weight: UIFont.Weight, _ color: UIColor, isMono: Bool, isRight: Bool, isCut: Bool) -> [NSAttributedString.Key: Any] {
        let style = NSMutableParagraphStyle()
        style.alignment = isRight ? .right : .left
        if isCut { style.lineBreakMode = .byTruncatingTail }
        return [.font: isMono ? UIFont.monospacedSystemFont(ofSize: size * unit, weight: weight) : .systemFont(ofSize: size * unit, weight: weight), .foregroundColor: color, .paragraphStyle: style]
    }

    func height(_ text: String, width: CGFloat, _ size: CGFloat) -> CGFloat {
        ceil(PDFText.Layout(NSAttributedString(string: text, attributes: attributes(size, .regular, ink, isMono: false, isRight: false, isCut: false)), width: width).height)
    }

    /// Draws it, made smaller when it is one line that doesn't fit, and says how high it came to.
    @discardableResult
    func text(_ text: String, at point: CGPoint, width: CGFloat, _ size: CGFloat, _ weight: UIFont.Weight, _ color: UIColor, most: Int = 0, isMono: Bool = false, isRight: Bool = false) -> CGFloat {
        var size = size
        func wide() -> CGFloat { (text as NSString).size(withAttributes: attributes(size, weight, color, isMono: isMono, isRight: false, isCut: false)).width }
        if most == 1 { let least = size * 0.6; while size > least, wide() > width { size *= 0.95 } }
        let style = attributes(size, weight, color, isMono: isMono, isRight: isRight, isCut: most == 1)
        let line = ceil((style[.font] as! UIFont).lineHeight), whole = ceil(PDFText.Layout(NSAttributedString(string: text, attributes: attributes(size, weight, color, isMono: isMono, isRight: isRight, isCut: false)), width: width).height)
        let height = most == 0 ? whole : min(whole, line * CGFloat(most) + 1)
        PDFText.block(text, in: CGRect(x: point.x, y: point.y, width: width, height: height + 1), style)
        return height
    }

    /// Around its middle, or beside it.
    func label(_ text: String, at point: CGPoint, _ size: CGFloat, isLeading: Bool) {
        let style: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: size * unit, weight: .medium), .foregroundColor: soft]
        let box = (text as NSString).size(withAttributes: style)
        PDFText.line(text, at: CGPoint(x: isLeading ? point.x : point.x - box.width / 2, y: point.y - box.height / 2), style)
    }

    func mark(at point: CGPoint, height: CGFloat) {
        let pitch = height / Logo.height, square = pitch * Logo.square
        for (row, line) in Logo.cells.enumerated() {
            for (column, cell) in line.enumerated() where cell != "." {
                (cell == "c" ? signal : cell == "g" ? mixed(soft, 0.6) : cell == "s" ? soft : ink).setFill()
                UIRectFill(CGRect(x: point.x + CGFloat(column) * pitch, y: point.y + (CGFloat(row) + Logo.top) * pitch, width: square, height: square))
            }
        }
    }
}
