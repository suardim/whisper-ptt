import AppKit

@MainActor
final class StatusMenu: NSObject {
    var onRetry: () -> Void = {}
    var onMeeting: () -> Void = {}
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let statusLine = NSMenuItem(title: "A preparar o modelo…", action: nil, keyEquivalent: "")
    private let lastLine = NSMenuItem(title: "Último: (nada ainda)", action: #selector(copyLast), keyEquivalent: "")
    private var lastText = ""
    private let autoTypeItem = NSMenuItem(title: "Auto-Type", action: #selector(toggleAutoType), keyEquivalent: "")
    private let retryItem = NSMenuItem(title: "Tentar guardar o ditado de novo", action: #selector(retry), keyEquivalent: "")
    private let meetingItem = NSMenuItem(title: "Gravar reunião", action: #selector(meeting), keyEquivalent: "")
    private var permissionItems: [NSMenuItem] = []
    private let menu = NSMenu()
    private let store: Store

    static var autoType: Bool { UserDefaults.standard.object(forKey: "autoType") as? Bool ?? true }

    init(store: Store) {
        self.store = store
        super.init()
        item.autosaveName = "whisper-ptt"
        let image = NSImage(systemSymbolName: "mic.fill", accessibilityDescription: "whisper-ptt")?
            .withSymbolConfiguration(.init(pointSize: 13, weight: .regular))
        image?.isTemplate = true
        item.button?.image = image
        menu.autoenablesItems = false
        statusLine.isEnabled = false
        lastLine.isEnabled = false
        retryItem.isHidden = true
        autoTypeItem.state = Self.autoType ? .on : .off
        menu.items = [
            statusLine, lastLine, retryItem, .separator(),
            meetingItem, .separator(),
            autoTypeItem, .separator(),
            action("Abrir dicionário…", #selector(openVocabulary)),
            action("Abrir histórico…", #selector(openHistory)),
            action("Abrir pasta de dados…", #selector(openFolder)),
            .separator(),
            action("Sair", #selector(quit)),
        ]
        for i in menu.items { if i.action != nil { i.target = self } }
        item.menu = menu
    }

    func setStatus(_ s: String) { statusLine.title = s }

    func setLast(_ text: String) {
        lastText = text
        lastLine.isEnabled = true
        lastLine.title = "Último: " + (text.count > 60 ? text.prefix(60) + "…" : text)
    }

    @objc private func copyLast() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(lastText, forType: .string)
    }

    func setMeeting(_ recording: Bool) { meetingItem.title = recording ? "Acabar reunião" : "Gravar reunião" }

    func setRetry(_ visible: Bool) { retryItem.isHidden = !visible }

    func setMissing(_ missing: [Permission]) {
        for i in permissionItems { menu.removeItem(i) }
        permissionItems = missing.enumerated().map { n, p in
            let i = action("Falta permissão: \(p.rawValue) — abrir Ajustes", #selector(openPermission(_:)))
            i.target = self
            i.tag = Permission.allCases.firstIndex(of: p)!
            menu.insertItem(i, at: 1 + n)
            return i
        }
    }

    private func action(_ title: String, _ sel: Selector) -> NSMenuItem {
        NSMenuItem(title: title, action: sel, keyEquivalent: "")
    }

    @objc private func openPermission(_ sender: NSMenuItem) { Permission.allCases[sender.tag].openSettings() }

    @objc private func toggleAutoType() {
        UserDefaults.standard.set(!Self.autoType, forKey: "autoType")
        autoTypeItem.state = Self.autoType ? .on : .off
    }

    @objc private func meeting() { onMeeting() }

    @objc private func retry() { onRetry() }

    @objc private func openVocabulary() { openText(store.vocabularyURL) }

    @objc private func openHistory() { openText(store.historyURL) }

    @objc private func openFolder() { NSWorkspace.shared.open(store.dir) }

    @objc private func quit() { NSApp.terminate(nil) }

    private func openText(_ url: URL) {
        guard FileManager.default.fileExists(atPath: url.path) else { return openFolder() }
        NSWorkspace.shared.open([url], withApplicationAt: URL(fileURLWithPath: "/System/Applications/TextEdit.app"),
                                configuration: NSWorkspace.OpenConfiguration())
    }
}
