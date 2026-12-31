import CoreGraphics
import Foundation
import FoundationModels
import ImageIO
import UniformTypeIdentifiers

struct AIDescription { var subject: String; var kind: String }

/// Something on this Mac that can look at a picture and say what it shows.
protocol AIEngine: Sendable {
    func describe(_ image: CGImage, prompt: String, kinds: [String]) async throws -> AIDescription
}

enum AIKinds {
    static let video = ["person talking to camera", "interview or conversation", "people doing something", "scenery or detail shot", "aerial drone view", "computer or phone screen", "animated graphics or titles"]
    static let photo = ["portrait of one person", "group or people doing something", "animal", "food or drink", "landscape or nature", "building, city or room", "object or product", "screenshot", "logo, illustration or graphic", "document or text page"]
}

public enum AIAvailability {
    /// nil when Apple's on-device model can look at pictures on this Mac, otherwise what is in the way.
    public static func appleProblem() -> String? {
        guard #available(macOS 27, *) else { return "Needs macOS 27 or later." }
        switch SystemLanguageModel.default.availability {
        case .available: return nil
        case .unavailable(.appleIntelligenceNotEnabled): return "Turn on Apple Intelligence in System Settings to use this."
        case .unavailable(.modelNotReady): return "The model is still downloading."
        case .unavailable(.deviceNotEligible): return "This Mac doesn't support Apple Intelligence."
        case .unavailable: return "Apple Intelligence isn't available right now."
        }
    }

    /// Picture-capable Ollama models stored on this Mac; nil when Ollama isn't running.
    public static func ollamaModels() async -> [String]? { await OllamaEngine.localVisionModels() }
}

func makeEngine(_ choice: SortOptions.Engine) async throws -> AIEngine? {
    switch choice {
    case .basic: return nil
    case .apple:
        if let problem = AIAvailability.appleProblem() { throw ReelSortError("Apple Intelligence can't be used: \(problem)") }
        if #available(macOS 27, *) { return AppleEngine() }
        return nil
    case .ollama(let model):
        guard let models = await OllamaEngine.localVisionModels() else { throw ReelSortError("Ollama isn't running. Open Ollama and try again, or choose a different AI.") }
        guard models.contains(model) else { throw ReelSortError("Ollama no longer has the model “\(model)”. Choose a different AI.") }
        return OllamaEngine(model: model)
    }
}

@available(macOS 27, *)
struct AppleEngine: AIEngine {
    func describe(_ image: CGImage, prompt: String, kinds: [String]) async throws -> AIDescription {
        let schema = try GenerationSchema(root: DynamicGenerationSchema(name: "Description", properties: [
            .init(name: "subject", description: "What it shows, in 2 to 4 words, for a file name", schema: DynamicGenerationSchema(type: String.self)),
            .init(name: "kind", description: "The best match", schema: DynamicGenerationSchema(name: "Kind", anyOf: kinds)),
        ]), dependencies: [])
        // SystemLanguageModel runs on this Mac only; a new session per picture keeps answers independent.
        let session = LanguageModelSession(model: SystemLanguageModel.default)
        let r = try await session.respond(schema: schema, options: GenerationOptions(samplingMode: .greedy)) {
            prompt
            Attachment(image)
        }
        return AIDescription(subject: try r.content.value(String.self, forProperty: "subject"), kind: try r.content.value(String.self, forProperty: "kind"))
    }
}

struct OllamaEngine: AIEngine {
    static let base = URL(string: "http://127.0.0.1:11434")!
    let model: String

    static func localVisionModels() async -> [String]? {
        struct Tags: Decodable { struct Model: Decodable { var name: String; var remote_host: String?; var remote_model: String? }; var models: [Model] }
        struct Show: Decodable { var capabilities: [String]? }
        var req = URLRequest(url: base.appending(path: "api/tags"))
        req.timeoutInterval = 3
        guard let (data, _) = try? await URLSession.shared.data(for: req), let tags = try? JSONDecoder().decode(Tags.self, from: data) else { return nil }
        var out: [String] = []
        // Ollama can also list models that run on its servers; those would upload the pictures, so leave them out.
        for m in tags.models where (m.remote_host ?? "").isEmpty && (m.remote_model ?? "").isEmpty && !m.name.hasSuffix("cloud") {
            var show = URLRequest(url: base.appending(path: "api/show"))
            show.httpMethod = "POST"
            show.timeoutInterval = 5
            show.httpBody = try? JSONEncoder().encode(["model": m.name])
            if let (d, _) = try? await URLSession.shared.data(for: show), let s = try? JSONDecoder().decode(Show.self, from: d), s.capabilities?.contains("vision") == true { out.append(m.name) }
        }
        return out
    }

    func describe(_ image: CGImage, prompt: String, kinds: [String]) async throws -> AIDescription {
        struct Reply: Decodable { struct Message: Decodable { var content: String }; var message: Message }
        struct Answer: Decodable { var subject: String; var kind: String }
        let body: [String: Any] = [
            "model": model, "stream": false, "think": false, "keep_alive": "5m",
            "options": ["temperature": 0, "num_ctx": 8192, "num_predict": 200],
            "format": [
                "type": "object", "required": ["subject", "kind"],
                "properties": ["subject": ["type": "string", "description": "2 to 4 words"], "kind": ["type": "string", "enum": kinds]],
            ] as [String: Any],
            "messages": [["role": "user", "content": prompt + " Answer with a 2 to 4 word subject for a file name, and the best matching kind.", "images": [try jpeg(image).base64EncodedString()]] as [String: Any]],
        ]
        var req = URLRequest(url: Self.base.appending(path: "api/chat"))
        req.httpMethod = "POST"
        req.timeoutInterval = 300
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: req)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw ReelSortError("Ollama couldn't look at this picture.") }
        let reply = try JSONDecoder().decode(Reply.self, from: data)
        let a = try JSONDecoder().decode(Answer.self, from: Data(reply.message.content.utf8))
        return AIDescription(subject: a.subject, kind: a.kind)
    }

    private func jpeg(_ image: CGImage) throws -> Data {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { throw ReelSortError("Couldn't prepare the picture.") }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw ReelSortError("Couldn't prepare the picture.") }
        return data as Data
    }
}
