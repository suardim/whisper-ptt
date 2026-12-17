import Foundation

public enum Key: Equatable, Sendable { case command, option }

public enum State: Equatable, Sendable {
    case loading
    case idle
    case recording(Key, UUID)
    case finalizing(Key, UUID)
    case refining(UUID)
    case pasting(UUID)
    case pasted(UUID)
    case editing(UUID)
    case copied(UUID)
}

public enum Event: Equatable, Sendable {
    case workerReady
    case press(Key, UUID)
    case otherInput
    case release(heldSeconds: Double)
    case watchdog(UUID)
    case finalText(UUID, empty: Bool)
    case refined(UUID)
    case gaveUp(UUID)
    case pasteSent(UUID)
    case copiedOnly(UUID)
    case edit(UUID)
    case editEnd(UUID)
    case dismiss
}

public let minHoldSeconds = 0.3
public let watchdogSeconds = 300.0

public struct Session: Sendable {
    public private(set) var state: State = .loading

    public init() {}

    public mutating func handle(_ event: Event) {
        switch (state, event) {
        case (.loading, .workerReady):
            state = .idle
        case (.idle, .press(let k, let id)), (.pasted, .press(let k, let id)), (.copied, .press(let k, let id)):
            state = .recording(k, id)
        case (.recording, .otherInput):
            state = .idle
        case (.recording(let k, let id), .release(let held)):
            state = held < minHoldSeconds ? .idle : .finalizing(k, id)
        case (.recording(_, let id), .watchdog(let w)) where id == w:
            state = .idle
        case (.finalizing(let k, let id), .finalText(let f, let empty)) where id == f:
            state = empty ? .idle : k == .option ? .refining(id) : .pasting(id)
        case (.refining(let id), .refined(let r)) where id == r:
            state = .pasting(id)
        case (.finalizing(_, let id), .gaveUp(let g)) where id == g:
            state = .idle
        case (.pasting(let id), .pasteSent(let p)) where id == p:
            state = .pasted(id)
        case (.pasting(let id), .copiedOnly(let c)) where id == c:
            state = .copied(id)
        case (.pasted(let id), .edit(let e)) where id == e:
            state = .editing(id)
        case (.editing(let id), .editEnd(let e)) where id == e:
            state = .pasted(id)
        case (.pasted, .dismiss), (.copied, .dismiss):
            state = .idle
        default:
            break
        }
    }

    public func acceptsLive(for id: UUID) -> Bool {
        if case .recording(_, let r) = state { r == id } else { false }
    }

    public var activeDictation: UUID? {
        switch state {
        case .recording(_, let id), .finalizing(_, let id), .refining(let id), .pasting(let id): id
        default: nil
        }
    }
}
