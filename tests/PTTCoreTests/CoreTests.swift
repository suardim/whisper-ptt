import Foundation
import Testing
@testable import PTTCore

@Test func collapseRepetitionsMatchesPython() {
    #expect(collapseRepetitions("da da da da da da da") == "")
    #expect(collapseRepetitions(String(repeating: "de ", count: 50)) == "")
    #expect(collapseRepetitions("de de de de de de de Eu estou vendo os dados") == "Eu estou vendo os dados")
    #expect(collapseRepetitions("Ok? Ok? Ok? Ok? Ok?") == "")
    #expect(collapseRepetitions("no no no") == "no no no")
    let s = "vamos verificar o relatório diário de quilômetros"
    #expect(collapseRepetitions(s) == s)
}

@Test func cleanMatchesPython() {
    #expect(clean("da da da da da da", isLast: true) == "")
    #expect(clean("  preciso de um plano  ", isLast: true) == "preciso de um plano")
    #expect(clean("Thanks for watching.", isLast: true) == "")
    #expect(clean("Mandei o relatório. Thanks for watching.", isLast: true) == "Mandei o relatório.")
}

@Test func cleanOnlyCutsWholeHallucinationWords() {
    #expect(clean("Vou fazer isso.", isLast: true) == "Vou fazer isso.")
    #expect(clean("Mandei para o Bayou.", isLast: true) == "Mandei para o Bayou.")
    #expect(clean("I agree with you. Thanks for watching.", isLast: true) == "I agree with you.")
}

@Test func cleanKeepsHallucinationsWhenNotLast() {
    #expect(clean("Teste. Thanks for watching.", isLast: false) == "Teste. Thanks for watching.")
}

@Test func vocabularyParsesTermsAndRules() {
    let v = Vocabulary(parsing: "# comentário\nVercel\n\nversel => Vercel\nClaude Code\n")
    #expect(v.terms == ["Vercel", "Claude Code"])
    #expect(v.rules == [Rule(word: "versel", replacement: "Vercel")])
}

@Test func applyReplacesWholeWordsCaseInsensitively() {
    let v = Vocabulary(parsing: "versel => Vercel\ncloud code => Claude Code\ncode => Kode")
    #expect(v.apply("deploy no Versel e no versel.") == "deploy no Vercel e no Vercel.")
    #expect(v.apply("abre o cloud code agora") == "abre o Claude Code agora")
    #expect(v.apply("verselado fica") == "verselado fica")
    #expect(v.apply("sem regras aqui") == "sem regras aqui")
}

@Test func laterRuleWins() {
    let v = Vocabulary(parsing: "versel => Versal\n# -- Aprendido --\nversel => Vercel")
    #expect(v.apply("o versel") == "o Vercel")
}

@Test func promptTextKeepsTermsAndCutsHistoryFromFront() {
    let v = Vocabulary(parsing: "versel => Vercel\nSupabase\nOrca")
    #expect(v.promptText(history: ["deploy no versel"], budgetChars: 500) == "deploy no Vercel, Supabase, Orca")
    #expect(v.promptText(history: ["deploy no versel"], budgetChars: 20) == "Supabase, Orca")
    #expect(v.promptText(history: [], budgetChars: 500) == "Supabase, Orca")
}

@Test func recentHistorySkipsGarbageAndDuplicates() {
    let garbage = String(repeating: "de ", count: 200)
    let lines = [
        "[2026-05-21 16:00:00] vamos analisar o relatório de vendas",
        "[2026-05-21 16:01:00] \(garbage)",
        "[2026-05-21 16:03:00] precisamos exportar a dashboard",
        "[2026-05-21 16:04:00] precisamos exportar a dashboard",
        "linha sem data",
        "[2026-05-21 16:05:00] ok",
    ]
    #expect(recentHistory(lines) == ["vamos analisar o relatório de vendas", "precisamos exportar a dashboard"])
}

@Test func stablePrefixCountsCommonLeadingWords() {
    #expect(stablePrefix("vamos ver o", "vamos ver o relatório") == 3)
    #expect(stablePrefix("vamos ver o relatório", "vamos ver") == 2)
    #expect(stablePrefix("", "olá") == 0)
}

private func seg(_ t: String, _ s: Double) -> Segment { Segment(text: t, end: Int(s * Double(sampleRate))) }

