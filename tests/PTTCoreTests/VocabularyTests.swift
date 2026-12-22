import Foundation
import Testing
@testable import PTTCore

private let manual = "# meu dicionário\nSupabase\nversel => Versal\n"

private func learned(_ text: String, _ word: String, _ rep: String) -> (Vocabulary, Learned?) {
    var v = Vocabulary(parsing: text)
    let l = v.learn(word, rep)
    return (v, l)
}

@Test func learnCreatesTermAndRuleInLearnedSection() {
    let (v, l) = learned(manual, "Versel,", "Vercel")
    #expect(l != nil)
    #expect(v.text == manual + "# -- Aprendido --\nVercel\nVersel => Vercel\n")
    #expect(v.learnedTerms == ["Vercel"])
    #expect(v.learnedRules == [Rule(word: "Versel", replacement: "Vercel")])
}

@Test func learnSkipsShortTermAndShortRule() {
    #expect(learned(manual, "na", "no").1 == nil)
    #expect(learned(manual, "Versel", "Vercel").0.learnedRules.count == 1)
    let (v, l) = learned(manual, "versel", "Vi")
    #expect(l != nil)
    #expect(v.learnedTerms.isEmpty)
    #expect(v.learnedRules == [Rule(word: "versel", replacement: "Vi")])
    let (w, m) = learned(manual, "na", "Ollama")
    #expect(m != nil)
    #expect(w.learnedTerms == ["Ollama"] && w.learnedRules.isEmpty)
}

@Test func learnNilWhenNothingToLearn() {
    #expect(learned(manual, "Supabase", "supabase").1 == nil)
    #expect(learned(manual, "Vercel", "  ").1 == nil)
    #expect(learned(manual, "...", "Vercel").1 == nil)
}

@Test func learnDoesNotDuplicate() {
    var (v, _) = learned(manual, "Versel", "Vercel")
    #expect(v.learn("Versel", "Vercel") == nil)
    #expect(v.learn("versel", "Vercel") == nil)
    #expect(v.learn("Outro", "vercel")?.after.contains("vercel") == false)
    #expect(v.learnedTerms == ["Vercel"])
    #expect(learned(manual, "Supabase", "supabase").1 == nil)
    #expect(learned("Ollama\n", "olama", "ollama").0.learnedTerms.isEmpty)
}

@Test func learnNewestWinsOnSameWord() {
    var (v, _) = learned(manual, "Versel", "Vercel")
    _ = v.learn("versel", "Versale")
    #expect(v.learnedRules == [Rule(word: "versel", replacement: "Versale")])
    #expect(v.apply("o versel") == "o Versale")
}

@Test func learnReverseDeletesLearnedRule() {
    var (v, _) = learned(manual, "Versel", "Vercel")
    _ = v.learn("Vercel", "Versel")
    #expect(v.learnedRules == [Rule(word: "Vercel", replacement: "Versel")])
    #expect(!v.text.contains("Versel => Vercel"))
}

@Test func learnLeavesManualUntouchedAndLearnedBeatsManual() {
    let (v, _) = learned(manual, "versel", "Vercel")
    #expect(v.text.hasPrefix(manual))
    #expect(v.manual == manual)
    #expect(v.rules == [Rule(word: "versel", replacement: "Versal")])
    #expect(v.apply("o versel") == "o Vercel")
    var w = Vocabulary(parsing: "vercel => Versel\n")
    _ = w.learn("Versel", "Vercel")
    #expect(w.rules == [Rule(word: "vercel", replacement: "Versel")])
    #expect(w.text.hasPrefix("vercel => Versel\n"))
}

@Test func undoRestoresBytes() {
    for original in [manual, "sem newline final", "", "# só comentário\n",
                     manual + "# -- Aprendido --\nOrca\nvelho => Velha\nantigo => Novo\n",
                     manual + "# -- Aprendido --\n", manual + "# -- Aprendido --\nOrca", manual + "# -- Aprendido --"] {
        for (word, rep) in [("Versel", "Vercel"), ("velho", "Outra"), ("Velha", "velho"), ("antigo", "Novo"), ("Orca", "Orcas")] {
            var v = Vocabulary(parsing: original)
            guard let l = v.learn(word, rep) else { continue }
            #expect(v.text != original)
            v.undo(l)
            #expect(v.text == original)
            #expect(Vocabulary(parsing: v.text).text == original)
        }
    }
}

@Test func undoKeepsOtherLinesAddedMeanwhile() {
    var v = Vocabulary(parsing: manual)
    let l = v.learn("Versel", "Vercel")!
    var later = Vocabulary(parsing: v.text)
    _ = later.learn("Outra", "Palavra")
    later.undo(l)
    #expect(later.learnedTerms == ["Palavra"])
    #expect(later.learnedRules == [Rule(word: "Outra", replacement: "Palavra")])
}

@Test func applyLongestPhraseFirstSinglePassKeepsReplacementCase() {
    let v = Vocabulary(parsing: "code => Kode\nclaude code => Claude Code\nversel => Vercel\nvercel => Outro\n")
    #expect(v.apply("abre o CLAUDE CODE e o code") == "abre o Claude Code e o Kode")
    #expect(v.apply("no VERSEL, no vercel.") == "no Vercel, no Outro.")
}

