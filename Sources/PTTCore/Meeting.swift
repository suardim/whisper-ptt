import Foundation

public struct Meeting: Codable, Equatable, Sendable {
    public enum State: String, Codable, Sendable { case recording, recorded }
    public let id: UUID
    public let startedAt: Date
    public var state: State
    public var interrupted: Bool?

    public init(id: UUID, startedAt: Date, state: State) {
        self.id = id
        self.startedAt = startedAt
        self.state = state
    }
}

public let meetingBacklogSamples = 600 * sampleRate
public let meetingResumeSeconds = 130.0

public func resumesMeeting(_ meeting: Meeting, lastSeen: Date, now: Date) -> Bool {
    meeting.state == .recording && now.timeIntervalSince(lastSeen) <= meetingResumeSeconds
}

public func s16Data(_ samples: [Float]) -> Data {
    samples.map { Int16(max(-1, min(1, $0.isFinite ? $0 : 0)) * 32767).littleEndian }.withUnsafeBytes { Data($0) }
}

public func rms(_ samples: [Float]) -> Float {
    samples.isEmpty ? 0 : (samples.reduce(0) { $0 + $1 * $1 } / Float(samples.count)).squareRoot()
}

public func levelBars(_ rms: Float, count: Int = 8) -> String {
    let db = 20 * log10(rms.isFinite ? min(max(rms, 1e-6), 1) : 1)
    let on = max(0, min(count, Int(((db + 60) / 50 * Float(count)).rounded())))
    return String(repeating: "▮", count: on) + String(repeating: "▯", count: count - on)
}
