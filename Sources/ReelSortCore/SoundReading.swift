import AVFoundation
import SoundAnalysis

/// Average confidence per sound label across the parts of a file that were listened to.
struct SoundReading {
    var mean: [String: Double] = [:]
    var peak: [String: Double] = [:]
    var duration: Double = 0

    /// Share of the listened windows that contain talking.
    var speechFraction = 0.0

    var musicLevel: Double { mean["music"] ?? 0 }

    static let generic: Set<String> = ["silence", "music", "speech", "sound_effect", "noise"]

    /// Below this, labels were mostly wrong when checked against a labelled effects library.
    static let trusted = 0.45

    /// Recognised sounds, strongest first. Empty when nothing was recognised with confidence.
    var labels: [String] {
        func score(_ k: String) -> Double { ((peak[k] ?? 0) + (mean[k] ?? 0)) / 2 }
        return peak.keys.filter { k in
            guard !Self.generic.contains(k) else { return false }
            // Very short clicks and clatters are regularly mistaken for buzzing insects.
            if duration < 3, k == "insect" || k.hasSuffix("_buzz") { return false }
            return score(k) >= Self.trusted
        }.sorted { score($0) != score($1) ? score($0) > score($1) : $0 < $1 }
    }

    static func listen(to url: URL) async throws -> SoundReading {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { throw ReelSortError("No readable audio") }
        let duration = try await asset.load(.duration).seconds
        guard duration.isFinite, duration > 0 else { throw ReelSortError("No readable audio") }

        return try await BlockingWork.run { try listen(asset: asset, track: track, duration: duration) }
    }

    private static func listen(asset: AVURLAsset, track: AVAssetTrack, duration: Double) throws -> SoundReading {
        let rate = 44_100.0
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false)!
        let analyzer = SNAudioStreamAnalyzer(format: format)
        let request = try SNClassifySoundRequest(classifierIdentifier: .version1)
        // Short windows for one-shot effects, longer ones for everything else.
        request.windowDuration = CMTime(seconds: duration < 3 ? 1.0 : 3.0, preferredTimescale: 44_100)
        request.overlapFactor = 0.5
        let collector = Collector()
        try analyzer.add(request, withObserver: collector)

        // Long files: listen near the start, middle and end.
        let span = 20.0
        let starts = duration <= span * 3 ? [0] : [duration * 0.05, duration / 2 - span / 2, duration * 0.95 - span]
        let length = duration <= span * 3 ? duration : span
        var position: AVAudioFramePosition = 0
        func feed(_ samples: [Float]) {
            guard !samples.isEmpty, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)) else { return }
            buffer.frameLength = AVAudioFrameCount(samples.count)
            samples.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
            analyzer.analyze(buffer, atAudioFramePosition: position)
            position += AVAudioFramePosition(samples.count)
        }
        for start in starts {
            let reader = try AVAssetReader(asset: asset)
            reader.timeRange = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 44_100), duration: CMTime(seconds: length, preferredTimescale: 44_100))
            let output = AVAssetReaderAudioMixOutput(audioTracks: [track], audioSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
            ])
            reader.add(output)
            guard reader.startReading() else { throw reader.error ?? ReelSortError("No readable audio") }
            while let sample = output.copyNextSampleBuffer() {
                guard let block = CMSampleBufferGetDataBuffer(sample) else { continue }
                let bytes = CMBlockBufferGetDataLength(block)
                var floats = [Float](repeating: 0, count: bytes / 4)
                _ = floats.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: bytes, destination: $0.baseAddress!) }
                feed(floats)
            }
        }
        // Pad so even a 0.1 s click fills one window.
        let minimum = Int(rate * (duration < 3 ? 1.1 : 3.1))
        if position < minimum { feed([Float](repeating: 0, count: minimum - Int(position))) }
        analyzer.completeAnalysis()
        return collector.reading(duration: duration)
    }

    private final class Collector: NSObject, SNResultsObserving {
        var windows: [[String: Double]] = []
        func request(_ request: SNRequest, didProduce result: SNResult) {
            guard let r = result as? SNClassificationResult else { return }
            windows.append(Dictionary(r.classifications.filter { $0.confidence > 0.02 }.map { ($0.identifier, $0.confidence) }, uniquingKeysWith: max))
        }
        func reading(duration: Double) -> SoundReading {
            var out = SoundReading()
            out.duration = duration
            guard !windows.isEmpty else { return out }
            for w in windows {
                for (k, v) in w {
                    out.mean[k, default: 0] += v / Double(windows.count)
                    out.peak[k] = Swift.max(out.peak[k] ?? 0, v)
                }
            }
            out.speechFraction = Double(windows.filter { ($0["speech"] ?? 0) > 0.5 }.count) / Double(windows.count)
            return out
        }
    }
}
