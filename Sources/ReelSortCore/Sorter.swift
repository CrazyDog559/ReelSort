import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

public struct SortProgress: Sendable {
    public enum Phase: Sendable { case scanning, reading, naming, transferring }
    public var phase: Phase
    public var done: Int
    public var total: Int
    public var current: URL?
    public init(phase: Phase, done: Int, total: Int, current: URL? = nil) {
        self.phase = phase; self.done = done; self.total = total; self.current = current
    }
}

public struct SortPlan: Sendable {
    public var dropIn: URL
    public var destination: URL
    public var files: [PlannedFile]
    public var skipped: [SkippedFile]
    public var ignoredCount: Int
    public var containsPremiereProject: Bool
    /// How many pictures the chosen AI couldn't describe, and were named another way.
    public var aiMisses: Int
    public var library: Library

    /// Recomputes folders, names and numbers after an edit.
    public mutating func refreshNames() {
        NameAssigner.assign(&files, library: library, destination: destination)
    }
}

/// Looks at everything new in the drop-in folder and proposes names. Changes nothing on disk.
public struct Sorter {
    public init() {}

    /// Guessing gender from a picture is often wrong, and a wrong guess would end up in every file name.
    private static let peopleRule = "If there are people, refer to them by role, clothing or activity, never as man, woman, boy or girl."

    private struct Reading: Sendable {
        var date: Date
        var duration: Double?
        var print: [Float] = []
        var video: VideoSignals?
        var sheet: Data?
        var photo: VisualAnalysis.Photo?
        var frame = FrameReading()
        var sound: SoundReading?
        var failed = false
    }

