import Foundation
import Observation
import UIKit

/// A file being made from an export. It belongs to the export and not to a screen: the
/// reader can look at the other tab while a long PDF is written and still be handed it.
@Observable
@MainActor
final class FileMaker {
    /// What is being made, as the screen calls it.
    private(set) var title = ""
    /// From 0 to 1 while a file is being made, nil otherwise.
    private(set) var progress: Double?
    private(set) var failure: String?
    /// The finished file, until the reader has been handed it.
    var file: ExportFile?
    /// The finished file, kept after the share sheet closes so it can be shared or saved
    /// again: readers swiped the sheet away, or picked Print, and then couldn't find it.
    private(set) var ready: ExportFile?
    /// The finished file, while the Files picker is up to save a copy of it.
    var saving: ExportFile?
    /// A finished PDF on its way to a printer, and a finished package with its result to show.
    var printing: ExportFile?
    var showing: ExportFile?

    /// Where a file goes the moment it is made.
    enum HandOff: Sendable { case share, print, show }

    private let name: String
    private var work: Task<ExportFile, Error>?
    private var background: UIBackgroundTaskIdentifier = .invalid

    var isBusy: Bool { progress != nil }

    init(name: String) { self.name = name }

    /// `write` runs off the main thread and reports how far it has got.
    func make(_ title: String, for handOff: HandOff = .share, _ write: @escaping @Sendable (_ report: @escaping @Sendable (Double) -> Void) async throws -> ExportFile) {
        guard !isBusy else { return }
        self.title = title
        progress = 0
        failure = nil
        file = nil
        ready = nil
        (saving, printing, showing) = (nil, nil, nil)
        // Saved photos can't be read while the phone is locked, and iOS stops an app it has
        // put away: the screen stays on, and a minute in the background is asked for.
        IdleTimer.hold(name, true)
        background = UIApplication.shared.beginBackgroundTask { [weak self] in self?.endBackground() }
        let work = Task.detached(priority: .userInitiated) { [weak self] in
            try await write { [weak self] value in Task { @MainActor [weak self] in self?.report(value) } }
        }
        self.work = work
        Task {
            let result = await work.result
            guard self.work == work else {
                // Cancelled, with the export it was made from.
                if let made = try? result.get() { try? FileManager.default.removeItem(at: made.url) }
                return
            }
            done()
            switch result {
            case .success(let made):
                ready = made
                switch handOff {
                case .share: file = made
                case .print: printing = made
                case .show: showing = made
                }
            case .failure(is CancellationError): break
            case .failure(let error): failure = "Couldn't make the \(title): \(error.localizedDescription)"
            }
        }
    }

    func cancel() {
        work?.cancel()
        done()
        file = nil
        ready = nil
        (saving, printing, showing) = (nil, nil, nil)
        failure = nil
    }

    func dismissFailure() { failure = nil }

    /// Opens the share sheet again for the finished file.
    func share() { if let ready { file = ready } }

    /// Opens the Files picker to save a copy of the finished file where the reader chooses.
    func save() { if let ready { saving = ready } }

    /// Hands the finished PDF to a printer.
    func printReady() { if let ready, ready.isPDF { printing = ready } }

    /// Opens a finished package's result again.
    func show() { if let ready { showing = ready } }

    /// The reader is done with the finished file. It stays in the app's temporary folder
    /// until the export is deleted or the app next starts.
    func dismissReady() { ready = nil }

    private func report(_ value: Double) {
        if isBusy { progress = max(progress ?? 0, value) }
    }

    private func done() {
        work = nil
        progress = nil
        IdleTimer.hold(name, false)
        endBackground()
    }

    private func endBackground() {
        if background != .invalid { UIApplication.shared.endBackgroundTask(background) }
        background = .invalid
    }
}

/// A finished file, with what the app knows of it once it is made.
struct ExportFile: Identifiable, Equatable, Sendable {
    let url: URL
    /// For a package: the SHA-256 of its list of files, to be written down apart from it.
    var manifest: String?
    /// For a PDF, or a package with one.
    var pages: Int?
    /// What a list of exhibits says about it.
    var exhibit: ExhibitList.Entry?
    /// What a declaration about it can have filled in.
    var facts: Declaration.Facts?
    var id: URL { url }
    static func == (a: ExportFile, b: ExportFile) -> Bool { a.url == b.url && a.manifest == b.manifest }

    var isPDF: Bool { url.pathExtension.lowercased() == "pdf" }
    var bytes: Int { (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0 }
    /// Many mail services turn away more than 20 to 25 MB.
    static let mostForEmail = 20_000_000
}
