import AppKit
import Observation
import ReelSortCore
import SwiftUI

@MainActor @Observable
final class AppModel {
    enum Phase { case setup, working(SortProgress), review, done(TransferResult) }

    var phase: Phase = .setup
    var plan: SortPlan?
    var errorText: String?
    var infoText: String?
    var confirmingUndo = false
    var options: SortOptions { didSet { save() } }
    private(set) var dropIn: URL?
    private(set) var destination: URL?
    private(set) var destinationHistory: History?
    private(set) var ollamaModels: [String]?
    private(set) var appleProblem: String?
    private var task: Task<Void, Never>?

    struct History { var count: Int; var canUndo: Bool }

    var isIdle: Bool { if case .setup = phase { true } else { false } }

    init() {
        let d = UserDefaults.standard
        options = d.data(forKey: "options").flatMap { try? JSONDecoder().decode(SortOptions.self, from: $0) } ?? SortOptions()
        func folder(_ key: String) -> URL? {
            d.string(forKey: key).map { URL(fileURLWithPath: $0, isDirectory: true) }
        }
        dropIn = folder("dropIn").flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
        destination = dropIn == nil ? nil : folder("destination")
        refreshHistory()
    }

    private func save() {
        let d = UserDefaults.standard
        d.set(try? JSONEncoder().encode(options), forKey: "options")
        d.set(dropIn?.path, forKey: "dropIn")
        d.set(destination?.path, forKey: "destination")
    }

    func refreshAI() async {
        appleProblem = AIAvailability.appleProblem()
        ollamaModels = await AIAvailability.ollamaModels()
        if appleProblem != nil, options.engine == .apple { options.engine = ollamaModels?.first.map { .ollama($0) } ?? .basic }
    }

    // MARK: Folders

    func setDropIn(_ url: URL) {
        guard isIdle else { return }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else {
            errorText = "Drop a folder here rather than a single file."
            return
        }
        guard url.standardizedFileURL != dropIn?.standardizedFileURL else { return }
        dropIn = url.standardizedFileURL
        destination = url.deletingLastPathComponent().appending(path: url.lastPathComponent + " Sorted", directoryHint: .isDirectory)
        infoText = nil
        refreshHistory()
        save()
    }

    func chooseDropIn() {
        if let url = pick("Choose the folder of new clips, photos and sounds. Only files in this folder get sorted.", start: dropIn) { setDropIn(url) }
    }

    func chooseDestination() {
        guard dropIn != nil, let url = pick("Choose where the sorted folders go. Files already there are never changed.", start: destination) else { return }
        destination = url.standardizedFileURL
        infoText = nil
        refreshHistory()
        save()
    }

    private func pick(_ message: String, start: URL?) -> URL? {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.canCreateDirectories = true
        p.message = message
        p.prompt = "Choose"
        p.directoryURL = start?.deletingLastPathComponent()
        return p.runModal() == .OK ? p.url : nil
    }

    var folderProblem: String? {
        guard let dropIn, let destination else { return nil }
        do { try Scanner.validate(dropIn: dropIn, destination: destination); return nil } catch { return error.localizedDescription }
    }

    private func refreshHistory() {
        destinationHistory = destination.flatMap { d in
            guard Library.exists(in: d), let l = try? Library.load(from: d) else { return nil }
            return History(count: l.records.count, canUndo: !l.batches.isEmpty)
        }
    }

    // MARK: Sorting

    func analyze() {
        guard let dropIn, let destination else { return }
        infoText = nil
        run { [options] report in
            let plan = try await Sorter().plan(dropIn: dropIn, destination: destination, options: options, progress: report)
            self.plan = plan
            if plan.files.isEmpty {
                let already = plan.skipped.filter { $0.reason == .alreadySorted }.count
                self.infoText = already > 0 ? "Nothing new to sort. All \(already) files in the drop-in folder were sorted earlier." : "There are no videos, photos or sounds in this folder."
                self.phase = .setup
            } else { self.phase = .review }
        }
    }

    func apply() {
        guard let plan else { return }
        run { [options] report in
            let result = try await Mover.apply(plan, transfer: options.transfer, progress: report)
            self.refreshHistory()
            self.phase = .done(result)
        }
    }

    func undo() {
        guard let destination else { return }
        do {
            let r = try Mover.undoLast(in: destination)
            infoText = "Took back \(r.restored) \(r.restored == 1 ? "file" : "files")." + (r.kept > 0 ? " \(r.kept) stayed put because they were changed or moved since." : "")
        } catch { errorText = error.localizedDescription }
        refreshHistory()
        plan = nil
        phase = .setup
    }

    func startOver() { plan = nil; phase = .setup; refreshHistory() }

    func cancel() { task?.cancel() }

    private func run(_ work: @escaping @MainActor (@escaping @Sendable (SortProgress) -> Void) async throws -> Void) {
        let fallback: Phase = if case .review = phase { .review } else { .setup }
        phase = .working(.init(phase: .scanning, done: 0, total: 0))
        // Keeps macOS from slowing the sort down, or sleeping, while another app is in front.
        let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Sorting media")
        task = Task {
            defer { ProcessInfo.processInfo.endActivity(activity) }
            do {
                try await work { p in
                    Task { @MainActor in if case .working = self.phase { self.phase = .working(p) } }
                }
            } catch {
                self.phase = fallback
                if !(error is CancellationError), !Task.isCancelled { self.errorText = error.localizedDescription }
            }
        }
    }

    // MARK: Editing the plan

    func edit(_ ids: Set<UUID>, _ change: (inout PlannedFile) -> Void) {
        guard var p = plan else { return }
        for i in p.files.indices where ids.contains(p.files[i].id) { change(&p.files[i]) }
        p.refreshNames()
        plan = p
    }

    func rename(group: UUID, to subject: String) {
        let clean = Naming.cleanSubject(subject, maxWords: 6)
        guard !clean.isEmpty, let p = plan else { return }
        edit(Set(p.files.filter { $0.groupID == group }.map(\.id))) { $0.subject = clean }
    }
}
