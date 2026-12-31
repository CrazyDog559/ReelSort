import Foundation

/// The sorted folder's memory: what was sorted, which looks belong to which name, and which numbers are taken.
/// Lives at `<sorted folder>/.reelsort/library.json`, so it travels with the project.
public struct Library: Codable, Sendable {
    public struct Record: Codable, Sendable {
        public var fingerprint: String
        /// Relative paths of the main file and its companions.
        public var files: [Entry]
        public var groupID: UUID
        public var batchID: UUID
    }
    public struct Entry: Codable, Sendable {
        public var original: String
        public var sorted: String
        public var size: Int64
        public var modified: Date
    }
    public struct Group: Codable, Sendable {
        public var id: UUID
        public var category: Category
        public var subject: String
        public var folder: String
        /// Feature prints of up to three members, as little-endian Float16.
        public var prints: [Data]
    }
    public struct Batch: Codable, Sendable {
        public var id: UUID
        public var date: Date
        public var transfer: SortOptions.Transfer
    }

    public var version = 1
    public var records: [Record] = []
    public var groups: [Group] = []
    public var counters: [String: Int] = [:]
    public var batches: [Batch] = []
    /// Written before files are touched, so an interrupted sort can be reconciled next time.
    var inProgress: [Record] = []

    public init() {}

    static func url(in destination: URL) -> URL { destination.appending(path: ".reelsort/library.json") }

    public static func exists(in destination: URL) -> Bool { FileManager.default.fileExists(atPath: url(in: destination).path) }

    public static func load(from destination: URL) throws -> Library {
        let file = url(in: destination)
        guard FileManager.default.fileExists(atPath: file.path) else { return Library() }
        do {
            var library = try JSONDecoder().decode(Library.self, from: Data(contentsOf: file))
            library.reconcile(destination: destination)
            return library
        } catch {
            // Starting over silently would sort everything a second time.
            throw ReelSortError("ReelSort can't read its record of what was already sorted in “\(destination.lastPathComponent)”, so it stopped to avoid sorting files twice. The record is at \(file.path).")
        }
    }

    public func save(to destination: URL) throws {
        let file = Self.url(in: destination)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: file, options: .atomic)
    }

    private mutating func reconcile(destination: URL) {
        guard !inProgress.isEmpty else { return }
        for record in inProgress where !records.contains(where: { $0.fingerprint == record.fingerprint }) {
            let main = record.files[0]
            let size = (try? FileManager.default.attributesOfItem(atPath: destination.appending(path: main.sorted).path)[.size] as? NSNumber)?.int64Value
            if size == main.size { records.append(record) }
        }
        inProgress = []
    }
}

extension Library {
    static func pack(_ print: [Float]) -> Data {
        print.map { Float16($0) }.withUnsafeBufferPointer { Data(buffer: $0) }
    }
    static func unpack(_ data: Data) -> [Float] {
        var out = [Float16](repeating: 0, count: data.count / 2)
        _ = out.withUnsafeMutableBytes { data.copyBytes(to: $0) }
        return out.map(Float.init)
    }
}
