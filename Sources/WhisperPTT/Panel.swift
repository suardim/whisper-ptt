import AppKit
import PTTCore

private final class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class Panel {
    var onExpire: () -> Void = {}
    private(set) var state: PanelState?
    private let window: NSPanel
    private let view = PanelView(frame: .zero)
    private var hold = PanelHold(from: Date())
    private var timer: Timer?

    init() {
        window = FloatingPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        window.isFloatingPanel = true
        window.becomesKeyOnlyIfNeeded = true
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.hidesOnDeactivate = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.ignoresMouseEvents = true
        window.contentView = view
    }

    func show(_ s: PanelState) {
        let wasHidden = state == nil
        state = s
        hold = PanelHold(from: Date())
        draw()
        if wasHidden { fade(in: true) }
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { _ in
            MainActor.assumeIsolated { self.tick() }
        }
    }

    func hide() {
        guard state != nil else { return }
        state = nil
        timer?.invalidate()
        fade(in: false)
    }

    private func tick() {
        guard let s = state else { return }
        if case .recording = s { draw() }
        guard s.autoHides, hold.expired(now: Date(), hovering: window.frame.contains(NSEvent.mouseLocation)) else { return }
        hide()
        onExpire()
    }

    private func draw() {
        guard let s = state else { return }
        let size = view.render(s)
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        let area = screen?.visibleFrame ?? .zero
        window.setFrame(NSRect(x: area.midX - size.width / 2, y: area.minY + 12, width: size.width, height: size.height), display: true)
    }

    private func fade(in showing: Bool) {
        let animated = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if showing {
            window.alphaValue = animated ? 0 : 1
            window.orderFrontRegardless()
            if animated { NSAnimationContext.runAnimationGroup { $0.duration = 0.12; window.animator().alphaValue = 1 } }
        } else if animated {
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.12; window.animator().alphaValue = 0 }) {
                MainActor.assumeIsolated { if self.state == nil { self.window.orderOut(nil) } }
            }
        } else {
            window.orderOut(nil)
        }
    }
}