@Test func closedSegmentsNeedsTwoAgreeingPassesAndNeverTheLast() {
    let prev = [seg("Primeira frase.", 4.0), seg("Segunda", 6.0)]
    let cur = [seg("Primeira frase.", 4.2), seg("Segunda frase.", 7.0), seg("Terceira", 9.0)]
    let r = closedSegments(prev: prev, cur: cur, sentEnd: 10 * sampleRate)
    #expect(r.closed == [seg("Primeira frase.", 4.2)])
    #expect(r.prev == [seg("Segunda frase.", 7.0), seg("Terceira", 9.0)])
    #expect(closedSegments(prev: [seg("Só", 2.0)], cur: [seg("Só", 2.0)], sentEnd: 3 * sampleRate).closed.isEmpty)
}

@Test func closedSegmentsRejectsEndBeyondSentAudio() {
    let prev = [seg("Fala", 2.0), seg("x", 3.0)]
    let cur = [seg("Fala", 2.0), seg("y", 3.0)]
    #expect(closedSegments(prev: prev, cur: cur, sentEnd: Int(1.5 * Double(sampleRate))).closed.isEmpty)
}

@Test func absoluteSegmentsIgnoresEmptyAndAddsOrigin() {
    let r = absoluteSegments([("Fala", 1.0), ("", 2.0)], origin: 16000)
    #expect(r == [Segment(text: "Fala", end: 32000)])
    let prev = absoluteSegments([("Fala", 1.0), ("", 2.0)], origin: 0)
    #expect(closedSegments(prev: prev, cur: prev, sentEnd: 3 * sampleRate).closed.isEmpty)
}

@Test func sessionHappyPathAndCopied() {
    var s = Session()
    s.handle(.press(.command, UUID()))
    #expect(s.state == .loading)
    s.handle(.workerReady)
    let a = UUID()
    s.handle(.press(.command, a))
    s.handle(.release(heldSeconds: 2))
    #expect(s.state == .finalizing(.command, a))
    s.handle(.press(.command, UUID()))
    #expect(s.state == .finalizing(.command, a))
    s.handle(.finalText(a, empty: false))
    #expect(s.state == .pasting(a))
    s.handle(.press(.option, UUID()))
    s.handle(.otherInput)
    #expect(s.state == .pasting(a))
    s.handle(.pasteSent(a))
    #expect(s.state == .pasted(a))
    let b = UUID()
    s.handle(.press(.option, b))
    #expect(s.state == .recording(.option, b))
    s.handle(.release(heldSeconds: 1))
    s.handle(.finalText(b, empty: false))
    s.handle(.copiedOnly(b))
    #expect(s.state == .copied(b))
    s.handle(.dismiss)
    #expect(s.state == .idle)
}

@Test func sessionCancelsAndIgnoresShortTaps() {
    var s = Session()
    s.handle(.workerReady)
    s.handle(.press(.command, UUID()))
    s.handle(.otherInput)
    #expect(s.state == .idle)
    s.handle(.press(.command, UUID()))
    s.handle(.release(heldSeconds: 0.2))
    #expect(s.state == .idle)
}

@Test func sessionWatchdogOnlyStopsItsOwnRecording() {
    var s = Session()
    s.handle(.workerReady)
    let a = UUID(), b = UUID()
    s.handle(.press(.command, a))
    s.handle(.release(heldSeconds: 1))
    s.handle(.finalText(a, empty: false))
    s.handle(.pasteSent(a))
    s.handle(.press(.command, b))
    s.handle(.watchdog(a))
    #expect(s.state == .recording(.command, b))
    s.handle(.watchdog(b))
    #expect(s.state == .idle)
}

@Test func sessionIgnoresStaleFinalsAndGivesUp() {
    var s = Session()
    s.handle(.workerReady)
    let a = UUID()
    s.handle(.press(.command, a))
    s.handle(.release(heldSeconds: 1))
    s.handle(.finalText(UUID(), empty: false))
    #expect(s.state == .finalizing(.command, a))
    s.handle(.gaveUp(a))
    #expect(s.state == .idle)
    let b = UUID()
    s.handle(.press(.command, b))
    s.handle(.release(heldSeconds: 1))
    s.handle(.finalText(b, empty: true))
    #expect(s.state == .idle)
}

@Test func hallucinationGuardCatchesLoopsAndImpossibleSpeed() {
    #expect(looksHallucinated("é só pra você " + String(repeating: "para ", count: 40), audioSeconds: 2.6))
    #expect(looksHallucinated("um dois três quatro cinco seis sete oito nove dez onze", audioSeconds: 2))
    #expect(!looksHallucinated("é só pra você passar pra lá", audioSeconds: 2.6))
    #expect(!looksHallucinated("no no no", audioSeconds: 1))
}