    public func plan(dropIn: URL, destination: URL, options: SortOptions, progress: @escaping @Sendable (SortProgress) -> Void) async throws -> SortPlan {
        progress(.init(phase: .scanning, done: 0, total: 0))
        try Scanner.validate(dropIn: dropIn, destination: destination)
        let library = try Library.load(from: destination)
        let engine = try await makeEngine(options.engine)
        let scan = try await Scanner.scan(dropIn: dropIn, destination: destination, library: library)
        let readings = try await readAll(scan.files, progress: progress)

        var plan = SortPlan(dropIn: dropIn, destination: destination, files: [], skipped: scan.skipped, ignoredCount: scan.ignoredCount, containsPremiereProject: scan.containsPremiereProject, aiMisses: 0, library: library)

        let order = scan.files.indices.sorted { readings[$0].date < readings[$1].date }
        let photos = order.filter { scan.files[$0].kind == .photo }
        let videos = order.filter { scan.files[$0].kind == .video }

        // Photos: group first, then describe one picture per new group.
        var photoGrouper = Grouper(threshold: options.similarity, existing: library.groups.filter { $0.category.kind == .photo })
        var photoGroups: [(id: UUID, members: [Int])] = []
        for i in photos where !readings[i].failed {
            let id = photoGrouper.place(readings[i].print, date: readings[i].photo?.date)
            if let g = photoGroups.firstIndex(where: { $0.id == id }) { photoGroups[g].members.append(i) } else { photoGroups.append((id, [i])) }
        }
        let newPhotoGroups = photoGroups.filter { g in !library.groups.contains { $0.id == g.id } }.count
        let total = newPhotoGroups + videos.filter { !readings[$0].failed }.count
        var done = 0

        func describe(_ image: CGImage?, prompt: String, kinds: [String]) async throws -> AIDescription? {
            guard let engine, let image else { return nil }
            for attempt in 1...2 {
                do {
                    let d = try await engine.describe(image, prompt: prompt, kinds: kinds)
                    if !Naming.cleanSubject(d.subject).isEmpty { return d }
                } catch {
                    // Cancelling surfaces as a request error from some engines.
                    try Task.checkCancellation()
                }
                // The model can be briefly busy, so give it one more go.
                if attempt == 1 { try await Task.sleep(for: .seconds(1)) }
            }
            plan.aiMisses += 1
            return nil
        }
        func add(_ i: Int, _ category: Category, _ subject: String, group: UUID, note: String?) {
            plan.files.append(PlannedFile(id: UUID(), source: scan.files[i], category: category, subject: subject, groupID: group, date: readings[i].date, duration: readings[i].duration, print: readings[i].print.isEmpty ? nil : readings[i].print, reviewNote: note))
        }

        var taken: [Category: Set<String>] = [:]
        for g in library.groups { taken[g.category, default: []].insert(g.subject.lowercased()) }
        func claim(_ subject: String, _ category: Category) -> String {
            let s = NameAssigner.distinct(subject, taken: taken[category] ?? [])
            taken[category, default: []].insert(s.lowercased())
            return s
        }

        for g in photoGroups {
            try Task.checkCancellation()
            if let known = library.groups.first(where: { $0.id == g.id }) {
                for i in g.members { add(i, known.category, known.subject, group: g.id, note: nil) }
                continue
            }
            let lead = g.members[g.members.count / 2]
            let url = scan.files[lead].url
            progress(.init(phase: .naming, done: done, total: total, current: url))
            let photo = try await BlockingWork.run { VisualAnalysis.loadPhoto(url) }
            let ai = try await describe(photo?.image, prompt: "Describe what this photo shows. Name the main subject plainly and specifically, such as \"Red Motorcycle\" or \"Hiker On Beach\". " + Self.peopleRule, kinds: AIKinds.photo)
            let decision = photo.map { Rules.photo(aiKind: ai?.kind, reading: readings[lead].frame, photo: $0) } ?? .init(category: .photoUnread)
            let subject = claim(ai.map { Naming.cleanSubject($0.subject) } ?? Naming.cleanSubject(VisualAnalysis.subject(from: readings[lead].frame.labels) ?? decision.category.title), decision.category)
            for i in g.members { add(i, decision.category, subject, group: g.id, note: decision.note) }
            done += 1
        }

        // Videos: every clip gets its own look, because look-alike clips can still be different kinds of shot.
        var groupers: [Category: Grouper] = [:]
        var subjects = Dictionary(library.groups.map { ($0.id, $0.subject) }, uniquingKeysWith: { a, _ in a })
        for i in videos where !readings[i].failed {
            try Task.checkCancellation()
            progress(.init(phase: .naming, done: done, total: total, current: scan.files[i].url))
            var signals = readings[i].video ?? VideoSignals()
            let sheet = readings[i].sheet.flatMap { CGImageSourceCreateWithData($0 as CFData, nil) }.flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
            let ai = try await describe(sheet, prompt: "These four pictures are moments from one video clip, in order. Name the main subject of the clip plainly and specifically, such as \"Ocean Waves\" or \"Cook In Kitchen\", and say what kind of shot it is. Don't mention the pictures themselves. " + Self.peopleRule, kinds: AIKinds.video)
            signals.aiKind = ai?.kind
            let decision = Rules.video(signals)
            var grouper = groupers[decision.category] ?? Grouper(threshold: options.similarity, existing: library.groups.filter { $0.category == decision.category })
            let group = grouper.place(readings[i].print, date: readings[i].date)
            groupers[decision.category] = grouper
            let subject = subjects[group] ?? claim(ai.map { Naming.cleanSubject($0.subject) } ?? Naming.cleanSubject(VisualAnalysis.subject(from: readings[i].frame.labels) ?? "Clip"), decision.category)
            subjects[group] = subject
            add(i, decision.category, subject, group: group, note: decision.note)
            done += 1
        }

        var soundGroups: [String: UUID] = [:]
        for i in order where scan.files[i].kind == .audio && !readings[i].failed {
            let url = scan.files[i].url, sound = readings[i].sound ?? SoundReading()
            let decision = Rules.audio(sound, fileName: url.deletingPathExtension().lastPathComponent, folderName: url.deletingLastPathComponent().lastPathComponent)
            let subject = Self.soundSubject(url: url, sound: sound, category: decision.category)
            let key = decision.category.rawValue + subject
            let id = soundGroups[key] ?? library.groups.first { $0.category == decision.category && $0.subject == subject }?.id ?? UUID()
            soundGroups[key] = id
            add(i, decision.category, subject, group: id, note: decision.note)
        }

        // Files macOS can't open (some camera formats) still get filed, under their own names.
        for i in order where readings[i].failed {
            let url = scan.files[i].url, stem = url.deletingPathExtension().lastPathComponent, folder = url.deletingLastPathComponent().lastPathComponent
            var category: Category, subject = Naming.cleanSubject(stem, maxWords: 6)
            switch scan.files[i].kind {
            case .video: category = Rules.videoLabel(in: stem) ?? Rules.videoLabel(in: folder) ?? .videoUnread
            case .photo: category = .photoUnread
            case .audio:
                category = Rules.audio(SoundReading(), fileName: stem, folderName: folder).category
                let words = Naming.meaningfulWords(in: stem)
                if !words.isEmpty { subject = Naming.cleanSubject(words.joined(separator: " ")) }
            }
            add(i, category, subject, group: UUID(), note: "macOS can't open this file, so it wasn't looked at")
        }
        plan.refreshNames()
        return plan
    }

