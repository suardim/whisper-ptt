public enum PasteOutcome: Equatable, Sendable { case paste, copied, clipboardChanged }

public func pasteOutcome(autoType: Bool, trusted: Bool, samePID: Bool, sameFocus: Bool, clipboardIntact: Bool) -> PasteOutcome {
    guard clipboardIntact else { return .clipboardChanged }
    return autoType && trusted && samePID && sameFocus ? .paste : .copied
}

public func focusUnchanged<T>(released: T?, now: T?, equal: (T, T) -> Bool) -> Bool {
    guard let released else { return true }
    guard let now else { return false }
    return equal(released, now)
}

public let noReplaceApps: Set<String> = ["com.apple.Terminal", "com.microsoft.VSCode", "com.stablyai.orca"]

public func replaceAllowed(autoType: Bool, untouched: Bool, samePID: Bool, bundleID: String?, differs: Bool) -> Bool {
    autoType && untouched && samePID && differs && !noReplaceApps.contains(bundleID ?? "")
}
