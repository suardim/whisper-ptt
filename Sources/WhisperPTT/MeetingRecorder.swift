@preconcurrency import AVFoundation
import PTTCore

private final class MeetingTrack: @unchecked Sendable {
    private let queue = DispatchQueue(label: "whisper-ptt.reuniao")
    private let handle: FileHandle
    private var level: Float = 0
    private var lastWrite = Date()
    private var lastSound = Date()
    private var failure: Error?

    init(_ url: URL) throws {
        let fd = open(url.path, O_WRONLY | O_APPEND | O_CREAT | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        let size = try handle.seekToEnd()
        if size % 2 == 1 { try handle.truncate(atOffset: size - 1) }
    }

    func add(_ samples: [Float]) {
        queue.async { [self] in
            do {
                try handle.write(contentsOf: s16Data(samples))
                failure = nil
                lastWrite = Date()
            } catch {
                failure = error
            }
            level = rms(samples)
            if level > 0 { lastSound = Date() }
        }
    }

    func status() -> (level: Float, lastWrite: Date, lastSound: Date, failure: Error?) {
        queue.sync { (level, lastWrite, lastSound, failure) }
    }

    func close() {
        queue.sync {
            try? handle.synchronize()
            try? handle.close()
        }
    }
}

@MainActor
final class MeetingRecorder {
    private(set) var meeting: Meeting?
    private let store: Store
    private var track: MeetingTrack?
    private var engine: AVAudioEngine?
    private var observer: NSObjectProtocol?
    private var startedEngineAt = Date.distantPast
    private var activity: NSObjectProtocol?

    init(store: Store) { self.store = store }

    var level: Float { track?.status().level ?? 0 }

    func start() throws {
        try begin(Meeting(id: UUID(), startedAt: Date(), state: .recording))
    }

    func resume() -> Bool {
        for m in store.meetings() where m.state == .recording {
            let audio = store.meetingAudioURL(m.id)
            let last = (try? FileManager.default.attributesOfItem(atPath: audio.path)[.modificationDate] as? Date) ?? .distantPast
            if meeting == nil, resumesMeeting(m, lastWrite: last, now: Date()) {
                do { try begin(m) } catch { store.log("retomar a reunião \(m.id) falhou: \(error)") }
            } else {
                finish(m)
            }
        }
        return meeting != nil
    }

    private func begin(_ m: Meeting) throws {
        try store.saveMeeting(m)
        let track = try MeetingTrack(store.meetingAudioURL(m.id))
        self.track = track
        do {
            try startEngine(track)
        } catch {
            track.close()
            self.track = nil
            throw error
        }
        meeting = m
        activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Gravar reunião")
        store.log("reunião \(m.id) a gravar")
    }

    private func startEngine(_ track: MeetingTrack) throws {
        stopEngine()
        startedEngineAt = Date()
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let inFormat = input.outputFormat(forBus: 0)
        guard inFormat.sampleRate > 0,
              let outFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(sampleRate), channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: inFormat, to: outFormat) else { throw CocoaError(.featureUnsupported) }
        input.installTap(onBus: 0, bufferSize: 4096, format: inFormat, block: Recorder.tapBlock(converter, outFormat) { track.add($0) })
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw error
        }
        self.engine = engine
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.restart("o microfone mudou") }
        }
    }

    private func stopEngine() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        engine?.stop()
        engine?.inputNode.removeTap(onBus: 0)
        engine = nil
    }

    private func restart(_ why: String) {
        guard let track, meeting != nil else { return }
        store.log("reunião: \(why); reinicio a captura")
        do { try startEngine(track) } catch { store.log("reunião: a captura não arrancou: \(error)") }
    }

    func problem() -> String? {
        guard let s = track?.status() else { return nil }
        let now = Date()
        if now.timeIntervalSince(s.lastWrite) > 3, now.timeIntervalSince(startedEngineAt) > 3 { restart("sem áudio há 3 s") }
        if let f = s.failure { return "Não consigo escrever no disco: \(f.localizedDescription)" }
        if now.timeIntervalSince(s.lastWrite) > 3 { return "Sem microfone. A tentar de novo…" }
        if now.timeIntervalSince(s.lastSound) > 5 { return "O microfone está mudo" }
        return nil
    }

    @discardableResult
    func stop() -> Meeting? {
        guard let m = meeting else { return nil }
        stopEngine()
        track?.close()
        track = nil
        meeting = nil
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
        finish(m)
        return m
    }

    private func finish(_ m: Meeting) {
        var done = m
        done.state = .recorded
        do { try store.saveMeeting(done) } catch { store.log("fechar a reunião \(m.id) falhou: \(error)") }
        store.log("reunião \(m.id) gravada: \(Int(store.meetingSeconds(m.id))) s")
    }
}
