import Foundation
import PTTCore
import WhisperKit

var args = Array(CommandLine.arguments.dropFirst())
@MainActor func option(_ name: String) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    defer { args.removeSubrange(i...i + 1) }
    return args[i + 1]
}
let promptFile = option("--prompt-file")
let promptChars = option("--prompt-chars").flatMap(Int.init)
let wavs = args
guard !wavs.isEmpty else {
    print("uso: ptt-spike [--prompt-file f] [--prompt-chars N] <wav>...")
    exit(2)
}

var prompt = try promptFile.map { try String(contentsOfFile: $0, encoding: .utf8) } ?? ""
prompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
if let promptChars { prompt = promptTail(prompt, maxChars: promptChars) }

let models = FileManager.default.homeDirectoryForCurrentUser
    .appending(path: "Library/Application Support/whisper-ptt/models")
let loadStart = Date()
let kit = try await WhisperKit(WhisperKitConfig(
    model: "openai_whisper-large-v3-v20240930_turbo_632MB",
    downloadBase: models,
    verbose: false,
    logLevel: .error,
    load: true
))
FileHandle.standardError.write("carregado em \(Int(Date().timeIntervalSince(loadStart) * 1000)) ms: \(kit.modelFolder?.path ?? "?")\n".data(using: .utf8)!)

var options = DecodingOptions(detectLanguage: true)
if !prompt.isEmpty, let tokenizer = kit.tokenizer {
    options.promptTokens = tokenizer.encode(text: " " + prompt)
        .filter { $0 < tokenizer.specialTokens.specialTokenBegin }
}

_ = try await kit.transcribe(audioPath: wavs[0], decodeOptions: options)

for wav in wavs {
    let start = Date()
    let results = try await kit.transcribe(audioPath: wav, decodeOptions: options)
    let ms = Int(Date().timeIntervalSince(start) * 1000)
    let text = results.map(\.text).joined(separator: " ").trimmingCharacters(in: .whitespaces)
    let line: [String: Any] = [
        "wav": wav,
        "ms": ms,
        "lang": results.first?.language ?? "?",
        "promptChars": prompt.count,
        "promptTokens": options.promptTokens?.count ?? 0,
        "words": text.split(separator: " ").count,
        "text": text,
        "segments": results.flatMap(\.segments).map {
            String(format: "%.1f-%.1f t=%.1f lp=%.2f cr=%.2f ns=%.2f", $0.start, $0.end, $0.temperature, $0.avgLogprob, $0.compressionRatio, $0.noSpeechProb)
        },
    ]
    let data = try JSONSerialization.data(withJSONObject: line, options: [.sortedKeys, .withoutEscapingSlashes])
    print(String(decoding: data, as: UTF8.self))
}
