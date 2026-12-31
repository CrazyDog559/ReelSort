import Foundation

public enum MediaKind: String, Codable, CaseIterable, Sendable {
    case video, photo, audio

    public var folder: String {
        switch self {
        case .video: "Video"
        case .photo: "Photos"
        case .audio: "Audio"
        }
    }

    static let videoExtensions: Set<String> = ["mp4", "mov", "m4v", "avi", "mkv", "mts", "m2ts", "mxf", "webm", "mpg", "mpeg", "wmv", "flv", "3gp", "braw", "r3d", "insv"]
    static let photoExtensions: Set<String> = Set(["jpg", "jpeg", "png", "heic", "heif", "tif", "tiff", "gif", "bmp", "webp", "avif", "jxl"]).union(rawExtensions)
    static let rawExtensions: Set<String> = ["dng", "cr2", "cr3", "nef", "arw", "raf", "orf", "rw2", "pef", "srw", "x3f", "insp"]
    static let audioExtensions: Set<String> = ["wav", "mp3", "aif", "aiff", "m4a", "aac", "flac", "caf", "ogg", "opus", "wma"]

    public init?(fileExtension ext: String) {
        let e = ext.lowercased()
        if Self.videoExtensions.contains(e) { self = .video }
        else if Self.photoExtensions.contains(e) { self = .photo }
        else if Self.audioExtensions.contains(e) { self = .audio }
        else { return nil }
    }
}

public enum Category: String, Codable, CaseIterable, Sendable, Identifiable {
    // Video
    case mainFootage, talkingHead, interview, bRoll, drone, screenRecording, motionGraphics, videoUnread
    // Photos
    case portraits, people, animals, food, landscapes, places, objects, screenshots, graphics, documents, photoUnread
    // Audio
    case music, voiceover, ambience
    case sfxTransitions, sfxImpacts, sfxInterface, sfxNature, sfxAnimals, sfxVehicles, sfxPeople, sfxMusical, sfxOther

    public var id: String { rawValue }

    public var kind: MediaKind {
        switch self {
        case .mainFootage, .talkingHead, .interview, .bRoll, .drone, .screenRecording, .motionGraphics, .videoUnread: .video
        case .portraits, .people, .animals, .food, .landscapes, .places, .objects, .screenshots, .graphics, .documents, .photoUnread: .photo
        default: .audio
        }
    }

    public var title: String {
        switch self {
        case .mainFootage: "Main Footage"
        case .talkingHead: "Talking Head"
        case .interview: "Interview"
        case .bRoll: "B-Roll"
        case .drone: "Drone"
        case .screenRecording: "Screen Recordings"
        case .motionGraphics: "Motion Graphics"
        case .videoUnread, .photoUnread: "Unrecognized"
        case .portraits: "Portraits"
        case .people: "People"
        case .animals: "Animals"
        case .food: "Food"
        case .landscapes: "Landscapes"
        case .places: "Places"
        case .objects: "Objects"
        case .screenshots: "Screenshots"
        case .graphics: "Graphics"
        case .documents: "Documents"
        case .music: "Music"
        case .voiceover: "Voiceover"
        case .ambience: "Ambience"
        case .sfxTransitions: "SFX/Transitions"
        case .sfxImpacts: "SFX/Impacts"
        case .sfxInterface: "SFX/Clicks and Beeps"
        case .sfxNature: "SFX/Nature"
        case .sfxAnimals: "SFX/Animals"
        case .sfxVehicles: "SFX/Vehicles"
        case .sfxPeople: "SFX/People"
        case .sfxMusical: "SFX/Musical"
        case .sfxOther: "SFX/Other"
        }
    }

    /// Folder inside the sorted folder, e.g. "Video/B-Roll".
    public var folder: String { kind.folder + "/" + title }

    /// Leading part of the file name. Photos are named by subject alone.
    var prefix: String? {
        switch self {
        case .screenRecording: "Screen-Recording"
        case .videoUnread: "Video"
        case .music, .voiceover, .ambience, .mainFootage, .talkingHead, .interview, .bRoll, .drone, .motionGraphics:
            title.replacingOccurrences(of: " ", with: "-")
        default:
            kind == .audio ? "SFX" : nil
        }
    }

    public static func options(for kind: MediaKind) -> [Category] { allCases.filter { $0.kind == kind } }
}

/// One media file, plus any files that must travel with it (RAW twin, XMP, Live Photo clip, captions).
public struct SourceFile: Sendable, Hashable {
    public var url: URL
    public var kind: MediaKind
    public var companions: [URL]
    public var size: Int64
    public var modified: Date
    public var fingerprint: String
}

public struct SkippedFile: Identifiable, Sendable {
    public enum Reason: Sendable, Equatable {
        case alreadySorted
        case duplicate(of: String)
        case unreadable
    }
    public var id: URL { url }
    public var url: URL
    public var reason: Reason
}

public struct PlannedFile: Identifiable, Sendable {
    public let id: UUID
    public var source: SourceFile
    public var category: Category
    /// Human-readable subject such as "Ocean Waves".
    public var subject: String
    /// Files that look alike share a group and therefore a name.
    public var groupID: UUID
    public var date: Date
    public var duration: Double?
    public var print: [Float]?
    /// Why the user may want to double-check this one.
    public var reviewNote: String?
    public var include = true
    /// Path inside the sorted folder without extension, e.g. "Video/B-Roll/B-Roll_Ocean-Waves_001".
    public var targetStem = ""

    public var newName: String { (targetStem as NSString).lastPathComponent + "." + source.url.pathExtension.lowercased() }
    public var targetFolder: String { (targetStem as NSString).deletingLastPathComponent }
}

public struct SortOptions: Codable, Sendable, Equatable {
    public enum Transfer: String, Codable, Sendable, CaseIterable { case copy, move }
    public enum Engine: Codable, Sendable, Hashable {
        case apple
        case ollama(String)
        case basic
    }
    public var transfer: Transfer = .copy
    public var engine: Engine = .apple
    /// Largest look-alike distance that still counts as "the same". Higher groups more loosely.
    public var similarity: Double = 0.55
    public init() {}
}

public struct ReelSortError: LocalizedError {
    public var errorDescription: String?
    public init(_ message: String) { errorDescription = message }
}
