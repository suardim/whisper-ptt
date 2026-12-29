@preconcurrency import AVFoundation
import PTTCore

final class PendingBlocks: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [(UUID, [Float])] = []

    func add(_ id: UUID, _ samples: [Float]) {
        lock.lock()
        items.append((id, samples))
        lock.unlock()
    }

    func take() -> [(UUID, [Float])] {
        lock.lock()
        defer { items = []; lock.unlock() }
        return items
    }
}

@MainActor
final class Recorder {
    var onSamples: (UUID, [Float]) -> Void = { _, _ in }
    private let engine = AVAudioEngine()
    private let pending = PendingBlocks()

    func flush() {
        for (id, samples) in pending.take() { onSamples(id, samples) }
    }

    func start(_ id: UUID) throws {
        let input = engine.inputNode
        let inFormat = input.outputFormat(forBus: 0)
        guard inFormat.sampleRate > 0,
              let outFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(sampleRate), channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: inFormat, to: outFormat) else {
            throw CocoaError(.featureUnsupported)
        }
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 4096, format: inFormat, block: Self.tapBlock(converter, outFormat) { [pending] samples in
            pending.add(id, samples)
            DispatchQueue.main.async { MainActor.assumeIsolated { self.flush() } }
        })
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw error
        }
        SpotifyDuck.shared.duck()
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
        SpotifyDuck.shared.restore()
    }
}
