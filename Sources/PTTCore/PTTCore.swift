public func promptTail(_ text: String, maxChars: Int) -> String {
    guard text.count > maxChars else { return text }
    guard maxChars > 0 else { return "" }
    let tail = text.suffix(maxChars)
    if text[text.index(before: tail.startIndex)] == " " { return String(tail) }
    guard let cut = tail.firstIndex(where: { $0 == " " }) else { return String(tail) }
    return String(tail[tail.index(after: cut)...])
}
