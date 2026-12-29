import AVFoundation
import PTTCore
import SoundAnalysis

enum SpeechCheck {
    private final class Observer: NSObject, SNResultsObserving {
        var best: Double?
        func request(_ request: SNRequest, didProduce result: SNResult) {
            guard let r = result as? SNClassificationResult else { return }
            for name in ["speech", "whispering", "shout"] {
                if let c = r.classification(forIdentifier: name)?.confidence { best = max(best ?? 0, c) }
            }
        }
    }

    static func confidence(_ samples: [Float]) -> Double? {
        guard !samples.isEmpty else { return 0 }
        let count = max(samples.count, sampleRate)
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(sampleRate), channels: 1, interleaved: false),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)),
              let channel = buffer.floatChannelData?[0],
              let request = try? SNClassifySoundRequest(classifierIdentifier: .version1) else { return nil }
        channel.update(repeating: 0, count: count)
        channel.update(from: samples, count: samples.count)
        buffer.frameLength = AVAudioFrameCount(count)
        request.windowDuration = CMTime(seconds: 0.975, preferredTimescale: CMTimeScale(sampleRate))
        request.overlapFactor = 0.75
        let observer = Observer()
        let analyzer = SNAudioStreamAnalyzer(format: format)
        guard (try? analyzer.add(request, withObserver: observer)) != nil else { return nil }
        analyzer.analyze(buffer, atAudioFramePosition: 0)
        analyzer.completeAnalysis()
        return observer.best
    }
}
