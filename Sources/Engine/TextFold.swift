import Foundation

/// Text as search and redaction compare it: without capitals, accents, vowel marks, hidden
/// characters or the many shapes of one dash. "José" is "jose", "ＡＢＣ" is "abc", "٣" is "3",
/// カ is か and أحمد is احمد. Letters that are only alike stay apart.
enum TextFold {
    /// What one character comes to. Nothing for a mark that only changes the one before it.
    @inline(__always)
    static func fold(_ scalar: Unicode.Scalar, _ body: (UInt32) -> Void) {
        let v = scalar.value
        if v < 0x80 { return body(v >= 0x41 && v <= 0x5A ? v + 32 : v == 9 || v == 10 || v == 13 ? 32 : v) }
        if v < 0x2100 { return table[Int(v)].forEach(body) }
        switch v {
        case 0x3000: body(32)
        case 0x30A1...0x30F6: body(v - 0x60)
        case 0x3040...0xD7A3, 0x20000...0x3FFFF: body(v)
        case 0xFE00...0xFE0F, 0xFEFF, 0x1F3FB...0x1F3FF, 0xE0000...0xE0FFF: break
        case 0xF900...0xFAFF, 0xFB00...0xFDFF, 0xFE70...0xFEFC, 0xFF01...0xFFEE, 0x1D400...0x1D7FF:
            for part in String(scalar).precomposedStringWithCompatibilityMapping.unicodeScalars { if part == scalar { body(v) } else { fold(part, body) } }
        default: body(v)
        }
    }

    /// Everything before the CJK blocks, worked out once.
    private static let table: [[UInt32]] = (0..<UInt32(0x2100)).map { v in
        guard let scalar = Unicode.Scalar(v) else { return [] }
        if let known = known[v] { return known }
        // Thai and the scripts beside it write their vowels as marks: those are letters there.
        if (0x0900...0x109F).contains(v) || (0x1780...0x17FF).contains(v) { return [v] }
        if scalar.properties.isWhitespace { return [32] }
        switch scalar.properties.generalCategory {
        case .nonspacingMark, .enclosingMark, .format, .control: return []
        default: break
        }
        return String(scalar).decomposedStringWithCompatibilityMapping.lowercased().unicodeScalars.flatMap { part -> [UInt32] in
            if let known = Self.known[part.value] { return known }
            return part.properties.generalCategory == .nonspacingMark ? [] : [part.value]
        }
    }

    private static let known: [UInt32: [UInt32]] = {
        var known: [UInt32: [UInt32]] = [
            0xDF: [0x73, 0x73], 0x1E9E: [0x73, 0x73], 0xE6: [0x61, 0x65], 0xC6: [0x61, 0x65], 0x153: [0x6F, 0x65], 0x152: [0x6F, 0x65],
            0xF8: [0x6F], 0xD8: [0x6F], 0x142: [0x6C], 0x141: [0x6C], 0x111: [0x64], 0x110: [0x64], 0x131: [0x69], 0x3C2: [0x3C3],
            // Arabic: the forms of alef, ya and kaf that people type for one another, and tatweel.
            0x622: [0x627], 0x623: [0x627], 0x625: [0x627], 0x671: [0x627], 0x649: [0x64A], 0x6CC: [0x64A], 0x626: [0x64A], 0x624: [0x648],
            0x629: [0x647], 0x6A9: [0x643], 0x640: [],
        ]
        for quote in [0x2018, 0x2019, 0x201B, 0x2BC, 0x60, 0xB4] as [UInt32] { known[quote] = [0x27] }
        for quote in [0x201C, 0x201D, 0x201E, 0x201F] as [UInt32] { known[quote] = [0x22] }
        for dash in 0x2010...0x2015 as ClosedRange<UInt32> { known[dash] = [0x2D] }
        for digit in 0..<10 as Range<UInt32> { (known[0x660 + digit], known[0x6F0 + digit]) = ([0x30 + digit], [0x30 + digit]) }
        return known
    }()

    static func folded(_ text: String) -> [UInt32] {
        var found: [UInt32] = []
        found.reserveCapacity(text.utf8.count)
        for scalar in text.unicodeScalars { fold(scalar) { found.append($0) } }
        return found
    }

    /// The same, with the place each came from.
    struct Mapped {
        var units: [UInt32] = []
        var at: [String.Index] = []
        let text: String

        init(_ text: String) {
            self.text = text
            var index = text.unicodeScalars.startIndex
            let scalars = text.unicodeScalars
            while index < scalars.endIndex {
                fold(scalars[index]) { units.append($0); at.append(index) }
                index = scalars.index(after: index)
            }
        }

        /// The stretch of the text that units `from ..< to` stand for, with the marks on its last letter.
        func range(_ from: Int, _ to: Int) -> Range<String.Index> {
            at[from]..<(to < at.count ? (at[to] == at[to - 1] ? text.unicodeScalars.index(after: at[to]) : at[to]) : text.unicodeScalars.endIndex)
        }
    }

    // MARK: Finding words

    /// Every place `phrase` is written, whatever its capitals, accents and spacing. A phone
    /// number is found however it is spaced out, with or without its country code.
    static func ranges(of phrase: Phrase, in text: String) -> [Range<String.Index>] {
        guard !phrase.units.isEmpty else { return [] }
        let mapped = Mapped(text)
        return ranges(of: phrase, in: mapped)
    }

