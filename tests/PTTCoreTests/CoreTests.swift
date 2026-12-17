import Foundation
import Testing
@testable import PTTCore

@Test func collapseRepetitionsMatchesPython() {
    #expect(collapseRepetitions("da da da da da da da") == "")
    #expect(collapseRepetitions(String(repeating: "de ", count: 50)) == "")
    #expect(collapseRepetitions("de de de de de de de Eu estou vendo os dados") == "Eu estou vendo os dados")
    #expect(collapseRepetitions("Ok? Ok? Ok? Ok? Ok?") == "")
    #expect(collapseRepetitions("no no no") == "no no no")
    #expect(clean("Não, não, não, não confirmes o pagamento.", isLast: true) == "Não, não, não, não confirmes o pagamento.")
    #expect(collapseRepetitions("nunca nunca nunca nunca") == "nunca nunca nunca nunca")
    #expect(collapseRepetitions("No, no, no, no refunds.") == "No, no, no, no refunds.")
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
    #expect(clean("I agree with you.", isLast: true) == "I agree with you.")
    #expect(clean("Então, bye.", isLast: true) == "Então, bye.")
    #expect(clean("Please like and subscribe.", isLast: true) == "Please like and subscribe.")
    #expect(clean("docs.like and subscribe.", isLast: true) == "docs.like and subscribe.")
    #expect(clean("Bye.", isLast: true) == "")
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

private func reply(_ text: String, _ segs: [(String, Double)], language: String? = "pt") -> Reply {
    Reply(text: text, language: language, segments: segs.map { (text: $0.0, end: $0.1) })
}

private func samples(_ seconds: Double) -> [Float] { Array(repeating: 0.1, count: Int(seconds * Double(sampleRate))) }

@Test func liveRepliesCloseSegmentsAndMoveStart() {
    var d = Dictation(id: UUID())
    d.append(samples(10))
    var s = d.liveSlice()
    d.applyLive(reply("Um. Dois", [("Um.", 3), ("Dois", 6)]), origin: s.origin, length: s.samples.count)
    #expect(d.committed.isEmpty)
    #expect(!d.wantsLive)
    d.append(samples(2))
    #expect(d.wantsLive)
    s = d.liveSlice()
    d.applyLive(reply("Um. Dois três.", [("Um.", 3.1), ("Dois três.", 8)]), origin: s.origin, length: s.samples.count)
    #expect(d.committed == ["Um."])
    #expect(d.start == Int(3.1 * Double(sampleRate)))
    #expect(d.finalSlice.origin == d.start)
    #expect(d.audio.count == 12 * sampleRate)
}

@Test func languageFixesOnlyAfterFiveSeconds() {
    var d = Dictation(id: UUID())
    d.append(samples(1))
    d.applyLive(reply("olá", [("olá", 1)], language: "ru"), origin: 0, length: sampleRate)
    #expect(d.language == nil)
    d.applyLive(reply("", [], language: "en"), origin: 0, length: 6 * sampleRate)
    #expect(d.language == nil)
    d.applyLive(reply("olá a todos", [("olá a todos", 5)], language: "pt"), origin: 0, length: 6 * sampleRate)
    #expect(d.language == "pt")
    d.applyLive(reply("hello", [("hello", 5)], language: "en"), origin: 0, length: 6 * sampleRate)
    #expect(d.language == "pt")
}

@Test func finalTextJoinsCommittedCleansAndApplies() {
    var d = Dictation(id: UUID())
    d.append(samples(10))
    let v = Vocabulary(parsing: "versel => Vercel")
    for t in [3.0, 3.0] {
        let s = d.liveSlice()
        d.applyLive(reply("Deploy no versel. Feito", [("Deploy no versel.", t), ("Feito", 6)]), origin: s.origin, length: s.samples.count)
    }
    #expect(d.committed == ["Deploy no versel."])
    let out = d.finish(reply("Feito. Thanks for watching.", []), length: d.finalSlice.samples.count, vocabulary: v)
    #expect(out == "Deploy no Vercel. Feito.")
    #expect(d.mode == .cauda)
}

@Test func hallucinatedTailRedoesIntegral() {
    var d = Dictation(id: UUID())
    d.append(samples(12))
    for _ in 0..<2 {
        let s = d.liveSlice()
        d.applyLive(reply("Frase um. Resto", [("Frase um.", 9), ("Resto", 11)]), origin: s.origin, length: s.samples.count)
    }
    #expect(d.start > 0)
    let tail = d.finalSlice.samples.count
    let loop = "é só pra você " + String(repeating: "para ", count: 40)
    let first = d.finish(reply(loop, []), length: tail, vocabulary: Vocabulary(parsing: ""))
    #expect(first == nil)
    #expect(d.mode == .integral)
    #expect(d.finalSlice.origin == 0 && d.finalSlice.samples.count == 12 * sampleRate)
    let second = d.finish(reply("Frase um. Resto certo.", []), length: 12 * sampleRate, vocabulary: Vocabulary(parsing: ""))
    #expect(second == "Frase um. Resto certo.")
}

@Test func givesUpAfterFourFinalFailuresKeepingWholeBuffer() {
    var d = Dictation(id: UUID())
    d.append(samples(12))
    for _ in 0..<2 {
        let s = d.liveSlice()
        d.applyLive(reply("Frase um. Resto", [("Frase um.", 9), ("Resto", 11)]), origin: s.origin, length: s.samples.count)
    }
    #expect(d.start > 0)
    let gaveUp = (0..<maxFinalFailures).map { _ in d.finalFailed() }
    #expect(gaveUp == [false, false, false, true])
    let data = f32Data(d.audio)
    #expect(data.count == 12 * sampleRate * 4)
    #expect(Array(data.prefix(4)) == [0xCD, 0xCC, 0xCC, 0x3D])
}

@Test func cancelledPartialIsIgnoredWhileNextRecords() {
    var s = Session()
    s.handle(.workerReady)
    let a = UUID(), b = UUID()
    s.handle(.press(.command, a))
    #expect(s.acceptsLive(for: a))
    s.handle(.otherInput)
    s.handle(.press(.command, b))
    #expect(!s.acceptsLive(for: a))
    #expect(s.acceptsLive(for: b))
    s.handle(.release(heldSeconds: 1))
    #expect(!s.acceptsLive(for: b))
}

@Test func liveNeverClosesBeforeLanguageIsKnown() {
    var d = Dictation(id: UUID())
    d.append(samples(3))
    var s = d.liveSlice()
    d.applyLive(reply("Hallo. Welt", [("Hallo.", 1), ("Welt", 2)], language: "de"), origin: s.origin, length: s.samples.count)
    d.append(samples(1))
    s = d.liveSlice()
    d.applyLive(reply("Hallo. Welt da", [("Hallo.", 1), ("Welt da", 3)], language: "de"), origin: s.origin, length: s.samples.count)
    #expect(d.committed.isEmpty)
    #expect(d.start == 0)
}

@Test func blocksFromAnotherDictationAreIgnored() {
    let a = UUID(), b = UUID()
    var d = Dictation(id: b)
    let foreign = d.append(samples(1), from: a)
    #expect(!foreign)
    #expect(d.audio.isEmpty)
    let own = d.append(samples(1), from: b)
    #expect(own)
    #expect(d.audio.count == sampleRate)
}

@Test func sealKeepsEveryQueuedBlockAndRejectsLateOnes() {
    var d = Dictation(id: UUID())
    let id = d.id
    let accepted = (0..<3).map { _ in d.append(samples(0.5), from: id) }
    #expect(accepted == [true, true, true])
    #expect(!d.sealed)
    d.seal()
    #expect(d.sealed)
    let late = d.append(samples(0.5), from: id)
    #expect(!late)
    #expect(d.audio.count == Int(1.5 * Double(sampleRate)))
    #expect(d.finalSlice.samples.count == d.audio.count)
}

private func outcome(autoType: Bool = true, trusted: Bool = true, samePID: Bool = true,
                     sameFocus: Bool = true, clipboardIntact: Bool = true) -> PasteOutcome {
    pasteOutcome(autoType: autoType, trusted: trusted, samePID: samePID, sameFocus: sameFocus, clipboardIntact: clipboardIntact)
}

@Test func pasteOutcomeNeedsEveryConditionToPaste() {
    #expect(outcome() == .paste)
    #expect(outcome(autoType: false) == .copied)
    #expect(outcome(trusted: false) == .copied)
    #expect(outcome(samePID: false) == .copied)
    #expect(outcome(sameFocus: false) == .copied)
}

@Test func changedClipboardNeverPastesNorClaimsCopied() {
    #expect(outcome(clipboardIntact: false) == .clipboardChanged)
    #expect(outcome(autoType: false, clipboardIntact: false) == .clipboardChanged)
    #expect(outcome(samePID: false, sameFocus: false, clipboardIntact: false) == .clipboardChanged)
}

@Test func focusPolicyFallsBackToAppOnlyWhenNothingWasCaptured() {
    #expect(focusUnchanged(released: Int?.none, now: 1, equal: ==))
    #expect(focusUnchanged(released: Int?.none, now: Int?.none, equal: ==))
    #expect(!focusUnchanged(released: 1, now: Int?.none, equal: ==))
    #expect(focusUnchanged(released: 1, now: 1, equal: ==))
    #expect(!focusUnchanged(released: 1, now: 2, equal: ==))
}

@Test func tapReenableOnlyReleasesWhenNoCommandKeyIsDown() {
    #expect(rightCommandReleased(flags: 0x100))
    #expect(!rightCommandReleased(flags: 0x100110))
    #expect(rightCommandReleased(flags: 0x100108))
    #expect(!rightCommandReleased(flags: 0x100100))
}

@Test func displaySplitsStableFromGrey() {
    var d = Dictation(id: UUID())
    let long = 6 * sampleRate
    d.applyLive(Reply(text: "x", language: "pt", segments: [("Eu queria fazer umas melhorias", 5.0)]), origin: 0, length: long)
    #expect(d.display.white == "")
    #expect(d.display.grey == "Eu queria fazer umas melhorias")
    d.applyLive(Reply(text: "x", language: "pt", segments: [("Eu queria fazer umas melhorias nessa aplicação", 6.0)]), origin: 0, length: long)
    #expect(d.display.white == "Eu queria fazer umas melhorias")
    #expect(d.display.grey == "nessa aplicação")
}

@Test func displayKeepsCommittedWhiteAndShrinkingHypothesis() {
    var d = Dictation(id: UUID())
    let long = 10 * sampleRate
    let r = Reply(text: "x", language: "pt", segments: [("Primeira frase.", 3.0), ("segunda parte aqui", 9.0)])
    d.applyLive(r, origin: 0, length: long)
    d.applyLive(r, origin: 0, length: long)
    #expect(d.committed == ["Primeira frase."])
    #expect(d.display.white == "Primeira frase. segunda parte aqui")
    d.applyLive(Reply(text: "x", language: "pt", segments: [("segunda parte", 9.0)]), origin: 3 * sampleRate, length: 7 * sampleRate)
    #expect(d.display.white == "Primeira frase. segunda parte")
    #expect(d.display.grey == "")
}

@Test func panelHoldClosesAtFiveSecondsUnlessHovered() {
    let t0 = Date(timeIntervalSince1970: 1000)
    func at(_ s: Double) -> Date { t0.addingTimeInterval(s) }
    var free = PanelHold(from: t0)
    let early = free.expired(now: at(4.9), hovering: false)
    let due = free.expired(now: at(5), hovering: false)
    #expect(!early && due)
    var held = PanelHold(from: t0)
    let atFive = held.expired(now: at(5), hovering: true)
    let late = held.expired(now: at(60), hovering: true)
    let justLeft = held.expired(now: at(60.5), hovering: false)
    let later = held.expired(now: at(61), hovering: false)
    #expect(!atFive && !late && !justLeft && later)
}
