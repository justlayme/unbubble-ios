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
    func testAChatIsKeptAndComesBack() throws { try keeping(nil, tag: "") }
    func testAChatIsKeptAndComesBackAtLargestText() throws { try keeping(largest, tag: ", AX5") }

    private func row(_ app: XCUIApplication) -> XCUIElement { app.descendants(matching: .any)["chat-row"].firstMatch }

    private func home(_ app: XCUIApplication) {
        open("Export another chat", in: app)
        XCTAssertTrue(row(app).waitForExistence(timeout: 10), "the saved chats are the first screen now")
    }

    private func keeping(_ textSize: String?, tag: String) throws {
        let app = try finished(textSize)
        home(app)
        XCTAssertTrue(app.staticTexts["library"].exists)
        XCTAssertTrue(app.buttons["Start export"].waitForExistence(timeout: 5) || textSize != nil)
        check(app, "home with a saved chat" + tag)
        bring(row(app), into: app)
        row(app).tap()
        XCTAssertTrue(app.buttons["CSV"].waitForExistence(timeout: 10))
        confirm(app, deleting: "Delete this export and start over")
        XCTAssertTrue(app.buttons["Undo"].waitForExistence(timeout: 5))
        app.buttons["Undo"].tap()
        XCTAssertTrue(app.buttons["CSV"].waitForExistence(timeout: 10), "it is back, and open")
    }

    /// What a swipe uncovers: pin on one side, archive and delete on the other. Delete asks.
    func testSwipingAChat() throws {
        let app = try finished()
        home(app)
        row(app).swipeLeft()
        XCTAssertTrue(app.buttons["Delete"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Archive"].exists)
        audit(app, "a chat swiped")
        attach(app, "a chat swiped")
        app.buttons["Delete"].tap()
        XCTAssertTrue(app.buttons["Delete \(chat)"].waitForExistence(timeout: 5), "it asks first")
        app.buttons["Delete \(chat)"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Undo"].waitForExistence(timeout: 5))
        app.buttons["Undo"].tap()
        XCTAssertTrue(row(app).waitForExistence(timeout: 10))
        row(app).swipeRight()
        XCTAssertTrue(app.buttons["Pin"].waitForExistence(timeout: 5))
        app.buttons["Pin"].tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'chat-row' AND label CONTAINS[c] 'pinned'")).firstMatch.waitForExistence(timeout: 5))
    }

    /// Two chats picked, made into one zip, and what is said about it.
    func testExportingSeveralChats() throws { try several(nil, tag: "") }
    func testExportingSeveralChatsAtLargestText() throws { try several(largest, tag: ", AX5") }

    private func several(_ textSize: String?, tag: String) throws {
        let app = try finished(textSize)
        home(app)
        let more = app.buttons["More for \(chat)"].firstMatch
        bring(more, into: app)
        more.tap()
        let copy = app.buttons["Duplicate"]
        XCTAssertTrue(copy.waitForExistence(timeout: 5))
        for _ in 0..<5 where !copy.isHittable { app.swipeUp() }
        copy.tap()
        for _ in 0..<8 where !app.buttons["Pick several"].isHittable { app.swipeDown() }
        open("Pick several", in: app)
        XCTAssertTrue(app.staticTexts["picked"].waitForExistence(timeout: 5))
        check(app, "picking chats" + tag)
        open("Pick all", in: app)
        XCTAssertTrue(app.staticTexts["2 picked"].waitForExistence(timeout: 5))
        let export = app.buttons["export-picked"]
        bring(export, into: app)
        export.tap()
        let make = app.buttons["make-several"]
        XCTAssertTrue(make.waitForExistence(timeout: 10))
        check(app, "several chats" + tag)
        bring(make, into: app)
        make.tap()
        XCTAssertTrue(app.otherElements["ActivityListView"].waitForExistence(timeout: 60))
    }

    /// Bookmarks become a file that says it is an excerpt.
    func testAFileOfBookmarks() throws { try excerpt(nil, tag: "") }
    func testAFileOfBookmarksAtLargestText() throws { try excerpt(largest, tag: ", AX5") }

    private func excerpt(_ textSize: String?, tag: String) throws {
        let app = try finished(textSize)
        open("Read and search this chat", in: app)
        let message = app.buttons["message"].firstMatch
        XCTAssertTrue(message.waitForExistence(timeout: 10))
        message.press(forDuration: 1)
        let bookmark = app.buttons["Bookmark"]
        XCTAssertTrue(bookmark.waitForExistence(timeout: 5))
        for _ in 0..<5 where !bookmark.isHittable { app.swipeUp() }
        bookmark.tap()
        app.buttons["Go to"].tap()
        let list = app.buttons["Bookmarks"]
        XCTAssertTrue(list.waitForExistence(timeout: 5))
        for _ in 0..<5 where !list.isHittable { app.swipeUp() }
        list.tap()
        let make = app.buttons["make-excerpt"]
        XCTAssertTrue(make.waitForExistence(timeout: 5))
        make.tap()
        let card = app.staticTexts["Only 1 bookmarked message"]
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        bring(card, into: app)
        audit(app, "an excerpt" + tag)
        attach(app, "an excerpt" + tag)
    }

    /// With the lock on, opening the app shows the door and nothing of a chat.
    func testTheLock() throws { try locking(nil, tag: "") }
    func testTheLockAtLargestText() throws { try locking(largest, tag: ", AX5") }

    private func locking(_ textSize: String?, tag: String) throws {
        var app = launch(["-ub-clear", "-ub-added", "-ub-token", token, "-ub-owner", "yes"], textSize: textSize)
        XCTAssertTrue(app.staticTexts["Opening Shortcuts"].waitForExistence(timeout: 10))
        try play(app, messages: 30, finish: true)
        XCTAssertTrue(app.buttons["CSV"].waitForExistence(timeout: 10))
        open("Lock", in: app)
        let lock = app.switches.firstMatch
        XCTAssertTrue(lock.waitForExistence(timeout: 5))
        check(app, "the lock's page" + tag)
        lock.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        XCTAssertTrue(app.staticTexts["Unbubble is locked with Face ID"].waitForExistence(timeout: 5))
        check(app, "the lock on" + tag)
        // Somebody else picks the phone up.
        app = launch(["-ub-owner", "no"], textSize: textSize)
        XCTAssertTrue(app.staticTexts["locked"].waitForExistence(timeout: 10))
        audit(app, "locked" + tag)
        attach(app, "locked" + tag)
        app.buttons["unlock"].tap()
        sleep(1)
        XCTAssertTrue(app.staticTexts["locked"].exists)
        XCTAssertFalse(app.buttons["CSV"].isHittable)
        // And then the one it belongs to.
        app = launch(["-ub-owner", "yes"], textSize: textSize)
        XCTAssertTrue(app.buttons["CSV"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["locked"].waitForNonExistence(timeout: 10))
    }

    /// On a wide iPad the list and the messages stand side by side, and going between the two ways to
    /// look at a chat, and between chats, never leaves an empty page.
    func testListAndChatSideBySide() throws {
        guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("an iPad's screen") }
        turn(XCUIApplication(), to: .landscapeLeft)
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = try finished()
        turn(app, to: .landscapeLeft)
        guard app.windows.firstMatch.frame.width >= 1_000 else { throw XCTSkip("not wide enough for two") }
        XCTAssertTrue(row(app).waitForExistence(timeout: 5))
        for _ in 0..<4 {
            app.buttons["Read it"].tap()
            XCTAssertTrue(app.buttons["message"].firstMatch.waitForExistence(timeout: 10))
            app.buttons["Make files"].tap()
            XCTAssertTrue(app.buttons["CSV"].waitForExistence(timeout: 5))
        }
        app.buttons["Read it"].tap()
        XCTAssertTrue(app.buttons["message"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(row(app).exists)
        audit(app, "list and chat side by side")
        attach(app, "list and chat side by side")
        // A result opens in the chat beside the list, and not over it.
        let field = app.descendants(matching: .any)["search-field"].firstMatch
        field.tap()
        field.typeText("message 8")
        let hit = app.descendants(matching: .any)["hit"].firstMatch
        XCTAssertTrue(hit.waitForExistence(timeout: 20))
        hit.tap()
        XCTAssertTrue(app.buttons["reader-day"].waitForExistence(timeout: 10))
        XCTAssertTrue(field.isHittable)
        turn(app, to: .portrait)
        XCTAssertTrue(app.buttons["message"].firstMatch.waitForExistence(timeout: 10), "a narrower window keeps the place")
        app.buttons["Make files"].tap()
        XCTAssertTrue(app.buttons["CSV"].waitForExistence(timeout: 5))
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
        if app.buttons["Make files"].exists { app.buttons["Make files"].tap() }
        // Before the file is made, what will be missing from it.
        for _ in 0..<8 where !app.buttons["CSV"].isHittable { app.swipeUp(velocity: .slow) }
        app.buttons["CSV"].tap()
        XCTAssertTrue(app.staticTexts["review-heading"].waitForExistence(timeout: 20))
        check(app, "what will be left out" + tag)
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["review-heading"].waitForNonExistence(timeout: 5))
        for _ in 0..<6 { app.swipeDown() }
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
