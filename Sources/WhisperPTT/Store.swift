import Foundation
import PTTCore

struct Store {
    let dir = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/whisper-ptt")
    var vocabularyURL: URL { dir.appendingPathComponent("vocabulary.txt") }
    var historyURL: URL { dir.appendingPathComponent("history.txt") }
    var refineLogURL: URL { dir.appendingPathComponent("refine-log.txt") }
    var timingsURL: URL { dir.appendingPathComponent("timings.csv") }
    var logURL: URL { dir.appendingPathComponent("worker.log") }
    var failedDir: URL { dir.appendingPathComponent("falhados") }
    var tempFailedDir: URL { URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("whisper-ptt-falhados") }

    init() {
        try? Self.privateDirectory(dir)
        let kept = (try? FileManager.default.contentsOfDirectory(at: failedDir, includingPropertiesForKeys: nil)) ?? []
        for url in [historyURL, timingsURL, refineLogURL, logURL] + kept { chmod(url.path, 0o600) }
        chmod(failedDir.path, 0o700)
    }

    static func privateDirectory(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        chmod(url.path, 0o700)
    }

    func vocabulary() -> Vocabulary {
        Vocabulary(parsing: (try? String(contentsOf: vocabularyURL, encoding: .utf8)) ?? "")
    }

    private func vocabularyText() throws -> String {
        guard FileManager.default.fileExists(atPath: vocabularyURL.path) else { return "" }
        return try String(contentsOf: vocabularyURL, encoding: .utf8)
    }
    private func updateVocabulary<T>(_ change: (inout Vocabulary) -> T) throws -> T {
        for _ in 0..<3 {
            let before = try vocabularyText()
            var v = Vocabulary(parsing: before)
            let result = change(&v)
            guard try vocabularyText() == before else { continue }
            if v.text != before { try Data(v.text.utf8).write(to: vocabularyURL, options: .atomic) }
            return result
        }
        throw CocoaError(.fileWriteUnknown)
    }
    func learn(_ word: String, _ replacement: String) throws -> Learned? {
        try updateVocabulary { $0.learn(word, replacement) }
    }
    func undo(_ l: Learned) throws {
        try updateVocabulary { $0.undo(l) }
    }
    func prompt(_ v: Vocabulary) -> String {
        let lines = ((try? String(contentsOf: historyURL, encoding: .utf8)) ?? "")
            .split(whereSeparator: \.isNewline).map(String.init)
        return v.promptText(history: recentHistory(lines), budgetChars: 500)
    }

    func appendFD(_ url: URL) -> Int32 {
        open(url.path, O_WRONLY | O_APPEND | O_CREAT | O_CLOEXEC, 0o600)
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

    @discardableResult
    func record(_ text: String, at date: Date, timing: String) -> Bool {
        let flat = text.split(whereSeparator: \.isNewline).joined(separator: " ")
        do {
            try append("[\(stamp(date))] \(flat)", to: historyURL)
        } catch {
            log("histórico falhou: \(error)")
            return false
        }
        do {
            if !FileManager.default.fileExists(atPath: timingsURL.path) {
                try append("ditado,largou,tecla,modo,duracao_s,espera_ms,final_ms,qwen_ms,total_ms", to: timingsURL)
            }
            try append(timing, to: timingsURL)
        } catch {
            log("timings falhou: \(error)")
        }
        return true
    }

    @discardableResult
    func recordOrKeep(_ id: UUID, _ text: String, at date: Date, timing: String) -> Bool {
        if record(text, at: date, timing: timing) { return true }
        for folder in [failedDir, tempFailedDir] {
            if (try? saveFailed(id, Data(text.utf8), ext: "txt", in: folder)) != nil { return true }
        }
        return false
    }

    private var meetingsDir: URL { dir.appendingPathComponent("reunioes") }
    private func meetingDir(_ id: UUID) -> URL { meetingsDir.appendingPathComponent(id.uuidString) }
    func meetingAudioURL(_ id: UUID) -> URL { meetingDir(id).appendingPathComponent("mic.s16") }
    func meetingSeconds(_ id: UUID) -> Double {
        let size = (try? FileManager.default.attributesOfItem(atPath: meetingAudioURL(id).path)[.size] as? Int) ?? 0
        return Double(size / 2) / Double(sampleRate)
    }

    private func meetingFileURL(_ id: UUID) -> URL { meetingDir(id).appendingPathComponent("meeting.json") }
    func forgetMeeting(_ id: UUID) { delete(meetingFileURL(id)) }
    func meetingSeenAt(_ id: UUID) -> Date {
        [meetingFileURL(id), meetingAudioURL(id)]
            .compactMap { try? FileManager.default.attributesOfItem(atPath: $0.path)[.modificationDate] as? Date }
            .max() ?? .distantPast
    }

    var freeBytes: Int64 {
        (try? dir.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage) ?? 0
    }

    func makeMeetingFolder(_ id: UUID) throws {
        try Self.privateDirectory(meetingsDir)
        try Self.privateDirectory(meetingDir(id))
    }

    func saveMeeting(_ m: Meeting) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let file = meetingFileURL(m.id)
        try encoder.encode(m).write(to: file, options: .atomic)
        chmod(file.path, 0o600)
    }

    func meetings() -> [Meeting] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let folders = (try? FileManager.default.contentsOfDirectory(at: meetingsDir, includingPropertiesForKeys: nil)) ?? []
        return folders.compactMap { f in
            (try? Data(contentsOf: f.appendingPathComponent("meeting.json"))).flatMap { try? decoder.decode(Meeting.self, from: $0) }
        }.sorted { $0.startedAt > $1.startedAt }
    }

    func saveFailed(_ id: UUID, _ audio: [Float], in folder: URL? = nil) throws {
        try saveFailed(id, f32Data(audio), ext: "f32", in: folder)
    }

    func saveFailed(_ id: UUID, _ data: Data, ext: String, in folder: URL? = nil) throws {
        let folder = folder ?? failedDir
        try Self.privateDirectory(folder)
        let file = folder.appendingPathComponent("\(id.uuidString).\(ext)")
        try data.write(to: file, options: .atomic)
        chmod(file.path, 0o600)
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
