import XCTest
@testable import Unbubble

/// A phone's messages, and the Shortcut that hands them over, for tests of the engine.
@MainActor
final class MadeUpPhone {
    struct Sent {
        let time: TimeInterval
        let sender: String
        let text: String
        var chat = "Alex Rivera"
        var kind = "Message"
    }

    var sent: [Sent] = []
    var windows: [(from: TimeInterval, to: TimeInterval)] = []
    /// Ends the run before it answers window number so-and-so.
    var stopsAt: Int?
    var chat = "Alex Rivera"
    private let clock = Exporter.fixed("yyyy-MM-dd HH:mm:ss")
    private let stamp = Exporter.fixed("yyyy-MM-dd'T'HH:mm:ssxxx")

    func post(_ engine: ExportEngine, _ path: String, _ body: [String: String]) async throws -> [String: Any] {
        let data = try JSONSerialization.data(withJSONObject: body)
        let reply = await engine.receive(.init(path: "/unbubble/\(path)", headers: ["x-unbubble-token": "plan"], body: data, file: nil))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: reply) as? [String: Any])
    }

    /// One run of the Shortcut. False when it stopped on the way.
    @discardableResult
    func run(_ engine: ExportEngine) async throws -> Bool {
        windows = []
        var next = try await post(engine, "begin", ["conversationName": chat, "shortcutVersion": "5"])
        for turn in 0..<2_000 {
            guard next["next"] as? String == "batch" else {
                _ = try await post(engine, "finalize", [:])
                return true
            }
            let from = try XCTUnwrap(clock.date(from: next["wf"] as? String ?? "")).timeIntervalSince1970
            let to = try XCTUnwrap(clock.date(from: next["wt"] as? String ?? "")).timeIntervalSince1970
            windows.append((from, to))
            if turn == stopsAt { return false }
            let found = sent.filter { $0.time > from && $0.time < to }
            func column(_ value: (Sent) -> String) -> String { found.map(value).joined(separator: "\u{241E}") }
            next = try await post(engine, "batch", [
                "n": "\(found.count)", "t": column { stamp.string(from: Date(timeIntervalSince1970: $0.time)) }, "s": column(\.sender), "b": column(\.text),
                "ty": column(\.kind), "c": column(\.chat), "bs": stamp.string(from: Date(timeIntervalSince1970: from)), "be": stamp.string(from: Date(timeIntervalSince1970: to))])
            if "\(next["hop"] ?? 0)" == "1", next["next"] as? String == "batch" { next = try await post(engine, "begin", ["conversationName": chat]) }
        }
        XCTFail("the read never ended")
        return false
    }
}
