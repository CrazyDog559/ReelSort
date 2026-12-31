import Foundation

/// Everything measured about a clip, before deciding what kind of shot it is.
struct VideoSignals {
    var duration = 0.0
    var hasAudio = false
    var speechFraction = 0.0
    /// Share of frames whose biggest face is prominent, and how tall that face is.
    var prominentFaceFraction = 0.0
    var twoFaceFraction = 0.0
    var peopleFraction = 0.0
    /// How far the main face wanders between frames, as a share of the picture.
    var faceDrift = 0.0
    var textLines = 0.0
    var cameraMake: String?
    var fileName = ""
    var folderName = ""
    var aiKind: String?
}

struct Decision<T: Equatable>: Equatable { var category: T; var note: String? }

enum Rules {
    static func has(_ text: String, _ words: [String]) -> Bool {
        let t = " " + text.lowercased().map { $0.isLetter ? $0 : " " }.reduce(into: "") { s, c in
            if !(c == " " && s.hasSuffix(" ")) { s.append(c) }
        } + " "
        return words.contains { t.contains(" " + $0 + " ") }
    }

    /// The user's own labels, such as a folder called "b-roll", beat any guess.
    static func videoLabel(in name: String) -> Category? {
        if has(name, ["b roll", "broll"]) { return .bRoll }
        if has(name, ["talking head", "talkinghead"]) { return .talkingHead }
        if has(name, ["interview", "interviews"]) { return .interview }
        if has(name, ["a roll", "aroll", "main footage", "main cam", "a cam"]) { return .mainFootage }
        if has(name, ["drone", "aerial", "aerials"]) { return .drone }
        if has(name, ["screen recording", "screen recordings", "screenrecording", "screen capture", "rpreplay"]) { return .screenRecording }
        if has(name, ["motion graphics", "mograph", "lower third", "lowerthird", "intro animation", "overlay", "overlays"]) { return .motionGraphics }
        return nil
    }

    static func video(_ s: VideoSignals) -> Decision<Category> {
        if let c = videoLabel(in: s.fileName) ?? videoLabel(in: s.folderName) { return .init(category: c) }
        let ai = s.aiKind
        let faceOnScreen = s.prominentFaceFraction >= 0.6
        let talks = s.speechFraction >= 0.35

        if faceOnScreen && talks {
            if s.twoFaceFraction >= 0.5 { return .init(category: .interview) }
            // Walking around while talking is coverage, not a talking head.
            return .init(category: s.faceDrift < 0.18 ? .talkingHead : .mainFootage)
        }
        if ai == "computer or phone screen", !faceOnScreen { return .init(category: .screenRecording) }
        if ai == nil, s.textLines >= 25, s.cameraMake == nil, !faceOnScreen { return .init(category: .screenRecording, note: "Looks like a screen recording because of all the text") }
        if ai == "animated graphics or titles", s.cameraMake == nil, !faceOnScreen { return .init(category: .motionGraphics) }
        if s.prominentFaceFraction < 0.3, !talks {
            if s.cameraMake?.lowercased().contains("dji") == true || s.fileName.lowercased().hasPrefix("dji") { return .init(category: .drone) }
            // Models call many wide or overhead shots "aerial", so that alone only earns a flag.
            if ai == "aerial drone view" { return .init(category: .bRoll, note: "Might be a drone shot") }
        }
        if ai == "person talking to camera", faceOnScreen, !talks {
            // Usually a camera angle whose sound was recorded separately.
            return .init(category: .talkingHead, note: "Looks like someone talking, but there's no clear speech in the clip")
        }
        if ai == "interview or conversation", talks { return .init(category: .interview, note: "Conversation without clear faces") }
        if talks {
            return .init(category: .mainFootage, note: s.peopleFraction < 0.25 && s.prominentFaceFraction < 0.25 ? "Someone is talking but isn't on screen" : nil)
        }
        if s.duration >= 120, s.hasAudio, s.peopleFraction >= 0.4 { return .init(category: .mainFootage) }
        if faceOnScreen, s.duration >= 30 { return .init(category: .mainFootage, note: "A person fills the frame but isn't talking; could be B-roll") }
        return .init(category: .bRoll)
    }

    static func photo(aiKind: String?, reading: FrameReading, photo: VisualAnalysis.Photo) -> Decision<Category> {
        if photo.isScreenshot { return .init(category: .screenshots) }
        let bigFace = (reading.faces.first?.height ?? 0) > 0.14
        switch aiKind {
        case "portrait of one person":
            return .init(category: reading.faces.count > 1 ? .people : .portraits)
        case "group or people doing something":
            return .init(category: reading.faces.count == 1 && bigFace ? .portraits : .people)
        case "animal": return .init(category: .animals)
        case "food or drink": return .init(category: .food)
        case "landscape or nature": return .init(category: .landscapes)
        case "building, city or room": return .init(category: .places)
        case "object or product": return .init(category: .objects)
        case "screenshot": return .init(category: photo.hasCamera ? .objects : .screenshots, note: photo.hasCamera ? "Looks like a photo of a screen" : nil)
        case "logo, illustration or graphic": return .init(category: photo.hasCamera ? .objects : .graphics)
        case "document or text page": return .init(category: .documents)
        default: break
        }
        func label(_ names: [String]) -> Bool { names.contains { (reading.labels[$0] ?? 0) > 0.4 } }
        if reading.faces.count == 1 && bigFace { return .init(category: .portraits) }
        if !reading.faces.isEmpty || label(["people", "crowd"]) { return .init(category: .people) }
        if label(["animal", "mammal", "bird", "dog", "cat", "fish", "insect"]) { return .init(category: .animals) }
        if label(["food", "drink", "dessert", "fruit"]) { return .init(category: .food) }
        if label(["document", "printed_page", "receipt"]) { return .init(category: .documents) }
        if photo.hasAlpha && !photo.hasCamera || label(["illustrations", "logo"]) { return .init(category: .graphics) }
        if label(["building", "interior_room", "street", "cityscape", "bridge"]) { return .init(category: .places) }
        if label(["mountain", "beach", "ocean", "sky", "forest", "land", "water_body", "sunset_sunrise", "grass", "desert"]) { return .init(category: .landscapes) }
        return .init(category: .objects)
    }

