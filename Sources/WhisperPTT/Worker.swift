import Foundation
import PTTCore

func reply(_ msg: [String: Any]) -> Reply {
    Reply(text: msg["text"] as? String ?? "", language: msg["language"] as? String,
          segments: (msg["segments"] as? [[String: Any]] ?? []).map {
              (text: $0["text"] as? String ?? "", end: ($0["end"] as? NSNumber)?.doubleValue ?? 0)
          })
}

let pythonPath = "/Users/user/.pyenv/versions/3.11.9/bin/python3"

@MainActor
final class Worker {
    var onReady: () -> Void = {}
    var onMessage: ([String: Any]) -> Void = { _ in }
    var onExit: () -> Void = {}
    private(set) var ready = false
    private var process: Process?
    private var input: FileHandle?
    private var buffer = Data()
    private var generation = 0
    private var deaths = 0
    private var deadline: Timer?
    private var quitting = false
    private let script: String?
    private let stderr: FileHandle
    private let log: (String) -> Void

    init(script: String?, stderrFD: Int32, log: @escaping (String) -> Void) {
        self.script = script
        self.stderr = stderrFD >= 0 ? FileHandle(fileDescriptor: stderrFD, closeOnDealloc: true) : .nullDevice
        self.log = log
    }

    var hasScript: Bool { script != nil }

    func start() {
        guard let script else { return }
        generation += 1
        let gen = generation
        let p = Process()
        p.executableURL = URL(fileURLWithPath: pythonPath)
        p.arguments = ["-I", script]
        var env = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("PYTHON") }
        env["HF_HUB_OFFLINE"] = "1"
        p.environment = env
        let inPipe = Pipe(), outPipe = Pipe()
        p.standardInput = inPipe
        p.standardOutput = outPipe
        p.standardError = stderr
        outPipe.fileHandleForReading.readabilityHandler = { h in
            let data = h.availableData
            if data.isEmpty { h.readabilityHandler = nil }
            DispatchQueue.main.async { MainActor.assumeIsolated { self.read(data, gen) } }
        }
        p.terminationHandler = { _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self.exited(gen) } }
        }
        ready = false
        buffer = Data()
        do {
            try p.run()
        } catch {
            log("worker não arrancou: \(error)")
            exited(gen)
            return
        }
        process = p
        input = inPipe.fileHandleForWriting
        arm(120, gen)
    }

    func send(_ request: [String: Any], timeout: Double) -> Bool {
        guard ready, let input, var data = try? JSONSerialization.data(withJSONObject: request) else { return false }
        data.append(0x0A)
        do {
            try input.write(contentsOf: data)
        } catch {
            log("escrita no worker falhou: \(error)")
            ready = false
            kill()
            return false
        }
        arm(timeout, generation)
        return true
    }

    func stop() {
        quitting = true
        try? input?.close()
        process?.terminate()
    }

    private func kill() {
        if let p = process, p.isRunning { Darwin.kill(p.processIdentifier, SIGKILL) }
    }

    private func arm(_ seconds: Double, _ gen: Int) {
        deadline?.invalidate()
        deadline = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { _ in
            MainActor.assumeIsolated {
                guard gen == self.generation else { return }
                self.log("worker passou o prazo de \(Int(seconds)) s")
                self.kill()
            }
        }
    }

    private func read(_ data: Data, _ gen: Int) {
        guard gen == generation else { return }
        buffer.append(data)
        while let nl = buffer.firstIndex(of: 0x0A) {
            let line = buffer.subdata(in: buffer.startIndex..<nl)
            buffer = Data(buffer[buffer.index(after: nl)...])
            guard let msg = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] else {
                log("linha inválida do worker")
                continue
            }
            deadline?.invalidate()
            if msg["ready"] as? Bool == true {
                ready = true
                onReady()
            } else {
                if msg["error"] == nil { deaths = 0 }
                onMessage(msg)
            }
        }
    }

    private func exited(_ gen: Int) {
        guard gen == generation else { return }
        generation += 1
        deadline?.invalidate()
        ready = false
        process = nil
        input = nil
        onExit()
        guard !quitting else { return }
        deaths += 1
        log("worker saiu (\(deaths) seguidas)")
        let delay = deaths >= 3 ? 5.0 : 0
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            MainActor.assumeIsolated { if !self.quitting { self.start() } }
        }
    }
}
