@preconcurrency import AVFoundation
import PTTCore

private struct TrackStatus {
    var level: Float = 0
    var lastHeard = Date()
    var lastWrite = Date()
    var lastSound = Date()
    var failure: Error?
    var missing = false
}

private final class MeetingTrack: @unchecked Sendable {
    private let queue = DispatchQueue(label: "whisper-ptt.reuniao")
    private let lock = NSLock()
    private let handle: FileHandle
    private var state = TrackStatus()

    init(_ url: URL) throws {
        let fd = open(url.path, O_WRONLY | O_APPEND | O_CREAT | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        let size = try handle.seekToEnd()
        if size % 2 == 1 { try handle.truncate(atOffset: size - 1) }
    }

    var status: TrackStatus { lock.withLock { state } }

    func add(_ samples: [Float]) {
        guard !samples.isEmpty else { return }
        lock.withLock {
            if Date().timeIntervalSince(state.lastHeard) > 2 { state.missing = true }
            state.lastHeard = Date()
        }
        queue.async { [self] in
            let level = rms(samples)
            do {
                try handle.write(contentsOf: s16Data(samples))
                lock.withLock { state.lastWrite = Date() }
            } catch {
                lock.withLock { state.failure = error }
            }
            lock.withLock {
                state.level = level
                if level > 0 { state.lastSound = Date() }
            }
        }
    }

    func close() -> Bool {
        let heard = Date().timeIntervalSince(status.lastHeard) < 2
        let done = DispatchSemaphore(value: 0)
        queue.async { [self] in
            do {
                try handle.synchronize()
                try handle.close()
            } catch {
                lock.withLock { state.failure = error }
            }
            done.signal()
        }
        let closed = done.wait(timeout: .now() + 3) == .success
        let s = status
        return closed && s.failure == nil && !s.missing && heard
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
    private var savedAt = Date.distantPast

    init(store: Store) { self.store = store }

    func start() throws {
        try begin(Meeting(id: UUID(), startedAt: Date(), state: .recording), waitsForMic: false)
    }

    func resume() -> Bool {
        for m in store.meetings() where m.state == .recording {
            if meeting == nil, resumesMeeting(m, lastSeen: store.meetingSeenAt(m.id), now: Date()) {
                do { try begin(m, waitsForMic: true) } catch { store.log("retomar a reunião \(m.id) falhou: \(error)") }
            } else {
                finish(m)
            }
        }
        return meeting != nil
    }

    private func begin(_ m: Meeting, waitsForMic: Bool) throws {
        try store.saveMeeting(m)
        savedAt = Date()
        let track: MeetingTrack
        do {
            track = try MeetingTrack(store.meetingAudioURL(m.id))
        } catch {
            if !waitsForMic { store.forgetMeeting(m.id) }
            throw error
        }
        self.track = track
        do {
            try startEngine(track)
        } catch {
            store.log("reunião: a captura não arrancou: \(error)")
            guard waitsForMic else {
                _ = track.close()
                self.track = nil
                store.forgetMeeting(m.id)
                throw error
            }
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
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [weak self] _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.restart("o microfone mudou") } }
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

    func check() -> (level: Float, problem: String?) {
        guard let m = meeting, let s = track?.status else { return (0, nil) }
        let now = Date()
        if now.timeIntervalSince(savedAt) > 10 {
            savedAt = now
            do { try store.saveMeeting(m) } catch { store.log("reunião: não consegui marcar o estado: \(error)") }
        }
        return (s.level, problem(s, now))
    }

    private func problem(_ s: TrackStatus, _ now: Date) -> String? {
        let deaf = now.timeIntervalSince(s.lastHeard) > 3
        if deaf, now.timeIntervalSince(startedEngineAt) > 3 { restart("sem áudio há 3 s") }
        if let f = s.failure { return "Perdeu-se som ao gravar: \(f.localizedDescription)" }
        if deaf { return "Sem microfone. A tentar de novo…" }
        if now.timeIntervalSince(s.lastWrite) > 3 { return "O disco não responde" }
        if now.timeIntervalSince(s.lastSound) > 5 { return "O microfone está mudo" }
        return nil
    }

    @discardableResult
    func stop() -> (meeting: Meeting, complete: Bool)? {
        guard let m = meeting else { return nil }
        stopEngine()
        let complete = track?.close() ?? false
        track = nil
        meeting = nil
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
        finish(m)
        return (m, complete)
    }

    private func finish(_ m: Meeting) {
        var done = m
        done.state = .recorded
        do {
            try store.saveMeeting(done)
        } catch {
            store.log("fechar a reunião \(m.id) falhou: \(error)")
            store.forgetMeeting(m.id)
        }
        store.log("reunião \(m.id) gravada: \(Int(store.meetingSeconds(m.id))) s")
    }
}
