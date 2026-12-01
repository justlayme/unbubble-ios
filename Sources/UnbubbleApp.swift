import SwiftUI

@main
struct UnbubbleApp: App {
    @State private var engine = ExportEngine()
    @State private var notes = NotesEngine()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(engine)
                .environment(notes)
                .preferredColorScheme(.dark)
                // Notes Export 2 comes back through its run link (x-success, x-cancel,
                // x-error) when its run ends.
                .onOpenURL { url in
                    guard url.scheme == "unbubble", url.host == "notes" else { return }
                    let result = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "result" }?.value
                    notes.returned(result: result)
                }
        }
        .onChange(of: scenePhase) { _, phase in
            engine.sceneChanged(to: phase)
            notes.sceneChanged(to: phase)
        }
    }
}
