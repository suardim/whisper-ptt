import AVFoundation
import AppKit
import PTTCore

private struct InFlight {
    let req: Int
    let dictation: UUID
    let isFinal: Bool
    let file: URL
    let origin: Int
    let length: Int
}

private struct Unsaved {
    let audio: [Float]
    let file: URL?
}

private struct Pasted {
    var text: String
    var marked: [MarkedWord]
    var notice: Notice?
    var inApp: String
    let pid: pid_t?
    let bundleID: String?
    var untouched = true
}

private let readyText = "Pronto — mantém ⌘ direito (Whisper) ou ⌥ direito (Whisper + Qwen)"

@MainActor
final class Controller {
    private var session = Session() { didSet { escapeKey.take(session.cancellable) } }
    private let escapeKey = EscapeKey()
    private let store = Store()
    private let worker: Worker
    private let recorder = Recorder()
    private let tap = KeyTap()
    private let menu: StatusMenu
    private let panel = Panel()
    private let meetingPanel = Panel(onTop: true)
    private let meetings: MeetingRecorder
    private var meetingTimer: Timer?
    private var d: Dictation?
    private var key = Key.command
    private var refinement = Refinement()
    private var refineStartedAt: Date?
    private var finalMs = 0
    private var delivering: (id: UUID, text: String)?
    private var vocabulary = Vocabulary(parsing: "")
    private var prompt = ""
    private var inFlight: InFlight?
    private var finalFile: URL?
    private var speech: (id: UUID, heard: Heard?)?
    private var nextReq = 0
    private var pressedAt = Date()
    private var pressPID: pid_t?
    private var releaseFocus: AXUIElement?
    private var releasedAt = Date()
    private var releaseClipboard = 0
    private var waitStartedAt: Date?
    private var esperaMs = 0
    private var finalStartedAt: Date?
    private var workerError = ""
    private var unsaved: [UUID: Unsaved] = [:]
    private var missing: [Permission]?
    private var pasted: Pasted?
    private var learned: Learned?

    init(script: String?) {
        worker = Worker(script: script, stderrFD: store.appendFD(store.logURL), log: store.log)
        menu = StatusMenu(store: store)
        meetings = MeetingRecorder(store: store)
        worker.onReady = { [unowned self] in workerReady() }
        worker.onMessage = { [unowned self] in received($0) }
        worker.onExit = { [unowned self] in workerExited() }
        recorder.onSamples = { [unowned self] in samples($0, $1) }
        tap.onPress = { [unowned self] in press($0) }
        tap.onRelease = { [unowned self] in release($0) }
        tap.onOther = { [unowned self] in other($0) }
        tap.onEscape = { [unowned self] in escape() }
        tap.escapeTaken = { [unowned self] in escapeKey.takes($0) }
        escapeKey.onPress = { [unowned self] in escape() }
        escapeKey.install()
        tap.onLock = { [unowned self] in lock() }
        tap.isLocked = { [unowned self] in session.locked }
        tap.overPanel = { [unowned self] in panel.contains(NSEvent.mouseLocation) || meetingPanel.contains(NSEvent.mouseLocation) }
        panel.onLock = { [unowned self] in lock() }
        panel.onStop = { [unowned self] in stopLocked() }
        menu.onRetry = { [unowned self] in retrySave() }
        menu.onMeeting = { [unowned self] in toggleMeeting() }
        meetingPanel.onStop = { [unowned self] in stopMeeting() }
        panel.onExpire = { [unowned self] in session.handle(.dismiss) }
        panel.onWord = { [unowned self] in beginEdit($0, $1) }
        panel.onCommit = { [unowned self] in commitEdit($0, $1, $2) }
        panel.onCancel = { [unowned self] in cancelEdit() }
        panel.onUndo = { [unowned self] in undoLearn() }
        panel.onReplace = { [unowned self] in replace() }
    }

