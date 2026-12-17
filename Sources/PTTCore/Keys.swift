public let rightCommandBit: UInt64 = 0x10
public let anyCommandMask: UInt64 = 0x100000

public func rightCommandReleased(flags: UInt64) -> Bool {
    flags & rightCommandBit == 0 && flags & anyCommandMask == 0
}
