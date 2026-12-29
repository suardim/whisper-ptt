import AppKit
import PTTCore

@MainActor
final class SpotifyDuck {
    static let shared = SpotifyDuck()
    private nonisolated static let savedKey = "spotifyVolume"
    private let queue = DispatchQueue(label: "spotify-duck")
    private var pending: DispatchWorkItem?

    func duck() {
        let work = DispatchWorkItem { @Sendable in Self.lower() }
        pending = work
        queue.asyncAfter(deadline: .now() + minHoldSeconds, execute: work)
    }

    func restore() {
        pending?.cancel()
        pending = nil
        queue.async { Self.raise() }
    }

    func settle() {
        let last = DispatchWorkItem { @Sendable in }
        queue.async(execute: last)
        _ = last.wait(timeout: .now() + 2)
    }

    private nonisolated static func lower() {
        guard UserDefaults.standard.object(forKey: savedKey) == nil,
              let out = tell("""
              set v to sound volume
              if player state is not playing or v ≤ 10 then return ""
              set sound volume to 10
              return v
              """), let volume = Int(out) else { return }
        UserDefaults.standard.set(volume, forKey: savedKey)
    }

    private nonisolated static func raise() {
        guard let volume = UserDefaults.standard.object(forKey: savedKey) as? Int,
              tell("""
              set sound volume to \(volume)
              delay 0.2
              if sound volume is \(volume - 1) then set sound volume to \(volume + 1)
              delay 0.1
              return sound volume
              """) != nil else { return }
        UserDefaults.standard.removeObject(forKey: savedKey)
    }

    private nonisolated static func tell(_ body: String) -> String? {
        guard !NSRunningApplication.runningApplications(withBundleIdentifier: "com.spotify.client").isEmpty else { return nil }
        let p = Process()
        let out = Pipe(), err = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", "with timeout of 2 seconds\ntell application id \"com.spotify.client\"\n\(body)\nend tell\nend timeout"]
        p.standardOutput = out
        p.standardError = err
        do { try p.run() } catch {
            NSLog("Spotify: %@", "\(error)")
            return nil
        }
        p.waitUntilExit()
        let text = { (pipe: Pipe) in
            String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard p.terminationStatus == 0 else {
            NSLog("Spotify: %@", text(err))
            return nil
        }
        return text(out)
    }
}
