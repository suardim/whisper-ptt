import AVFoundation
import Foundation

let out = URL(fileURLWithPath: "/tmp/ptt-spike/mic-status.txt")
let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"

func record(_ status: AVAuthorizationStatus, _ how: String) {
    let names: [AVAuthorizationStatus: String] = [.notDetermined: "notDetermined", .restricted: "restricted", .denied: "denied", .authorized: "authorized"]
    let line = "\(Date()) build=\(version) \(how) \(names[status] ?? "?")\n"
    if let h = try? FileHandle(forWritingTo: out) {
        h.seekToEndOfFile()
        h.write(line.data(using: .utf8)!)
    } else {
        try? line.write(to: out, atomically: true, encoding: .utf8)
    }
}

let status = AVCaptureDevice.authorizationStatus(for: .audio)
record(status, "inicial")
if status == .notDetermined {
    AVCaptureDevice.requestAccess(for: .audio) { _ in
        record(AVCaptureDevice.authorizationStatus(for: .audio), "pedido")
        exit(0)
    }
    dispatchMain()
}
