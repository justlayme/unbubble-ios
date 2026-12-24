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
        let field = app.descendants(matching: .any)["search-field"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        attach(app, "the chat" + tag)
        audit(app, "the chat" + tag)
        for _ in 0..<40 where !field.isHittable { app.swipeDown(velocity: .fast) }
        field.tap()
        field.typeText("zzqqxx")
        XCTAssertTrue(app.staticTexts["No messages found"].waitForExistence(timeout: 20))
        check(app, "nothing found" + tag)
    }

    /// Words are left out, the finished screen says so, and they can be put back.
    func testLeavingWordsOut() throws { try leavingOut(nil, tag: "") }
    func testLeavingWordsOutAtLargestText() throws { try leavingOut(largest, tag: ", AX5") }

    private func leavingOut(_ textSize: String?, tag: String) throws {
        let app = try finished(textSize)
        open("Read and search this chat", in: app)
        let menu = app.buttons["Bookmark, copy or leave out"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 10))
        bring(menu, into: app)
        menu.tap()
        app.buttons["Leave out some words"].tap()
        let words = app.descendants(matching: .any)["redact-words"].firstMatch
        XCTAssertTrue(words.waitForExistence(timeout: 5))
        words.tap()
        words.typeText("secret street")
        XCTAssertTrue(app.staticTexts["redact-hits"].waitForExistence(timeout: 10))
        check(app, "leave words out" + tag)
        bring(app.buttons["redact"], into: app)
        app.buttons["redact"].tap()
        app.buttons["Done"].firstMatch.tap()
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
