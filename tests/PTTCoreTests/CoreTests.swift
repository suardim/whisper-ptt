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
    #expect(s.state == .refining(b))
    s.handle(.press(.command, UUID()))
    s.handle(.otherInput)
    s.handle(.copiedOnly(b))
    #expect(s.state == .refining(b))
    s.handle(.refined(UUID()))
    #expect(s.state == .refining(b))
    s.handle(.refined(b))
    #expect(s.state == .pasting(b))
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
    #expect(keyReleased(.command, flags: 0x100))
    #expect(!keyReleased(.command, flags: 0x100110))
    #expect(keyReleased(.command, flags: 0x100108))
    #expect(!keyReleased(.command, flags: 0x100100))
    #expect(keyReleased(.option, flags: 0x80000 | 0x20))
    #expect(!keyReleased(.option, flags: 0x80000 | 0x40))
    #expect(keyReleased(.option, flags: 0))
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

@Test func dictationKeysNeedTheirOwnKeyAlone() {
    #expect(dictationKeyAllowed(.option, flags: rightOptionBit | anyOptionMask))
    #expect(!dictationKeyAllowed(.option, flags: rightOptionBit | anyOptionMask | 0x20000 | 0x04))
    #expect(!dictationKeyAllowed(.option, flags: rightOptionBit | leftOptionBit | anyOptionMask))
    #expect(!dictationKeyAllowed(.option, flags: rightOptionBit | anyOptionMask | anyCommandMask | rightCommandBit))
    #expect(dictationKeyAllowed(.command, flags: rightCommandBit | anyCommandMask))
    #expect(!dictationKeyAllowed(.command, flags: rightCommandBit | anyCommandMask | anyOptionMask | rightOptionBit))
    #expect(Key(keycode: 54) == .command)
    #expect(Key(keycode: 61) == .option)
    #expect(Key(keycode: 56) == nil)
}
@Test func onlyTheRightShiftLocks() {
    #expect(lockKeyDown(keycode: 60, flags: rightOptionBit | anyOptionMask | 0x20004) == true)
    #expect(lockKeyDown(keycode: 60, flags: rightOptionBit | anyOptionMask) == false)
    #expect(lockKeyDown(keycode: 60, flags: rightOptionBit | anyOptionMask | 0x20002) == false)
    #expect(lockKeyDown(keycode: 56, flags: rightOptionBit | anyOptionMask | 0x20002) == nil)
    #expect(lockKeyDown(keycode: 61, flags: rightOptionBit | anyOptionMask) == nil)
}

