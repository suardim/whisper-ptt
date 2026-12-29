import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    var controller: Controller?

    func applicationDidFinishLaunching(_ notification: Notification) {
        SpotifyDuck.shared.restore()
        controller = Controller(script: Bundle.main.path(forResource: "transcribe", ofType: "py"))
        controller?.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        controller?.stop()
        SpotifyDuck.shared.settle()
    }
}

signal(SIGPIPE, SIG_IGN)
if let id = Bundle.main.bundleIdentifier,
   NSRunningApplication.runningApplications(withBundleIdentifier: id).contains(where: { $0.processIdentifier != getpid() }) {
    exit(0)
}
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
