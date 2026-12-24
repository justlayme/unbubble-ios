import Foundation
import LocalAuthentication
import Observation

/// Asks who is there: Face ID, Touch ID, or the phone's passcode where neither works.
@MainActor
protocol Doorman {
    /// What the phone would ask with, or nil when it has no passcode to ask for.
    var method: String? { get }
    /// True once it is them. False when they stopped, or it was somebody else.
    func ask(_ reason: String) async -> Bool
}

/// The lock the reader can put on Unbubble. It is a door and not a safe: the chats are kept with
/// iOS's own file protection either way.
///
/// It never gets in the way of a read. Shortcuts brings the app forward and puts it away again and
/// again while a chat is read, so the door stays as it is until the read is over: open, if the
/// reader started it from inside, and shut, with the read going on behind it, if the app was
/// started again. Then the door still says that it goes on, and nothing of the chat.
@Observable
@MainActor
final class AppLock {
    /// How long the app can be away before it asks again, in seconds.
    enum Delay: Int, CaseIterable, Sendable { case atOnce = 0, minute = 60, fiveMinutes = 300, quarterHour = 900 }

    private(set) var isOn: Bool
    var delay: Delay { didSet { defaults.set(delay.rawValue, forKey: Self.delayKey) } }
    private(set) var isLocked: Bool
    /// The app is not in front: what iOS shows of it in the app switcher has no chat on it.
    private(set) var isCovered = false
    private(set) var isAsking = false
    /// Said once, when the lock took itself off.
    private(set) var note: String?
    /// Whether a read is going on, for as long as the app runs.
    @ObservationIgnored var isReading: () -> Bool = { false }

    @ObservationIgnored private let doorman: Doorman
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let now: () -> Date
    /// When the app was put away, or a while after the read that kept the door open ended.
    @ObservationIgnored private var leftAt: Date?
    @ObservationIgnored private var asked: Task<Bool, Never>?
    private static let onKey = "ub.lock", delayKey = "ub.lock.after"

    init(doorman: Doorman? = nil, defaults: UserDefaults = .standard, now: @escaping () -> Date = Date.init) {
        (self.doorman, self.defaults, self.now) = (doorman ?? SystemDoorman(), defaults, now)
        let isOn = defaults.bool(forKey: Self.onKey)
        (self.isOn, isLocked) = (isOn, isOn)
        delay = Delay(rawValue: defaults.integer(forKey: Self.delayKey)) ?? .atOnce
    }

    /// "Face ID", "Touch ID" or "your passcode". Nil on a phone without a passcode.
    var method: String? { doorman.method }

    /// Turned on or off by whoever can open the phone, and nobody else.
    @discardableResult
    func set(_ on: Bool) async -> Bool {
        guard on != isOn else { return true }
        guard doorman.method != nil else {
            if !on { turn(false) }
            return !on
        }
        guard await ask(on ? "Turn on the lock for Unbubble." : "Turn off the lock for Unbubble.") else { return false }
        turn(on)
        note = nil
        return true
    }

    private func turn(_ on: Bool) {
        (isOn, isLocked) = (on, false)
        defaults.set(on, forKey: Self.onKey)
    }

    /// The phone's own question. Asked for twice at once, it is asked once.
    private func ask(_ reason: String) async -> Bool {
        if let asked { return await asked.value }
        let work = Task { await doorman.ask(reason) }
        (asked, isAsking) = (work, true)
        let isThem = await work.value
        (asked, isAsking) = (nil, false)
        return isThem
    }

    /// Opens the door. True when it is open.
    @discardableResult
    func unlock() async -> Bool {
        // Siri can ask while the app is still away.
        expire()
        guard isLocked else { return true }
        guard doorman.method != nil else {
            // Taking the passcode off the phone takes the passcode, so it was them; and there is
            // nothing left to ask with. A lock nobody can open would keep them from their chats.
            turn(false)
            note = "This \(deviceName) has no passcode any more, so Unbubble's lock is off."
            return true
        }
        guard await ask("Open your saved chats.") else { return false }
        isLocked = false
        leftAt = nil
        return true
    }

    func readNote() { note = nil }

    /// As if it had never been turned on, for the next start.
    static func forget(_ defaults: UserDefaults = .standard) { [onKey, delayKey].forEach(defaults.removeObject) }

    /// The app came to the front, or is about to leave it.
    enum Scene: Sendable { case active, inactive, background }

    func moved(to scene: Scene) {
        switch scene {
        case .active:
            isCovered = false
            expire()
            leftAt = nil
        case .inactive:
            isCovered = isOn
        case .background:
            isCovered = isOn
            if isOn, !isLocked, leftAt == nil { leftAt = now() }
        }
    }

    /// Shuts the door if the app was away long enough. Not while a read goes on, which Shortcuts
    /// brings it back for.
    private func expire() {
        if isOn, !isLocked, let leftAt, !isReading(), now().timeIntervalSince(leftAt) >= Double(delay.rawValue) { isLocked = true }
    }

    /// A read that kept the door open is over. With the app away, its time starts now, and a minute
    /// late: Shortcuts brings the app back by itself then, to whoever sat and watched it.
    func readEnded() { if leftAt != nil { leftAt = now().addingTimeInterval(60) } }
}

/// The phone's own Face ID, Touch ID and passcode.
@MainActor
struct SystemDoorman: Doorman {
    var method: String? {
        let context = LAContext()
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else { return nil }
        // The kind is only known once the phone was asked about it.
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) else { return "your passcode" }
        return switch context.biometryType {
        case .faceID: "Face ID"
        case .touchID: "Touch ID"
        case .opticID: "Optic ID"
        default: "your passcode"
        }
    }

    func ask(_ reason: String) async -> Bool {
        (try? await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) ?? false
    }
}
