import AppKit
import PTTCore

private final class FloatingPanel: NSPanel {
    var allowsKey = false
    override var canBecomeKey: Bool { allowsKey }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class Panel {
    var onExpire: () -> Void = {}
    var onWord: (String, NSRange) -> Void = { _, _ in }
    var onCommit: (String, String, String) -> Void = { _, _, _ in }
    var onCancel: () -> Void = {}
    var onUndo: () -> Void = {}
    var onLock: () -> Void = {}
    var onStop: () -> Void = {}
    var onReplace: () -> Void = {}
    private(set) var state: PanelState?
    private let window: FloatingPanel
    private let view = PanelView(frame: .zero)
    private var hold = PanelHold(from: Date())
    private var timer: Timer?
    private var screen: NSScreen?
    private let onTop: Bool

    init(onTop: Bool = false) {
        self.onTop = onTop
        window = FloatingPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        window.isFloatingPanel = true
        window.becomesKeyOnlyIfNeeded = true
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.hidesOnDeactivate = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.contentView = view
        view.onWord = { [unowned self] in onWord($0, $1) }
        view.onCommit = { [unowned self] in onCommit($0, $1, $2) }
        view.onCancel = { [unowned self] in onCancel() }
        view.onUndo = { [unowned self] in onUndo() }
        view.onLock = { [unowned self] in onLock() }
        view.onStop = { [unowned self] in onStop() }
        view.onReplace = { [unowned self] in onReplace() }
        NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main) { [unowned self] _ in
            MainActor.assumeIsolated { if case .editing = state { onCancel() } }
        }
    }
    func contains(_ point: NSPoint) -> Bool { state != nil && window.frame.contains(point) }
    func beginEdit(_ text: String, _ range: NSRange) {
        show(.editing(text, range))
        window.allowsKey = true
        window.makeKey()
        view.focusBody()
    }
    func endEdit() {
        window.allowsKey = false
        window.orderOut(nil)
        window.orderFrontRegardless()
    }

    func show(_ s: PanelState) {
        let wasHidden = state == nil
        let sameSession = state?.keepsScreen == true && s.keepsScreen
        state = s
        if !sameSession {
            let mouse = NSEvent.mouseLocation
            screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        }
        hold = PanelHold(from: Date())
        draw()
        if wasHidden { fade(in: true) }
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { _ in
            MainActor.assumeIsolated { self.tick() }
        }
    }

    func redraw(_ s: PanelState) {
        guard state != nil else { return }
        state = s
        draw()
    }

    func hide() {
        guard state != nil else { return }
        state = nil
        timer?.invalidate()
        fade(in: false)
    }

    private func tick() {
        guard let s = state else { return }
        if s.animates { draw() }
        guard s.autoHides, hold.expired(now: Date(), hovering: window.frame.contains(NSEvent.mouseLocation)) else { return }
        hide()
        onExpire()
    }

    private func draw() {
        guard let s = state else { return }
        let size = view.render(s)
        let area = screen?.visibleFrame ?? .zero
        window.setFrame(NSRect(x: area.midX - size.width / 2, y: onTop ? area.maxY - size.height - 12 : area.minY + 12, width: size.width, height: size.height), display: true)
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
