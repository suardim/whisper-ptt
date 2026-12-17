import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "capturas")
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
_ = NSApplication.shared

let long = "Hoje fechámos a revisão do orçamento da obra, ajustámos os prazos de entrega do material e combinámos que o eletricista passa cá na terça. " +
    "Também ficou decidido que a visita ao armazém fica para a semana seguinte, depois de confirmarmos as quantidades com o fornecedor e de acertarmos o transporte para o local. " +
    "Por fim, o Rui fica de enviar a lista final de materiais até sexta e de avisar se algum preço mudar antes da encomenda."

let states: [(String, PanelState, Bool)] = [
    ("1-a-gravar", .recording(since: Date().addingTimeInterval(-7), white: "Preciso de marcar uma reunião com o fornecedor para", grey: "quinta de manhã se der"), false),
    ("2-a-gravar-6-linhas-scroll", .recording(since: Date().addingTimeInterval(-34), white: long, grey: "e depois vemos o resto"), false),
    ("3-a-transcrever", .transcribing(white: "Preciso de marcar uma reunião com o fornecedor", grey: "para quinta de manhã."), false),
    ("4-colado", .pasted("Preciso de marcar uma reunião com o fornecedor para quinta de manhã."), true),
    ("5-copiado", .note("Copiado"), false),
    ("6-nao-colei", .note("Não colei: copiaste outra coisa"), false),
    ("7-sem-fala", .note("Sem fala"), false),
    ("8-ditado-guardado", .note("Ditado guardado"), false),
    ("9-nao-consegui-guardar", .note("Não consegui guardar o ditado"), false),
    ("10-a-preparar-modelo", .note("A preparar o modelo…", autoHide: false), false),
    ("11-permissoes", .note("Falta permissão: Acessibilidade — abre os Ajustes pelo menu"), true),
]

try MainActor.assumeIsolated {
    for (name, state, light) in states {
        let canvas = NSView(frame: NSRect(x: 0, y: 0, width: 1280, height: 720))
        canvas.wantsLayer = true
        let bg = CAGradientLayer()
        bg.frame = canvas.bounds
        bg.colors = (light ? [NSColor(srgbRed: 0.91, green: 0.93, blue: 0.95, alpha: 1), NSColor(srgbRed: 0.81, green: 0.84, blue: 0.89, alpha: 1)]
                           : [NSColor(srgbRed: 0.11, green: 0.11, blue: 0.13, alpha: 1), NSColor(srgbRed: 0.04, green: 0.04, blue: 0.055, alpha: 1)]).map(\.cgColor)
        bg.startPoint = CGPoint(x: 0, y: 1)
        bg.endPoint = CGPoint(x: 1, y: 0)
        canvas.layer?.addSublayer(bg)
        let view = PanelView(frame: .zero)
        let size = view.render(state)
        view.frame = NSRect(x: (1280 - size.width) / 2, y: 76, width: size.width, height: size.height)
        canvas.addSubview(view)
        view.layoutSubtreeIfNeeded()
        guard let rep = canvas.bitmapImageRepForCachingDisplay(in: canvas.bounds) else { continue }
        canvas.cacheDisplay(in: canvas.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent("\(name).png"))
    }
}
