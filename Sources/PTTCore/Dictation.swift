import Foundation

public enum Mode: String, Sendable { case cauda, integral }

public struct Reply {
    public var text: String
    public var language: String?
    public var segments: [(text: String, end: Double)]

    public init(text: String, language: String?, segments: [(text: String, end: Double)]) {
        self.text = text
        self.language = language
        self.segments = segments
    }
}

public let maxFinalFailures = 4

public struct Dictation {
    public let id: UUID
    public private(set) var audio: [Float] = []
    public private(set) var start = 0
    public private(set) var committed: [String] = []
    public private(set) var language: String?
    public private(set) var mode = Mode.cauda
    public private(set) var finalFailures = 0
    public private(set) var sealed = false
    public private(set) var shown = ""
    public private(set) var stableWords = 0
    var prev: [Segment] = []
    var lastLive = 0

    public init(id: UUID) { self.id = id }

    mutating func append(_ samples: [Float]) { audio += samples }

    @discardableResult
    public mutating func append(_ samples: [Float], from source: UUID) -> Bool {
        guard source == id, !sealed else { return false }
        append(samples)
        return true
    }

    public mutating func seal() { sealed = true }

    public var wantsLive: Bool { audio.count - lastLive >= sampleRate }

    public mutating func liveSlice() -> (origin: Int, samples: ArraySlice<Float>) {
        lastLive = audio.count
        return (start, audio[start...])
    }

    public var finalSlice: (origin: Int, samples: ArraySlice<Float>) {
        mode == .cauda ? (start, audio[start...]) : (0, audio[...])
    }

    public var usesPrompt: Bool { mode == .cauda || start > 0 }
    public var needsSpeechCheck: Bool { audio.count < 5 * sampleRate }
    mutating func learnLanguage(_ r: Reply, length: Int) {
        if language == nil, length >= 5 * sampleRate, !r.text.isEmpty { language = r.language }
    }

    public mutating func applyLive(_ r: Reply, origin: Int, length: Int) {
        learnLanguage(r, length: length)
        let cur = absoluteSegments(r.segments, origin: origin)
        if language == nil {
            prev = cur
        } else {
            let (closed, rest) = closedSegments(prev: prev, cur: cur, sentEnd: origin + length)
            committed += closed.map(\.text)
            if let last = closed.last { start = last.end }
            prev = rest
        }
        let text = (committed + prev.map(\.text)).joined(separator: " ")
        let committedWords = committed.joined(separator: " ").split(whereSeparator: \.isWhitespace).count
        stableWords = max(stablePrefix(shown, text), committedWords)
        shown = text
    }

    public var display: (white: String, grey: String) {
        let words = shown.split(whereSeparator: \.isWhitespace)
        return (words.prefix(stableWords).joined(separator: " "), words.dropFirst(stableWords).joined(separator: " "))
    }

    public mutating func finish(_ r: Reply, length: Int, vocabulary: Vocabulary, heard: Heard = .speech) -> String? {
        learnLanguage(r, length: length)
        if heard == .unsure, r.language != "pt" { return "" }
        if mode == .cauda {
            if looksHallucinated(r.text, audioSeconds: Double(length) / Double(sampleRate)) {
                mode = .integral
                finalFailures = 0
                return nil
            }
            let joined = (committed + [r.text]).filter { !$0.isEmpty }.joined(separator: " ")
            return vocabulary.apply(clean(joined, isLast: true))
        }
        if needsSpeechCheck, isLoop(r.text) { return "" }
        return vocabulary.apply(clean(r.text, isLast: true))
    }

    public func closedSentences(vocabulary: Vocabulary) -> [String] {
        sentences(vocabulary.apply(clean(committed.joined(separator: " "), isLast: false)))
            .filter { ".?!".contains($0.last!) }
    }
    public mutating func finalFailed() -> Bool {
        finalFailures += 1
        return finalFailures >= maxFinalFailures
    }
}

public func f32Data(_ samples: some Collection<Float>) -> Data {
    var d = Data(capacity: samples.count * 4)
    for s in samples { withUnsafeBytes(of: s.bitPattern.littleEndian) { d.append(contentsOf: $0) } }
    return d
}
