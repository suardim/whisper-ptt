@preconcurrency import AVFoundation
import PTTCore

private struct TrackStatus {
    var level: Float = 0
    var lastHeard = Date()
    var lastWrite = Date()
    var lastSound = Date()
    var failure: Error?
    var missing = false
    var waiting = 0
}

private final class MeetingTrack: @unchecked Sendable {
    private let queue = DispatchQueue(label: "whisper-ptt.reuniao")
    private let lock = NSLock()
    private let handle: FileHandle
    private let closing = DispatchGroup()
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
        let fits = lock.withLock {
            if Date().timeIntervalSince(state.lastHeard) > 2 { state.missing = true }
            state.lastHeard = Date()
            guard state.waiting < meetingBacklogSamples else {
                state.missing = true
                return false
            }
            state.waiting += samples.count
            return true
        }
        guard fits else { return }
        queue.async { [self] in
            let level = rms(samples)
            do {
                try handle.write(contentsOf: s16Data(samples))
                lock.withLock { state.lastWrite = Date() }
            } catch {
                lock.withLock { state.failure = error }
            }
            lock.withLock {
                state.waiting -= samples.count
                state.level = level
                if level > 0 { state.lastSound = Date() }
            }
        }
    }

    func run(_ work: @escaping @Sendable () -> Void) { queue.async(execute: work) }

    func close(_ save: @escaping @Sendable () -> Void) {
        let heard = Date().timeIntervalSince(status.lastHeard) < 2
        closing.enter()
        queue.async { [self] in
            do {
                try handle.synchronize()
                try handle.close()
            } catch {
                lock.withLock { state.failure = error }
            }
            if !heard { lock.withLock { state.missing = true } }
            closing.leave()
            save()
        }
    }

    func closedWhole(by deadline: DispatchTime) -> Bool? {
        guard closing.wait(timeout: deadline) == .success else { return nil }
        let s = status
        return s.failure == nil && !s.missing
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
    private var closing: [(meeting: Meeting, track: MeetingTrack)] = []
    private static let endedKey = "reunioesAcabadas"
    private static let lostKey = "reuniaoComSomPerdido"

    init(store: Store) { self.store = store }

    func start() throws {
        try begin(Meeting(id: UUID(), startedAt: Date(), state: .recording), waitsForMic: false)
    }

    func resume() -> Bool {
        let ended = UserDefaults.standard.stringArray(forKey: Self.endedKey) ?? []
        for m in store.meetings() where m.state == .recording {
            if meeting == nil, !ended.contains(m.id.uuidString), resumesMeeting(m, lastSeen: store.meetingSeenAt(m.id), now: Date()) {
                var again = m
                again.interrupted = true
                do { try begin(again, waitsForMic: true) } catch { store.log("retomar a reunião \(m.id) falhou: \(error)") }
            } else {
                DispatchQueue.global().async { [store] in Self.finish(m, in: store) }
            }
        }
        return meeting != nil
    }

    private func begin(_ m: Meeting, waitsForMic: Bool) throws {
        try store.makeMeetingFolder(m.id)
        let track = try MeetingTrack(store.meetingAudioURL(m.id))
        try store.saveMeeting(m)
        savedAt = Date()
        self.track = track
        do {
            try startEngine(track)
        } catch {
            store.log("reunião: a captura não arrancou: \(error)")
            guard waitsForMic else {
                self.track = nil
                markEnded(m.id)
                track.close { [store] in store.forgetMeeting(m.id) }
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
        let current = ObjectIdentifier(engine)
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [weak self] _ in
            DispatchQueue.main.async { 
                MainActor.assumeIsolated {
                    guard let self, let engine = self.engine, ObjectIdentifier(engine) == current else { return }
                    self.restart("o microfone mudou")
                }
             }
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
            track?.run { [store] in try? store.saveMeeting(m) }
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

    func stop(_ done: @escaping @MainActor (Meeting, Bool?) -> Void) {
        guard let (m, track) = release() else { return }
        DispatchQueue.global().async {
            if track.closedWhole(by: .now() + 60) == nil {
                DispatchQueue.main.async { MainActor.assumeIsolated { done(m, nil) } }
            }
            let complete = track.closedWhole(by: .distantFuture) == true && m.interrupted != true
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.closing.removeAll { $0.track === track }
                    done(m, complete)
                }
            }
        }
    }

    func stopNow() {
        _ = release()
        let deadline = DispatchTime.now() + 15
        let whole = closing.map { $0.track.closedWhole(by: deadline) == true && $0.meeting.interrupted != true }
        if whole.contains(false) { UserDefaults.standard.set(true, forKey: Self.lostKey) }
    }

    func takeLostSound() -> Bool {
        defer { UserDefaults.standard.removeObject(forKey: Self.lostKey) }
        return UserDefaults.standard.bool(forKey: Self.lostKey)
    }

    private func release() -> (Meeting, MeetingTrack)? {
        guard let m = meeting, let track else { return nil }
        stopEngine()
        self.track = nil
        meeting = nil
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
        markEnded(m.id)
        closing.append((m, track))
        track.close { [store] in Self.finish(m, in: store) }
        return (m, track)
    }

    private func markEnded(_ id: UUID) {
        let ended = UserDefaults.standard.stringArray(forKey: Self.endedKey) ?? []
        UserDefaults.standard.set(Array((ended + [id.uuidString]).suffix(20)), forKey: Self.endedKey)
    }

    private nonisolated static func finish(_ m: Meeting, in store: Store) {
        var done = m
        done.state = .recorded
        do {
            try store.saveMeeting(done)
            store.log("reunião \(m.id) gravada: \(Int(store.meetingSeconds(m.id))) s")
        } catch {
            store.log("fechar a reunião \(m.id) falhou: \(error)")
        }
    }
}
