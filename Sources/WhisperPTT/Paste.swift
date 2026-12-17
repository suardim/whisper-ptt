import AppKit

func postCommandV() {
    let src = CGEventSource(stateID: .hidSystemState)
    for down in [true, false] {
        guard let e = CGEvent(keyboardEventSource: src, virtualKey: 9, keyDown: down) else { continue }
        e.flags = .maskCommand
        e.setIntegerValueField(.eventSourceUserData, value: ownEventMarker)
        e.post(tap: .cghidEventTap)
    }
}

func copyToClipboard(_ text: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
}

func play(_ name: String) {
    NSSound(named: name)?.play()
}
