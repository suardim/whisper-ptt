import CoreGraphics
import Foundation
import PTTCore

let ownEventMarker: Int64 = 0x5750_5454

@MainActor
final class KeyTap {
    var onPress: (Key) -> Void = { _ in }
    var onRelease: (Key) -> Void = { _ in }
    var onOther: (CGEventType) -> Void = { _ in }
    var onEscape: () -> Void = {}
    var onLock: () -> Void = {}
    var escapeTaken: (CGEventFlags) -> Bool = { _ in false }
    var isLocked: () -> Bool = { false }
    var overPanel: () -> Bool = { false }
    private var tap: CFMachPort?
    private var held: Set<Key> = []

    var installed: Bool { tap != nil }

    func install() {
        guard tap == nil else { return }
        let mask = (1 << CGEventType.flagsChanged.rawValue) | (1 << CGEventType.keyDown.rawValue)
            | (1 << CGEventType.leftMouseDown.rawValue) | (1 << CGEventType.rightMouseDown.rawValue)
            | (1 << CGEventType.otherMouseDown.rawValue)
        let callback: CGEventTapCallBack = { _, type, event, info in
            let me = Unmanaged<KeyTap>.fromOpaque(info!).takeUnretainedValue()
            MainActor.assumeIsolated { me.handle(type, event) }
            return Unmanaged.passUnretained(event)
        }
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
            eventsOfInterest: CGEventMask(mask), callback: callback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return }
        tap = port
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, port, 0), .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            let flags = CGEventSource.flagsState(.combinedSessionState).rawValue
            for key in held where keyReleased(key, flags: flags) {
                held.remove(key)
                onRelease(key)
            }
            return
        }
        if event.getIntegerValueField(.eventSourceUserData) == ownEventMarker { return }
        if type != .keyDown, type != .flagsChanged, overPanel() { return }
        if type == .keyDown, event.getIntegerValueField(.keyboardEventKeycode) == 53 {
            if escapeTaken(event.flags) { return }
            if isLocked() { return onEscape() }
        }
        if type == .flagsChanged, let down = lockKeyDown(keycode: event.getIntegerValueField(.keyboardEventKeycode), flags: event.flags.rawValue) {
            if down, !held.isEmpty { onLock() }
            return
        }
        guard type == .flagsChanged, let key = Key(keycode: event.getIntegerValueField(.keyboardEventKeycode)) else {
            onOther(type)
            return
        }
        let flags = event.flags.rawValue
        let isDown = flags & key.bit != 0
        guard isDown != held.contains(key) else { return }
        if isDown { held.insert(key) } else { held.remove(key) }
        if !isDown {
            onRelease(key)
        } else if dictationKeyAllowed(key, flags: flags) {
            onPress(key)
        } else {
            onOther(type)
        }
    }
}
