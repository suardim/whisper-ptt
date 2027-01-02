import AppKit
import PTTCore

enum Notice {
    case learned(from: String, to: String)
    case text(String)
}
enum PanelState {
    case recording(since: Date, white: String, grey: String, qwen: Bool, locked: Bool)
    case transcribing(white: String, grey: String)
    case refining(since: Date, marked: [MarkedWord])
    case pasted(String, marked: [MarkedWord] = [], notice: Notice? = nil, canReplace: Bool = false)
    case editing(String, NSRange)
    case note(String, autoHide: Bool = true)
    case meeting(since: Date, right: String, problem: String?)

    var isLoading: Bool {
        if case .note(_, false) = self { true } else { false }
    }

    var keepsScreen: Bool {
        switch self {
        case .recording, .transcribing, .refining, .meeting: true
        default: false
        }
    }
    var animates: Bool {
        switch self {
        case .recording, .refining: true
        default: false
        }
    }

    var autoHides: Bool {
        switch self {
        case .recording, .transcribing, .refining, .editing, .meeting: false
        case .pasted: true
        case .note(_, let auto): auto
        }
    }
}

let panelMaxWidth: CGFloat = 520
private let inset: CGFloat = 12
private let maxLines: CGFloat = 6
@MainActor private let bodyFont = NSFont.systemFont(ofSize: 13)
private let lineSpacing: CGFloat = 2.5

private final class FirstClickButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var intrinsicContentSize: NSSize {
        let s = super.intrinsicContentSize
        return NSSize(width: s.width + 14, height: s.height + 6)
    }
}
private final class WordTextView: NSTextView {
    var onClick: ((Int, Int) -> Void)?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        if isEditable { return super.mouseDown(with: event) }
        guard let onClick, let lm = layoutManager, let tc = textContainer else { return }
        let index = { (e: NSEvent) in lm.characterIndex(for: self.convert(e.locationInWindow, from: nil), in: tc, fractionOfDistanceBetweenInsertionPoints: nil) }
        let start = index(event)
        onClick(start, window?.nextEvent(matching: .leftMouseUp).map(index) ?? start)
    }
}
@MainActor
final class PanelView: NSVisualEffectView, NSTextViewDelegate {
    var onWord: (String, NSRange) -> Void = { _, _ in }
    var onCommit: (String, String, String) -> Void = { _, _, _ in }
    var onCancel: () -> Void = {}
    var onUndo: () -> Void = {}
    var onLock: () -> Void = {}
    var onStop: () -> Void = {}
    var onReplace: () -> Void = {}
    private var editRange: NSRange?
    private var editOriginal = ""
    private let editAttrs: [NSAttributedString.Key: Any] = [.backgroundColor: NSColor.controlAccentColor, .foregroundColor: NSColor.white]
    private let noticeLabel = label(size: 12, color: .secondaryLabelColor)
    private let undoButton = FirstClickButton(title: "Desfazer", target: nil, action: nil)
    private let replaceButton = FirstClickButton(title: "Substituir no texto", target: nil, action: nil)
    private let noticeRow = NSStackView()
    private let lockButton = FirstClickButton(title: "🔒", target: nil, action: nil)
    private let stopButton = FirstClickButton(title: "Acabar", target: nil, action: nil)
    private let dot = NSView()
    private let title = label(size: 11, color: .secondaryLabelColor)
    private let trailing = label(size: 11, color: .secondaryLabelColor)
    private let body = WordTextView()
    private let scroll = NSScrollView()
    private let spacer = NSView()
    private var scrollHeight: NSLayoutConstraint!