@Test func promptTextPutsLearnedLastAndCutsFromFront() {
    let v = Vocabulary(parsing: "Supabase\nOrca\nvelho => Novo\n# -- Aprendido --\nOllama\nvelho => Nova\nVercel\n")
    #expect(v.promptText(history: ["o velho aqui"], budgetChars: 500) == "o Nova aqui, Supabase, Orca, Ollama, Vercel")
    #expect(v.promptText(history: ["o velho aqui"], budgetChars: 24) == "Orca, Ollama, Vercel")
    #expect(v.promptText(history: [], budgetChars: 500) == "Supabase, Orca, Ollama, Vercel")
}

@Test func wordRangeStripsPunctuationAndSpaces() {
    let t = "Fiz o deploy na Versel, e “abri” isto."
    func word(_ i: Int) -> String? { wordRange(in: t, at: i).map { (t as NSString).substring(with: $0) } }
    #expect(word(16) == "Versel")
    #expect(word(21) == "Versel")
    #expect(word(22) == "Versel")
    #expect(word(23) == nil)
    #expect(word(24) == "e")
    #expect(word(26) == "abri")
    #expect(word(30) == "abri")
    #expect(word(t.count - 1) == "isto")
    #expect(wordRange(in: t, at: 99) == nil)
    #expect(wordRange(in: "... a", at: 1) == nil)
}

@Test func editingIgnoresDictationKeysAndReturnsToPasted() {
    var s = Session()
    let a = UUID()
    s.handle(.workerReady)
    s.handle(.press(.command, a))
    s.handle(.release(heldSeconds: 1))
    s.handle(.finalText(a, empty: false))
    s.handle(.pasteSent(a))
    s.handle(.edit(UUID()))
    #expect(s.state == .pasted(a))
    s.handle(.edit(a))
    #expect(s.state == .editing(a))
    s.handle(.press(.option, UUID()))
    s.handle(.otherInput)
    s.handle(.dismiss)
    s.handle(.release(heldSeconds: 1))
    #expect(s.state == .editing(a))
    s.handle(.editEnd(UUID()))
    #expect(s.state == .editing(a))
    s.handle(.editEnd(a))
    #expect(s.state == .pasted(a))
    s.handle(.edit(a))
    s.handle(.editEnd(a))
    let b = UUID()
    s.handle(.press(.command, b))
    #expect(s.state == .recording(.command, b))
}

@Test func editOnlyFromPasted() {
    var s = Session()
    let a = UUID()
    s.handle(.workerReady)
    s.handle(.edit(a))
    #expect(s.state == .idle)
    s.handle(.press(.command, a))
    s.handle(.release(heldSeconds: 1))
    s.handle(.finalText(a, empty: false))
    s.handle(.edit(a))
    #expect(s.state == .pasting(a))
    s.handle(.copiedOnly(a))
    s.handle(.edit(a))
    #expect(s.state == .copied(a))
}

@Test func learnsPhraseAcrossPunctuation() {
    var v = Vocabulary(parsing: "")
    #expect(v.learn("Any, H, Any", "n8n") != nil)
    #expect(v.apply("Usa o Any H Any e o any, h, any.") == "Usa o n8n e o n8n.")
}

@Test func qwenGetsTimeEvenWhenWhisperFinishesAfterTheReleaseDeadline() {
    let t0 = Date(timeIntervalSince1970: 1000)
    var r = Refinement()
    r.release(at: t0)
    r.final(["Uma frase curta."], now: t0.addingTimeInterval(1.6))
    #expect(r.next(now: t0.addingTimeInterval(1.6)) == "Uma frase curta.")
    #expect(!r.isDone(now: t0.addingTimeInterval(2.0)))
    #expect(r.isDone(now: t0.addingTimeInterval(2.7)))
}

@Test func manualRuleWithSymbolsKeepsItsPunctuation() {
    let v = Vocabulary(parsing: "C++ => C plus plus\n")
    #expect(v.apply("Gosto de C++ e de C.") == "Gosto de C plus plus e de C.")
    var w = Vocabulary(parsing: "")
    _ = w.learn("Node.js,", "NodeJS")
    #expect(w.learnedRules == [Rule(word: "Node.js", replacement: "NodeJS")])
}

@Test func replacementThatLooksLikeARuleIsRefused() {
    var v = Vocabulary(parsing: "")
    #expect(v.learn("alpha", "alpha => beta") == nil)
    #expect(v.learn("alpha", "um\nbeta") == nil)
}

@Test func undoRemovesOnlyItsOwnLineAndKeepsUserDeletions() {
    var v = Vocabulary(parsing: "# -- Aprendido --\nExtra\nOllama\n")
    let l = v.learn("Olama", "Ollama")!
    var edited = Vocabulary(parsing: "# -- Aprendido --\nOllama\nOlama => Ollama\nOlama => Ollama\n")
    edited.undo(l)
    #expect(edited.learned == ["Ollama", "Olama => Ollama"])
}

