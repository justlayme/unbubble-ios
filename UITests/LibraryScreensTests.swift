import XCTest

/// The screens 1.5 added: saved chats, reading and searching a chat, bookmarks, redactions,
/// names and notes. Each goes through the accessibility audit at the usual and the largest text.
final class LibraryScreensTests: ScreenTests {
    private func finished(_ textSize: String? = nil) throws -> XCUIApplication {
        let app = launch(["-ub-clear", "-ub-added", "-ub-token", token], textSize: textSize)
        XCTAssertTrue(app.staticTexts["Opening Shortcuts"].waitForExistence(timeout: 10))
        try play(app, messages: 90, finish: true)
        XCTAssertTrue(app.buttons["CSV"].waitForExistence(timeout: 10))
        return app
    }

    private func open(_ title: String, in app: XCUIApplication) {
        let row = app.buttons[title].firstMatch
        bring(row, into: app)
        row.tap()
    }

    private func check(_ app: XCUIApplication, _ screen: String) {
        fits(app, screen)
        audit(app, screen)
        attach(app, screen)
    }

    /// A finished chat stays when the next one is begun, opens again, and can be deleted and brought back.
    func testAChatIsKeptAndComesBack() throws {
        let app = try finished()
        open("Export another chat", in: app)
        XCTAssertTrue(app.buttons["Start export"].waitForExistence(timeout: 5))
        check(app, "home with a saved chat")
        open("Saved chats", in: app)
        let row = app.descendants(matching: .any)["chat-row"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        check(app, "saved chats")
        row.tap()
        XCTAssertTrue(app.buttons["CSV"].waitForExistence(timeout: 10))
        confirm(app, deleting: "Delete this export and start over")
        XCTAssertTrue(app.buttons["Undo"].waitForExistence(timeout: 5))
        app.buttons["Undo"].tap()
        XCTAssertTrue(app.buttons["CSV"].waitForExistence(timeout: 10), "it is back, and open")
    }

    func testReadingAndSearching() throws { try reading(nil, tag: "") }
    func testReadingAndSearchingAtLargestText() throws { try reading(largest, tag: ", AX5") }

    private func reading(_ textSize: String?, tag: String) throws {
        let app = try finished(textSize)
        open("Read and search this chat", in: app)
        XCTAssertTrue(app.buttons["message"].firstMatch.waitForExistence(timeout: 10))
        attach(app, "the chat" + tag)
        audit(app, "the chat" + tag)
        app.buttons["reader-search"].tap()
        let field = app.descendants(matching: .any)["search-field"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("zzqqxx")
        XCTAssertTrue(app.staticTexts["No messages found"].waitForExistence(timeout: 20))
        check(app, "nothing found" + tag)
        // Something that is there, one result after another.
        app.buttons["Clear the search"].tap()
        field.tap()
        field.typeText("message 8")
        let hit = app.descendants(matching: .any)["hit"].firstMatch
        XCTAssertTrue(hit.waitForExistence(timeout: 20))
        hit.tap()
        let place = app.staticTexts["find-place"]
        XCTAssertTrue(place.waitForExistence(timeout: 5))
        let before = place.label
        check(app, "a result in the chat" + tag)
        app.buttons["Previous result"].tap()
        let moved = expectation(for: NSPredicate(format: "label != %@", before), evaluatedWith: place)
        wait(for: [moved], timeout: 5)
        app.buttons["Next result"].tap()
        XCTAssertTrue(place.wait(for: \.label, toEqual: before, timeout: 5))
        app.buttons["End the search"].tap()
        XCTAssertTrue(place.waitForNonExistence(timeout: 5))
    }

    /// Any day with a message on it is two taps away, and so are both ends.
    func testGoingToADay() throws { try goingToADay(nil, tag: "") }
    func testGoingToADayAtLargestText() throws { try goingToADay(largest, tag: ", AX5") }

    private func goingToADay(_ textSize: String?, tag: String) throws {
        let app = try finished(textSize)
        open("Read and search this chat", in: app)
        let day = app.buttons["reader-day"]
        XCTAssertTrue(day.waitForExistence(timeout: 10))
        app.buttons["Go to"].tap()
        app.buttons["First message"].tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier == 'message' AND label CONTAINS 'message 89,'")).firstMatch.waitForExistence(timeout: 5), "the oldest is in sight")
        let oldest = day.value as? String
        day.tap()
        let first = app.buttons["day"].firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        check(app, "the calendar" + tag)
        app.buttons.matching(identifier: "day").allElementsBoundByIndex.last { $0.isHittable }?.tap()
        XCTAssertTrue(day.waitForExistence(timeout: 5))
        XCTAssertNotEqual(day.value as? String, oldest)
        app.buttons["Go to"].tap()
        app.buttons["Last message"].tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier == 'message' AND label CONTAINS 'message 0,'")).firstMatch.waitForExistence(timeout: 5))
    }

    /// Holding a message opens what can be done with it, and a bookmark can be gone back to.
    func testHoldingAMessage() throws {
        let app = try finished()
        open("Read and search this chat", in: app)
        let message = app.buttons.matching(NSPredicate(format: "identifier == 'message' AND label CONTAINS 'message 1,'")).firstMatch
        XCTAssertTrue(message.waitForExistence(timeout: 10))
        message.press(forDuration: 1)
        XCTAssertTrue(app.buttons["Copy"].waitForExistence(timeout: 5))
        for title in ["Bookmark", "Label", "Note", "Details", "Leave this message out of files"] { XCTAssertTrue(app.buttons[title].exists, title) }
        attach(app, "a message held")
        app.buttons["Bookmark"].tap()
        app.buttons["Go to"].tap()
        app.buttons["Bookmarks"].tap()
        XCTAssertTrue(app.staticTexts["1 bookmark"].waitForExistence(timeout: 5))
        check(app, "bookmarks")
        app.descendants(matching: .any)["hit"].firstMatch.tap()
        XCTAssertTrue(app.buttons["reader-day"].waitForExistence(timeout: 5))
    }

    func testStatistics() throws { try statistics(nil, tag: "") }
    func testStatisticsAtLargestText() throws { try statistics(largest, tag: ", AX5") }

    private func statistics(_ textSize: String?, tag: String) throws {
        let app = try finished(textSize)
        open("Statistics", in: app)
        XCTAssertTrue(app.descendants(matching: .any)["statistics-total"].firstMatch.waitForExistence(timeout: 20))
        check(app, "statistics" + tag)
        let picture = app.buttons["statistics-picture"]
        for _ in 0..<30 where !picture.isHittable { app.swipeUp() }
        XCTAssertTrue(app.images["The picture as it will be, with no names"].waitForExistence(timeout: 10))
        attach(app, "sharing statistics" + tag)
        audit(app, "sharing statistics" + tag)
        picture.tap()
        XCTAssertTrue(app.otherElements["ActivityListView"].waitForExistence(timeout: 20))
    }

    /// A chat without photos says so. Those with them are in the photo tests.
    func testGalleryWithNothingInIt() throws {
        let app = try finished()
        open("Photos, files and links", in: app)
        XCTAssertTrue(app.staticTexts["Nothing here yet"].waitForExistence(timeout: 20))
        check(app, "an empty gallery")
    }

    /// Words are left out, the finished screen says so, and they can be put back.
    func testLeavingWordsOut() throws { try leavingOut(nil, tag: "") }
    func testLeavingWordsOutAtLargestText() throws { try leavingOut(largest, tag: ", AX5") }

    private func leavingOut(_ textSize: String?, tag: String) throws {
        let app = try finished(textSize)
        open("Read and search this chat", in: app)
        let message = app.buttons["message"].firstMatch
        XCTAssertTrue(message.waitForExistence(timeout: 10))
        message.tap()
        XCTAssertTrue(app.staticTexts["Message"].waitForExistence(timeout: 5))
        check(app, "a message's details" + tag)
        open("Leave out some words", in: app)
        let words = app.descendants(matching: .any)["redact-words"].firstMatch
        XCTAssertTrue(words.waitForExistence(timeout: 5))
        words.tap()
        words.typeText("secret street")
        XCTAssertTrue(app.staticTexts["redact-hits"].waitForExistence(timeout: 10))
        check(app, "leave words out" + tag)
        bring(app.buttons["redact"], into: app)
        app.buttons["redact"].tap()
        // Out of the details, and then out of the chat.
        XCTAssertTrue(app.staticTexts["redact-hits"].waitForNonExistence(timeout: 5))
        for _ in 0..<2 {
            let done = app.buttons.matching(identifier: "Done").allElementsBoundByIndex.last { $0.isHittable }
            done?.tap()
            sleep(1)
        }
        open("Redactions", in: app)
        XCTAssertTrue(app.staticTexts["1 redaction"].waitForExistence(timeout: 5))
        check(app, "redactions" + tag)
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Put back'")).firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Nothing is left out"].waitForExistence(timeout: 5))
    }

    func testNameAndNote() throws {
        let app = try finished()
        open("Name, note and folder", in: app)
        let title = app.descendants(matching: .any)["chat-title"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        title.tap()
        title.typeText("Dad")
        check(app, "name and note")
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Dad"].waitForExistence(timeout: 5))
    }

    /// An update that is stopped at once leaves the chat as it was.
    func testReadingNewerMessages() throws {
        let app = try finished()
        open("Read newer messages", in: app)
        XCTAssertTrue(app.staticTexts["Opening Shortcuts"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Cancel and delete"].exists, "a saved chat is not a read to be cancelled")
        attach(app, "reading newer messages")
        open("Stop and keep the chat", in: app)
        XCTAssertTrue(app.staticTexts["read-note"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["CSV"].exists)
    }
}
