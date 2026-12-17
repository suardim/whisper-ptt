import Foundation
import PTTCore

struct Store {
    let dir = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/whisper-ptt")
    var vocabularyURL: URL { dir.appendingPathComponent("vocabulary.txt") }
    var historyURL: URL { dir.appendingPathComponent("history.txt") }
    var timingsURL: URL { dir.appendingPathComponent("timings.csv") }
    var logURL: URL { dir.appendingPathComponent("worker.log") }
    var failedDir: URL { dir.appendingPathComponent("falhados") }

    init() {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    func vocabulary() -> Vocabulary {
        Vocabulary(parsing: (try? String(contentsOf: vocabularyURL, encoding: .utf8)) ?? "")
    }

    func prompt(_ v: Vocabulary) -> String {
        let lines = ((try? String(contentsOf: historyURL, encoding: .utf8)) ?? "")
            .split(whereSeparator: \.isNewline).map(String.init)
        return v.promptText(history: recentHistory(lines), budgetChars: 500)
    }

    func appendFD(_ url: URL) -> Int32 {
        open(url.path, O_WRONLY | O_APPEND | O_CREAT | O_CLOEXEC, 0o644)
    }

    func append(_ line: String, to url: URL) throws {
        let fd = appendFD(url)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let h = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        try h.write(contentsOf: Data((line + "\n").utf8))
    }

    func log(_ msg: String) {
        try? append("[\(stamp(Date()))] app: \(msg)", to: logURL)
    }

    func record(_ text: String, at date: Date, timing: String) {
        do {
            let flat = text.split(whereSeparator: \.isNewline).joined(separator: " ")
            try append("[\(stamp(date))] \(flat)", to: historyURL)
            if !FileManager.default.fileExists(atPath: timingsURL.path) {
                try append("ditado,largou,tecla,modo,duracao_s,espera_ms,final_ms,qwen_ms,total_ms", to: timingsURL)
            }
            try append(timing, to: timingsURL)
        } catch {
            log("registo falhou: \(error)")
        }
    }

    func saveFailed(_ id: UUID, _ audio: [Float]) throws {
        try FileManager.default.createDirectory(at: failedDir, withIntermediateDirectories: true)
        try f32Data(audio).write(to: failedDir.appendingPathComponent("\(id.uuidString).f32"), options: .atomic)
    }
}

func stamp(_ d: Date) -> String {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = "yyyy-MM-dd HH:mm:ss"
    return f.string(from: d)
}

func delete(_ url: URL) { try? FileManager.default.removeItem(at: url) }

func ms(since d: Date) -> Int { Int(Date().timeIntervalSince(d) * 1000) }
