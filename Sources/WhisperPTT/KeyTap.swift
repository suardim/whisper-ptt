import CoreGraphics
import Foundation

let ownEventMarker: Int64 = 0x5750_5454
private let rightCommandKeycode: Int64 = 54
private let rightCommandBit: UInt64 = 0x10
private let leftCommandBit: UInt64 = 0x08

@MainActor
final class KeyTap {
    var onPress: () -> Void = {}
    var onRelease: () -> Void = {}
    var onOther: () -> Void = {}
    private var tap: CFMachPort?
    private var down = false

    var installed: Bool { tap != nil }

    func install() {
        guard tap == nil else { return }
        let mask = (1 << CGEventType.flagsChanged.rawValue) | (1 << CGEventType.keyDown.rawValue)
            | (1 << CGEventType.leftMouseDown.rawValue)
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

    private func rightCommandReleased() -> Bool {
        let flags = CGEventSource.flagsState(.combinedSessionState)
        return flags.rawValue & rightCommandBit == 0 && !flags.contains(.maskCommand)
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            if down, rightCommandReleased() {
                down = false
                onRelease()
            }
            return
        }
        if event.getIntegerValueField(.eventSourceUserData) == ownEventMarker { return }
        guard type == .flagsChanged else {
            onOther()
            return
        }
        guard event.getIntegerValueField(.keyboardEventKeycode) == rightCommandKeycode else {
            onOther()
            return
        }
        let flags = event.flags
        let isDown = flags.rawValue & rightCommandBit != 0
        guard isDown != down else { return }
        down = isDown
        if !isDown {
            onRelease()
        } else if flags.rawValue & leftCommandBit == 0,
                  flags.intersection([.maskShift, .maskControl, .maskAlternate]).isEmpty {
            onPress()
        }
    }
}
