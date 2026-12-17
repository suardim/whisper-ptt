import AVFoundation
import AppKit

enum Permission: String, CaseIterable {
    case input = "Monitorização de entrada"
    case accessibility = "Acessibilidade"
    case microphone = "Microfone"

    var granted: Bool {
        switch self {
        case .input: CGPreflightListenEventAccess()
        case .accessibility: AXIsProcessTrusted()
        case .microphone: AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        }
    }

    func request() {
        switch self {
        case .input: _ = CGRequestListenEventAccess()
        case .accessibility: _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        case .microphone: AVCaptureDevice.requestAccess(for: .audio) { _ in }
        }
    }

    func openSettings() {
        let pane = switch self {
        case .input: "Privacy_ListenEvent"
        case .accessibility: "Privacy_Accessibility"
        case .microphone: "Privacy_Microphone"
        }
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
    }

    static var missing: [Permission] { allCases.filter { !$0.granted } }
}
