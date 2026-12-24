import XCTest
@testable import Unbubble

/// The lock: off until it is asked for, never in the way of a read, and never the end of anybody's chats.
@MainActor
final class AppLockTests: XCTestCase {
    private final class Porter: Doorman {
        var method: String? = "Face ID"
        var answers = true
        var asked = 0
        func ask(_ reason: String) async -> Bool { asked += 1; await Task.yield(); return answers }
    }

    private let porter = Porter()
    private var defaults: UserDefaults!
    private let suite = "ub.lock.tests"
    private var clock = Date(timeIntervalSince1970: 1_780_000_000)

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() async throws { defaults.removePersistentDomain(forName: suite) }

    private func lock() -> AppLock { AppLock(doorman: porter, defaults: defaults) { [unowned self] in clock } }
    private func away(_ lock: AppLock, _ seconds: Double) {
        lock.moved(to: .inactive); lock.moved(to: .background)
        clock += seconds
        lock.moved(to: .inactive); lock.moved(to: .active)
    }

    func testItIsOffUntilItIsAskedFor() {
        let lock = lock()
        XCTAssertFalse(lock.isOn || lock.isLocked)
        away(lock, 10_000)
        XCTAssertFalse(lock.isLocked || lock.isCovered)
        lock.moved(to: .inactive)
        XCTAssertFalse(lock.isCovered, "without the lock the app switcher shows the app")
        XCTAssertEqual(porter.asked, 0)
    }

    func testOnlyTheOwnerTurnsItOnOrOff() async {
        let lock = lock()
        porter.answers = false
        var isDone = await lock.set(true)
        XCTAssertFalse(isDone || lock.isOn)
        porter.answers = true
        isDone = await lock.set(true)
        XCTAssertTrue(isDone && lock.isOn)
        XCTAssertFalse(lock.isLocked, "whoever turned it on is inside")
        porter.answers = false
        isDone = await lock.set(false)
        XCTAssertFalse(isDone)
        XCTAssertTrue(lock.isOn)
    }

    func testItAsksAfterTheAppWasAway() async {
        let lock = lock()
        await lock.set(true)
        lock.moved(to: .inactive)
        XCTAssertTrue(lock.isCovered)
        lock.moved(to: .active)
        XCTAssertFalse(lock.isCovered || lock.isLocked, "Control Center was pulled down, and nobody left")
        away(lock, 1)
        XCTAssertTrue(lock.isLocked)
        porter.answers = false
        var isOpen = await lock.unlock()
        XCTAssertFalse(isOpen)
        XCTAssertTrue(lock.isLocked)
        porter.answers = true
        isOpen = await lock.unlock()
        XCTAssertTrue(isOpen && !lock.isLocked)
        lock.delay = .fiveMinutes
        away(lock, 299)
        XCTAssertFalse(lock.isLocked)
        away(lock, 301)
        XCTAssertTrue(lock.isLocked)
    }

    func testAFreshStartIsLocked() async {
        let first = lock()
        await first.set(true)
        first.delay = .quarterHour
        let next = lock()
        XCTAssertTrue(next.isOn && next.isLocked)
        XCTAssertEqual(next.delay, .quarterHour)
    }

    /// Shortcuts puts the app away and brings it back all through a read.
    func testARunningReadIsNeverLockedAway() async {
        let lock = lock()
        var isReading = true
        lock.isReading = { isReading }
        await lock.set(true)
        for _ in 0..<5 { away(lock, 600); XCTAssertFalse(lock.isLocked) }
        // It ends while the app is away, and Shortcuts brings the app back.
        lock.moved(to: .background)
        clock += 600
        isReading = false
        lock.readEnded()
        clock += 20
        lock.moved(to: .active)
        XCTAssertFalse(lock.isLocked)
        // It ends, and nobody comes back for a long time.
        isReading = true
        lock.moved(to: .background)
        clock += 600
        isReading = false
        lock.readEnded()
        clock += 3_600
        lock.moved(to: .active)
        XCTAssertTrue(lock.isLocked)
    }

    /// Without a passcode there is nothing to ask with. The chats must not be shut away for good.
    func testAPhoneThatLostItsPasscode() async {
        var lock = lock()
        await lock.set(true)
        lock = self.lock()
        XCTAssertTrue(lock.isLocked)
        porter.method = nil
        let isOpen = await lock.unlock()
        XCTAssertTrue(isOpen)
        XCTAssertFalse(lock.isOn)
        XCTAssertNotNil(lock.note)
        let isOn = await lock.set(true)
        XCTAssertFalse(isOn, "and it can't be turned on")
    }

    func testAskedTwiceAtOnceItAsksOnce() async {
        let first = lock()
        await first.set(true)
        let lock = lock()
        porter.asked = 0
        async let one = lock.unlock()
        async let two = lock.unlock()
        let both = await [one, two]
        XCTAssertEqual(both, [true, true])
        XCTAssertEqual(porter.asked, 1)
    }
}
