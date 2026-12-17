import Foundation

public struct Rule: Equatable {
    public var word: String
    public var replacement: String
}

public struct Vocabulary {
    public var terms: [String]
    public var rules: [Rule]

    public init(parsing text: String) {
        terms = []
        rules = []
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            if let r = line.range(of: "=>") {
                let word = line[..<r.lowerBound].trimmingCharacters(in: .whitespaces)
                let rep = line[r.upperBound...].trimmingCharacters(in: .whitespaces)
                if !word.isEmpty && !rep.isEmpty { rules.append(Rule(word: word, replacement: rep)) }
            } else {
                terms.append(line)
            }
        }
    }

    public func apply(_ text: String) -> String {
        var byWord: [String: String] = [:]
        for r in rules { byWord[r.word.lowercased()] = r.replacement }
        guard !byWord.isEmpty else { return text }
        let alternatives = byWord.keys.sorted { $0.count > $1.count }
            .map { NSRegularExpression.escapedPattern(for: $0) }
        let regex = try! NSRegularExpression(
            pattern: "(?<![\\p{L}\\p{N}_])(?:\(alternatives.joined(separator: "|")))(?![\\p{L}\\p{N}_])",
            options: [.caseInsensitive])
        let ns = text as NSString
        var out = ""
        var last = 0
        for m in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            out += byWord[ns.substring(with: m.range).lowercased()] ?? ns.substring(with: m.range)
            last = m.range.location + m.range.length
        }
        return out + ns.substring(from: last)
    }

    public func promptText(history: [String], budgetChars: Int) -> String {
        promptTail((history.map(apply) + terms).joined(separator: ", "), maxChars: budgetChars)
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
