@preconcurrency import AVFoundation
import PTTCore

@MainActor
final class Recorder {
    var onSamples: (UUID, [Float]) -> Void = { _, _ in }
    private let engine = AVAudioEngine()

    func start(_ id: UUID) throws {
        let input = engine.inputNode
        let inFormat = input.outputFormat(forBus: 0)
        guard inFormat.sampleRate > 0,
              let outFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(sampleRate), channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: inFormat, to: outFormat) else {
            throw CocoaError(.featureUnsupported)
        }
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 4096, format: inFormat, block: Self.tapBlock(converter, outFormat) { samples in
            DispatchQueue.main.async { MainActor.assumeIsolated { self.onSamples(id, samples) } }
        })
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw error
        }
    }

    nonisolated static func tapBlock(_ converter: AVAudioConverter, _ outFormat: AVAudioFormat,
                                     deliver: @escaping @Sendable ([Float]) -> Void) -> AVAudioNodeTapBlock {
        let ratio = outFormat.sampleRate / converter.inputFormat.sampleRate
        return { buffer, _ in
            let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 32
            guard let out = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: capacity) else { return }
            nonisolated(unsafe) var fed = false
            converter.convert(to: out, error: nil) { _, status in
                if fed {
                    status.pointee = .noDataNow
                    return nil
                }
                fed = true
                status.pointee = .haveData
                return buffer
            }
            guard let ch = out.floatChannelData else { return }
            deliver(Array(UnsafeBufferPointer(start: ch[0], count: Int(out.frameLength))))
        }
    }

    func stop() {
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
    }
}
