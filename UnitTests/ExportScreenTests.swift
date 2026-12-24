import PDFKit
import XCTest
@testable import Unbubble

/// What the export screen stands on: presets, the preview, and what storage is used.
final class ExportScreenTests: XCTestCase {
    private func document(_ count: Int, _ options: ExportOptions) -> ExportDocument {
        let stamp = Exporter.fixed("yyyy-MM-dd'T'HH:mm:ssxxx")
        let messages = (0..<count).map { i -> ExportedMessage in
            let time = 1_750_000_000 + Double(i) * 3_600
            return ExportedMessage(time: time, stamp: stamp.string(from: Date(timeIntervalSince1970: time)), label: i % 2 == 0 ? "Alex Rivera" : "Jo Park",
                                   text: i == 1 ? "He said \"yes, really\",\nand left" : "message \(i)", kind: "Message")
        }
        let record = ExportRecord(chat: "Alex Rivera", messages: messages, sides: Sides(labels: ["alex rivera": 2, "jo park": 2], names: ["Alex Rivera"]),
                                  attachments: [:], unread: 0, capped: 0)
        return ExportDocument(record, options: options)
    }

    // MARK: Presets

    func testAPresetKeepsWhatWasTyped() {
        var options = ExportOptions()
        (options.caseName, options.exhibit, options.paper) = ("Smith v. Smith", "B", .a4)
        options.days = .init(from: "2026-01-01", to: "2026-02-01")
        XCTAssertEqual(options.preset, .simple)
        for preset in ExportOptions.Preset.allCases {
            let next = options.applying(preset)
            XCTAssertEqual(next.preset, preset)
            XCTAssertEqual([next.caseName, next.exhibit, next.paper.rawValue], ["Smith v. Smith", "B", "a4"])
            XCTAssertEqual(next.days, options.days)
        }
        XCTAssertEqual(options.applying(.court).applying(.simple), options)
        var changed = options.applying(.court)
        changed.closingPage = false
        XCTAssertNil(changed.preset)
        XCTAssertEqual(options.applying(.everything).format, .package)
    }

    /// Whatever was chosen on the export screen, one tap on a format gives today's file.
    func testOneTapIsStillTheUsualFile() throws {
        var options = ExportOptions().applying(.everything)
        (options.caseNumber, options.textSize, options.bates) = ("24-CV-1", .extraLarge, .init(prefix: "S"))
        for format in [ExportOptions.Format.csv, .pdf, .bundle, .text] {
            var usual = ExportOptions()
            usual.format = format
            XCTAssertEqual(options.usual(format), usual)
        }
        options.days = .init(from: "2026-01-01", to: "2026-02-01")
        XCTAssertEqual(options.usual(.csv).days, options.days)
        options.days = nil
        XCTAssertEqual(try Exporter.digest(document(4, options.usual(.csv))), try Exporter.digest(document(4, ExportOptions())))
    }

    // MARK: Preview

    func testThePreviewIsTheFilesOwnPages() throws {
        for preset in [ExportOptions.Preset.simple, .court, .everything] {
            let document = document(900, ExportOptions().applying(preset))
            guard case .pages(let data, let shown, let total, 1) = try ExportPreview.make(document) else { return XCTFail("no pages") }
            let preview = try XCTUnwrap(PDFDocument(data: data))
            XCTAssertEqual(preview.pageCount, shown)
            XCTAssertLessThan(shown, total)
            var options = document.options
            options.format = .pdf
            let made = try Exporter.file(self.document(900, options))
            defer { try? FileManager.default.removeItem(at: made.url) }
            let whole = try XCTUnwrap(PDFDocument(url: made.url))
            XCTAssertEqual(whole.pageCount, total)
            XCTAssertEqual(preview.page(at: 1)?.string, whole.page(at: 1)?.string)
            // The last page is shown too. In a package it says how to check the package.
            let last = preview.page(at: shown - 1)?.string
            if preset == .court { XCTAssertEqual(last, whole.page(at: total - 1)?.string) }
            if preset == .everything { XCTAssertTrue(last?.contains("Checking this record") == true) }
        }
    }

    func testATablePreview() throws {
        var options = ExportOptions()
        options.format = .csv
        guard case .table(let rows, let messages) = try ExportPreview.make(document(3, options)) else { return XCTFail("no table") }
        XCTAssertEqual(messages, 3)
        XCTAssertEqual(rows.count, 4)
        XCTAssertEqual(rows[0], Exporter.columns)
        XCTAssertEqual(rows[2][6], "He said \"yes, really\",\nand left")
        guard case .table(let first, _) = try ExportPreview.make(document(3_000, options)) else { return XCTFail("no table") }
        XCTAssertEqual(first.count, 41)
        XCTAssertTrue(first.allSatisfy { $0.count == 8 })
    }

    /// A preview never takes the place of a finished file that is waiting to be shared.
    func testAPreviewLeavesTheFinishedFileAlone() throws {
        for format in [ExportOptions.Format.text, .html, .json] {
            var options = ExportOptions()
            options.format = format
            let document = document(2_500, options), made = try Exporter.file(document).url
            defer { try? FileManager.default.removeItem(at: made) }
            let before = try Data(contentsOf: made)
            switch try ExportPreview.make(document) {
            case .web(let page, let isCut):
                XCTAssertEqual(format, .html)
                XCTAssertTrue(isCut && page.hasSuffix("</main>\n</body>\n</html>\n"))
            case .text(let text, let isCut):
                XCTAssertTrue(isCut)
                XCTAssertTrue(String(decoding: before, as: UTF8.self).hasPrefix(text))
            default: XCTFail("another kind")
            }
            XCTAssertEqual(try Data(contentsOf: made), before)
            XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: TemporaryFiles.messages.path).contains { $0.hasPrefix("preview") })
        }
    }

    // MARK: Storage

    func testStorageIsCountedByKind() throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        let export = folder.appending(path: "export"), notes = folder.appending(path: "notes"), exhibits = folder.appending(path: "exhibits.json")
        try FileManager.default.createDirectory(at: export.appending(path: "attachments"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: notes, withIntermediateDirectories: true)
        for (url, bytes) in [(export.appending(path: "messages.jsonl"), 100), (export.appending(path: "attachments/a.jpg"), 2_000), (notes.appending(path: "notes.jsonl"), 30), (exhibits, 4)] {
            try Data(count: bytes).write(to: url)
        }
        let use = StorageUse.measure(export: export, notes: notes, exhibits: exhibits)
        XCTAssertEqual([use.messages, use.photos, use.notes, use.exhibits], [100, 2_000, 30, 4])
        XCTAssertEqual(StorageUse.measure(export: folder.appending(path: "gone"), notes: folder.appending(path: "gone"), exhibits: folder.appending(path: "gone")).messages, 0)
        XCTAssertEqual(StorageUse.words(0), "Nothing")
    }
}
