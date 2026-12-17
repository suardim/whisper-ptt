import AppKit
import PTTCore

enum PanelState {
    case recording(since: Date, white: String, grey: String, qwen: Bool)
    case transcribing(white: String, grey: String)
    case refining(since: Date, marked: [MarkedWord])
    case pasted(String, marked: [MarkedWord] = [])
    case note(String, autoHide: Bool = true)

    var isLoading: Bool {
        if case .note(_, false) = self { true } else { false }
    }

    var keepsScreen: Bool {
        switch self {
        case .recording, .transcribing, .refining: true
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
        case .recording, .transcribing, .refining: false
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

@MainActor
final class PanelView: NSVisualEffectView {
    private let dot = NSView()
    private let title = label(size: 11, color: .secondaryLabelColor)
    private let trailing = label(size: 11, color: .secondaryLabelColor)
    private let body = NSTextView()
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
        let header = NSStackView(views: [dot, title, spacer, trailing])
        header.spacing = 8
        header.alignment = .centerY
        let stack = NSStackView(views: [header, scroll])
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
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func render(_ s: PanelState, now: Date = Date()) -> NSSize {
        var text = ("", "")
        var marked: [MarkedWord] = []
        var color = NSColor.systemGray
        var right = ""
        switch s {
        case .recording(let since, let w, let g, let qwen):
            let t = Int(now.timeIntervalSince(since))
            title.stringValue = String(format: "A gravar · %d:%02d", t / 60, t % 60)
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
        case .pasted(let t, let m):
            title.stringValue = "Colado"
            color = .systemGreen
            right = "some em 5 s"
            text = (t, "")
            marked = m
        case .note(let t, _):
            title.stringValue = t
        }
        dot.layer?.backgroundColor = color.cgColor
        trailing.stringValue = right
        trailing.isHidden = right.isEmpty
        spacer.isHidden = right.isEmpty
        let hasBody = !(text.0.isEmpty && text.1.isEmpty) || !marked.isEmpty
        scroll.isHidden = !hasBody
        let width: CGFloat
        if case .note = s { width = 0 } else { width = panelMaxWidth }
        if hasBody { layoutBody(text, marked: marked, width: panelMaxWidth - 2 * inset) }
        let fit = fittingSize
        return NSSize(width: width == 0 ? min(panelMaxWidth, max(fit.width, 140)) : width, height: fit.height)
    }

    private func layoutBody(_ t: (String, String), marked: [MarkedWord], width: CGFloat) {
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
