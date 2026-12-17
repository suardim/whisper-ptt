import Foundation

enum Ollama {
    static let model = "qwen3.5:2b"
    static let prompt = """
        És um corretor de texto ditado. Recebes uma transcrição de voz e devolves o MESMO texto, limpo.
        Regras:
        - Mantém a língua original. Nunca traduzas.
        - Mantém o sentido e as palavras. Não resumas, não acrescentes, não respondas ao conteúdo.
        - Corrige pontuação e maiúsculas.
        - Remove só hesitações e repetições sem sentido ("hã", "é...", palavras repetidas).
        Devolve apenas o texto corrigido, sem comentários.
        """

    static func refine(_ raw: String, timeout: TimeInterval) async -> String? {
        let body: [String: Any] = [
            "model": model, "stream": false, "think": false, "keep_alive": -1,
            "options": ["temperature": 0],
            "messages": [["role": "system", "content": prompt], ["role": "user", "content": raw]],
        ]
        var request = URLRequest(url: URL(string: "http://localhost:11434/api/chat")!, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        guard let (data, _) = try? await URLSession.shared.data(for: request),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let content = (json["message"] as? [String: Any])?["content"] as? String else { return nil }
        return content.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