@Test func releaseDeadlineBeforeFinalDoesNotFreezeQwen() {
    let t0 = Date(timeIntervalSince1970: 1000)
    var r = Refinement()
    r.release(at: t0)
    r.expire(now: t0.addingTimeInterval(1.6))
    #expect(!r.isDone(now: t0.addingTimeInterval(1.6)))
    r.final(["Frase."], now: t0.addingTimeInterval(1.7))
    #expect(r.next(now: t0.addingTimeInterval(1.7)) == "Frase.")
}

@Test func ruleWithLeadingDotOnlyMatchesItself() {
    let v = Vocabulary(parsing: ".NET => dotnet\n")
    #expect(v.apply("Uso .NET e NET.") == "Uso dotnet e NET.")
    var w = Vocabulary(parsing: "")
    #expect(w.learn("alpha=>beta", "Gamma") == nil)
}
private func fixing(_ text: String, _ old: String, _ new: String, before: String = "") -> String? {
    correctEverywhere(text, before: before, old: old, new: new)
}

@Test func correctionSpreadsToEveryWholeWordOccurrence() {
    #expect(fixing("Sol no girassol, sol e SOL.", "Sol", "mar") == "mar no girassol, mar e mar.")
    #expect(fixing("o Any H Any\ne o any h any.", "Any H Any", " n8n ", before: "o ") == "o n8n\ne o n8n.")
    #expect(fixing("base e base", "base", "base azul") == "base azul e base azul")
    #expect(fixing("rio e Rio", "rio", "Rio") == "Rio e Rio")
    #expect(fixing("sol e sol", "sol", "$0 \\1 mar") == "$0 \\1 mar e $0 \\1 mar")
    #expect(fixing("sol, sol 😀 sol", "sol", "mar", before: "sol, sol 😀 ") == "mar, mar 😀 mar")
}

@Test func correctionLeavesUnsafeOccurrencesAlone() {
    #expect(fixing("rio e MAR", "rio", "mar") == "mar e MAR")
    #expect(fixing("bom dia. Que bom! Dia seguinte. Bom dia", "bom dia", "olá") == "olá. Que bom! Dia seguinte. olá")
    #expect(fixing("boa tarde. A comida estava boa, tarde demais", "boa tarde", "olá") == "olá. A comida estava boa, tarde demais")
    for word in ["guarda-sol", "guarda\u{2011}sol", "sol.pt", "eu@sol", "#sol", "d'sol", "d’sol", "sol’s", "https://loja.pt/?q=sol", "https://loja.pt/?sol=1"] {
        #expect(fixing("sol e \(word)", "sol", "lua") == "lua e \(word)")
    }
}

@Test func correctionWithNumbersChangesTheClickedPlaceOnly() {
    #expect(fixing("50 euros e 0,50 euros", "50 euros", "60 euros") == "60 euros e 0,50 euros")
    #expect(fixing("500 euros e 1 500 euros", "500 euros", "600 euros") == "600 euros e 1 500 euros")
    #expect(fixing("custa mil 5 e custa mil 5 000", "custa mil 5", "custa mil 6") == "custa mil 6 e custa mil 5 000")
    #expect(fixing("um sol, sol,sol", "sol", "mar", before: "um ") == "um mar, mar,mar")
}

@Test func correctionKeepsWhatWasAlreadyRight() {
    #expect(fixing("base e Base azul e base", "base", "base azul") == "base azul e Base azul e base azul")
    #expect(fixing("base e #base azul", "base", "#base azul") == "#base azul e #base azul")
    #expect(fixing("azul e base azul", "azul", "base azul") == "base azul e base azul")
    #expect(fixing("dia bom e bom dia bom", "dia bom", "bom dia") == "bom dia e bom dia bom")
    #expect(fixing("dia bom fim e bom dia bom dia bom fim", "dia bom fim", "bom dia bom") == "bom dia bom e bom dia bom dia bom fim")
}

@Test func correctionAlwaysChangesTheClickedPlaceOnly() {
    #expect(fixing("isto e aquilo e tudo", "e", "é", before: "isto e aquilo ") == "isto e aquilo é tudo")
    #expect(fixing("bem-estar e bem-estar", "bem-estar", "bem estar", before: "bem-estar e ") == "bem-estar e bem estar")
    #expect(fixing("mar e mar", "mar", "  ", before: "mar e ") == "mar e ")
    #expect(fixing("A base azul.", "base", "base azul", before: "A ") == "A base azul azul.")
}

@Test func correctionKeepsLineBreaksThePanelDoesNotShow() {
    #expect(fixing("bom\n\nDia e bom Dia", "bom Dia", "olá") == "olá e olá")
    #expect(fixing("um\n\nsol\n\ne sol", "sol", "mar", before: "um ") == "um\n\nmar\n\ne mar")
    #expect(fixing("Bom dia. O resultado foi bom\nDia 2: vamos.", "Bom dia", "Olá") == "Olá. O resultado foi bom\nDia 2: vamos.")
    #expect(fixing("outro texto", "sol", "mar") == nil)
}
