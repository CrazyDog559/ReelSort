import Foundation

public enum Naming {
    /// "a woman, in the Red dress!" -> "Woman Red Dress"
    public static func cleanSubject(_ raw: String, maxWords: Int = 5) -> String {
        let dropped: Set<String> = ["a", "an", "the", "image", "photo", "picture", "video", "footage", "showing"]
        let joining: Set<String> = ["of", "in", "on", "at", "with", "and", "is", "to", "for", "by", "near"]
        let folded = raw.folding(options: [.diacriticInsensitive], locale: nil).replacingOccurrences(of: "'", with: "").replacingOccurrences(of: "’", with: "")
        let words = folded.split { !($0.isLetter || $0.isNumber) }.map(String.init)
        var kept = words.filter { !dropped.contains($0.lowercased()) }
        if kept.isEmpty { kept = words }
        kept = Array(kept.prefix(maxWords))
        while kept.count > 1, joining.contains(kept.last!.lowercased()) { kept.removeLast() }
        while kept.count > 1, joining.contains(kept.first!.lowercased()) { kept.removeFirst() }
        return kept.map { String($0.prefix(18)) }.map { w in
            w.count > 1 && w == w.uppercased() ? w : w.prefix(1).uppercased() + w.dropFirst().lowercased()
        }.joined(separator: " ")
    }

    public static func baseName(category: Category, subject: String) -> String {
        let s = cleanSubject(subject, maxWords: 6).replacingOccurrences(of: " ", with: "-")
        let subjectPart = s.isEmpty ? "Untitled" : s
        guard let prefix = category.prefix else { return subjectPart }
        // Avoid "Music_Music_001".
        return subjectPart.lowercased() == prefix.lowercased() ? prefix : prefix + "_" + subjectPart
    }

    /// Words worth keeping from an original file name; empty when the name is camera noise such as "IMG_0231".
    public static func meaningfulWords(in fileName: String) -> [String] {
        let noise: Set<String> = ["img", "dsc", "dscf", "dscn", "mvi", "mov", "vid", "video", "clip", "gopr", "gx", "gh", "gp", "dji", "pxl", "rec", "audio", "track", "sound", "file", "untitled", "new", "copy", "final", "edit", "export", "render", "take", "version", "wav", "mp", "stereo", "mono", "khz", "bit", "freesound", "pixabay", "artlist", "epidemicsound", "epidemic", "mixkit", "zapsplat", "envato", "download", "sfx", "fx", "effect", "effects", "effectsound", "free", "royalty", "zoom", "tr", "lr", "recording", "memo", "screen", "screenshot", "image", "photo", "picture", "a", "the", "and", "of", "at", "am", "pm", "p", "k", "fps", "hd", "uhd"]
        var spaced = ""
        var previous: Character = " "
        for c in fileName {
            if c.isUppercase && previous.isLowercase { spaced.append(" ") }
            spaced.append(c)
            previous = c
        }
        return spaced.split { !$0.isLetter }.map(String.init).filter { w in
            w.count > 2 && !noise.contains(w.lowercased()) && w.lowercased().contains { "aeiouy".contains($0) }
        }
    }
}

/// Gives every planned file its final path without ever landing on an existing one.
public enum NameAssigner {
    public static func assign(_ files: inout [PlannedFile], library: Library, destination: URL) {
        // Two or more photos with the same name get their own folder.
        func key(_ f: PlannedFile) -> String { counterKey(f.category, Naming.baseName(category: f.category, subject: f.subject)) }
        var sharing: [String: Int] = [:]
        for f in files where f.include { sharing[key(f), default: 0] += 1 }

        var counters: [String: Int] = [:]
        let order = files.indices.sorted { a, b in
            files[a].date != files[b].date ? files[a].date < files[b].date
                : files[a].source.url.path.localizedStandardCompare(files[b].source.url.path) == .orderedAscending
        }
        for i in order {
            guard files[i].include else { files[i].targetStem = ""; continue }
            let f = files[i], k = key(f)
            let base = Naming.baseName(category: f.category, subject: f.subject)
            var folder = f.category.folder
            if let existing = library.groups.first(where: { $0.id == f.groupID && $0.category == f.category && $0.subject == f.subject }) {
                folder = existing.folder
            } else if f.category.kind == .photo, sharing[k, default: 0] > 1 {
                folder += "/" + base
            }
            // A name is numbered once per category, whichever folder its files are in, so no two files share a full name.
            let next = (counters[k] ?? highestNumber(base: base, folders: Set([folder, f.category.folder, f.category.folder + "/" + base]).map { destination.appending(path: $0) }, recorded: library.counters[k] ?? 0)) + 1
            counters[k] = next
            files[i].targetStem = folder + "/" + base + String(format: "_%03d", next)
        }
    }

    static func counterKey(_ category: Category, _ base: String) -> String { (category.folder + "/" + base).lowercased() }

    /// "Mountain View" -> "Mountain View 2" when a different-looking group already has the name.
    static func distinct(_ subject: String, taken: Set<String>) -> String {
        guard taken.contains(subject.lowercased()) else { return subject }
        var n = 2
        while taken.contains("\(subject) \(n)".lowercased()) { n += 1 }
        return "\(subject) \(n)"
    }

    /// Looks at what is really on disk as well as what was recorded, so numbers are never reused.
    static func highestNumber(base: String, folders: [URL], recorded: Int) -> Int {
        let names = folders.flatMap { (try? FileManager.default.contentsOfDirectory(atPath: $0.path)) ?? [] }
        let prefix = base.lowercased() + "_"
        return names.reduce(recorded) { best, name in
            let lower = name.lowercased()
            guard lower.hasPrefix(prefix) else { return best }
            return max(best, Int(lower.dropFirst(prefix.count).prefix { $0.isNumber }) ?? 0)
        }
    }
}
