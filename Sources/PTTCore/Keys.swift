import Foundation
public let rightCommandBit: UInt64 = 0x10
public let leftCommandBit: UInt64 = 0x08
public let rightOptionBit: UInt64 = 0x40
public let leftOptionBit: UInt64 = 0x20
public let anyCommandMask: UInt64 = 0x100000
public let anyOptionMask: UInt64 = 0x80000
public let shiftControlMask: UInt64 = 0x60000
public let rightShiftBit: UInt64 = 0x04
extension Key {
    public var bit: UInt64 { self == .command ? rightCommandBit : rightOptionBit }
    public var leftBit: UInt64 { self == .command ? leftCommandBit : leftOptionBit }
    public var anyMask: UInt64 { self == .command ? anyCommandMask : anyOptionMask }
    public init?(keycode: Int64) {
        switch keycode {
        case 54: self = .command
        case 61: self = .option
        default: return nil
        }
    }
}
public func lockKeyDown(keycode: Int64, flags: UInt64) -> Bool? {
    keycode == 60 ? flags & rightShiftBit != 0 : nil
}
public func dictationKeyAllowed(_ key: Key, flags: UInt64) -> Bool {
    let others = (anyCommandMask | anyOptionMask) & ~key.anyMask
    return flags & (key.leftBit | shiftControlMask | others) == 0
}
public func keyReleased(_ key: Key, flags: UInt64) -> Bool {
    flags & key.bit == 0 && (flags & key.anyMask == 0 || flags & key.leftBit != 0)
}