@Test func optionPlusLetterOrShiftChordCancelsAndPastesNothing() {
    var s = Session()
    s.handle(.workerReady)
    let a = UUID()
    s.handle(.press(.option, a))
    s.handle(.otherInput)
    s.handle(.release(heldSeconds: 2))
    s.handle(.finalText(a, empty: false))
    #expect(s.state == .idle)
    #expect(s.activeDictation == nil)
}
private var noVocabulary: Vocabulary { Vocabulary(parsing: "") }
@Test func refineGuardRejectsDroppedOrSwappedNegations() {
    let raw = "Eu não autorizo a transferência"
    #expect(refineGuard(raw: raw, out: "Eu autorizo a transferência").accepted == false)
    #expect(refineGuard(raw: raw, out: "Eu autorizo a transferência").text == raw)
    #expect(similarity(raw, "Eu autorizo a transferência") >= 0.8)
    #expect(!refineGuard(raw: raw, out: "Eu nunca autorizo a transferência").accepted)
    #expect(!refineGuard(raw: "Eu nunca disse que não autorizo", out: "Eu nunca disse que nunca autorizo").accepted)
    #expect(!refineGuard(raw: "Ele nunca disse nada", out: "Ele nunca disse").accepted)
    #expect(!refineGuard(raw: "Ninguém sabe isso de certeza", out: "Sabe isso de certeza").accepted)
    #expect(!refineGuard(raw: "Isso is not what I asked for", out: "Isso is what I asked for").accepted)
    #expect(!refineGuard(raw: "Eu autorizo a transferência", out: "Eu não autorizo a transferência").accepted)
}
@Test func refineGuardKeepsAccentFoldedNegationsAndAcceptsCleanups() {
    #expect(refineGuard(raw: "eu nao autorizo a transferência", out: "Eu não autorizo a transferência.").accepted)
    let ok = refineGuard(raw: "então hã eu queria marcar a reunião", out: " Então, eu queria marcar a reunião.\n")
    #expect(ok.accepted && ok.text == "Então, eu queria marcar a reunião.")
}
@Test func refineGuardRejectsEmptyTranslationAndLowSimilarity() {
    #expect(!refineGuard(raw: "preciso de um plano", out: "").accepted)
    #expect(!refineGuard(raw: "preciso de um plano", out: "I need a plan").accepted)
    #expect(refineGuard(raw: "Preciso de um plano!", out: "preciso de um plano").accepted)
    #expect(similarity("", "") == 1)
}
@Test func sentencesSplitOnTerminatorsAndKeepOpenTail() {
    #expect(sentences("Um. Dois três? Quatro! cinco seis") == ["Um.", "Dois três?", "Quatro!", "cinco seis"])
    #expect(sentences("v3.5 é bom. ok") == ["v3.5 é bom.", "ok"])
    #expect(sentences("  ") == [])
}
@Test func markChangesFlagsOnlyWhatTheQwenChanged() {
    let m = markChanges(raw: "o ícone às vezes desaparece", out: "O ícone, às vezes, desaparece")
    #expect(m.filter(\.changed).map(\.word) == ["O", "ícone,", "vezes,"])
    #expect(markChanges(raw: "igual", out: "igual").allSatisfy { !$0.changed })
}
private func committedDictation(_ segments: [(String, Double)]) -> Dictation {
    var d = Dictation(id: UUID())
    d.append(samples(10))
    for _ in 0..<2 {
        let s = d.liveSlice()
        d.applyLive(reply(segments.map(\.0).joined(separator: " "), segments), origin: s.origin, length: s.samples.count)
    }
    return d
}
@Test func closedSentencesKeepHallucinationsAndSkipOpenSentence() {
    let d = committedDictation([("Teste.", 2), ("Thanks for watching.", 4), ("Frase aberta sem fim", 6), ("x", 8)])
    #expect(d.committed == ["Teste.", "Thanks for watching.", "Frase aberta sem fim"])
    #expect(d.closedSentences(vocabulary: noVocabulary) == ["Teste.", "Thanks for watching."])
}
private let t0 = Date(timeIntervalSince1970: 1_000)
private func answer(_ r: inout Refinement, _ out: (String) -> String?, at: Date) -> String? {
    guard let sent = r.next(now: at) else { return nil }
    r.reply(sent, out: out(sent), seconds: 0.3, now: at)
    return sent
}
@Test func refinementJoinsPiecesInOrderWhateverTheReplyOrder() {
    var r = Refinement()
    r.enqueue(["Segunda.", "Primeira."])
    #expect(answer(&r, { "<" + $0 + ">" }, at: t0) == "Segunda.")
    #expect(answer(&r, { "<" + $0 + ">" }, at: t0) == "Primeira.")
    r.release(at: t0.addingTimeInterval(1))
    r.final(["Primeira.", "Segunda.", "Terceira."], now: t0.addingTimeInterval(1.1))
    #expect(answer(&r, { "<" + $0 + ">" }, at: t0.addingTimeInterval(1.2)) == "Terceira.")
    #expect(r.isDone(now: t0.addingTimeInterval(1.3)))
    let o = r.output()
    #expect(o.text == "<Primeira.> <Segunda.> <Terceira.>")
    #expect(o.entries.map(\.reason) == [.qwen, .qwen, .qwen])
}
@Test func refinementReusesLiveCacheAndOnlySendsTheRest() {
    var r = Refinement()
    r.enqueue(["Teste um.", "Teste dois."])
    #expect(answer(&r, { $0.replacingOccurrences(of: "Teste", with: "Teste,") }, at: t0) == "Teste um.")
    r.release(at: t0.addingTimeInterval(5))
    r.final(["Teste um.", "Teste dois.", "Resto final."], now: t0.addingTimeInterval(5.4))
    var sent: [String] = []
    while let s = r.next(now: t0.addingTimeInterval(5.5)) {
        sent.append(s)
        r.reply(s, out: s, seconds: 0.2, now: t0.addingTimeInterval(5.5))
    }
    #expect(sent == ["Teste dois.", "Resto final."])
    #expect(r.output().text == "Teste, um. Teste dois. Resto final.")
}
@Test func finalTailDroppedByCleaningNeverComesBackFromAnOldRevision() {
    let vocabulary = noVocabulary
    var d = committedDictation([("Teste.", 2), ("Thanks for watching.", 4), ("x", 8)])
    var r = Refinement()
    r.enqueue(d.closedSentences(vocabulary: vocabulary))
    while answer(&r, { $0 }, at: t0) != nil {}
    r.release(at: t0.addingTimeInterval(10))
    let text = d.finish(reply("", []), length: d.finalSlice.samples.count, vocabulary: vocabulary)
    #expect(text == "Teste.")
    r.final(sentences(text!), now: t0.addingTimeInterval(10.5))
    #expect(r.output().text == "Teste.")
}
@Test func tailHallucinationIsCutWithQwenEchoOrPastDeadline() {
    for pastDeadline in [false, true] {
        var d = committedDictation([("Teste.", 2), ("x", 8)])
        var r = Refinement()
        r.enqueue(d.closedSentences(vocabulary: noVocabulary))
        if !pastDeadline { _ = answer(&r, { $0 }, at: t0) }
        r.release(at: t0.addingTimeInterval(10))
        let text = d.finish(reply("Thanks for watching.", []), length: d.finalSlice.samples.count, vocabulary: noVocabulary)
        #expect(text == "Teste.")
        r.final(sentences(text!), now: t0.addingTimeInterval(pastDeadline ? 12 : 10.5))
        while answer(&r, { $0 }, at: t0.addingTimeInterval(pastDeadline ? 12 + refineFinalGraceSeconds + 0.1 : 10.5)) != nil {}
        #expect(r.output().text == "Teste.")
        #expect(r.output().entries.first?.reason == (pastDeadline ? .prazo : .qwen))
    }
}
@Test func tailArrivingAfterDeadlineSendsNothingButKeepsCachedRevisions() {
    var r = Refinement()
    r.enqueue(["Cache um."])
    _ = answer(&r, { _ in "Cache, um." }, at: t0)
    r.release(at: t0.addingTimeInterval(4))
    r.final(["Cache um.", "Cauda."], now: t0.addingTimeInterval(4 + refineDeadlineSeconds + 0.01))
    let late = t0.addingTimeInterval(4 + refineDeadlineSeconds + 0.01 + refineFinalGraceSeconds + 0.01)
    #expect(r.next(now: late) == nil)
    #expect(r.isDone(now: late))
    let o = r.output()
    #expect(o.text == "Cache, um. Cauda.")
    #expect(o.entries.map(\.reason) == [.qwen, .prazo])
}
@Test func replyBetweenDeadlineAndPasteIsIgnored() {
    var r = Refinement()
    r.release(at: t0)
    r.final(["Lenta."], now: t0)
    let sent = r.next(now: t0.addingTimeInterval(0.1))
    #expect(sent == "Lenta.")
    #expect(!r.isDone(now: t0.addingTimeInterval(1.0)))
    #expect(r.isDone(now: t0.addingTimeInterval(1.5)))
    let atPaste = r.output()
    r.reply("Lenta.", out: "Lenta revista.", seconds: 1.7, now: t0.addingTimeInterval(1.7))
    #expect(r.output().text == atPaste.text && atPaste.text == "Lenta.")
    #expect(r.output().entries.map(\.reason) == [.prazo])
    #expect(r.next(now: t0.addingTimeInterval(1.8)) == nil)
}
@Test func qwenErrorAndGuardFallBackToRaw() {
    var r = Refinement()
    r.release(at: t0)
    r.final(["Eu não autorizo isso.", "Segunda frase."], now: t0)
    _ = answer(&r, { _ in "Eu autorizo isso." }, at: t0.addingTimeInterval(0.1))
    _ = answer(&r, { _ in nil }, at: t0.addingTimeInterval(0.2))
    let o = r.output()
    #expect(o.text == "Eu não autorizo isso. Segunda frase.")
    #expect(o.entries.map(\.reason) == [.fallback, .fallback])
}
@Test func integralReviewsTheWholeTextAsOnePiece() {
    var r = Refinement()
    r.release(at: t0)
    r.final(["Frase um. Frase dois."], now: t0)
    #expect(answer(&r, { _ in "Frase um, frase dois." }, at: t0.addingTimeInterval(0.2)) == "Frase um. Frase dois.")
    #expect(r.output().text == "Frase um, frase dois.")
}
@Test func refineLogCarriesDictationAndReason() {
    let id = UUID()
    let e = [RefineEntry(raw: "a b", out: "A b.", reason: .qwen, seconds: 0.456, similarity: 1),
             RefineEntry(raw: "c", out: "c", reason: .prazo, seconds: 0, similarity: 0)]
    let text = refineLogText(e, stamp: "2026-12-17 10:00:00", dictation: id)
    #expect(text == """
        [2026-12-17 10:00:00] 0.46s sim=1.00 QWEN ditado=\(id.uuidString)
          whisper: a b
          final:   A b.
        [2026-12-17 10:00:00] 0.00s sim=0.00 PRAZO ditado=\(id.uuidString)
          whisper: c
          final:   c
        """)
}
private struct DiskFull: Error {}
@Test func failingRecordsNeverStopThePaste() {
    var pasted = false
    var ran: [Int] = []
    var failures = 0
    deliverThenRecord(
        paste: { pasted = true },
        records: [{ throw DiskFull() }, { ran.append(2) }, { throw DiskFull() }],
        failed: { _ in failures += 1 })
    #expect(pasted && ran == [2] && failures == 2)
}

@Test func refineGuardRejectsDroppedContractionNegation() {
    #expect(!refineGuard(raw: "I don't authorize this transfer to the supplier", out: "I authorize this transfer to the supplier").accepted)
    #expect(refineGuard(raw: "I don't think so", out: "I don't think so.").accepted)
}

@Test func refineGuardRejectsChangedNumbers() {
    #expect(!refineGuard(raw: "Transfere 100 euros para a conta", out: "Transfere 900 euros para a conta").accepted)
    #expect(refineGuard(raw: "transfere 100 euros para a conta", out: "Transfere 100 euros para a conta.").accepted)
}

@Test func refineGuardRejectsMovedNegation() {
    #expect(!refineGuard(raw: "I can't approve the transfer but I will review it today", out: "I can approve the transfer but I won't review it today").accepted)
    #expect(!refineGuard(raw: "não autorizo a compra mas revejo o contrato hoje", out: "autorizo a compra mas não revejo o contrato hoje").accepted)
    #expect(refineGuard(raw: "eu não autorizo a compra", out: "Eu não autorizo a compra.").accepted)
}

@Test func refineGuardRejectsSignAndOrderChangesInNumbers() {
    #expect(!refineGuard(raw: "O saldo é -100 euros", out: "O saldo é 100 euros").accepted)
    #expect(!refineGuard(raw: "Transfere hoje 100 euros para Ana e 900 euros para Luís", out: "Transfere hoje 900 euros para Ana e 100 euros para Luís").accepted)
}

@Test func refineGuardOnlyAcceptsDeletionsOfWords() {
    #expect(!refineGuard(raw: "Transfere hoje 100 euros para Ana e 900 euros para Luís", out: "Transfere hoje 100 euros para Luís e 900 euros para Ana").accepted)
    #expect(!refineGuard(raw: "A Ana respondeu 'não' ao pedido de transferência da conta principal", out: "A Ana respondeu 'sim' ao pedido de transferência da conta principal").accepted)
    #expect(!refineGuard(raw: "O código de acesso da conta principal é A123", out: "O código de acesso da conta principal é B123").accepted)
    #expect(refineGuard(raw: "então hã eu queria marcar a reunião de quarta feira", out: "Então eu queria marcar a reunião de quarta-feira.").accepted)
    #expect(refineGuard(raw: "eu nao autorizo a compra", out: "Eu não autorizo a compra.").accepted)
}

@Test func refineGuardOnlyDeletesFillersAndRepeats() {
    #expect(!refineGuard(raw: "Transfere 100 euros para a Ana amanhã se eu confirmar", out: "Transfere 100 euros para a Ana amanhã").accepted)
    #expect(!refineGuard(raw: "manda a Ana e o Luís para a reunião de amanhã", out: "Manda a Ana o Luís para a reunião de amanhã.").accepted)
    #expect(!refineGuard(raw: "hã eu queria eu queria marcar a reunião né", out: "Eu queria marcar a reunião.").accepted)
}

@Test func refineGuardOnlyDeletesAdjacentStuttersAndClearFillers() {
    #expect(!refineGuard(raw: "transfere um euro para a Ana", out: "Transfere euro para a Ana.").accepted)
    #expect(!refineGuard(raw: "a Rita paga e a Ana recebe", out: "A Rita paga e Ana recebe.").accepted)
    #expect(!refineGuard(raw: "hã eu queria eu queria marcar a a reunião", out: "Eu queria marcar a reunião.").accepted)
}

@Test func refineGuardKeepsMeaningfulFillersAndSpokenDigits() {
    #expect(!refineGuard(raw: "qual é o tipo de conta", out: "Qual é o de conta?").accepted)
    #expect(!refineGuard(raw: "ela olha para o ecrã", out: "Ela para o ecrã.").accepted)
    #expect(!refineGuard(raw: "desde então pago a renda", out: "Desde pago a renda.").accepted)
    #expect(!refineGuard(raw: "o PIN é um um dois três", out: "O PIN é um dois três.").accepted)
    #expect(!refineGuard(raw: "a extensão é zero um zero um", out: "A extensão é zero um.").accepted)
}

@Test func refineGuardKeepsHaAndRepeatedWords() {
    #expect(!refineGuard(raw: "paguei a renda há dois dias", out: "Paguei a renda dois dias.").accepted)
    #expect(!refineGuard(raw: "o código é vinte vinte", out: "O código é vinte.").accepted)
    #expect(refineGuard(raw: "hã eu queria marcar a reunião né", out: "Eu queria marcar a reunião.").accepted)
}

private func lockedSession(_ key: Key = .command) -> (Session, UUID) {
    var s = Session()
    s.handle(.workerReady)
    let id = UUID()
    s.handle(.press(key, id))
    s.handle(.lock)
    return (s, id)
}

@Test func lockMarksRecordingLockedOnly() {
    var s = Session()
    s.handle(.lock)
    #expect(!s.locked)
    s.handle(.workerReady)
    s.handle(.lock)
    #expect(!s.locked)
    let (l, id) = lockedSession()
    #expect(l.locked)
    #expect(l.state == .recording(.command, id))
}

@Test func lockedIgnoresReleaseAndOtherInput() {
    var (s, id) = lockedSession()
    s.handle(.release(heldSeconds: 0.1))
    s.handle(.otherInput)
    #expect(s.state == .recording(.command, id))
    #expect(s.locked)
}

@Test func lockedRepressSameKeyFinalizesEvenIfShort() {
    var (s, id) = lockedSession(.option)
    s.handle(.press(.command, UUID()))
    #expect(s.state == .recording(.option, id))
    s.handle(.press(.option, UUID()))
    #expect(s.state == .finalizing(.option, id))
    #expect(!s.locked)
    s.handle(.finalText(id, empty: false))
    #expect(s.state == .refining(id))
}

@Test func lockedEscapeCancelsAndStopFinalizes() {
    var (a, _) = lockedSession()
    a.handle(.escape)
    #expect(a.state == .idle)
    var (b, id) = lockedSession()
    b.handle(.stop)
    #expect(b.state == .finalizing(.command, id))
}

@Test func recordingAfterALockedOneStartsUnlocked() {
    var (s, _) = lockedSession()
    s.handle(.escape)
    #expect(s.state == .idle)
    s.handle(.press(.command, UUID()))
    #expect(!s.locked)
    s.handle(.release(heldSeconds: 0.1))
    #expect(s.state == .idle)
}

@Test func unlockedRecordingIgnoresStop() {
    var s = Session()
    s.handle(.workerReady)
    let id = UUID()
    s.handle(.press(.command, id))
    s.handle(.stop)
    #expect(s.state == .recording(.command, id))
}

@Test func escapeCancelsWhileRecordingTranscribingOrRefining() {
    var s = Session()
    s.handle(.workerReady)
    #expect(!s.cancellable)
    let id = UUID()
    let steps: [[Event]] = [[], [.release(heldSeconds: 1)], [.release(heldSeconds: 1), .finalText(id, empty: false)]]
    for events in steps {
        var c = s
        c.handle(.press(.option, id))
        events.forEach { c.handle($0) }
        #expect(c.cancellable)
        c.handle(.escape)
        #expect(c.state == .idle)
        c.handle(.finalText(id, empty: false))
        c.handle(.refined(id))
        #expect(c.state == .idle)
    }
}

@Test func escapeLeavesPastingAndPastedAlone() {
    var s = Session()
    s.handle(.workerReady)
    let id = UUID()
    s.handle(.press(.command, id))
    s.handle(.release(heldSeconds: 1))
    s.handle(.finalText(id, empty: false))
    #expect(!s.cancellable)
    s.handle(.escape)
    #expect(s.state == .pasting(id))
    s.handle(.pasteSent(id))
    #expect(!s.cancellable)
    s.handle(.escape)
    #expect(s.state == .pasted(id))
}

@Test func doubtfulSoundInAnotherLanguageIsDropped() {
    func said(_ text: String, _ language: String?, _ heard: Heard) -> String? {
        var d = Dictation(id: UUID())
        d.append([Float](repeating: 0, count: 2 * sampleRate))
        return d.finish(Reply(text: text, language: language, segments: []), length: 2 * sampleRate, vocabulary: Vocabulary(parsing: ""), heard: heard)
    }
    #expect(said("Zebra, zebra, zebra", "en", .unsure) == "")
    #expect(said("É", "pt", .unsure) == "É")
    #expect(said("Good morning", "en", .speech) == "Good morning")
    #expect(said("Good morning", "en", .unknown) == "Good morning")
}

private func replace(autoType: Bool = true, untouched: Bool = true, samePID: Bool = true,
                     bundleID: String? = "com.apple.Notes", differs: Bool = true) -> Bool {
    replaceAllowed(autoType: autoType, untouched: untouched, samePID: samePID, bundleID: bundleID, differs: differs)
}

@Test func replaceNeedsEveryCondition() {
    #expect(replace())
    #expect(replace(bundleID: nil))
    #expect(!replace(autoType: false))
    #expect(!replace(untouched: false))
    #expect(!replace(samePID: false))
    #expect(!replace(differs: false))
}

@Test func replaceHiddenInTerminalsAndOrca() {
    for id in ["com.apple.Terminal", "com.microsoft.VSCode", "com.stablyai.orca"] {
        #expect(!replace(bundleID: id))
    }
}

@Test func loopOverTheSameAudioIsRetriedWithoutThePrompt() {
    var d = Dictation(id: UUID())
    d.append([Float](repeating: 0, count: sampleRate / 2))
    #expect(d.usesPrompt)
    let loop = "Zebra, Lua, Zebra, Lua, Zebra, Lua, Zebra, Lua"
    #expect(d.finish(reply(loop, []), length: d.finalSlice.samples.count, vocabulary: Vocabulary(parsing: "")) == nil)
    #expect(!d.usesPrompt)
    #expect(d.finish(reply("Ok.", []), length: d.finalSlice.samples.count, vocabulary: Vocabulary(parsing: "")) == "Ok.")
}

@Test func onlyShortDictationsNeedTheSpeechCheck() {
    var d = Dictation(id: UUID())
    d.append([Float](repeating: 0, count: 5 * sampleRate - 1))
    #expect(d.needsSpeechCheck)
    d.append([0])
    #expect(!d.needsSpeechCheck)
}

private func tone(_ level: Float, seconds: Double) -> [Float] {
    (0..<Int(seconds * Double(sampleRate))).map { level * Float(2).squareRoot() * sin(Float($0) * 0.1) }
}

@Test func quietSoundWithoutSpeechIsNothing() {
    #expect(judgeSpeech(0.14, tone(0.01, seconds: 0.35)) == .nothing)
    #expect(judgeSpeech(0.207, tone(0.01, seconds: 1.5)) == .nothing)
    #expect(judgeSpeech(0, []) == .nothing)
}

@Test func loudWordMissedByTheDetectorIsStillTranscribed() {
    var word = [Float](repeating: 0, count: sampleRate * 99 / 100)
    word.replaceSubrange(6000..<8400, with: tone(0.03, seconds: 0.15))
    #expect(judgeSpeech(0.032, word) == .unsure)
}

@Test func detectedSpeechCountsEvenWhenQuiet() {
    #expect(judgeSpeech(0.158, tone(0.005, seconds: 0.5)) == .speech)
    #expect(judgeSpeech(0.486, tone(0.005, seconds: 1.5)) == .speech)
}

@Test func nearSilenceIsNothingWhateverTheDetectorSays() {
    #expect(judgeSpeech(0.204, [Float](repeating: 0, count: 5600)) == .nothing)
    #expect(judgeSpeech(0.9, tone(0.001, seconds: 0.35)) == .nothing)
}

@Test func detectorFailureNeverDropsTheDictation() {
    #expect(judgeSpeech(nil, tone(0.001, seconds: 0.5)) == .unknown)
}

@Test func shortDictationThatLoopsTwiceIsEmpty() {
    let loop = "Zebra, Lua, Zebra, Lua, Zebra, Lua, Zebra, Lua"
    var d = Dictation(id: UUID())
    d.append([Float](repeating: 0, count: sampleRate / 2))
    #expect(d.finish(reply(loop, []), length: sampleRate / 2, vocabulary: noVocabulary) == nil)
    #expect(d.finish(reply(loop, []), length: sampleRate / 2, vocabulary: noVocabulary) == "")
}

@Test(arguments: ["Não sei se isso é o que ele quer", "É ou não é? É ou não é?"])
func fastShortSentenceSurvivesTheRetry(fast: String) {
    var d = Dictation(id: UUID())
    d.append([Float](repeating: 0, count: sampleRate))
    #expect(d.finish(reply(fast, []), length: sampleRate, vocabulary: noVocabulary) == nil)
    #expect(d.finish(reply(fast, []), length: sampleRate, vocabulary: noVocabulary) == fast)
}