    /// A descriptive original name beats a generic sound label.
    static func soundSubject(url: URL, sound: SoundReading, category: Category) -> String {
        let words = Naming.meaningfulWords(in: url.deletingPathExtension().lastPathComponent)
        if !words.isEmpty { return Naming.cleanSubject(words.joined(separator: " ")) }
        if category == .voiceover || category == .music { return category.title }
        if let label = sound.labels.first { return Naming.cleanSubject(label, maxWords: 2) }
        return category == .ambience ? "Ambience" : "Unknown"
    }

    private func readAll(_ files: [SourceFile], progress: @escaping @Sendable (SortProgress) -> Void) async throws -> [Reading] {
        var out = [Reading?](repeating: nil, count: files.count)
        try await withThrowingTaskGroup(of: (Int, Reading).self) { group in
            var next = 0, done = 0
            func launch() {
                guard next < files.count else { return }
                let i = next, file = files[i]
                next += 1
                group.addTask(priority: .userInitiated) { (i, try await Self.read(file)) }
            }
            for _ in 0..<4 { launch() }
            while let (i, r) = try await group.next() {
                out[i] = r
                done += 1
                progress(.init(phase: .reading, done: done, total: files.count, current: files[i].url))
                launch()
            }
        }
        return out.map { $0! }
    }

    private static func read(_ file: SourceFile) async throws -> Reading {
        try Task.checkCancellation()
        var out = Reading(date: file.modified)
        switch file.kind {
        case .photo:
            let read = try await BlockingWork.run { () -> (VisualAnalysis.Photo, FrameReading)? in
                guard let photo = VisualAnalysis.loadPhoto(file.url) else { return nil }
                return (photo, VisualAnalysis.read(photo.image, wantsPrint: true, wantsText: false))
            }
            guard let (loaded, frame) = read else { out.failed = true; return out }
            var photo = loaded
            out.date = photo.date ?? file.modified
            out.frame = frame
            out.print = frame.print
            photo.image = Self.pixel // The full picture isn't needed again until its group is described.
            out.photo = photo
        case .audio:
            do {
                let sound = try await SoundReading.listen(to: file.url)
                out.sound = sound
                out.duration = sound.duration
            } catch { try Task.checkCancellation(); out.failed = true }
        case .video:
            let video: VisualAnalysis.Video
            do { video = try await VisualAnalysis.loadVideo(file.url) } catch { try Task.checkCancellation(); out.failed = true; return out }
            out.date = video.date ?? file.modified
            out.duration = video.duration
            var s = VideoSignals()
            s.duration = video.duration
            s.hasAudio = video.hasAudio
            s.cameraMake = video.cameraMake
            s.fileName = file.url.deletingPathExtension().lastPathComponent
            s.folderName = file.url.deletingLastPathComponent().lastPathComponent
            let middle = video.frames.count / 2
            let (readings, sheet) = try await BlockingWork.run {
                (video.frames.enumerated().map { i, f in VisualAnalysis.read(f, wantsPrint: i == middle, wantsText: i % 3 == 0) }, jpeg(VisualAnalysis.contactSheet(video.frames)))
            }
            let n = Double(readings.count)
            let main = readings.compactMap { $0.faces.first }.filter { $0.height >= 0.12 }
            s.prominentFaceFraction = Double(main.count) / n
            s.twoFaceFraction = Double(readings.filter { r in r.faces.count >= 2 && r.faces[1].height >= 0.1 }.count) / n
            s.peopleFraction = Double(readings.filter { $0.people > 0 || !$0.faces.isEmpty }.count) / n
            s.faceDrift = drift(main)
            let texts = readings.enumerated().filter { $0.offset % 3 == 0 }.map { Double($0.element.textLines) }
            s.textLines = texts.reduce(0, +) / Double(max(texts.count, 1))
            if video.hasAudio, let sound = try? await SoundReading.listen(to: file.url) { s.speechFraction = sound.speechFraction }
            out.video = s
            out.frame = readings[middle]
            out.print = readings[middle].print
            out.sheet = sheet
        }
        return out
    }

    private static func drift(_ boxes: [CGRect]) -> Double {
        guard boxes.count > 1 else { return 0 }
        func spread(_ v: [CGFloat]) -> Double {
            let m = v.reduce(0, +) / CGFloat(v.count)
            return Double((v.map { ($0 - m) * ($0 - m) }.reduce(0, +) / CGFloat(v.count)).squareRoot())
        }
        return max(spread(boxes.map(\.midX)), spread(boxes.map(\.midY)))
    }

    private static let pixel: CGImage = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!.makeImage()!

    private static func jpeg(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let d = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(d, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        return CGImageDestinationFinalize(d) ? data as Data : nil
    }
}
