import CoreGraphics
import Foundation

/// A chart in the app's squares, laid out once: the screen, the picture and the PDF all draw
/// these same rectangles, so no two of them can show the same numbers differently.
struct SquareChart: Sendable, Equatable {
    struct Bar: Sendable, Equatable, Identifiable {
        let id: Int
        /// What stands under it, or "" for none, and what it is called in full.
        let label: String
        let name: String
        let count: Int
    }

    struct Square: Equatable {
        let bar: Int
        let rect: CGRect
        /// From 0, nothing there, to 1, the most there is.
        let level: Double
        /// When it is drawn in, from 0 to 1.
        let turn: Double
        let isPeak: Bool
    }

    struct Label: Equatable {
        let text: String
        /// Where its middle is, or its left edge.
        let at: CGPoint
        let isLeading: Bool
    }

    let bars: [Bar]
    /// Set for a chart of rows, one square to a bar: how many are in a row, what each row is
    /// called, and how many squares the first row begins with that stand for nothing.
    private(set) var perRow: Int?
    private(set) var rows: [String] = []
    private(set) var blanks = 0
    let most: Int
    /// The first of the largest, which stands out.
    let peak: Int?

    /// "in" a month, "on" a day, "at" an hour.
    let word: String

    /// Columns, side by side.
    init(_ bars: [Bar], word: String = "in") {
        (self.bars, self.word) = (bars, word)
        let most = bars.map(\.count).max() ?? 0
        self.most = most
        peak = most > 0 ? bars.firstIndex { $0.count == most } : nil
    }