    override init(frame: NSRect) {
        super.init(frame: frame)
        material = .hudWindow
        blendingMode = .behindWindow
        state = .active
        appearance = NSAppearance(named: .darkAqua)
        wantsLayer = true
        layer?.cornerRadius = 14
        layer?.masksToBounds = true
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.white.withAlphaComponent(0.12).cgColor

        dot.wantsLayer = true
        dot.layer?.cornerRadius = 4
        dot.widthAnchor.constraint(equalToConstant: 8).isActive = true
        dot.heightAnchor.constraint(equalToConstant: 8).isActive = true

        body.drawsBackground = false
        body.isEditable = false
        body.isSelectable = false
        body.textContainerInset = .zero
        body.textContainer?.lineFragmentPadding = 0
        body.textContainer?.widthTracksTextView = false
        body.delegate = self
        scroll.documentView = body
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = false
        scroll.borderType = .noBorder
        scrollHeight = scroll.heightAnchor.constraint(equalToConstant: 0)
        scrollHeight.isActive = true

        trailing.lineBreakMode = .byClipping
        trailing.setContentCompressionResistancePriority(.required, for: .horizontal)
        trailing.setContentHuggingPriority(.required, for: .horizontal)
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let header = NSStackView(views: [dot, title, spacer, trailing, lockButton, stopButton])
        header.spacing = 8
        header.alignment = .centerY
        for (button, action) in [(undoButton, #selector(undoTapped)), (replaceButton, #selector(replaceTapped)),
                                 (lockButton, #selector(lockTapped)), (stopButton, #selector(stopTapped))] {
            button.isBordered = false
            button.wantsLayer = true
            button.layer?.cornerRadius = 5
            button.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.12).cgColor
            button.attributedTitle = NSAttributedString(string: button.title, attributes: [
                .font: NSFont.systemFont(ofSize: 11, weight: .medium), .foregroundColor: NSColor.labelColor])
            button.target = self
            button.action = action
            button.isHidden = button !== undoButton
        }
        noticeLabel.textColor = .labelColor
        noticeLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let noticeSpacer = NSView()
        noticeSpacer.setContentHuggingPriority(.init(1), for: .horizontal)
        noticeRow.setViews([noticeLabel, noticeSpacer, undoButton, replaceButton], in: .leading)
        noticeRow.spacing = 8
        noticeRow.alignment = .centerY
        let stack = NSStackView(views: [header, scroll, noticeRow])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -inset),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
            header.trailingAnchor.constraint(equalTo: stack.trailingAnchor),
            scroll.trailingAnchor.constraint(equalTo: stack.trailingAnchor),
            noticeRow.trailingAnchor.constraint(equalTo: stack.trailingAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func render(_ s: PanelState, now: Date = Date()) -> NSSize {
        var text = ("", "")
        var marked: [MarkedWord] = []
        var color = NSColor.systemGray
        var right = ""
        var notice: Notice?
        var edit: NSRange?
        body.isEditable = false
        body.isSelectable = false
        body.onClick = nil
        var canLock = false
        var canStop = false
        var canReplace = false
        editRange = nil
        switch s {
        case .recording(let since, let w, let g, let qwen, let locked):
            let t = Int(now.timeIntervalSince(since))
            title.stringValue = String(format: "%@ · %d:%02d", locked ? "Bloqueado" : "A gravar", t / 60, t % 60)
            canLock = !locked
            canStop = locked
            color = .systemRed
            right = qwen ? "Whisper + Qwen" : "Whisper"
            text = (w, g)
        case .transcribing(let w, let g):
            title.stringValue = "A transcrever…"
            text = (w, g)
        case .refining(let since, let m):
            title.stringValue = "Qwen a rever…"
            color = .systemOrange
            right = String(format: "%.1f s", now.timeIntervalSince(since)).replacingOccurrences(of: ".", with: ",")
            marked = m
        case .pasted(let t, let m, let n, let r):
            canReplace = r
            title.stringValue = "Colado"
            color = .systemGreen
            right = "clica ou arrasta para corrigir · some em 5 s"
            text = (t, "")
            marked = m
            notice = n
            body.onClick = { [unowned self] a, b in
                let s = body.string
                let r1 = wordRange(in: s, at: min(a, b)), r2 = wordRange(in: s, at: max(a, b)) ?? wordRange(in: s, at: max(a, b) - 1)
                guard let first = r1 ?? r2, let last = r2 ?? r1 else { return }
                onWord(s, NSUnionRange(first, last))
            }
        case .editing(let t, let r):
            title.stringValue = "A corrigir"
            color = .controlAccentColor
            right = "↵ guardar · esc sair"
            text = (t, "")
            edit = r
        case .note(let t, _):
            title.stringValue = t
        case .meeting(let since, let r, let problem):
            let t = Int(now.timeIntervalSince(since))
            title.stringValue = String(format: "Reunião · %d:%02d", t / 60, t % 60)
            color = problem == nil ? .systemRed : .systemOrange
            right = problem ?? r
            canStop = true
        }
        dot.layer?.backgroundColor = color.cgColor
        trailing.stringValue = right
        lockButton.isHidden = !canLock
        stopButton.isHidden = !canStop
        switch notice {
        case .learned(let from, let to)?:
            noticeLabel.stringValue = "✓ Aprendi: \(from) → \(to)"
            undoButton.isHidden = false
        case .text(let t)?:
            noticeLabel.stringValue = t
            undoButton.isHidden = true
        case nil:
            noticeLabel.stringValue = ""
            undoButton.isHidden = true
        }
        replaceButton.isHidden = !canReplace
        noticeRow.isHidden = notice == nil && !canReplace
        trailing.isHidden = right.isEmpty
        spacer.isHidden = right.isEmpty
        let hasBody = !(text.0.isEmpty && text.1.isEmpty) || !marked.isEmpty
        scroll.isHidden = !hasBody
        let width: CGFloat
        if case .note = s { width = 0 } else { width = panelMaxWidth }
        if hasBody { layoutBody(text, marked: marked, width: panelMaxWidth - 2 * inset, edit: edit) }
        let fit = fittingSize
        return NSSize(width: width == 0 ? min(panelMaxWidth, max(fit.width, 140)) : width, height: fit.height)
    }

    private func layoutBody(_ t: (String, String), marked: [MarkedWord], width: CGFloat, edit: NSRange?) {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = lineSpacing
        let attrs: [NSAttributedString.Key: Any] = [.font: bodyFont, .paragraphStyle: style]
        let plain = attrs.merging([.foregroundColor: NSColor.labelColor]) { $1 }
        let changed = plain.merging([.backgroundColor: NSColor.systemOrange.withAlphaComponent(0.22)]) { $1 }
        let out = NSMutableAttributedString(string: marked.isEmpty ? t.0 : "", attributes: plain)
        for (i, m) in marked.enumerated() {
            if i > 0 { out.append(NSAttributedString(string: " ", attributes: plain)) }
            out.append(NSAttributedString(string: m.word, attributes: m.changed ? changed : plain))
        }
        if !t.1.isEmpty {
            out.append(NSAttributedString(string: (t.0.isEmpty ? "" : " ") + t.1,
                                          attributes: attrs.merging([.foregroundColor: NSColor.labelColor.withAlphaComponent(0.7)]) { $1 }))
        }
        if let edit { out.addAttributes(editAttrs, range: edit) }
        body.textStorage?.setAttributedString(out)
        body.textContainer?.size = NSSize(width: width, height: .greatestFiniteMagnitude)
        body.frame.size.width = width
        guard let lm = body.layoutManager, let tc = body.textContainer else { return }
        lm.ensureLayout(for: tc)
        let used = lm.usedRect(for: tc).height
        let cap = maxLines * (lm.defaultLineHeight(for: bodyFont) + lineSpacing)
        body.frame.size.height = used
        scrollHeight.constant = min(used, cap.rounded(.up))
        body.scrollToEndOfDocument(nil)
        guard let edit else { return }
        editRange = edit
        editOriginal = (out.string as NSString).substring(with: edit)
        body.isEditable = true
        body.isSelectable = true
        body.typingAttributes = attrs.merging(editAttrs) { $1 }
        body.setSelectedRange(edit)
        body.scrollRangeToVisible(edit)
    }
    func focusBody() { window?.makeFirstResponder(body) }
    @objc private func undoTapped() { onUndo() }
    @objc private func lockTapped() { onLock() }
    @objc private func stopTapped() { onStop() }
    @objc private func replaceTapped() { onReplace() }
    func textView(_ textView: NSTextView, shouldChangeTextIn range: NSRange, replacementString: String?) -> Bool {
        let typed = replacementString ?? ""
        guard let e = editRange, range.location >= e.location, NSMaxRange(range) <= NSMaxRange(e),
              !typed.contains(where: \.isNewline) else { return false }
        editRange = NSRange(location: e.location, length: e.length - range.length + typed.utf16.count)
        return true
    }
    func textDidChange(_ notification: Notification) {
        if let e = editRange { body.textStorage?.addAttributes(editAttrs, range: e) }
    }
    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard let e = editRange else { return false }
        if selector == #selector(NSResponder.insertNewline(_:)) {
            onCommit(editOriginal, (body.string as NSString).substring(with: e), body.string)
        } else if selector == #selector(NSResponder.cancelOperation(_:)) {
            onCancel()
        } else {
            return false
        }
        return true
    }
}

@MainActor
private func label(size: CGFloat, color: NSColor) -> NSTextField {
    let f = NSTextField(labelWithString: "")
    f.font = .systemFont(ofSize: size)
    f.textColor = color
    f.lineBreakMode = .byTruncatingTail
    return f
}