    static func ranges(of phrase: Phrase, in mapped: Mapped) -> [Range<String.Index>] {
        var found: [Range<String.Index>] = []
        let units = mapped.units, wanted = phrase.units, first = wanted[0]
        var start = 0
        while start < units.count {
            guard units[start] == first else { start += 1; continue }
            // A run of spaces, or a new line, is one space.
            var here = start, there = 0
            while there < wanted.count, here < units.count, units[here] == wanted[there] {
                if wanted[there] == 32 { while here + 1 < units.count, units[here + 1] == 32 { here += 1 } }
                here += 1
                there += 1
            }
            if there == wanted.count { found.append(mapped.range(start, here)); start = here } else { start += 1 }
        }
        if let digits = phrase.digits { found += numbers(digits, in: mapped) }
        return merged(found)
    }

    struct Phrase: Sendable, Equatable {
        let units: [UInt32]
        /// The digits that tell a phone number, when it is one.
        let digits: [UInt32]?

        init(_ text: String) {
            var units: [UInt32] = []
            for unit in TextFold.folded(text) where !(unit == 32 && (units.isEmpty || units.last == 32)) { units.append(unit) }
            while units.last == 32 { units.removeLast() }
            self.units = units
            let digits = units.filter { $0 >= 0x30 && $0 <= 0x39 }
            let isNumber = digits.count >= 7 && digits.count <= 15 && units.allSatisfy { ($0 >= 0x30 && $0 <= 0x39) || TextFold.between.contains($0) }
            self.digits = isNumber ? Array(digits.suffix(10)) : nil
        }
    }

    /// What stands between the digits of a phone number.
    private static let between: Set<UInt32> = [0x20, 0x28, 0x29, 0x2B, 0x2D, 0x2E, 0x2F]

    private static func numbers(_ wanted: [UInt32], in mapped: Mapped) -> [Range<String.Index>] {
        var found: [Range<String.Index>] = [], run: [Int] = []
        let units = mapped.units
        func close() {
            defer { run = [] }
            guard run.count >= wanted.count else { return }
            var start = 0
            while start + wanted.count <= run.count {
                guard zip(wanted, run[start...]).allSatisfy({ $0 == units[$1] }) else { start += 1; continue }
                // A country code goes with the number.
                var first = start <= 3 ? run[0] : run[start]
                if start <= 3, first > 0, units[first - 1] == 0x2B { first -= 1 }
                found.append(mapped.range(first, run[start + wanted.count - 1] + 1))
                start += wanted.count
            }
        }
        for (index, unit) in units.enumerated() {
            if unit >= 0x30, unit <= 0x39 {
                if let last = run.last, index - last > 4 { close() }
                run.append(index)
            } else if !between.contains(unit) { close() }
        }
        close()
        return found
    }

    static func merged(_ ranges: [Range<String.Index>]) -> [Range<String.Index>] {
        var merged: [Range<String.Index>] = []
        for range in ranges.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if let last = merged.last, range.lowerBound <= last.upperBound { merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, range.upperBound) } else { merged.append(range) }
        }
        return merged
    }

    // MARK: Splitting into words

    /// The words of a text for the search index, with a space between them. Chinese, Japanese,
    /// Thai and their neighbours are written without spaces, so each of their characters is a
    /// word of its own, and what is looked for is those words in a row. An Arabic "the" is left
    /// off, so الكتاب is found by كتاب.
    static func words(_ text: String) -> [String] {
        var words: [String] = [], word: [UInt32] = []
        func close() {
            guard !word.isEmpty else { return }
            if word.count >= 4, word[0] == 0x627, word[1] == 0x644 { word.removeFirst(2) }
            else if word.count >= 5, word[0] == 0x648, word[1] == 0x627, word[2] == 0x644 { word.removeFirst(3) }
            words.append(string(word))
            word.removeAll(keepingCapacity: true)
        }
        for scalar in text.unicodeScalars {
            fold(scalar) { unit in
                switch kind(unit) {
                case .letter: word.append(unit)
                case .alone: close(); words.append(string([unit]))
                case .joiner: break
                case .space: close()
                }
            }
        }
        close()
        return words
    }

    private enum Kind { case letter, alone, joiner, space }

    @inline(__always)
    private static func kind(_ unit: UInt32) -> Kind {
        if unit < 0x80 { return (unit >= 0x30 && unit <= 0x39) || (unit >= 0x61 && unit <= 0x7A) ? .letter : unit == 0x27 ? .joiner : .space }
        switch unit {
        case 0x0E00...0x0EFF, 0x1000...0x109F, 0x1780...0x17FF: return .alone
        case 0x3005...0x3007, 0x3041...0x3096, 0x3099...0x309F, 0x30F7...0x312F, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0x20000...0x3FFFF: return .alone
        case 0x1F000...0x1FAFF, 0x2600...0x27BF, 0x2B00...0x2BFF: return .alone
        case 0xAC00...0xD7A3: return .letter
        default:
            guard let scalar = Unicode.Scalar(unit) else { return .space }
            return scalar.properties.isAlphabetic || scalar.properties.numericType != nil || scalar.properties.generalCategory == .spacingMark
                || scalar.properties.generalCategory == .nonspacingMark ? .letter : .space
        }
    }

    private static func string(_ units: [UInt32]) -> String {
        var view = String.UnicodeScalarView()
        for unit in units { if let scalar = Unicode.Scalar(unit) { view.append(scalar) } }
        return String(view)
    }
}
