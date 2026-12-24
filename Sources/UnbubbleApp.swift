import AppIntents
import SwiftUI

@main
struct UnbubbleApp: App {
    @State private var engine: ExportEngine
    @State private var notes: NotesEngine
    @State private var pages: Pages
    @State private var lock: AppLock
    @State private var lockWindow: LockWindow
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let engine = ExportEngine(), notes = NotesEngine(), pages = Pages(), lock = Self.lock()
        lock.isReading = { [weak engine, weak notes] in
            engine.map { [.opening, .reading].contains($0.phase) } == true || notes.map { [.opening, .reading].contains($0.phase) } == true
        }
        engine.readEnded = { [weak lock] in lock?.readEnded() }
        notes.readEnded = { [weak lock] in lock?.readEnded() }
        _engine = State(initialValue: engine)
        _notes = State(initialValue: notes)
        _pages = State(initialValue: pages)
        _lock = State(initialValue: lock)
        _lockWindow = State(initialValue: LockWindow(lock: lock, engine: engine, notes: notes))
        // For Siri and Shortcuts, which can start the app without a screen.
        AppDependencyManager.shared.add(dependency: engine)
        AppDependencyManager.shared.add(dependency: pages)
        AppDependencyManager.shared.add(dependency: lock)
    }

    /// UI tests answer for the phone's owner, who isn't there: `-ub-owner yes` or `-ub-owner no`.
    private static func lock() -> AppLock {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-ub-clear") { AppLock.forget() }
        if let at = arguments.firstIndex(of: "-ub-owner"), arguments.indices.contains(at + 1) { return AppLock(doorman: TestDoorman(answer: arguments[at + 1] == "yes")) }
        #endif
        return AppLock()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                // The first moment, before the lock's own window is there.
                .overlay { if lock.isLocked { Theme.ground.ignoresSafeArea() } }
                .background(LockAnchor(window: lockWindow))
                .environment(engine)
                .environment(notes)
                .environment(pages)
                .environment(lock)
                .preferredColorScheme(.dark)
                .alert("The lock is off", isPresented: Binding(get: { lock.note != nil }, set: { if !$0 { lock.readNote() } }), presenting: lock.note) { _ in
                    Button("OK") {}
                } message: { Text($0) }
                .task {
                    // A file iOS opened the app with has been claimed long before this.
                    try? await Task.sleep(for: .seconds(20))
                    TemporaryFiles.sweepHandedOver()
                }
                // Shortcuts comes back through the run link when a Notes run ends, or a
                // Messages one fails. Export 5 also opens unbubble://… to bring the app
                // forward, which needs nothing more.
                .onOpenURL { url in
                    // A zip opened from Files or another app: see whether it has changed.
                    if url.isFileURL { return open(url) }
                    guard url.scheme == "unbubble" else { return }
                    switch url.host {
                    case "notes": notes.returned(RunReturn(url))
                    case "messages": Task { await engine.returned(RunReturn(url)) }
                    default: break
                    }
                }
        }
        // Siri knows the chats by name, and forgets the names when the lock is turned on.
        .onChange(of: lock.isOn ? [] : engine.library.entries.map(\.title), initial: true) { _, _ in UnbubbleShortcuts.updateAppShortcutParameters() }
        .onChange(of: scenePhase) { _, phase in
            engine.sceneChanged(to: phase)
            notes.sceneChanged(to: phase)
        }
    }

    private func open(_ url: URL) {
        let makers = [engine.maker, notes.maker], isCovered = pages.isCovered || makers.contains { $0.file != nil || $0.saving != nil }
        // A share sheet that is up goes first: nothing can open over it, and the file it was
        // for stays offered at the foot of the screen.
        for maker in makers { (maker.file, maker.saving) = (nil, nil) }
        pages.uncover()
        Task {
            if isCovered { try? await Task.sleep(for: .milliseconds(700)) }
            pages.check(url)
        }
    }
}

#if DEBUG
private struct TestDoorman: Doorman {
    let answer: Bool
    var method: String? { "Face ID" }
    func ask(_ reason: String) async -> Bool { answer }
}
#endif
