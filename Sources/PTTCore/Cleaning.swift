import Foundation

let hallucinations = [
    "thank you.", "thanks for watching.", "thank you for watching.",
    "subscribe.", "like and subscribe.", "so.", "you.",
    "the end.", "bye.", "goodbye.",
]

private let negations: Set<String> = ["não", "nao", "nunca", "nem", "no", "not", "never"]

private let edgePunctuation = CharacterSet(charactersIn: ".,!?;:¿¡\"'()[]…")

func wordKey(_ w: Substring) -> String {
    w.lowercased().trimmingCharacters(in: edgePunctuation)
}

public func collapseRepetitions(_ text: String, runLimit: Int = 4) -> String {
    let words = text.split(whereSeparator: \.isWhitespace)
    var out: [Substring] = []
    var i = 0
    while i < words.count {
        let key = wordKey(words[i])
        var j = i
        while j < words.count, wordKey(words[j]) == key { j += 1 }
        if key.isEmpty || j - i < runLimit || negations.contains(key) { out += words[i..<j] }
        i = j
    }
    return out.joined(separator: " ")
}

public func clean(_ text: String, isLast: Bool) -> String {
    var t = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if isLast {
        let lower = t.lowercased()
        if hallucinations.contains(lower) { return "" }
        if let phrase = hallucinations.filter({ $0.split(separator: " ").count >= 3 }).sorted(by: { $0.count > $1.count })
            .first(where: { lower.hasSuffix($0) && lower.dropLast($0.count).last?.isWhitespace == true
                && lower.dropLast($0.count).trimmingCharacters(in: .whitespaces).last.map { ".!?".contains($0) } == true }) {
            t = String(t.dropLast(phrase.count)).trimmingCharacters(in: .whitespaces)
        }
    }
    return collapseRepetitions(t)
}