    func start() {
        Permission.missing.forEach { $0.request() }
        refreshPermissions()
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
            MainActor.assumeIsolated { self.refreshPermissions() }
        }
        if meetings.resume() {
            showMeeting()
        } else if meetings.takeLostSound() {
            meetingPanel.show(.note("Uma reunião pode ter ficado sem parte do som", autoHide: false))
        }
        guard worker.hasScript else {
            store.log("worker/transcribe.py em falta no bundle; o worker não arranca")
            menu.setStatus("Erro: falta o worker na app — reinstala")
            return
        }
        panel.show(.note("A preparar o modelo…", autoHide: false))
        worker.start()
        Task { _ = await Ollama.refine("teste", timeout: 60) }
    }

    func stop() {
        meetings.stopNow()
        recorder.stop()
        recorder.flush()
        worker.stop()
        if let p = delivering {
            let kept = store.recordOrKeep(p.id, p.text, at: Date(), timing: "\(p.id),\(stamp(releasedAt)),\(keyName),saiu,,,,,")
            store.log("ditado \(p.id) não colado: a app saiu antes de colar\(kept ? "" : "; não consegui guardar o texto")")
        }
        if delivering == nil, let dd = d, session.activeDictation == dd.id, !dd.audio.isEmpty {
            _ = saveOnExit(dd.id, dd.audio)
        }
        for (id, u) in unsaved {
            guard saveOnExit(id, u.audio) else { continue }
            if let file = u.file { delete(file) }
        }
    }

    private func toggleMeeting() {
        guard meetings.meeting == nil else { return stopMeeting() }
        guard Permission.microphone.granted else {
            Permission.microphone.request()
            return meetingPanel.show(.note("Falta a permissão do microfone"))
        }
        guard store.freeBytes > 1_000_000_000 else { return meetingPanel.show(.note("Falta espaço no disco")) }
        do {
            try meetings.start()
            play("Tink")
            showMeeting()
        } catch {
            store.log("reunião não arrancou: \(error)")
            meetingPanel.show(.note("Não consegui gravar a reunião"))
        }
    }

    private func showMeeting() {
        menu.setMeeting(true)
        meetingPanel.show(meetingState())
        meetingTimer?.invalidate()
        meetingTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { _ in
            MainActor.assumeIsolated { if self.meetings.meeting != nil { self.meetingPanel.redraw(self.meetingState()) } }
        }
    }

    private func meetingState() -> PanelState {
        let since = meetings.meeting?.startedAt ?? Date()
        let (level, problem) = meetings.check()
        let mic = AVCaptureDevice.default(for: .audio)?.localizedName ?? ""
        return .meeting(since: since, right: "\(mic)  \(levelBars(level))", problem: problem)
    }

    private func stopMeeting() {
        meetingTimer?.invalidate()
        meetingTimer = nil
        guard meetings.meeting != nil else { return }
        menu.setMeeting(false)
        play("Pop")
        meetingPanel.show(.note("A guardar a reunião…", autoHide: false))
        meetings.stop { [unowned self] m, complete in
            guard meetings.meeting == nil else { return }
            guard let complete else { return meetingPanel.show(.note("O disco está lento. Ainda a guardar, não feches a app", autoHide: false)) }
            meetingPanel.show(.note("Reunião guardada · \(Int(store.meetingSeconds(m.id) / 60)) min" + (complete ? "" : " · perdeu-se parte do som"), autoHide: complete))
        }
    }

    private func saveOnExit(_ id: UUID, _ audio: [Float]) -> Bool {
        for folder in [store.failedDir, store.tempFailedDir] {
            do {
                try store.saveFailed(id, audio, in: folder)
                store.log("ditado \(id) guardado ao sair em \(folder.path)")
                return true
            } catch {
                store.log("guardar o ditado \(id) ao sair falhou em \(folder.path): \(error)")
            }
        }
        return false
    }

    private func refreshPermissions() {
        let m = Permission.missing
        if !m.contains(.input) { tap.install() }
        guard m != missing else { return }
        missing = m
        menu.setMissing(m)
        if session.state == .idle, !m.isEmpty { showMissing() }
    }

    private func showMissing() {
        panel.show(.note("Falta permissão: " + (missing ?? []).map(\.rawValue).joined(separator: ", ") + " — abre os Ajustes pelo menu"))
    }

    private func showLive(transcribing: Bool = false) {
        let (white, grey) = d?.display ?? ("", "")
        panel.show(transcribing ? .transcribing(white: white, grey: grey) : .recording(since: pressedAt, white: white, grey: grey, qwen: key == .option, locked: session.locked))
    }

    private func workerReady() {
        if session.state == .loading {
            session.handle(.workerReady)
            menu.setStatus(readyText)
            if panel.state?.isLoading == true {
                if missing?.isEmpty == false { showMissing() } else { panel.hide() }
            }
        }
        pump()
    }

    private var keyName: String { key == .option ? "opt" : "cmd" }

    private func finalizing(_ id: UUID) -> Bool {
        if case .finalizing(_, let f) = session.state { f == id } else { false }
    }

    private func press(_ pressed: Key) {
        if session.locked {
            guard case .recording(let k, let lockedID) = session.state, k == pressed else { return }
            session.handle(.press(pressed, UUID()))
            if finalizing(lockedID) { finishLocked(lockedID) }
            return
        }
        let id = UUID()
        session.handle(.press(pressed, id))
        guard session.acceptsLive(for: id) else { return }
        key = pressed
        refinement = Refinement()
        refineStartedAt = nil
        vocabulary = store.vocabulary()
        prompt = store.prompt(vocabulary)
        d = Dictation(id: id)
        finalFile = nil
        waitStartedAt = nil
        esperaMs = 0
        finalStartedAt = nil
        pressedAt = Date()
        pressPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        do {
            try recorder.start(id)
        } catch {
            store.log("microfone falhou: \(error)")
            session.handle(.otherInput)
            d = nil
            menu.setStatus("Microfone indisponível")
            panel.show(.note("Microfone indisponível"))
            return
        }
        play("Tink")
        menu.setStatus("A gravar…")
        showLive()
    }

    private func lock() {
        guard case .recording = session.state, !session.locked else { return }
        session.handle(.lock)
        menu.setStatus("A gravar (bloqueado)…")
        showLive()
    }

    private func stopLocked() {
        guard session.locked, case .recording(_, let id) = session.state else { return }
        session.handle(.stop)
        if finalizing(id) { finishLocked(id) }
    }

    private func finishLocked(_ id: UUID) {
        pressPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        beginFinalizing(id)
    }

    private func escape() {
        guard session.cancellable else { return }
        session.handle(.escape)
        delivering = nil
        cancel(readyText)
    }

    private func other(_ type: CGEventType) {
        let touches = switch session.state {
        case .pasted: type != .flagsChanged
        case .editing: type != .keyDown && type != .flagsChanged
        default: false
        }
        if touches, pasted?.untouched == true {
            pasted?.untouched = false
            if case .pasted = session.state { showPasted(restart: false) }
        }
        guard case .recording = session.state, !session.locked else { return }
        session.handle(.otherInput)
        cancel(readyText)
    }

    private func cancel(_ status: String) {
        recorder.stop()
        if let f = inFlight, f.dictation == d?.id { delete(f.file) }
        if let file = finalFile { delete(file) }
        finalFile = nil
        d = nil
        menu.setStatus(status)
        panel.hide()
    }

    private func release(_ released: Key) {
        guard case .recording(let k, let id) = session.state, k == released, !session.locked else { return }
        session.handle(.release(heldSeconds: Date().timeIntervalSince(pressedAt)))
        guard finalizing(id) else { return cancel(readyText) }
        beginFinalizing(id)
    }

    private func beginFinalizing(_ id: UUID) {
        recorder.stop()
        play("Pop")
        releasedAt = Date()
        if key == .option {
            refinement.release(at: releasedAt)
            Timer.scheduledTimer(withTimeInterval: refineDeadlineSeconds, repeats: false) { _ in
                MainActor.assumeIsolated { self.refineDeadline(id) }
            }
        }
        releaseClipboard = NSPasteboard.general.changeCount
        releaseFocus = focusedElement()
        if releaseFocus == nil { store.log("foco indisponível ao largar; só confere a app da frente") }
        if inFlight != nil { waitStartedAt = releasedAt }
        menu.setStatus("A transcrever…")
        showLive(transcribing: true)
        DispatchQueue.main.async { MainActor.assumeIsolated { self.sealCapture(id) } }
    }

    private func sealCapture(_ id: UUID) {
        guard d?.id == id else { return }
        d?.seal()
        pump()
    }

    private func samples(_ id: UUID, _ s: [Float]) {
        guard session.activeDictation == id, d?.append(s, from: id) == true else { return }
        if session.acceptsLive(for: id) { pump() }
    }

    private func pump() {
        guard var dd = d else { return }
        if finalizing(dd.id), dd.sealed, dd.needsSpeechCheck {
            guard speech?.id == dd.id else { return checkSpeech(dd) }
            guard let heard = speech?.heard else { return }
            if heard == .nothing { return finish(Reply(text: "", language: nil, segments: []), length: 0) }
        }
        guard worker.ready, inFlight == nil else { return }
        if finalizing(dd.id) {
            guard dd.sealed else { return }
            if let w = waitStartedAt { esperaMs = ms(since: w) }
            waitStartedAt = nil
            if finalStartedAt == nil { finalStartedAt = Date() }
            if dd.finalSlice.samples.isEmpty { return finish(Reply(text: "", language: nil, segments: []), length: 0) }
            send(dd.finalSlice, isFinal: true)
        } else if session.acceptsLive(for: dd.id), dd.wantsLive {
            let slice = dd.liveSlice()
            d = dd
            send(slice, isFinal: false)
        }
    }

    private func checkSpeech(_ dd: Dictation) {
        let id = dd.id, audio = dd.audio
        speech = (id, nil)
        DispatchQueue.global(qos: .userInteractive).async {
            let confidence = SpeechCheck.confidence(audio)
            let heard = judgeSpeech(confidence, audio)
            DispatchQueue.main.async { MainActor.assumeIsolated { self.speechChecked(id, heard, confidence) } }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            MainActor.assumeIsolated { self.speechChecked(id, .unknown, nil) }
        }
    }

    private func speechChecked(_ id: UUID, _ heard: Heard, _ confidence: Double?) {
        guard speech?.id == id, speech?.heard == nil else { return }
        if heard != .speech { store.log("detetor de fala: \(heard), confiança \(confidence.map { String(format: "%.3f", $0) } ?? "sem resposta")") }
        speech = (id, heard)
        pump()
    }

    private func heard(_ id: UUID) -> Heard {
        speech?.id == id ? speech?.heard ?? .speech : .speech
    }

    private func send(_ slice: (origin: Int, samples: ArraySlice<Float>), isFinal: Bool) {
        guard let dd = d else { return }
        let file = (isFinal ? finalFile : nil)
            ?? URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("wptt-\(UUID().uuidString).f32")
        if !FileManager.default.fileExists(atPath: file.path) {
            do {
                try f32Data(slice.samples).write(to: file)
            } catch {
                store.log("ficheiro do pedido falhou: \(error)")
                if isFinal { failFinal("não consegui escrever o áudio") }
                return
            }
        }
        nextReq += 1
        let req: [String: Any] = ["id": nextReq, "audio": file.path, "prompt": dd.usesPrompt && heard(dd.id) == .speech ? prompt : "", "language": dd.language ?? NSNull(), "fast": !isFinal]
        let length = slice.samples.count
        guard worker.send(req, timeout: 10 + Double(length) / Double(sampleRate)) else {
            if isFinal { finalFile = file; failFinal("o worker não recebeu o pedido") } else { delete(file) }
            return
        }
        inFlight = InFlight(req: nextReq, dictation: dd.id, isFinal: isFinal, file: file, origin: slice.origin, length: length)
    }

    private func isActiveFinal(_ f: InFlight) -> Bool {
        f.isFinal && d?.id == f.dictation && finalizing(f.dictation)
    }

    private func received(_ msg: [String: Any]) {
        guard let f = inFlight, msg["id"] as? Int == f.req else {
            if let e = msg["error"] { store.log("erro do worker sem pedido: \(e)") }
            return
        }
        inFlight = nil
        if let err = msg["error"] {
            store.log("erro do worker no pedido \(f.req): \(err)")
            if isActiveFinal(f) { finalFile = f.file; failFinal("\(err)") } else { delete(f.file) }
            return pump()
        }
        delete(f.file)
        if isActiveFinal(f) {
            finalFile = nil
            return finish(reply(msg), length: f.length)
        } else if !f.isFinal, var dd = d, dd.id == f.dictation, session.acceptsLive(for: dd.id) {
            dd.applyLive(reply(msg), origin: f.origin, length: f.length)
            d = dd
            showLive()
            if key == .option, dd.mode == .cauda {
                refinement.enqueue(dd.closedSentences(vocabulary: vocabulary))
                qwenPump()
            }
        }
        pump()
    }

    private func finish(_ r: Reply, length: Int) {
        guard var dd = d else { return }
        let text = dd.finish(r, length: length, vocabulary: vocabulary, heard: heard(dd.id))
        d = dd
        if let text { return deliver(text) }
        store.log("cauda com sinais de alucinação; refaz integral")
        pump()
    }

    private func workerExited() {
        guard let f = inFlight else {
            if let id = d?.id, finalizing(id) { failFinal("o worker morreu antes do ready") }
            return
        }
        inFlight = nil
        if isActiveFinal(f) { finalFile = f.file; failFinal("o worker morreu ou passou o prazo") } else { delete(f.file) }
    }

    private func failFinal(_ error: String) {
        guard var dd = d else { return }
        workerError = error
        let gaveUp = dd.finalFailed()
        d = dd
        if gaveUp { giveUp(dd) } else { pump() }
    }

    private func giveUp(_ dd: Dictation) {
        session.handle(.gaveUp(dd.id))
        d = nil
        keepAudio(dd.id, dd.audio, file: finalFile, status: "erro: \(workerError)")
        finalFile = nil
    }

    private func keepAudio(_ id: UUID, _ audio: [Float], file: URL?, status: String) {
        do {
            try store.saveFailed(id, audio)
            if let file { delete(file) }
            menu.setStatus("Ditado guardado em falhados/ — \(status)")
            panel.show(.note("Ditado guardado"))
        } catch {
            store.log("falhados/ falhou: \(error)")
            unsaved[id] = Unsaved(audio: audio, file: file)
            menu.setRetry(true)
            menu.setStatus("Não consegui guardar o ditado — \(status)")
            panel.show(.note("Não consegui guardar o ditado"))
        }
    }

    private func retrySave() {
        for (id, u) in unsaved {
            do {
                try store.saveFailed(id, u.audio)
                if let file = u.file { delete(file) }
                unsaved[id] = nil
            } catch {
                store.log("falhados/ falhou de novo: \(error)")
            }
        }
        menu.setRetry(!unsaved.isEmpty)
        menu.setStatus(unsaved.isEmpty ? "Ditado guardado em falhados/" : "Não consegui guardar o ditado")
        panel.show(.note(unsaved.isEmpty ? "Ditado guardado" : "Não consegui guardar o ditado"))
    }

    private func deliver(_ text: String) {
        guard let dd = d else { return }
        finalMs = finalStartedAt.map { ms(since: $0) } ?? 0
        guard !text.isEmpty else {
            d = nil
            session.handle(.finalText(dd.id, empty: true))
            menu.setStatus("Sem fala")
            panel.show(.note("Sem fala"))
            return
        }
        session.handle(.finalText(dd.id, empty: false))
        guard case .refining = session.state else { return toPaste(dd, text, entries: []) }
        delivering = (dd.id, text)
        refineStartedAt = Date()
        refinement.final(dd.mode == .cauda ? sentences(text) : [text], now: Date())
        let id = dd.id
        Timer.scheduledTimer(withTimeInterval: max(0, refinement.deadline?.timeIntervalSinceNow ?? 0), repeats: false) { _ in
            MainActor.assumeIsolated { self.refineDeadline(id) }
        }
        menu.setStatus("A rever com o Qwen…")
        panel.show(.refining(since: releasedAt, marked: markChanges(raw: text, out: text)))
        refineStep()
    }

    private func refineStep() {
        if refinement.isDone(now: Date()) { finishRefining() } else { qwenPump() }
    }

    private func refineDeadline(_ id: UUID) {
        guard d?.id == id else { return }
        refinement.expire(now: Date())
        if case .refining(id) = session.state, refinement.isDone(now: Date()) { finishRefining() }
    }

    private func qwenPump() {
        guard let id = d?.id, let raw = refinement.next(now: Date()) else { return }
        let timeout = refinement.timeout(now: Date())
        let started = Date()
        Task {
            let out = await Ollama.refine(raw, timeout: timeout)
            qwenReplied(id, raw, out, Date().timeIntervalSince(started))
        }
    }

    private func qwenReplied(_ id: UUID, _ raw: String, _ out: String?, _ seconds: Double) {
        guard d?.id == id else { return }
        refinement.reply(raw, out: out, seconds: seconds, now: Date())
        if case .refining = session.state { refineStep() } else { qwenPump() }
    }

    private func finishRefining() {
        guard let dd = d, case .refining(let id) = session.state, id == dd.id else { return }
        session.handle(.refined(id))
        let out = refinement.output()
        let marked = markChanges(raw: out.entries.map(\.raw).joined(separator: " "), out: out.text)
        panel.show(.refining(since: releasedAt, marked: marked))
        toPaste(dd, out.text, entries: out.entries, marked: marked)
    }

    private func canReplace(_ p: Pasted) -> Bool {
        replaceAllowed(autoType: StatusMenu.autoType, untouched: p.untouched,
                       samePID: NSWorkspace.shared.frontmostApplication?.processIdentifier == p.pid,
                       bundleID: p.bundleID, differs: p.text != p.inApp)
    }
    private func showPasted(restart: Bool = true) {
        guard let p = pasted else { return }
        let s = PanelState.pasted(p.text, marked: p.marked, notice: p.notice, canReplace: canReplace(p))
        if restart { panel.show(s) } else { panel.redraw(s) }
    }
    private func replace() {
        guard case .pasted = session.state, let p = pasted, let pid = p.pid, AXIsProcessTrusted(), canReplace(p) else { return showPasted(restart: false) }
        pasted?.inApp = p.text
        copyToClipboard(p.text)
        postCommand(6, to: pid)
        postCommand(9, to: pid)
        menu.setLast(p.text)
        menu.setStatus("Substituído")
        showPasted()
    }
    private func beginEdit(_ shown: String, _ range: NSRange) {
        guard case .pasted(let id) = session.state else { return }
        session.handle(.edit(id))
        panel.beginEdit(shown, range)
    }
    private func endEdit() -> Bool {
        guard case .editing(let id) = session.state else { return false }
        session.handle(.editEnd(id))
        panel.endEdit()
        return true
    }
    private func cancelEdit() {
        if endEdit() { showPasted() }
    }
    private func commitEdit(_ old: String, _ new: String, _ full: String) {
        guard endEdit() else { return }
        if let p = pasted, full != p.text {
            let parts = p.text.components(separatedBy: old)
            let fixed = parts.count == 2 ? parts.joined(separator: new) : full
            pasted?.text = fixed
            pasted?.marked = []
            _ = copyToClipboard(fixed)
        }
        do {
            if let l = try store.learn(old, new) {
                learned = l
                pasted?.notice = .learned(from: old.trimmingCharacters(in: .punctuationCharacters), to: new.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        } catch {
            store.log("dicionário falhou: \(error)")
            pasted?.notice = .text("Não consegui gravar o dicionário")
        }
        showPasted()
    }
    private func undoLearn() {
        guard case .pasted = session.state, let l = learned else { return }
        learned = nil
        do {
            try store.undo(l)
            pasted?.notice = .text("Desfeito")
        } catch {
            store.log("desfazer falhou: \(error)")
            pasted?.notice = .text("Não consegui gravar o dicionário")
        }
        showPasted()
    }
    private func toPaste(_ dd: Dictation, _ text: String, entries: [RefineEntry], marked: [MarkedWord] = []) {
        d = nil
        let finalMs = finalMs
        let qwenMs = refineStartedAt.map { "\(ms(since: $0))" } ?? ""
        let written = NSPasteboard.general.changeCount == releaseClipboard ? copyToClipboard(text) : -1
        let front = pressPID
        delivering = (dd.id, text)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            MainActor.assumeIsolated {
                self.paste(dd, text, front: front, written: written, finalMs: finalMs, qwenMs: qwenMs, entries: entries, marked: marked)
            }
        }
    }

    private func paste(_ dd: Dictation, _ text: String, front: pid_t?, written: Int, finalMs: Int, qwenMs: String,
                       entries: [RefineEntry], marked: [MarkedWord]) {
        guard delivering?.id == dd.id else { return }
        delivering = nil
        var total = ""
        let trusted = AXIsProcessTrusted()
        let focusOK = focusUnchanged(released: releaseFocus, now: trusted ? focusedElement() : nil) { CFEqual($0, $1) }
        let samePID = NSWorkspace.shared.frontmostApplication?.processIdentifier == front
        let outcome = pasteOutcome(autoType: StatusMenu.autoType, trusted: trusted, samePID: samePID, sameFocus: focusOK,
                                   clipboardIntact: NSPasteboard.general.changeCount == written)
        let dur = String(format: "%.1f", Double(dd.audio.count) / Double(sampleRate))
        let when = Date()
        deliverThenRecord(paste: {
            switch outcome {
            case .paste:
                postCommandV()
                total = "\(ms(since: releasedAt))"
                session.handle(.pasteSent(dd.id))
                menu.setStatus("Colado")
                pasted = Pasted(text: text, marked: marked, inApp: text, pid: front,
                                bundleID: front.flatMap { NSRunningApplication(processIdentifier: $0)?.bundleIdentifier })
                learned = nil
                showPasted()
            case .copied:
                session.handle(.copiedOnly(dd.id))
                menu.setStatus("Copiado")
                panel.show(.note("Copiado"))
            case .clipboardChanged:
                session.handle(.copiedOnly(dd.id))
                menu.setStatus("Não colei: copiaste outra coisa (clica em Último para copiar)")
                panel.show(.note("Não colei: copiaste outra coisa"))
            }
            menu.setLast(text)
        }, records: [
            { [self] in store.recordOrKeep(dd.id, text, at: when, timing: "\(dd.id),\(stamp(releasedAt)),\(keyName),\(dd.mode.rawValue),\(dur),\(esperaMs),\(finalMs),\(qwenMs),\(total)") },
            { [self] in if !entries.isEmpty { try store.append(refineLogText(entries, stamp: stamp(when), dictation: dd.id), to: store.refineLogURL) } },
        ], failed: { store.log("registo falhou: \($0)") })
    }
}
