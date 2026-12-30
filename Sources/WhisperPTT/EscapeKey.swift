import Carbon.HIToolbox

@MainActor
final class EscapeKey {
    var onPress: () -> Void = {}
    private let modifiers = [0, cmdKey, optionKey]
    private var keys: [EventHotKeyRef] = []
    private var handler: EventHandlerRef?

    func takes(_ flags: CGEventFlags) -> Bool {
        keys.count == modifiers.count
            && flags.isDisjoint(with: [.maskShift, .maskControl, .maskSecondaryFn])
            && !flags.contains([.maskCommand, .maskAlternate])
    }

    func install() {
        var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, info in
            let me = Unmanaged<EscapeKey>.fromOpaque(info!).takeUnretainedValue()
            MainActor.assumeIsolated { me.onPress() }
            return noErr
        }, 1, &pressed, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    func take(_ wanted: Bool) {
        guard handler != nil, wanted == keys.isEmpty else { return }
        guard wanted else {
            keys.forEach { UnregisterEventHotKey($0) }
            keys = []
            return
        }
        for (i, modifier) in modifiers.enumerated() {
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: 0x5750_5454, id: UInt32(i))
            if RegisterEventHotKey(UInt32(kVK_Escape), UInt32(modifier), id, GetApplicationEventTarget(), 0, &ref) == noErr, let ref {
                keys.append(ref)
            }
        }
    }
}
