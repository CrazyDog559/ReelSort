import AVFoundation
import CryptoKit
import Foundation

public struct ScanResult: Sendable {
    public var files: [SourceFile] = []
    public var skipped: [SkippedFile] = []
    /// Non-media files that were seen and left alone.
    public var ignoredCount = 0
    public var containsPremiereProject = false
}

public enum Scanner {
    static let sidecars: Set<String> = ["xmp", "thm", "lrf", "srt", "aae", "vtt"]
    static let generatedFolders = ["adobe premiere pro ", "media cache", "peak files", "adobe after effects auto-save"]

    /// Folder rules that keep already-sorted files out of reach.
    public static func validate(dropIn: URL, destination: URL) throws {
        let d = dropIn.standardizedFileURL.resolvingSymlinksInPath().path, s = destination.standardizedFileURL.resolvingSymlinksInPath().path
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: d, isDirectory: &isDir), isDir.boolValue else {
            throw ReelSortError("The drop-in folder can't be found. It may have been moved or its drive unplugged.")
        }
        if d.lowercased() == s.lowercased() { throw ReelSortError("The drop-in folder and the sorted folder need to be two different folders.") }
        for kind in MediaKind.allCases where isInside(d, s + "/" + kind.folder) {
            throw ReelSortError("The drop-in folder is inside already-sorted files. Choose a folder outside “\(kind.folder)”.")
        }
        if Library.exists(in: dropIn) { throw ReelSortError("“\(dropIn.lastPathComponent)” is a sorted folder. ReelSort leaves sorted folders alone, so choose a different drop-in folder.") }
    }

    static func isInside(_ path: String, _ folder: String) -> Bool {
        let p = path.lowercased(), f = folder.lowercased()
        return p == f || p.hasPrefix(f + "/")
    }

    public static func scan(dropIn: URL, destination: URL, library: Library) async throws -> ScanResult {
        try validate(dropIn: dropIn, destination: destination)
        var result = ScanResult()
        let (media, side) = try collect(dropIn: dropIn, destination: destination, result: &result)

        let known = Set(library.records.map(\.fingerprint))
        var seen: [String: URL] = [:]
        for (primary, companions) in await pair(media: media, sidecars: side) {
            try Task.checkCancellation()
            guard let kind = MediaKind(fileExtension: primary.pathExtension),
                  let v = try? primary.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
                  let size = v.fileSize, size > 0,
                  let print = try? fingerprint(primary, size: size) else {
                result.skipped.append(.init(url: primary, reason: .unreadable)); continue
            }
            if known.contains(print) { result.skipped.append(.init(url: primary, reason: .alreadySorted)); continue }
            if let first = seen[print], FileManager.default.contentsEqual(atPath: first.path, andPath: primary.path) {
                result.skipped.append(.init(url: primary, reason: .duplicate(of: first.lastPathComponent))); continue
            }
            seen[print] = primary
            result.files.append(SourceFile(url: primary, kind: kind, companions: companions, size: Int64(size), modified: v.contentModificationDate ?? .now, fingerprint: print))
        }
        return result
    }

    private static func collect(dropIn: URL, destination: URL, result: inout ScanResult) throws -> (media: [URL], sidecars: [URL]) {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey]
        guard let walker = FileManager.default.enumerator(at: dropIn, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles, .skipsPackageDescendants]) else {
            throw ReelSortError("ReelSort isn't allowed to read “\(dropIn.lastPathComponent)”. You can allow it in System Settings › Privacy & Security › Files and Folders.")
        }
        let sorted = destination.standardizedFileURL.resolvingSymlinksInPath().path
        var media: [URL] = [], side: [URL] = []
        while let url = walker.nextObject() as? URL {
            try Task.checkCancellation()
            guard let v = try? url.resourceValues(forKeys: Set(keys)) else { continue }
            if v.isDirectory == true {
                let name = url.lastPathComponent.lowercased()
                if isInside(url.resolvingSymlinksInPath().path, sorted) || Library.exists(in: url) || generatedFolders.contains(where: name.hasPrefix) {
                    walker.skipDescendants()
                }
                continue
            }
            guard v.isRegularFile == true, v.isSymbolicLink != true else { continue }
            let ext = url.pathExtension.lowercased()
            if MediaKind(fileExtension: ext) != nil { media.append(url) }
            else if sidecars.contains(ext) { side.append(url) }
            else {
                result.ignoredCount += 1
                if ext == "prproj" { result.containsPremiereProject = true }
            }
        }
        return (media, side)
    }

    /// Joins RAW+JPEG twins, Live Photo clips and sidecars to the file they belong to.
    private static func pair(media: [URL], sidecars: [URL]) async -> [(URL, [URL])] {
        func key(_ u: URL) -> String { u.deletingPathExtension().path.lowercased() }
        var companions: [URL: [URL]] = [:]
        var primaries: [URL] = []
        for (_, urls) in Dictionary(grouping: media, by: key) {
            let photos = urls.filter { MediaKind(fileExtension: $0.pathExtension) == .photo }
            guard urls.count > 1, let lead = photos.first(where: { !MediaKind.rawExtensions.contains($0.pathExtension.lowercased()) }) ?? photos.first else {
                primaries += urls; continue
            }
            primaries.append(lead)
            for other in urls where other != lead {
                let ext = other.pathExtension.lowercased()
                var joins = MediaKind.rawExtensions.contains(ext)
                if ext == "mov", let d = try? await AVURLAsset(url: other).load(.duration).seconds { joins = d <= 5 }
                if joins { companions[lead, default: []].append(other) } else { primaries.append(other) }
            }
        }
        let byStem = Dictionary(grouping: primaries, by: key)
        let byFullName = Dictionary(primaries.map { ($0.path.lowercased(), $0) }, uniquingKeysWith: { a, _ in a })
        for s in sidecars {
            // "clip.srt" belongs to "clip.mp4"; "photo.cr2.xmp" belongs to "photo.cr2".
            if let owner = byStem[key(s)]?.first ?? byFullName[key(s)] ?? byStem[key(s.deletingPathExtension())]?.first {
                companions[owner, default: []].append(s)
            }
        }
        return primaries.sorted { // "IMG_1" before "IMG_1 copy", so of two identical files the original is the one kept.
            $0.deletingPathExtension().path.localizedStandardCompare($1.deletingPathExtension().path) == .orderedAscending
        }
            .map { ($0, (companions[$0] ?? []).sorted { $0.path < $1.path }) }
    }

    /// Size plus the first, middle and last megabyte: quick even for huge clips.
    static func fingerprint(_ url: URL, size: Int) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA256()
        hash.update(data: Data("\(size)".utf8))
        let mb = 1 << 20
        if size <= 3 * mb {
            if let d = try handle.readToEnd() { hash.update(data: d) }
        } else {
            for offset in [0, size / 2, size - mb] {
                try handle.seek(toOffset: UInt64(offset))
                if let d = try handle.read(upToCount: mb) { hash.update(data: d) }
            }
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
