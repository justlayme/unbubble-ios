import XCTest
@testable import Unbubble

final class OneSidedExportTests: XCTestCase {
    func testAllReceivedIsRefused() {
        XCTAssertEqual(OneSidedExport(mine: 0, theirs: 3_176)?.count, 3_176)
    }

    func testAllSentIsRefused() {
        XCTAssertEqual(OneSidedExport(mine: 37_285, theirs: 0)?.count, 37_285)
    }

    func testAConversationBothPeopleWroteIn() {
        XCTAssertNil(OneSidedExport(mine: 1, theirs: 5_000))
        XCTAssertNil(OneSidedExport(mine: 1_200, theirs: 900))
    }

    func testTheFiftyMessageLine() {
        XCTAssertNil(OneSidedExport(mine: 0, theirs: 49))
        XCTAssertNotNil(OneSidedExport(mine: 0, theirs: 50))
        XCTAssertNil(OneSidedExport(mine: 49, theirs: 0))
        XCTAssertNotNil(OneSidedExport(mine: 50, theirs: 0))
    }

    func testAnEmptyChatRaisesNothing() {
        XCTAssertNil(OneSidedExport(mine: 0, theirs: 0))
    }

    func testManyUnresolvedMessagesAreNotThisProblem() {
        // A group's other people read as unknown, not as one side missing.
        XCTAssertNil(OneSidedExport(mine: 0, theirs: 200, unknown: 400))
        XCTAssertNotNil(OneSidedExport(mine: 0, theirs: 200, unknown: 3))
    }

    func testTheMessageSaysWhereToLook() {
        let text = OneSidedExport(mine: 0, theirs: 500)!.localizedDescription
        XCTAssertEqual(text, OneSidedExport.message)
        XCTAssertTrue(text.contains("Settings > Contacts > My Info"))
        XCTAssertTrue(text.contains("one contact card"))
    }

    /// The shape of the real failure: Shortcuts named every author from one contact
    /// card, so both people carry the contact's name.
    func testOneNameForBothPeopleIsRefused() {
        let sides = Sides(labels: ["trisha"], recipients: ["Trisha"], chat: "Trisha")
        let labels = ["trisha": 3_176]
        let mine = labels.reduce(0) { $0 + (sides.side(of: $1.key) == .me ? $1.value : 0) }
        let theirs = labels.reduce(0) { $0 + (sides.side(of: $1.key) == .them ? $1.value : 0) }
        XCTAssertNotNil(OneSidedExport(mine: mine, theirs: theirs))
    }

    func testTwoNamedPeopleAreNotRefused() {
        let sides = Sides(labels: ["me", "trisha"], recipients: ["Trisha"], chat: "Trisha")
        let labels = ["me": 1_500, "trisha": 1_676]
        let mine = labels.reduce(0) { $0 + (sides.side(of: $1.key) == .me ? $1.value : 0) }
        let theirs = labels.reduce(0) { $0 + (sides.side(of: $1.key) == .them ? $1.value : 0) }
        XCTAssertEqual(mine, 1_500)
        XCTAssertEqual(theirs, 1_676)
        XCTAssertNil(OneSidedExport(mine: mine, theirs: theirs))
    }
}
