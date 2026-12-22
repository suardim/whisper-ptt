import Foundation
import Testing
@testable import PTTCore

@Test func meetingResumesOnlyWhenStillRecordingAndRecent() {
    let now = Date(timeIntervalSince1970: 1_000_000)
    var m = Meeting(id: UUID(), startedAt: now.addingTimeInterval(-600), state: .recording)
    #expect(resumesMeeting(m, lastSeen: now.addingTimeInterval(-120), now: now))
    #expect(!resumesMeeting(m, lastSeen: now.addingTimeInterval(-121), now: now))
    m.state = .recorded
    #expect(!resumesMeeting(m, lastSeen: now, now: now))
}

@Test func samplesBecomeClampedLittleEndian() {
    #expect(s16Data([0, 1, -1, 2, .nan]) == Data([0, 0, 0xFF, 0x7F, 0x01, 0x80, 0xFF, 0x7F, 0, 0]))
}

@Test func levelBarsFollowTheSound() {
    #expect(levelBars(0) == "▯▯▯▯▯▯▯▯")
    #expect(levelBars(0.5) == "▮▮▮▮▮▮▮▮")
    #expect(levelBars(0.01) == "▮▮▮▯▯▯▯▯")
    #expect(rms([0.5, -0.5]) == 0.5)
    #expect(rms([]) == 0)
    #expect(levelBars(.infinity) == "▮▮▮▮▮▮▮▮")
    #expect(levelBars(.nan) == "▮▮▮▮▮▮▮▮")
    #expect(levelBars(1e30) == "▮▮▮▮▮▮▮▮")
}
