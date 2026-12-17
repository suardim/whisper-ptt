import AppKit

func postCommand(_ key: CGKeyCode) {
    let src = CGEventSource(stateID: .hidSystemState)
    for down in [true, false] {
        guard let e = CGEvent(keyboardEventSource: src, virtualKey: key, keyDown: down) else { continue }
        e.flags = .maskCommand
        e.setIntegerValueField(.eventSourceUserData, value: ownEventMarker)
        e.post(tap: .cghidEventTap)
    }
}

func postCommandV() { postCommand(9) }
func postCommandZ() { postCommand(6) }

@discardableResult
func copyToClipboard(_ text: String) -> Int {
    let board = NSPasteboard.general
    board.clearContents()
    board.setString(text, forType: .string)
    return board.changeCount
}

func focusedElement() -> AXUIElement? {
    let system = AXUIElementCreateSystemWide()
    AXUIElementSetMessagingTimeout(system, 0.25)
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &value) == .success,
          let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
    return (value as! AXUIElement)
}

func play(_ name: String) {
    NSSound(named: name)?.play()
}
