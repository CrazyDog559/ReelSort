import Foundation

public struct TransferResult: Sendable {
    public var sorted = 0
    public var failures: [(name: String, reason: String)] = []
    public var cancelled = false
}

public struct UndoResult: Sendable {
    public var restored = 0
    /// Files left where they are because they changed, moved, or their old spot is taken.
    public var kept = 0
}

/// The only code that changes anything on disk. It adds to the sorted folder and never replaces, renames or removes what is there.
public enum Mover {
    public static func apply(_ input: SortPlan, transfer: SortOptions.Transfer, progress: @escaping @Sendable (SortProgress) -> Void) async throws -> TransferResult {
        var plan = input
        try Scanner.validate(dropIn: plan.dropIn, destination: plan.destination)
        // Re-read, in case another sort or manual change happened while the user was reviewing.
        plan.library = try Library.load(from: plan.destination)
        let known = Set(plan.library.records.map(\.fingerprint))
        plan.files.removeAll { !$0.include || known.contains($0.source.fingerprint) }
        plan.refreshNames()
        guard !plan.files.isEmpty else { return TransferResult() }

        let fm = FileManager.default
        try fm.createDirectory(at: plan.destination, withIntermediateDirectories: true)
        try checkSpace(plan, transfer: transfer)

        let batch = Library.Batch(id: UUID(), date: .now, transfer: transfer)
        var library = plan.library
        let groupIDs = groupMap(plan)
        let work: [(file: PlannedFile, record: Library.Record)] = try plan.files.map { f in
            let entries = try ([f.source.url] + f.source.companions).map { url in
                let a = try fm.attributesOfItem(atPath: url.path)
                return Library.Entry(original: url.path, sorted: sortedPath(for: url, of: f), size: (a[.size] as? NSNumber)?.int64Value ?? 0, modified: a[.modificationDate] as? Date ?? .now)
            }
            return (f, Library.Record(fingerprint: f.source.fingerprint, files: entries, groupID: groupIDs[f.id]!, batchID: batch.id))
        }
        library.inProgress = work.map(\.record)
        try library.save(to: plan.destination)

        var result = TransferResult()
        for (n, item) in work.enumerated() {
            if Task.isCancelled { result.cancelled = true; break }
            progress(.init(phase: .transferring, done: n, total: work.count, current: item.file.source.url))
            do {
                try transferOne(item.record, transfer: transfer, destination: plan.destination)
                library.records.append(item.record)
                remember(item.file, id: item.record.groupID, in: &library)
                result.sorted += 1
            } catch {
                result.failures.append((item.file.source.url.lastPathComponent, error.localizedDescription))
            }
        }
        library.inProgress = []
        if result.sorted > 0 { library.batches.append(batch) }
        try library.save(to: plan.destination)
        progress(.init(phase: .transferring, done: work.count, total: work.count))
        return result
    }

    /// "shot.CR2.xmp" keeps its double extension next to "Red-Car_001.jpg".
    static func sortedPath(for url: URL, of file: PlannedFile) -> String {
        let original = file.source.url.deletingPathExtension().lastPathComponent, name = url.lastPathComponent
        return file.targetStem + (name.lowercased().hasPrefix(original.lowercased() + ".") ? name.dropFirst(original.count).lowercased() : "." + url.pathExtension.lowercased())
    }

    private static func transferOne(_ record: Library.Record, transfer: SortOptions.Transfer, destination: URL) throws {
        let fm = FileManager.default
        var finished: [(from: URL, to: URL)] = []
        do {
            for entry in record.files {
                let from = URL(fileURLWithPath: entry.original), to = destination.appending(path: entry.sorted)
                try fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
                guard !fm.fileExists(atPath: to.path) else { throw ReelSortError("A file named “\(to.lastPathComponent)” already exists.") }
                switch transfer {
                case .move:
                    try fm.moveItem(at: from, to: to)
                case .copy:
                    // Instant and free of extra space on the same APFS drive; elsewhere a full copy, given its real name only once complete.
                    let partial = to.deletingLastPathComponent().appending(path: ".reelsort-partial-" + UUID().uuidString)
                    do {
                        try fm.copyItem(at: from, to: partial)
                        try fm.moveItem(at: partial, to: to)
                    } catch { try? fm.removeItem(at: partial); throw error }
                }
                finished.append((from, to))
            }
        } catch {
            // Keep a file and its companions together: put back whatever this record already did.
            for f in finished.reversed() {
                if transfer == .move { try? fm.moveItem(at: f.to, to: f.from) } else { try? fm.removeItem(at: f.to) }
            }
            throw error
        }
    }

