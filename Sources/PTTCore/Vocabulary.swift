import Foundation

public struct Rule: Equatable {
    public var word: String
    public var replacement: String
}

public let learnedMarker = "# -- Aprendido --"
public struct Learned: Equatable, Sendable {
    let before: [String]
    let after: [String]
}
private enum Entry {
    case term(String)
    case rule(Rule)
    var term: String? { if case .term(let t) = self { t } else { nil } }
    var rule: Rule? { if case .rule(let r) = self { r } else { nil } }
}
private func entry<S: StringProtocol>(_ raw: S) -> Entry? {
    let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if line.isEmpty || line.hasPrefix("#") { return nil }
    guard let r = line.range(of: "=>") else { return .term(line) }
    let word = line[..<r.lowerBound].trimmingCharacters(in: .whitespaces)
    let rep = line[r.upperBound...].trimmingCharacters(in: .whitespaces)
    return word.isEmpty || rep.isEmpty ? nil : .rule(Rule(word: word, replacement: rep))
}
private func letters(_ s: String) -> Int { s.filter(\.isLetter).count }
private func phraseWords(_ s: String) -> [Substring] { s.split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "_" }) }
private func phraseKey(_ s: String) -> String { phraseWords(s.lowercased()).joined(separator: " ") }
public struct Vocabulary {
    public private(set) var manual: String
    public private(set) var learned: [String]
    private var hasMarker: Bool
    private var trailingNewline = true
    private var manualEntries: [Entry] { manual.split(whereSeparator: \.isNewline).compactMap(entry) }
    private var learnedEntries: [Entry] { learned.compactMap(entry) }
    public var terms: [String] { manualEntries.compactMap(\.term) }
    public var rules: [Rule] { manualEntries.compactMap(\.rule) }
    public var learnedTerms: [String] { learnedEntries.compactMap(\.term) }
    public var learnedRules: [Rule] { learnedEntries.compactMap(\.rule) }
    public init(parsing text: String) {
        var lines = text.components(separatedBy: "\n")
        guard let at = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == learnedMarker }) else {
            manual = text
            learned = []
            hasMarker = false
            return
        }
        let tail = Array(lines[(at + 1)...])
        lines.removeSubrange(at...)
        manual = lines.map { $0 + "\n" }.joined()
        trailingNewline = tail.last == ""
        learned = trailingNewline ? Array(tail.dropLast()) : tail
        hasMarker = true
    }
    public var text: String {
        guard hasMarker || !learned.isEmpty else { return manual }
        let head = manual.isEmpty || manual.hasSuffix("\n") ? manual : manual + "\n"
        return head + learnedMarker + learned.map { "\n" + $0 }.joined() + (trailingNewline ? "\n" : "")
    }
    public mutating func learn(_ clicked: String, _ typed: String) -> Learned? {
        let word = phraseWords(clicked).joined(separator: " ")
        let replacement = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !word.isEmpty, !replacement.isEmpty else { return nil }
        var lines = learned
        let known = (terms + learnedTerms).map { $0.lowercased() }
        if letters(replacement) >= 4, !known.contains(replacement.lowercased()) { lines.append(replacement) }
        if letters(word) >= 4, word.lowercased() != replacement.lowercased() {
            let same = (rules + learnedRules).contains { $0.word.lowercased() == word.lowercased() && $0.replacement == replacement }
            if !same {
                lines.removeAll { entry($0)?.rule.map { $0.word.lowercased() == replacement.lowercased() && $0.replacement.lowercased() == word.lowercased() } == true }
                let line = "\(word) => \(replacement)"
                if let i = lines.firstIndex(where: { entry($0)?.rule?.word.lowercased() == word.lowercased() }) {
                    lines[i] = line
                } else {
                    lines.append(line)
                }
            }
        }
        guard lines != learned else { return nil }
        defer { learned = lines }
        return Learned(before: learned, after: lines)
    }
    public mutating func undo(_ l: Learned) {
        var now = learned
        now.removeAll { l.after.contains($0) && !l.before.contains($0) }
        for (i, line) in l.before.enumerated() where !now.contains(line) { now.insert(line, at: min(i, now.count)) }
        learned = now
    }
    public func apply(_ text: String) -> String {
        var byWord: [String: String] = [:]
        for r in rules + learnedRules { byWord[phraseKey(r.word)] = r.replacement }
        guard !byWord.isEmpty else { return text }
        let alternatives = byWord.keys.sorted { $0.count > $1.count }
            .map { $0.split(separator: " ").map { NSRegularExpression.escapedPattern(for: String($0)) }.joined(separator: "[^\\p{L}\\p{N}_]+") }
        let regex = try! NSRegularExpression(
            pattern: "(?<![\\p{L}\\p{N}_])(?:\(alternatives.joined(separator: "|")))(?![\\p{L}\\p{N}_])",
            options: [.caseInsensitive])
        let ns = text as NSString
        var out = ""
        var last = 0
        for m in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            out += byWord[phraseKey(ns.substring(with: m.range))] ?? ns.substring(with: m.range)
            last = m.range.location + m.range.length
        }
        return out + ns.substring(from: last)
    }

    public func promptText(history: [String], budgetChars: Int) -> String {
        promptTail((history.map(apply) + terms + learnedTerms).joined(separator: ", "), maxChars: budgetChars)
    }
}

public func recentHistory(_ lines: [String], count: Int = 5) -> [String] {
    var texts: [String] = []
    for line in lines {
        guard let close = line.firstIndex(of: "]"), line.hasPrefix("[") else { continue }
        let text = collapseRepetitions(String(line[line.index(after: close)...]))
            .trimmingCharacters(in: .whitespaces)
        if text.split(separator: " ").count < 2 || texts.last == text { continue }
        texts.append(text)
    }
    return Array(texts.suffix(count))
}
public func wordRange(in text: String, at index: Int) -> NSRange? {
    let ns = text as NSString
    let isSpace = { (i: Int) in Unicode.Scalar(ns.character(at: i)).map(CharacterSet.whitespacesAndNewlines.contains) ?? false }
    guard index >= 0, index < ns.length, !isSpace(index) else { return nil }
    var lo = index
    var hi = index + 1
    while lo > 0, !isSpace(lo - 1) { lo -= 1 }
    while hi < ns.length, !isSpace(hi) { hi += 1 }
    let token = ns.substring(with: NSRange(location: lo, length: hi - lo))
    let core = token.trimmingCharacters(in: .punctuationCharacters)
    guard let r = token.range(of: core), !core.isEmpty else { return nil }
    let inner = NSRange(r, in: token)
    return NSRange(location: lo + inner.location, length: inner.length)
}
