import Foundation

public let refineDeadlineSeconds = 1.5
public let refineLiveTimeout = 8.0

public enum RefineReason: String, Sendable { case qwen = "QWEN", fallback = "FALLBACK", prazo = "PRAZO" }

public struct RefineEntry: Equatable, Sendable {
    public var raw: String
    public var out: String
    public var reason: RefineReason
    public var seconds: Double
    public var similarity: Double
}

public struct MarkedWord: Equatable, Sendable {
    public var word: String
    public var changed: Bool
}

private let negationTerms = Set(
    negations.union(["nada", "ninguém", "jamais", "nenhum", "nenhuma", "cannot", "nothing", "nobody", "none"]).map { $0.folding(options: .diacriticInsensitive, locale: nil) })

private func plainWords(_ s: String) -> [String] {
    s.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "_" }).map(String.init)
}

private func negationAnchors(_ s: String) -> [String] {
    let w = s.lowercased().replacingOccurrences(of: "\u{2019}", with: "'")
        .split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "'" })
        .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "'")).folding(options: .diacriticInsensitive, locale: nil) }
        .filter { !$0.isEmpty }
    return w.indices.filter { negationTerms.contains(w[$0]) || w[$0].hasSuffix("n't") }
        .map { w[$0] + " " + ($0 + 1 < w.count ? w[$0 + 1] : "") }
}

private func numbers(_ s: String) -> [String] {
    let r = try! NSRegularExpression(pattern: "-?\\d+(?:[.,]\\d+)*")
    return r.matches(in: s, range: NSRange(s.startIndex..., in: s)).map { String(s[Range($0.range, in: s)!]) }
}

private let fillers: Set<String> = ["ha", "hum", "hm", "hmm", "eh", "ah", "uh", "ne"]

private let spokenDigits: Set<String> = ["zero", "um", "uma", "dois", "duas", "tres", "quatro", "cinco", "seis", "sete", "oito", "nove", "dez", "cem", "mil", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "oh"]

private func stutters(_ r: [String]) -> Set<Int> {
    var marked = Set<Int>()
    for k in 1...3 where r.count >= 2 * k {
        for i in k...(r.count - k) where r[(i - k)..<i] == r[i..<(i + k)] && !r[i..<(i + k)].contains(where: spokenDigits.contains) { marked.formUnion(i..<(i + k)) }
    }
    return marked
}

private func onlyDeletions(_ raw: String, _ out: String) -> Bool {
    let fold = { (s: String) in plainWords(s).map { $0.folding(options: .diacriticInsensitive, locale: nil) } }
    let r = fold(raw), o = fold(out)
    let deletable = stutters(r)
    var j = 0
    for (i, w) in r.enumerated() {
        if j < o.count, w == o[j] { j += 1; continue }
        guard fillers.contains(w) || deletable.contains(i) else { return false }
    }
    return j == o.count
}

public func similarity(_ a: String, _ b: String) -> Double {
    let x = plainWords(a), y = plainWords(b)
    guard x.count + y.count > 0 else { return 1 }
    return 2 * Double(x.count - y.difference(from: x).removals.count) / Double(x.count + y.count)
}

public func refineGuard(raw: String, out: String) -> (text: String, similarity: Double, accepted: Bool) {
    let sim = similarity(raw, out)
    let o = out.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !o.isEmpty, onlyDeletions(raw, o), negationAnchors(raw) == negationAnchors(o),
          numbers(raw) == numbers(o) else { return (raw, sim, false) }
    return (o, sim, true)
}

public func sentences(_ text: String) -> [String] {
    var out: [String] = []
    var cur: [Substring] = []
    for w in text.split(whereSeparator: \.isWhitespace) {
        cur.append(w)
        if let c = w.last, ".?!".contains(c) {
            out.append(cur.joined(separator: " "))
            cur = []
        }
    }
    if !cur.isEmpty { out.append(cur.joined(separator: " ")) }
    return out
}

public func markChanges(raw: String, out: String) -> [MarkedWord] {
    let a = raw.split(whereSeparator: \.isWhitespace).map(String.init)
    let b = out.split(whereSeparator: \.isWhitespace).map(String.init)
    var inserted = Set<Int>()
    for case .insert(let offset, _, _) in b.difference(from: a) { inserted.insert(offset) }
    return b.enumerated().map { MarkedWord(word: $1, changed: inserted.contains($0)) }
}

public struct Refinement: Sendable {
    public private(set) var deadline: Date?
    public private(set) var fixed = false
    private var results: [String: RefineEntry] = [:]
    private var queue: [String] = []
    private var inFlight: String?
    private var pieces: [String]?
    public init() {}

    public mutating func release(at: Date) { deadline = at.addingTimeInterval(refineDeadlineSeconds) }

    public mutating func expire(now: Date) {
        if let deadline, now >= deadline { fixed = true }
    }

    public func timeout(now: Date) -> Double {
        deadline.map { max(0.2, $0.timeIntervalSince(now)) } ?? refineLiveTimeout
    }

    public mutating func enqueue(_ texts: [String]) {
        for t in texts where results[t] == nil && t != inFlight && !queue.contains(t) { queue.append(t) }
    }

    public mutating func final(_ texts: [String], now: Date) {
        pieces = texts
        queue = []
        enqueue(texts)
        expire(now: now)
    }

    public mutating func next(now: Date) -> String? {
        expire(now: now)
        guard !fixed, inFlight == nil, !queue.isEmpty else { return nil }
        inFlight = queue.removeFirst()
        return inFlight
    }

    public mutating func reply(_ raw: String, out: String?, seconds: Double, now: Date) {
        if inFlight == raw { inFlight = nil }
        expire(now: now)
        guard !fixed else { return }
        let g = out.map { refineGuard(raw: raw, out: $0) }
        results[raw] = g?.accepted == true
            ? RefineEntry(raw: raw, out: g!.text, reason: .qwen, seconds: seconds, similarity: g!.similarity)
            : RefineEntry(raw: raw, out: raw, reason: .fallback, seconds: seconds, similarity: g?.similarity ?? 0)
    }

    public func isDone(now: Date) -> Bool {
        if fixed || deadline.map({ now >= $0 }) == true { return true }
        return pieces.map { $0.allSatisfy { results[$0] != nil } } ?? false
    }

    public func output() -> (text: String, entries: [RefineEntry]) {
        let entries = (pieces ?? []).map {
            results[$0] ?? RefineEntry(raw: $0, out: $0, reason: .prazo, seconds: 0, similarity: 0)
        }
        return (entries.map(\.out).joined(separator: " "), entries)
    }
}

public func refineLogText(_ entries: [RefineEntry], stamp: String, dictation: UUID) -> String {
    entries.map {
        "[\(stamp)] \(String(format: "%.2f", $0.seconds))s sim=\(String(format: "%.2f", $0.similarity)) \($0.reason.rawValue) ditado=\(dictation.uuidString)\n"
            + "  whisper: \($0.raw)\n  final:   \($0.out)"
    }.joined(separator: "\n")
}

public func deliverThenRecord(paste: () -> Void, records: [() throws -> Void], failed: (Error) -> Void) {
    paste()
    for record in records {
        do { try record() } catch { failed(error) }
    }
}