    /// An existing group keeps its identity unless the user renamed or recategorised the new files.
    private static func groupMap(_ plan: SortPlan) -> [UUID: UUID] {
        var fresh: [String: UUID] = [:], out: [UUID: UUID] = [:]
        for f in plan.files {
            if let g = plan.library.groups.first(where: { $0.id == f.groupID }), g.category != f.category || g.subject != f.subject {
                let key = "\(f.groupID)\(f.category)\(f.subject)"
                fresh[key] = fresh[key] ?? UUID()
                out[f.id] = fresh[key]
            } else { out[f.id] = f.groupID }
        }
        // Files split out of one new group by editing also need separate identities.
        var owner: [UUID: String] = [:]
        for f in plan.files {
            let id = out[f.id]!, look = "\(f.category)\(f.subject)"
            if owner[id] == nil { owner[id] = look }
            else if owner[id] != look {
                let key = "\(id)\(look)"
                fresh[key] = fresh[key] ?? UUID()
                out[f.id] = fresh[key]
            }
        }
        return out
    }

    private static func remember(_ file: PlannedFile, id: UUID, in library: inout Library) {
        let stem = file.targetStem as NSString
        let name = stem.lastPathComponent
        if let cut = name.lastIndex(of: "_"), let number = Int(name[name.index(after: cut)...]) {
            let key = NameAssigner.counterKey(file.category, String(name[..<cut]))
            library.counters[key] = max(library.counters[key] ?? 0, number)
        }
        if let i = library.groups.firstIndex(where: { $0.id == id }) {
            if library.groups[i].prints.count < 3, let p = file.print { library.groups[i].prints.append(Library.pack(p)) }
        } else {
            library.groups.append(.init(id: id, category: file.category, subject: file.subject, folder: stem.deletingLastPathComponent, prints: file.print.map { [Library.pack($0)] } ?? []))
        }
    }

    private static func checkSpace(_ plan: SortPlan, transfer: SortOptions.Transfer) throws {
        let key: Set<URLResourceKey> = [.volumeIdentifierKey, .volumeSupportsFileCloningKey, .volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey]
        let from = try plan.dropIn.resourceValues(forKeys: key), to = try plan.destination.resourceValues(forKeys: key)
        let sameVolume = from.volumeIdentifier?.isEqual(to.volumeIdentifier) == true
        if sameVolume && (transfer == .move || to.volumeSupportsFileCloning == true) { return }
        let needed = plan.files.reduce(Int64(0)) { $0 + $1.source.size }
        // External drives report 0 for "important usage", so fall back to plain free space.
        let free = max(to.volumeAvailableCapacityForImportantUsage ?? 0, Int64(to.volumeAvailableCapacity ?? 0))
        guard needed < free else {
            let f = ByteCountFormatter()
            throw ReelSortError("There isn't enough room: these files need \(f.string(fromByteCount: needed)) and the drive has \(f.string(fromByteCount: free)) free. Nothing was changed.")
        }
    }

    // MARK: Undo

    /// Takes back the most recent sort. Copies go to the Trash; moved files return to where they came from.
    public static func undoLast(in destination: URL) throws -> UndoResult {
        var library = try Library.load(from: destination)
        guard let batch = library.batches.last else { return UndoResult() }
        let fm = FileManager.default
        var result = UndoResult()
        var folders: Set<String> = []
        for record in library.records where record.batchID == batch.id {
            var changedMain = false
            for (n, entry) in record.files.enumerated() {
                let file = destination.appending(path: entry.sorted), home = URL(fileURLWithPath: entry.original)
                let a = try? fm.attributesOfItem(atPath: file.path)
                let same = (a?[.size] as? NSNumber)?.int64Value == entry.size && abs((a?[.modificationDate] as? Date ?? .distantPast).timeIntervalSince(entry.modified)) < 2
                do {
                    guard same, !(n > 0 && changedMain) else { throw ReelSortError("Changed since sorting") }
                    if batch.transfer == .copy { try fm.trashItem(at: file, resultingItemURL: nil) }
                    else {
                        guard !fm.fileExists(atPath: home.path) else { throw ReelSortError("Original spot is taken") }
                        try fm.createDirectory(at: home.deletingLastPathComponent(), withIntermediateDirectories: true)
                        try fm.moveItem(at: file, to: home)
                    }
                    folders.insert((entry.sorted as NSString).deletingLastPathComponent)
                    if n == 0 { result.restored += 1 }
                } catch {
                    if n == 0 { result.kept += 1; changedMain = true }
                }
            }
            if !changedMain { library.records.removeAll { $0.fingerprint == record.fingerprint } }
        }
        library.batches.removeLast()
        let used = Set(library.records.map(\.groupID))
        library.groups.removeAll { !used.contains($0.id) }
        try library.save(to: destination)
        for f in folders { removeEmptyFolders(f, in: destination) }
        return result
    }

    private static func removeEmptyFolders(_ relative: String, in destination: URL) {
        var path = relative
        while !path.isEmpty, path != "/" {
            let url = destination.appending(path: path)
            guard let left = try? FileManager.default.contentsOfDirectory(atPath: url.path), left.allSatisfy({ $0 == ".DS_Store" }) else { return }
            try? FileManager.default.removeItem(at: url)
            path = (path as NSString).deletingLastPathComponent
        }
    }
}
