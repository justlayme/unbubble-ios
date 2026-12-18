import XCTest

/// Every screen of Unbubble through XCUITest's accessibility audit (VoiceOver labels,
/// hit areas, contrast, Dynamic Type, clipped text), at the default text size and at
/// the largest accessibility size, plus the tasks themselves done by name the way
/// VoiceOver and Voice Control reach them. The Shortcut is played by the test: it posts
/// to the app's local receiver as Unbubble Export 4 would.
final class AccessibilityTests: ScreenTests {
    private let chat = "Alex Rivera"

    // MARK: Screens

    func testHome() throws {
        let app = launch(["-ub-clear"])
        XCTAssertTrue(app.staticTexts["Get your messages out of their bubbles."].waitForExistence(timeout: 10))
        // Visible title = accessibility label, so "Tap Start export" works in Voice Control.
        XCTAssertTrue(app.buttons["Start export"].isHittable, "in sight without scrolling")
        XCTAssertTrue(app.staticTexts["From the makers of The Grey Mirror"].exists)
        let step = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Step 2, Pick a conversation'")).firstMatch
        XCTAssertTrue(step.exists, "each step is one element read as Step N, title, detail")
        audit(app, "home")
        attach(app, "home")

        let added = launch(["-ub-clear", "-ub-added"])
        XCTAssertTrue(added.buttons["Add the Shortcut again"].waitForExistence(timeout: 10))
        XCTAssertTrue(added.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Done'")).firstMatch.exists)
        audit(added, "home, Shortcut added")
    }

    func testHomeLargestText() throws {
        let app = launch(["-ub-clear", "-ub-added"], textSize: largest)
        XCTAssertTrue(app.buttons["Start export"].waitForExistence(timeout: 10))
        audit(app, "home at AX5")
        attach(app, "home AX5")
        let again = app.buttons["Add the Shortcut again"]
        for _ in 0..<16 where !again.isHittable { app.swipeUp() }
        XCTAssertTrue(again.isHittable)
        audit(app, "home at AX5, scrolled")
        attach(app, "home AX5 scrolled")
    }

    func testReadingAndFinished() throws {
        try readAndFinish(textSize: nil, tag: "")
    }

    func testReadingAndFinishedLargestText() throws {
        try readAndFinish(textSize: largest, tag: " AX5")
    }

    func testDifferentiateWithoutColor() throws {
        let app = launch(["-ub-clear", "-ub-added", "-ub-dwc", "-ub-token", token])
        XCTAssertTrue(app.staticTexts["Opening Shortcuts"].waitForExistence(timeout: 10))
        try play(app, messages: 260, finish: false)
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'History'")).firstMatch.waitForExistence(timeout: 10))
        attach(app, "reading, Differentiate Without Color")
        audit(app, "reading, Differentiate Without Color")
    }

    // MARK: Notes

    /// The Notes screens, played as Unbubble Notes Export 2 would: one note per request to
    /// 127.0.0.1:47822. Home, reading, stopped early and finished, at the default and the
    /// largest text, and the stop reaching the Shortcut.
    func testNotesScreens() throws {
        for textSize in [nil, largest] {
            let tag = textSize == nil ? "" : " AX5"
            let home = launch(["-ub-clear", "-ub-notes-added"], textSize: textSize)
            XCTAssertTrue(home.buttons["Notes"].waitForExistence(timeout: 10))
            home.buttons["Notes"].tap()
            XCTAssertTrue(home.buttons["Start notes export"].waitForExistence(timeout: 10))
            XCTAssertTrue(home.buttons["Start notes export"].isHittable || textSize != nil, "in sight without scrolling")
            fits(home, "notes home" + tag)
            audit(home, "notes home" + tag)
            attach(home, "notes home" + tag)

            let app = launch(["-ub-clear", "-ub-notes-added", "-ub-notes-token", token], textSize: textSize)
            XCTAssertTrue(app.staticTexts["Opening Shortcuts"].waitForExistence(timeout: 10))
            let folders = ["Notes", "Work", "Recipes", "Travel"]
            for i in 0..<24 {
                let reply = try notesPost("note", ["title": "Note \(i)", "body": "Note \(i)\nSome words for note number \(i).",
                                                    "folder": folders[i % folders.count], "total": "40",
                                                    "created": stamp(Date(timeIntervalSinceNow: -Double(i) * 86400 * 9)),
                                                    "modified": stamp(Date(timeIntervalSinceNow: -Double(i) * 3600))])
                XCTAssertEqual(reply["ok"] as? Bool, true)
            }
            XCTAssertTrue(app.staticTexts["Reading your notes"].waitForExistence(timeout: 10))
            fits(app, "notes reading" + tag)
            audit(app, "notes reading" + tag)
            attach(app, "notes reading" + tag)
            let stop = app.buttons["Stop and use the 24 that arrived"]
            for _ in 0..<8 where !stop.isHittable { app.swipeUp() }
            stop.tap()
            XCTAssertTrue(app.buttons["Markdown"].waitForExistence(timeout: 10))
            // The run still going is told to stop at its next note.
            XCTAssertEqual(try notesPost("note", ["title": "Late", "body": "Late"])["stop"] as? Int, 1)
            fits(app, "notes finished" + tag)
            audit(app, "notes finished" + tag)
            attach(app, "notes finished" + tag)
            let last = app.buttons["Delete this notes export and start over"]
            for _ in 0..<12 where !last.isHittable { app.swipeUp() }
            XCTAssertTrue(last.isHittable, "the end of the notes finished screen is reachable" + tag)
            XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'You stopped the export early, with 24 of 40 notes'")).firstMatch.exists)
            audit(app, "notes finished, end" + tag)
            attach(app, "notes finished end" + tag)
        }
    }

    // MARK: Any width

    /// Every screen turned to landscape and back, at the default and largest text:
    /// nothing runs off the side, the column stays readable, and the audit passes.
    func testEveryScreenInLandscape() throws {
        for textSize in [nil, largest] {
            let tag = textSize == nil ? "" : " AX5"
            let app = launch(["-ub-clear", "-ub-added"], textSize: textSize)
            XCTAssertTrue(app.buttons["Start export"].waitForExistence(timeout: 10))
            for orientation in [UIDeviceOrientation.landscapeLeft, .portrait] {
                turn(app, to: orientation)
                fits(app, "home \(orientation.rawValue)" + tag)
                audit(app, "home, orientation \(orientation.rawValue)" + tag)
                attach(app, "home \(orientation.rawValue)" + tag)
            }
            let reading = launch(["-ub-clear", "-ub-added", "-ub-token", token], textSize: textSize)
            turn(reading, to: .landscapeLeft)
            XCTAssertTrue(reading.staticTexts["Opening Shortcuts"].waitForExistence(timeout: 10))
            try play(reading, messages: 260, finish: false)
            XCTAssertTrue(reading.staticTexts["Reading \(chat)"].waitForExistence(timeout: 10))
            fits(reading, "reading landscape" + tag)
            audit(reading, "reading, landscape" + tag)
            attach(reading, "reading landscape" + tag)
            try post("finalize", [:])
            XCTAssertTrue(reading.buttons["CSV"].waitForExistence(timeout: 10))
            fits(reading, "finished landscape" + tag)
            audit(reading, "finished, landscape" + tag)
            attach(reading, "finished landscape" + tag)
            // The finished screen scrolls in landscape down to its last control.
            let last = reading.buttons["Delete this export and start over"]
            for _ in 0..<12 where !last.isHittable { reading.swipeUp() }
            XCTAssertTrue(last.isHittable, "the end of the finished screen is reachable" + tag)
            fits(reading, "finished landscape end" + tag)
            audit(reading, "finished, landscape, end" + tag)
            attach(reading, "finished landscape end" + tag)
            XCUIDevice.shared.orientation = .portrait
        }
    }

    /// iPad: the app at the full screen, then resized as Split View sizes it, half and
    /// a third of a landscape screen (iPadOS 26 Windowed Apps, the window dragged by its
    /// corner), at the default and largest text, home and finished screens each.
    func testIPadWidths() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "iPad only")
        XCUIDevice.shared.orientation = .landscapeLeft
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        settings.launch()
        let multitasking = settings.staticTexts["Multitasking & Gestures"]
        for _ in 0..<6 where !multitasking.isHittable { settings.tables.firstMatch.swipeUp() }
        multitasking.tap()
        settings.staticTexts["Windowed Apps"].tap()
        settings.terminate()

