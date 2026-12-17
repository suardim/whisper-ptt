public enum PasteOutcome: Equatable, Sendable { case paste, copied, clipboardChanged }

public func pasteOutcome(autoType: Bool, trusted: Bool, samePID: Bool, sameFocus: Bool, clipboardIntact: Bool) -> PasteOutcome {
    guard clipboardIntact else { return .clipboardChanged }
    return autoType && trusted && samePID && sameFocus ? .paste : .copied
}
