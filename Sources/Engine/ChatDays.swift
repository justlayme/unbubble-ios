import Foundation

/// Which days a chat has messages on, and where each begins in it: for the day headers, the
/// calendar, and a jump to a date. Made in one pass over the messages, which are in order.
struct ChatDays: Sendable {
    struct Day: Identifiable, Equatable, Sendable {
        /// Its first moment, in the reader's calendar.
        let start: Date
        /// The place in the chat of its first message, and how many there are.
        let first: Int
        fileprivate(set) var count: Int
        var id: Int { first }
        var range: Range<Int> { first..<(first + count) }
    }

    /// One month of the calendar, with every one of its days, busy or not.
    struct Month: Identifiable, Sendable {
        let start: Date
        /// The empty squares before the first of the month, in a week that begins where the reader's does.
        let blanks: Int
        let days: [Cell]
        let count: Int
        var id: Date { start }

        struct Cell: Identifiable, Sendable {
            let date: Date
            let number: Int
            /// Nil on a day without messages.
            let day: Day?
            var id: Int { number }
        }
    }

    private(set) var days: [Day] = []
    let calendar: Calendar
    /// The most messages on one day, which the calendar's shades are measured by.
    let busiest: Int

    init(_ messages: [ExportedMessage], calendar: Calendar = .current) {
        self.calendar = calendar
        var end = -TimeInterval.infinity
        for (index, message) in messages.enumerated() {
            if message.time < end { days[days.count - 1].count += 1; continue }
            let date = Date(timeIntervalSince1970: message.time), start = calendar.startOfDay(for: date)
            end = Self.end(of: start, calendar).timeIntervalSince1970
            days.append(Day(start: start, first: index, count: 1))
        }
        busiest = days.reduce(0) { max($0, $1.count) }
    }

    /// Where the next day begins. Days have 23 hours, or 25, when the clocks change, and Samoa
    /// went from December 29 to 31 in 2011, of which the calendar makes one day of 48.
    private static func end(of start: Date, _ calendar: Calendar) -> Date {
        let end = calendar.dateInterval(of: .day, for: start)?.end ?? start.addingTimeInterval(86_400)
        if end > start, calendar.isDate(end.addingTimeInterval(-1), inSameDayAs: start), !calendar.isDate(end, inSameDayAs: start), end.timeIntervalSince(start) < 100_000 { return end }
        var low = 0.0, high = 180_000.0
        while high - low > 1 {
            let middle = ((low + high) / 2).rounded(.down)
            if calendar.component(.day, from: start.addingTimeInterval(middle)) == calendar.component(.day, from: start) { low = middle } else { high = middle }
        }
        return start.addingTimeInterval(high)
    }

    /// The day a message is on.
    func day(of index: Int) -> Day? {
        let at = place { $0.first > index } - 1
        return days.indices.contains(at) && days[at].range.contains(index) ? days[at] : nil
    }

    /// The day itself, or the next one with a message, or else the last there is.
    func nearest(to date: Date) -> Day? {
        let start = calendar.startOfDay(for: date), at = place { $0.start >= start }
        return at < days.count ? days[at] : days.last
    }

    /// The first day in the order for which this is true, by halving: they are in order.
    private func place(_ isPast: (Day) -> Bool) -> Int {
        var low = 0, high = days.count
        while low < high {
            let middle = (low + high) / 2
            if isPast(days[middle]) { high = middle } else { low = middle + 1 }
        }
        return low
    }

    /// Every month from the first message to the last, those with nothing in them too.
    func months() -> [Month] {
        guard let first = days.first?.start, let last = days.last?.start,
              var month = calendar.dateInterval(of: .month, for: first)?.start else { return [] }
        var months: [Month] = [], at = 0
        while month <= last {
            let numbers = calendar.range(of: .day, in: .month, for: month) ?? 1..<29
            // By the number each day has: Samoa's December of 2011 had no 30, and counting days
            // from the first of it comes out one off after that.
            let next = calendar.date(byAdding: .month, value: 1, to: month).flatMap { calendar.dateInterval(of: .month, for: $0)?.start } ?? .distantFuture
            var busy: [Int: Day] = [:]
            while at < days.count, days[at].start < next { busy[calendar.component(.day, from: days[at].start)] = days[at]; at += 1 }
            let cells = numbers.map { number in
                Month.Cell(date: busy[number]?.start ?? calendar.date(byAdding: .day, value: number - numbers.lowerBound, to: month) ?? month, number: number, day: busy[number])
            }
            let count = busy.values.reduce(0) { $0 + $1.count }
            let blanks = (calendar.component(.weekday, from: month) - calendar.firstWeekday + 7) % 7
            months.append(Month(start: month, blanks: blanks, days: cells, count: count))
            guard next > month else { break }
            month = next
        }
        return months
    }
}