        for textSize in [nil, largest] {
            let tag = textSize == nil ? "" : " AX5"
            let app = launch(["-ub-clear", "-ub-added", "-ub-token", token], textSize: textSize)
            XCTAssertTrue(app.staticTexts["Opening Shortcuts"].waitForExistence(timeout: 10))
            try play(app, messages: 260, finish: true)
            XCTAssertTrue(app.buttons["CSV"].waitForExistence(timeout: 10))
            let screen = XCUIApplication(bundleIdentifier: "com.apple.springboard").windows.firstMatch.frame
            // The last two are a folding iPhone's screens in points: the outer one
            // (466 by 678) and the inner one opened out (669 by 951).
            let sizes: [(String, CGSize)] = [
                ("full", screen.size), ("half", CGSize(width: screen.width * 0.5, height: screen.height)),
                ("third", CGSize(width: screen.width / 3, height: screen.height)),
                ("folded 466x678", CGSize(width: 466, height: 678)), ("open 669x951", CGSize(width: 669, height: 951)),
            ]
            for (name, size) in sizes {
                resize(app, to: size.width, height: size.height)
                let width = Int(app.windows.firstMatch.frame.width)
                print("WINDOW [\(name)\(tag)] \(width) of \(Int(screen.width))")
                fits(app, "iPad \(name) finished" + tag)
                audit(app, "iPad \(name), finished" + tag)
                attach(app, "iPad \(name) finished" + tag)
                let last = app.buttons["Delete this export and start over"]
                for _ in 0..<14 where !last.isHittable { app.swipeUp() }
                XCTAssertTrue(last.isHittable, "iPad \(name): the end is reachable" + tag)
                fits(app, "iPad \(name) finished end" + tag)
                attach(app, "iPad \(name) finished end" + tag)
                for _ in 0..<14 where !app.buttons["CSV"].isHittable { app.swipeDown() }
            }
            confirm(app, deleting: "Delete this export and start over")
            XCTAssertTrue(app.buttons["Start export"].waitForExistence(timeout: 10))
            XCTAssertTrue(app.buttons["Start export"].isHittable || textSize != nil, "the way in is in sight")
            for (name, size) in sizes.dropFirst(2) {
                resize(app, to: size.width, height: size.height)
                fits(app, "iPad \(name) home" + tag)
                audit(app, "iPad \(name), home" + tag)
                attach(app, "iPad \(name) home" + tag)
            }
            resize(app, to: screen.width, height: screen.height)
        }
        settings.launch()
        settings.staticTexts["Full Screen Apps"].tap()
        settings.terminate()
        XCUIDevice.shared.orientation = .portrait
    }

    /// Drags the window's bottom-right corner so the window is `width` by `height`.
    private func resize(_ app: XCUIApplication, to width: CGFloat, height: CGFloat) {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let origin = springboard.coordinate(withNormalizedOffset: .zero)
        for _ in 0..<4 {
            let frame = app.windows.firstMatch.frame
            if abs(frame.width - width) < 12, abs(frame.height - min(height, frame.minY + height)) < 40 { return }
            let corner = origin.withOffset(CGVector(dx: frame.maxX - 4, dy: frame.maxY - 4))
            let target = origin.withOffset(CGVector(dx: frame.minX + width - 4, dy: min(height, frame.minY + height) - 4))
            corner.press(forDuration: 0.4, thenDragTo: target)
            sleep(1)
        }
    }

    // MARK: The export, by name

    private func readAndFinish(textSize: String?, tag: String) throws {
        let app = launch(["-ub-clear", "-ub-added", "-ub-token", token], textSize: textSize)
        XCTAssertTrue(app.staticTexts["Opening Shortcuts"].waitForExistence(timeout: 10))
        audit(app, "opening" + tag)

        try play(app, messages: 260, finish: false)
        XCTAssertTrue(app.staticTexts["Reading \(chat)"].waitForExistence(timeout: 10))
        // Reading progress: the count with what it counts, and the history grid summarised.
        let count = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'messages found'")).firstMatch
        XCTAssertTrue(count.exists)
        let grid = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'History'")).firstMatch
        XCTAssertTrue(grid.exists)
        let summary = grid.value as? String ?? ""
        XCTAssertTrue(summary.contains("260 messages"), summary)
        XCTAssertTrue(summary.contains("busiest month"), summary)
        XCTAssertTrue(summary.contains("read back to"), summary)
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'You'")).firstMatch.exists)
        XCTAssertTrue(app.buttons["Finish with these 260"].exists)
        audit(app, "reading" + tag)
        attach(app, "reading" + tag)

        try post("finalize", [:])
        XCTAssertTrue(app.buttons["CSV"].waitForExistence(timeout: 10))
        let history = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'History'")).firstMatch
        XCTAssertTrue((history.value as? String ?? "").contains("busiest month"))
        for title in ["CSV", "PDF", "Add photos and files", "Open Textimony",
                      "Delete this export and start over"] {
            XCTAssertTrue(app.buttons[title].exists, "\(title) is a button by its visible title")
        }
        // "Open in The Grey Mirror" when that app is on the Simulator, "Get" otherwise.
        XCTAssertTrue(app.buttons["Get The Grey Mirror"].exists || app.buttons["Open in The Grey Mirror"].exists,
                      "The Grey Mirror's card has a button by its visible title")
        XCTAssertEqual(app.buttons["CSV"].value as? String, "Best for The Grey Mirror")
        audit(app, "finished" + tag)
        attach(app, "finished" + tag)
        app.swipeUp()
        audit(app, "finished, scrolled" + tag)
        attach(app, "finished scrolled" + tag)
        app.swipeUp()
        audit(app, "finished, end" + tag)
        attach(app, "finished end" + tag)
        app.swipeDown(); app.swipeDown(); app.swipeDown()

        // Sharing: the CSV, then the PDF, each to the share sheet.
        for title in ["CSV", "PDF"] {
            let button = app.buttons[title]
            if !button.isHittable { app.swipeDown() }
            // The share sheet before it may still be sliding away.
            for _ in 0..<20 where !button.isHittable { Thread.sleep(forTimeInterval: 0.25) }
            button.tap()
            let sheet = app.otherElements["ActivityListView"].firstMatch
            let shown = sheet.waitForExistence(timeout: 30) || app.navigationBars.firstMatch.waitForExistence(timeout: 5)
            XCTAssertTrue(shown, "\(title) reaches the share sheet")
            attach(app, "share \(title)" + tag)
            let close = app.buttons["Close"].firstMatch
            if close.exists { close.tap() } else { app.swipeDown(velocity: .fast) }
            // The file stays offered at the foot of the screen until the reader is done with it.
            let save = app.buttons["Save to Files"]
            XCTAssertTrue(save.waitForExistence(timeout: 10), "\(title) stays ready to save after the share sheet closes")
            XCTAssertTrue(app.buttons["Share"].exists, "and to share again")
            app.buttons["Done"].tap()
            XCTAssertTrue(app.buttons[title].waitForExistence(timeout: 10))
        }
    }

    /// The Shortcut's begin and one window of messages across three years.
    private func play(_ app: XCUIApplication, messages: Int, finish: Bool) throws {
        let now = Date()
        try post("begin", ["conversationName": chat, "recipients": "", "recipientCount": "0", "shortcutVersion": "4",
                           "lastActive": stamp(now), "n": "0"])
        var times: [String] = [], senders: [String] = [], bodies: [String] = [], chats: [String] = []
        for index in 0..<messages {
            // Busiest in the most recent months, quieter further back.
            let days = Double(index * index) / Double(messages * messages) * 1000
            times.append(stamp(now.addingTimeInterval(-days * 86400 - Double(index) * 60)))
            senders.append(index % 3 == 0 ? "Jordan Rivera" : chat)
            bodies.append("message \(index)")
            chats.append(chat)
        }
        let separator = "\u{241E}"
        try post("batch", ["n": "\(messages)", "t": times.joined(separator: separator), "s": senders.joined(separator: separator),
                           "b": bodies.joined(separator: separator), "ty": Array(repeating: "Message", count: messages).joined(separator: separator),
                           "c": chats.joined(separator: separator)])
        if finish { try post("finalize", [:]) }
    }
}
