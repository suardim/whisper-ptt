public let sampleRate = 16000

public struct Segment: Equatable {
    public var text: String
    public var end: Int

    public init(text: String, end: Int) {
        self.text = text
        self.end = end
    }
}

public func absoluteSegments(_ raw: [(text: String, end: Double)], origin: Int) -> [Segment] {
    raw.filter { !$0.text.isEmpty }
        .map { Segment(text: $0.text, end: origin + Int(($0.end * Double(sampleRate)).rounded())) }
}

public func closedSegments(prev: [Segment], cur: [Segment], sentEnd: Int) -> (closed: [Segment], prev: [Segment]) {
    let tolerance = Int(0.3 * Double(sampleRate))
    var closed: [Segment] = []
    for (i, s) in cur.dropLast().enumerated() {
        guard s.end <= sentEnd, i < prev.count, prev[i].text == s.text,
              abs(prev[i].end - s.end) <= tolerance else { break }
        closed.append(s)
    }
    return (closed, Array(cur.dropFirst(closed.count)))
}

public func stablePrefix(_ prev: String, _ cur: String) -> Int {
    let a = prev.split(whereSeparator: \.isWhitespace)
    let b = cur.split(whereSeparator: \.isWhitespace)
    return zip(a, b).prefix { $0 == $1 }.count
}

public func looksHallucinated(_ text: String, audioSeconds: Double) -> Bool {
    let words = text.split(whereSeparator: \.isWhitespace)
    return collapseRepetitions(text) != words.joined(separator: " ")
        || Double(words.count) > 5 * max(audioSeconds, 1)
}
public func soundsLikeSpeech(_ confidence: Double, audioSeconds: Double) -> Bool {
    confidence >= (audioSeconds < 1 ? 0.15 : 0.3)
}
