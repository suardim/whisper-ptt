import Foundation

public struct PanelHold: Sendable {
    public static let seconds = 5.0
    public static let hoverGrace = 1.0
    private var deadline: Date

    public init(from now: Date) { deadline = now.addingTimeInterval(Self.seconds) }

    public mutating func expired(now: Date, hovering: Bool) -> Bool {
        if hovering { deadline = max(deadline, now.addingTimeInterval(Self.hoverGrace)) }
        return now >= deadline
    }
}
