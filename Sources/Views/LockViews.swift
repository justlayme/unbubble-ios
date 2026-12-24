import SwiftUI

/// Turning the lock on and off, and how soon it asks.
struct LockSettings: View {
    @Environment(AppLock.self) private var lock
    @State private var said: String?

    var body: some View {
        @Bindable var lock = lock
        let method = lock.method
        SheetPage(title: "Lock") {
            Text(lock.isOn ? "Unbubble is locked with \(method ?? "your passcode")" : "Keep your chats to yourself").pageHeading()
            Note("For when somebody else holds your unlocked \(deviceName). Unbubble asks for \(method ?? "Face ID, Touch ID or your passcode") when it is opened, and shows none of your chats in the app switcher.")
            VStack(alignment: .leading, spacing: 0) {
                Seam()
                SwitchRow(title: "Lock Unbubble", isOn: Binding(get: { lock.isOn }, set: { on in
                    Task {
                        let isDone = await lock.set(on)
                        said = isDone ? nil : "Nothing was changed."
                        if let said { AccessibilityNotification.Announcement(said).post() }
                    }
                }))
                .disabled(lock.isAsking || (method == nil && !lock.isOn))
                .accessibilityIdentifier("lock-switch")
                if lock.isOn {
                    ChoiceRow(title: "Ask again", values: AppLock.Delay.allCases.map { ($0, $0.title) }, value: $lock.delay)
                }
            }
            if let said { Text(said).font(.footnote.weight(.semibold)).foregroundStyle(.orange) }
            if method == nil { Note("This \(deviceName) has no passcode. Set one in Settings first, and the lock can use it.") }
            Note("While a chat is being read, the lock waits: Shortcuts has to bring Unbubble back by itself. It asks again once the read is over and you have been away.")
            Note("Face ID and Touch ID are checked by the \(deviceName), and Unbubble only hears yes or no. When they don't work, your passcode does. Files you saved or shared are not behind this lock.")
        }
    }
}

extension AppLock.Delay {
    var title: String {
        switch self {
        case .atOnce: "Every time"
        case .minute: "After 1 minute away"
        case .fiveMinutes: "After 5 minutes away"
        case .quarterHour: "After 15 minutes away"
        }
    }
}

/// What is seen of Unbubble while it is locked, or in the app switcher. It says nothing about any chat.
struct LockCover: View {
    let lock: AppLock
    let engine: ExportEngine
    let notes: NotesEngine

    private var isReading: Bool { [.opening, .reading].contains(engine.phase) || [.opening, .reading].contains(notes.phase) }

    var body: some View {
        ZStack {
            Theme.ground.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    PixelMark(alive: false).frame(height: 132).frame(maxWidth: .infinity).padding(.top, 40).accessibilityHidden(true)
                    if lock.isLocked {
                        Text("Unbubble is locked").pageHeading().accessibilityIdentifier("locked")
                        if isReading { Note("The read you started goes on behind this. Nothing is lost.") }
                        PrimaryButton(title: "Unlock") { Task { await lock.unlock() } }
                            .disabled(lock.isAsking)
                            .accessibilityIdentifier("unlock")
                        Note("With \(lock.method ?? "your passcode").")
                    }
                }
                .frame(maxWidth: 420, alignment: .leading)
                .padding(22)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .foregroundStyle(Theme.ink)
        .preferredColorScheme(.dark)
    }
}

/// The door itself: a window over all others, so that a page, a share sheet or a photo that is up
/// is behind it too. It moves with the scene's own notices, which come before iOS takes the picture
/// for the app switcher.
@MainActor
final class LockWindow {
    private let lock: AppLock
    private let cover: AnyView
    private var window: UIWindow?
    private weak var scene: UIWindowScene?
    private weak var before: UIWindow?
    private var hidden: [UIWindow] = []
    private var notices: [NSObjectProtocol] = []
    /// It asks by itself once each time the app comes back, and not again when that was called off:
    /// iOS's own question leaves the app and returns to it as well.
    private var asks = true

    init(lock: AppLock, engine: ExportEngine, notes: NotesEngine) {
        (self.lock, cover) = (lock, AnyView(LockCover(lock: lock, engine: engine, notes: notes)))
    }

    func attach(to scene: UIWindowScene) {
        guard self.scene !== scene else { return }
        notices.forEach(NotificationCenter.default.removeObserver)
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        window.overrideUserInterfaceStyle = .dark
        window.rootViewController = UIHostingController(rootView: cover)
        window.accessibilityViewIsModal = true
        (self.scene, self.window) = (scene, window)
        func on(_ name: Notification.Name, _ act: @escaping @MainActor () -> Void) -> NSObjectProtocol {
            NotificationCenter.default.addObserver(forName: name, object: scene, queue: nil) { _ in MainActor.assumeIsolated(act) }
        }
        notices = [
            on(UIScene.willDeactivateNotification) { [weak self] in self?.move(.inactive) },
            on(UIScene.didEnterBackgroundNotification) { [weak self] in self?.asks = true; self?.move(.background) },
            on(UIScene.didActivateNotification) { [weak self] in self?.move(.active) },
        ]
        watch()
        if scene.activationState == .foregroundActive { move(.active) }
    }

    private func move(_ scene: AppLock.Scene) {
        lock.moved(to: scene)
        update()
        if scene == .active, lock.isLocked, asks {
            asks = false
            Task { await lock.unlock() }
        }
    }

    private func watch() {
        withObservationTracking { _ = (lock.isLocked, lock.isCovered) } onChange: { [weak self] in Task { @MainActor in self?.watch() } }
        update()
    }

    private func update() {
        guard let window, let scene else { return }
        let shows = lock.isLocked || lock.isCovered
        if shows {
            if window.isHidden { window.isHidden = false }
            // VoiceOver and a hardware keyboard are kept out as well as the eye.
            for other in scene.windows where other !== window && !other.accessibilityElementsHidden {
                other.accessibilityElementsHidden = true
                hidden.append(other)
            }
            if lock.isLocked, !window.isKeyWindow {
                before = scene.keyWindow
                before?.endEditing(true)
                window.makeKey()
                AccessibilityNotification.ScreenChanged(nil).post()
            }
        } else if !window.isHidden {
            hidden.forEach { $0.accessibilityElementsHidden = false }
            hidden = []
            window.isHidden = true
            before?.makeKey()
            before = nil
            AccessibilityNotification.ScreenChanged(nil).post()
        }
    }
}

/// Tells the lock which window scene the app is in.
struct LockAnchor: UIViewRepresentable {
    let window: LockWindow

    func makeUIView(context: Context) -> Probe { Probe(window: window) }
    func updateUIView(_ view: Probe, context: Context) {}

    final class Probe: UIView {
        private let lock: LockWindow
        init(window: LockWindow) { lock = window; super.init(frame: .zero); isUserInteractionEnabled = false }
        required init?(coder: NSCoder) { nil }
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let scene = window?.windowScene { lock.attach(to: scene) }
        }
    }
}
