import AVFoundation
import CoreGraphics
import ImageIO
import Vision

/// What Vision sees in a single picture.
struct FrameReading {
    var faces: [CGRect] = []
    var people = 0
    var labels: [String: Float] = [:]
    var textLines = 0
    var print: [Float] = []
}

enum VisualAnalysis {
    static func read(_ image: CGImage, wantsPrint: Bool, wantsText: Bool) -> FrameReading {
        var out = FrameReading()
        let faces = VNDetectFaceRectanglesRequest()
        let humans = VNDetectHumanRectanglesRequest()
        humans.upperBodyOnly = true
        let classify = VNClassifyImageRequest()
        let feature = VNGenerateImageFeaturePrintRequest()
        feature.revision = VNGenerateImageFeaturePrintRequestRevision2
        let text = VNRecognizeTextRequest()
        text.recognitionLevel = .fast
        var requests: [VNRequest] = [faces, humans, classify]
        if wantsPrint { requests.append(feature) }
        if wantsText { requests.append(text) }
        let handler = VNImageRequestHandler(cgImage: image)
        // One at a time, so a single failing request doesn't lose the others.
        for r in requests { try? handler.perform([r]) }

        out.faces = (faces.results ?? []).map(\.boundingBox).sorted { $0.height > $1.height }
        out.people = humans.results?.count ?? 0
        for o in classify.results ?? [] where o.confidence > 0.15 { out.labels[o.identifier] = o.confidence }
        out.textLines = text.results?.count ?? 0
        if let p = feature.results?.first, p.elementType == .float {
            out.print = p.data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        }
        return out
    }

    static func distance(_ a: [Float], _ b: [Float]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return .infinity }
        var sum: Float = 0
        for i in a.indices { let d = a[i] - b[i]; sum += d * d }
        return Double(sum.squareRoot())
    }

    /// Fallback subject when no describing AI is available.
    static func subject(from labels: [String: Float]) -> String? {
        let generic: Set<String> = ["outdoor", "structure", "material", "people", "adult", "land", "conveyance", "machine", "wood_processed", "textile", "raw_metal", "liquid", "plant", "animal", "mammal", "food", "tool", "interior_room", "container", "decoration", "housewares", "consumer_electronics", "document", "printed_page", "illustrations", "art", "clothing", "vehicle"]
        let ranked = labels.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
        let good = ranked.filter { $0.value > 0.3 && !generic.contains($0.key) }.prefix(2)
        let pick = good.isEmpty ? Array(ranked.filter { $0.value > 0.5 }.prefix(1)) : Array(good)
        guard !pick.isEmpty else { return nil }
        return pick.map { $0.key.replacingOccurrences(of: "_", with: " ") }.joined(separator: " ")
    }

    // MARK: Photos

    struct Photo {
        var image: CGImage
        var date: Date?
        var hasCamera: Bool
        var isScreenshot: Bool
        var hasAlpha: Bool
    }

    static func loadPhoto(_ url: URL) -> Photo? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(src, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1024,
              ] as CFDictionary) else { return nil }
        let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] ?? [:]
        let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        let tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        var date: Date?
        if let s = exif[kCGImagePropertyExifDateTimeOriginal] as? String {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "yyyy:MM:dd HH:mm:ss"
            date = f.date(from: s)
        }
        let name = url.lastPathComponent.lowercased()
        let named = ["screenshot", "screen shot", "cleanshot"].contains { name.hasPrefix($0) }
        let tagged = (exif[kCGImagePropertyExifUserComment] as? String)?.lowercased() == "screenshot"
        return Photo(image: image, date: date, hasCamera: tiff[kCGImagePropertyTIFFModel] != nil, isScreenshot: named || tagged, hasAlpha: props[kCGImagePropertyHasAlpha] as? Bool ?? false)
    }

    // MARK: Video

    struct Video {
        var frames: [CGImage]
        var duration: Double
        var date: Date?
        var cameraMake: String?
        var hasAudio: Bool
    }

    static func loadVideo(_ url: URL) async throws -> Video {
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        guard duration.isFinite, duration > 0, try await !asset.loadTracks(withMediaType: .video).isEmpty else {
            throw ReelSortError("No readable video")
        }
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 960, height: 960)
        let slack = CMTime(seconds: min(1, duration / 16), preferredTimescale: 600)
        gen.requestedTimeToleranceBefore = slack
        gen.requestedTimeToleranceAfter = slack
        let count = duration < 2 ? 4 : 8
        var frames: [CGImage] = []
        for i in 0..<count {
            let t = CMTime(seconds: duration * (Double(i) + 0.5) / Double(count), preferredTimescale: 600)
            if let f = try? await gen.image(at: t).image { frames.append(f) }
        }
        guard !frames.isEmpty else { throw ReelSortError("No readable frames") }
        let hasAudio = try await !asset.loadTracks(withMediaType: .audio).isEmpty
        var date: Date?, make: String?
        for item in (try? await asset.load(.metadata)) ?? [] {
            if item.commonKey == .commonKeyCreationDate { date = try? await item.load(.dateValue) }
            if item.commonKey == .commonKeyMake { make = try? await item.load(.stringValue) }
        }
        return Video(frames: frames, duration: duration, date: date, cameraMake: make, hasAudio: hasAudio)
    }

    /// Four moments of a clip in one 2×2 picture, so the AI sees how the shot develops.
    static func contactSheet(_ frames: [CGImage]) -> CGImage {
        guard frames.count >= 4, let first = frames.first else { return frames[0] }
        let picks = (0..<4).map { frames[$0 * (frames.count - 1) / 3] }
        let scale = 512 / CGFloat(max(first.width, first.height))
        let w = Int(CGFloat(first.width) * scale), h = Int(CGFloat(first.height) * scale)
        guard let ctx = CGContext(data: nil, width: w * 2, height: h * 2, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return first }
        ctx.interpolationQuality = .high
        for (i, f) in picks.enumerated() {
            ctx.draw(f, in: CGRect(x: (i % 2) * w, y: (1 - i / 2) * h, width: w, height: h))
        }
        return ctx.makeImage() ?? first
    }
}