    /// Rows of twelve months. Up to two years are columns, which are easier to compare.
    static func months(_ months: [ChatStatistics.Month], calendar: Calendar) -> SquareChart {
        let long = Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone).month(.wide).year(), short = Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone).month(.narrow)
        let isLong = months.count > 24
        let bars = months.enumerated().map { index, month in
            Bar(id: index, label: isLong || months.count <= 14 || index % 2 == 0 ? month.start.formatted(short) : "", name: month.start.formatted(long), count: month.messages.total)
        }
        var chart = SquareChart(bars)
        guard isLong, let first = months.first?.start, let last = months.last?.start else { return chart }
        chart.perRow = 12
        chart.blanks = calendar.component(.month, from: first) - 1
        chart.rows = (calendar.component(.year, from: first)...calendar.component(.year, from: last)).map(String.init)
        return chart
    }

    static func weekdays(_ statistics: ChatStatistics) -> SquareChart {
        SquareChart(statistics.weekOrder.enumerated().map { place, day in
            Bar(id: place, label: statistics.calendar.shortWeekdaySymbols[day], name: statistics.weekdayNames[day], count: statistics.weekdays[day].total)
        }, word: "on")
    }

    static func hours(_ statistics: ChatStatistics) -> SquareChart {
        SquareChart(statistics.hours.enumerated().map { hour, split in
            Bar(id: hour, label: hour % 6 == 0 ? statistics.hourName(hour) : "", name: statistics.hourName(hour), count: split.total)
        }, word: "at")
    }

    // MARK: Laying it out

    /// A column is this many squares when it is the highest.
    static let high = 10

    /// The room a chart is laid out in: how wide it is, how high it may be, and how high the
    /// names under it are.
    struct Room: Equatable, Sendable {
        var width: CGFloat
        var most: CGFloat = .infinity
        var labels: CGFloat = 14
    }

    /// How high it comes to be.
    func height(in room: Room) -> CGFloat { (perRow == nil ? columnHeight(room) : rowStep(room) * CGFloat(rows.count)) + room.labels }

    /// The width of the years beside the rows, in squares.
    private static let margin: CGFloat = 2
    private func step(_ room: Room) -> CGFloat { room.width / (perRow.map { CGFloat($0) + Self.margin } ?? CGFloat(max(bars.count, 1))) }
    /// Rows of squares, or of something flatter where the room is wide or there are many years.
    private func rowStep(_ room: Room) -> CGFloat { min(34, step(room), (room.most - room.labels) / CGFloat(max(rows.count, 1))) }
    private func columnHeight(_ room: Room) -> CGFloat { min(160, max(90, room.width * 0.34), max(40, room.most - room.labels)) }

    /// How much of a column is lit, in squares. Whatever is not nothing shows.
    func lit(_ bar: Bar) -> Double { most == 0 ? 0 : Double(bar.count) / Double(most) * Double(Self.high) }

    func squares(in room: Room) -> [Square] {
        var squares: [Square] = []
        let step = step(room)
        if let perRow {
            let tall = rowStep(room), gap = min(step, tall) * 0.2
            for (index, bar) in bars.enumerated() {
                let place = index + blanks, share = most > 0 ? (Double(bar.count) / Double(most)).squareRoot() : 0
                squares.append(Square(bar: index, rect: CGRect(x: (CGFloat(place % perRow) + Self.margin) * step, y: CGFloat(place / perRow) * tall, width: step - gap, height: tall - gap),
                                      level: bar.count == 0 ? 0 : 0.2 + 0.8 * share, turn: Double(index) / Double(max(bars.count, 1)), isPeak: index == peak))
            }
            return squares
        }
        guard !bars.isEmpty else { return [] }
        let wide = min(step * 0.8, 44), tall = columnHeight(room) / CGFloat(Self.high)
        for (index, bar) in bars.enumerated() {
            let lit = lit(bar), x = CGFloat(index) * step + (step - wide) / 2
            for square in 0..<Self.high {
                // The last one lit is as high as what is left over, so a column's height is its count.
                let share = min(1, max(0, lit - Double(square))), box = tall * 0.8, top = CGFloat(Self.high - square) * tall
                if share < 1 { squares.append(Square(bar: index, rect: CGRect(x: x, y: top - box, width: wide, height: box), level: 0, turn: 0, isPeak: false)) }
                if share > 0 {
                    let height = max(1.5, box * share)
                    squares.append(Square(bar: index, rect: CGRect(x: x, y: top - height, width: wide, height: height), level: 1, turn: Double(square) / Double(Self.high), isPeak: index == peak))
                }
            }
        }
        return squares
    }

    /// The names under the columns, or under and beside the rows.
    func labels(in room: Room) -> [Label] {
        let step = step(room)
        if let perRow {
            let tall = rowStep(room), every = max(1, Int((room.labels / tall).rounded(.up))), gap = min(step, tall) * 0.2
            return rows.enumerated().filter { $0.offset % every == 0 }.map { Label(text: $1, at: CGPoint(x: 0, y: CGFloat($0) * tall + (tall - gap) / 2), isLeading: true) }
                + (0..<perRow).compactMap { month in
                    bars.first { ($0.id + blanks) % perRow == month }.map { Label(text: $0.label, at: CGPoint(x: (CGFloat(month) + Self.margin) * step + (step - gap) / 2, y: tall * CGFloat(rows.count) + room.labels / 2), isLeading: false) }
                }
        }
        return bars.filter { !$0.label.isEmpty }.map { bar in
            // "12 AM" is wider than the first of 24 columns, and must not stick out.
            let isLeading = bar.id == 0 && bars.count > 12 && bar.label.count > 1
            return Label(text: bar.label, at: CGPoint(x: isLeading ? step * 0.1 : (CGFloat(bar.id) + 0.5) * step, y: columnHeight(room) + room.labels / 2), isLeading: isLeading)
        }
    }

    /// The bar at a point, for a finger: the whole column answers, not only its lit part.
    func bar(at point: CGPoint, in room: Room) -> Int? {
        let step = step(room)
        if let perRow {
            let column = Int((point.x / step - Self.margin).rounded(.down)), row = Int((point.y / rowStep(room)).rounded(.down)), index = row * perRow + column - blanks
            return column >= 0 && column < perRow && row >= 0 && bars.indices.contains(index) ? index : nil
        }
        let index = Int((point.x / step).rounded(.down))
        return bars.indices.contains(index) ? index : nil
    }

    /// The same in one sentence, for whoever can't see it, and for its caption.
    var summary: String {
        guard let peak else { return "No messages" }
        return "Most \(word) \(bars[peak].name): \(bars[peak].count.formatted())"
    }
}
