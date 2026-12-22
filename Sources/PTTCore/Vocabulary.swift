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
private func phraseWords(_ s: String) -> [String] {
    s.split(whereSeparator: \.isWhitespace).map { $0.trimmingCharacters(in: .punctuationCharacters) }.filter { !$0.isEmpty }
}
private func rulePattern(_ word: String) -> String {
    word.split(whereSeparator: \.isWhitespace).map { NSRegularExpression.escapedPattern(for: String($0)) }.joined(separator: "[^\\p{L}\\p{N}_]+")
}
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
        guard !word.isEmpty, !replacement.isEmpty, !replacement.contains("=>"), !word.contains("=>"),
              !replacement.contains(where: \.isNewline) else { return nil }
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
        for line in l.after where !l.before.contains(line) {
            if let i = now.lastIndex(of: line) { now.remove(at: i) }
        }
        for (i, line) in l.before.enumerated() where !l.after.contains(line) && !now.contains(line) {
            now.insert(line, at: min(i, now.count))
        }
        learned = now
    }
    public func apply(_ text: String) -> String {
        var latest: [String: Rule] = [:]
        for r in rules + learnedRules { latest[r.word.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")] = r }
        let all = latest.values.sorted { $0.word.count != $1.word.count ? $0.word.count > $1.word.count : $0.word < $1.word }
        guard !all.isEmpty else { return text }
        let edge = (lead: "(?<![\\p{L}\\p{N}_])", trail: "(?![\\p{L}\\p{N}_])")
        let matchers = all.map { r in (r, try! NSRegularExpression(pattern: "^\(rulePattern(r.word))$", options: [.caseInsensitive])) }
        let regex = try! NSRegularExpression(
            pattern: edge.lead + "(?:" + all.map { rulePattern($0.word) }.joined(separator: "|") + ")" + edge.trail,
            options: [.caseInsensitive])
        let ns = text as NSString
        var out = ""
        var last = 0
        for m in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let hit = ns.substring(with: m.range)
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            out += matchers.first { $0.1.firstMatch(in: hit, range: NSRange(location: 0, length: (hit as NSString).length)) != nil }?.0.replacement ?? hit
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

public func correctEverywhere(_ text: String, before: String, old: String, new: String) -> String? {
    let ns = text as NSString
    let isSpace = { (u: unichar) in Unicode.Scalar(u).map(CharacterSet.whitespacesAndNewlines.contains) ?? false }
    let solid = { (s: String) in s.utf16.filter { !isSpace($0) } }
    let places = (0..<ns.length).filter { !isSpace(ns.character(at: $0)) }
    let start = solid(before).count, count = solid(old).count
    guard count > 0, start + count <= places.count else { return nil }
    let clicked = NSRange(location: places[start], length: places[start + count - 1] + 1 - places[start])
    guard solid(ns.substring(to: clicked.location)) == solid(before), solid(ns.substring(with: clicked)) == solid(old) else { return nil }

    let fix = new.trimmingCharacters(in: .whitespacesAndNewlines)
    let content = { (s: String) in s.filter { $0.isLetter || $0.isNumber } }
    let find = { (phrase: String) -> [NSRange] in
        let body = phrase.split(whereSeparator: \.isWhitespace).map { NSRegularExpression.escapedPattern(for: String($0)) }.joined(separator: "(?:[ \\t]+|\\n)")
        let glue = "\\p{L}\\p{N}\\p{M}\\p{Pd}_@/"
        let whole = try? NSRegularExpression(pattern: "(?<![\(glue)#.=&?%+~])(?<![\\p{L}\\p{N}]['’])(?=(\(body))(?![\(glue)]|[=&]|[.'’][\\p{L}\\p{N}]))", options: .caseInsensitive)
        return whole?.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { $0.range(at: 1) } ?? []
    }
    let overlaps = { (a: NSRange, b: NSRange) in NSIntersectionRange(a, b).length > 0 }
    var changes = [clicked]
    let numeric = content(old).first?.isNumber == true || content(old).last?.isNumber == true
    if letters(old) >= 3, !numeric, !content(fix).isEmpty, content(old) != content(fix) {
        let right = old.lowercased() == fix.lowercased() ? [] : find(fix)
        for r in find(old) where !changes.contains(where: { overlaps($0, r) }) && !right.contains(where: { overlaps($0, r) }) {
            changes.append(r)
        }
    }
    let out = NSMutableString(string: text)
    for r in changes.sorted(by: { $0.location > $1.location }) { out.replaceCharacters(in: r, with: fix) }
    return out as String
}
