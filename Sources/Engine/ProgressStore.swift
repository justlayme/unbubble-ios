import Foundation

/// Where an export's place is kept on disk between launches.
///
/// The place is saved after every stretch, so what it holds has to stay small. The plan of a
/// look for photos doesn't: a long chat has thousands of stretches, and writing them all out
/// again after each one came to gigabytes, which iOS reported as excessive disk writes
/// (App Store diagnostics for 1.3, 2026-12). So the plan has a file of its own, written only
/// when it changes, and the place says which plan it belongs to.
struct ProgressStore {
    let progressURL: URL
    let planURL: URL
    /// What the plan file holds, so a plan that hasn't changed isn't written again.
    private var written: Plan?

    private struct Plan: Codable, Equatable {
        let id: String
        let windows: [FilePass.Window]
    }

    init(folder: URL) {
        progressURL = folder.appending(path: "progress.json")
        planURL = folder.appending(path: "plan.json")
    }

    private static let options: Data.WritingOptions = [.atomic, .completeFileProtectionUnlessOpen]

    mutating func save(_ progress: ExportProgress) {
        var place = progress
        if let pass = progress.files {
            let plan = Plan(id: pass.plan, windows: pass.windows)
            if plan != written, let data = try? JSONEncoder().encode(plan), (try? data.write(to: planURL, options: Self.options)) != nil {
                written = plan
            }
            // A plan that couldn't be written goes with the place instead.
            if plan == written { place.files?.windows = [] }
        }
        guard let data = try? JSONEncoder().encode(place) else { return }
        try? data.write(to: progressURL, options: Self.options)
    }

    mutating func load() -> ExportProgress? {
        guard let data = try? Data(contentsOf: progressURL),
              var progress = try? JSONDecoder().decode(ExportProgress.self, from: data) else { return nil }
        // Versions before 1.3.2 kept the plan with the place.
        if let pass = progress.files, pass.windows.isEmpty {
            if let data = try? Data(contentsOf: planURL), let plan = try? JSONDecoder().decode(Plan.self, from: data), plan.id == pass.plan {
                progress.files?.windows = plan.windows
                written = plan
            } else {
                // The messages are all here; the look for photos can be started again.
                progress.files = nil
            }
        }
        return progress
    }

    mutating func clear() {
        written = nil
        for url in [progressURL, planURL] { try? FileManager.default.removeItem(at: url) }
    }
}