    static func audio(_ s: SoundReading, fileName: String, folderName: String) -> Decision<Category> {
        func named(_ words: [String]) -> Bool { has(fileName, words) }
        if named(["voiceover", "voice over", "vo", "narration", "dialogue", "dialog"]) { return .init(category: .voiceover) }
        if named(["ambience", "ambiance", "ambient", "atmosphere", "room tone", "roomtone"]) { return .init(category: .ambience) }
        if let c = effect(in: fileName.lowercased().split { !$0.isLetter }.map(String.init)), s.duration < 30 { return .init(category: c) }
        if has(folderName, ["music", "songs", "soundtrack"]) { return .init(category: .music) }
        if has(folderName, ["voiceover", "voice over", "vo"]) { return .init(category: .voiceover) }

        let heard = s.labels.first.flatMap { effect(in: $0.split(separator: "_").map(String.init)) }
        if s.duration >= 2, s.speechFraction >= 0.5, s.speechFraction > s.musicLevel { return .init(category: .voiceover) }
        if s.duration >= 15, s.musicLevel >= 0.4 {
            return .init(category: .music, note: s.musicLevel < 0.7 ? "Might be music or a sound effect" : nil)
        }
        if s.duration >= 20 {
            // One clear source, like a motorcycle pulling away, is still an effect. Beds and loops run longer.
            let crowd = ["crowd", "chatter", "applause", "clapping", "cheering"].contains(s.labels.first ?? "")
            if s.duration < 45, let heard, [.sfxAnimals, .sfxVehicles, .sfxPeople].contains(heard), !crowd { return .init(category: heard) }
            return .init(category: .ambience, note: s.labels.isEmpty ? "Couldn't tell what this sound is" : nil)
        }
        if let heard { return .init(category: heard) }
        if s.musicLevel >= 0.5 { return .init(category: .sfxMusical) }
        return .init(category: .sfxOther, note: s.labels.isEmpty ? "Couldn't tell what this sound is" : nil)
    }

    private static let effectWords: [(Category, Set<String>)] = [
        (.sfxTransitions, ["whoosh", "swoosh", "swish", "swoop", "transition", "transitions", "riser", "risers", "sweep", "whip"]),
        (.sfxImpacts, ["impact", "hit", "boom", "thump", "thud", "punch", "slam", "crash", "smash", "bang", "explosion", "gunshot", "gunfire", "fireworks", "glass", "breaking", "slap", "smack", "drop", "artillery", "firecracker", "crushing", "cracking", "slammed"]),
        (.sfxInterface, ["click", "clicking", "beep", "ding", "pop", "ui", "button", "notification", "alarm", "ringtone", "typing", "keyboard", "tick", "camera", "shutter", "bleep", "error", "glitch", "chime", "mouse"]),
        (.sfxNature, ["wind", "rain", "raindrop", "thunder", "thunderstorm", "water", "ocean", "sea", "waves", "stream", "fire", "crackle", "splashing", "splash", "drip", "leaves"]),
        (.sfxAnimals, ["dog", "cat", "bird", "animal", "bark", "meow", "chirp", "cow", "horse", "frog", "roar", "growl", "owl", "crow", "duck", "purr", "croak", "snake", "whale", "insect", "mosquito", "fly", "bee", "cricket", "turkey", "chicken", "rooster", "fowl", "goose", "pig", "sheep", "goat", "lion", "coyote", "wolf", "elephant"]),
        (.sfxVehicles, ["car", "engine", "vehicle", "truck", "train", "motorcycle", "airplane", "aircraft", "helicopter", "siren", "boat", "traffic", "rail", "subway", "emergency", "ambulance", "race", "bus", "tire", "horn"]),
        (.sfxPeople, ["laugh", "laughter", "giggling", "applause", "clapping", "cheer", "cheering", "crowd", "scream", "screaming", "cough", "sneeze", "footsteps", "footstep", "breathing", "gasp", "booing", "whistling", "chatter", "burp", "sigh", "person", "baby", "crying", "snoring", "slurp", "chewing", "biting", "shout", "nose"]),
        (.sfxMusical, ["drum", "cymbal", "piano", "guitar", "sting", "stinger", "jingle", "bell", "gong", "orchestra", "synthesizer", "bass", "percussion", "glockenspiel", "marimba", "harp", "violin", "trumpet", "organ", "tambourine", "chord"]),
    ]

    /// First matching word wins, so the strongest label decides.
    static func effect(in words: [String]) -> Category? {
        for w in words { if let hit = effectWords.first(where: { $0.1.contains(w) }) { return hit.0 } }
        return nil
    }
}
