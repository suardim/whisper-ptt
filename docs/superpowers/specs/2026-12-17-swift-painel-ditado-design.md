# whisper-ptt em Swift: painel flutuante, mais rapidez e dicionário que aprende

Issue: suardim/whisper-ptt#1 (decisões do grill no 1.º comentário). Protótipo: `docs/design/prototipos/2026-12-17-painel-flutuante.html`.

## Resumo

- A app passa de Python para Swift. As teclas mantêm-se: Command direito só com Whisper, Option direito com Whisper + Qwen.
- Ao carregar numa tecla, aparece uma barra escura em baixo no ecrã. Mostra o texto enquanto falas e se o Qwen está a rever.
- Clicas numa palavra mal ouvida e corriges. A app grava a correção no dicionário sozinha, com "Desfazer", e oferece "Substituir no texto".
- Mais rápido: o modelo fica carregado e o Qwen revê enquanto ainda falas. Meta: o texto aparece até 1 s depois de largares o Command, ou 2 s depois do Option.
- Fica para a v2: gravação que se bloqueia sozinha, paragem quando te calas, aviso de tecla escorregada. O Python só se apaga depois de validares a versão Swift.

## Problem Statement

- Ícone da barra de menus some com fundo escuro. Causa por diagnosticar: o Python já usa imagem template, definida uma vez, com estado só por cor (`push-to-talk.py` `sf_symbol`, `_set_sf_icon`, `_set_state_tint`).
- Option lento. Medido 17/12/2026: Whisper num processo novo por ditado, recarrega o modelo (2,6 s para 18 s de áudio); Qwen `qwen3.5:2b` p50 1,8 s, p90 4,6 s, máx. 8 s (400 entradas de `refine-log.txt`). Ditado p50 72 palavras, p90 154 (`history.txt`).
- Não vê o texto enquanto fala nem se o Qwen trabalha.
- Palavras mal ouvidas repetem-se: `vocabulary.txt` só se edita à mão e ninguém o faz.

## Solution

App Swift nativa de menu bar, painel flutuante sem roubar foco. Whisper em processo, sempre carregado, em streaming. Qwen revê frases já fechadas durante a fala. Correção de uma palavra no painel grava regra e termo no dicionário.

## User Stories

Ator: Matheus.
1. ⌘ direito premido → falar → largar → cola só com Whisper (ditar depressa).
2. Igual com ⌥ direito e Whisper + Qwen (pontuação e hesitações limpas).
3. Ver as palavras no painel enquanto fala, o incerto a cinzento (saber que ouve bem).
4. Ver "Qwen a rever…" e depois as mudanças marcadas (saber o que aconteceu).
5. Painel mostra "Colado" e fica 5 s; com o rato por cima, não fecha (tempo para corrigir).
6. Clicar numa palavra, escrever a certa, Enter: a app aprende sem abrir ficheiros.
7. "Desfazer" anula a aprendizagem.
8. "Substituir no texto" troca o texto já colado pelo corrigido.
9. Tecla de ditado + outra tecla ou modificador (US-Intl, atalho, acorde ⌥+⇧ do Voicebox, ⌘+Tab) cancela em silêncio.
10. Ícone sempre visível.
11. Arranca no login e volta se crashar.

## Implementation Decisions

**Stack (tudo novo)**
- Swift 6 + SwiftPM, Command Line Tools, sem Xcode. Executável + `.app` montada por script: Info.plist com `CFBundleIdentifier` `com.suardim.whisper-ptt`, `LSUIElement`, `NSMicrophoneUsageDescription`. Instalada em `~/Applications/WhisperPTT.app`.
- Única dependência nova: `https://github.com/argmaxinc/argmax-oss-swift` (ex-WhisperKit), tag `v1.1.1` (08/10/2026), `.product(name: "WhisperKit", package: "argmax-oss-swift")`, `Package.resolved` no git. Confirmado na fonte: `AudioStreamTranscriber` (actor; `init(..., audioProcessor:, decodingOptions:, ..., stateChangeCallback:)`), `DecodingOptions.promptTokens/usePrefillPrompt/detectLanguage`; `maxTokenContext = 224`; o descodificador guarda só o sufixo do prompt (`promptTokens.suffix(111)`) e cada token de prompt tira um token ao texto da janela.
- Modelo `openai_whisper-large-v3-v20240930_turbo_632MB` (CoreML). `downloadBase` = `~/Library/Application Support/whisper-ptt/models` (o padrão é `Documents/huggingface` e dispara o pedido de acesso a Documentos).
- Sem mlx-swift (precisa do compilador Metal do Xcode). Sem Parakeet (não aceita prompt; ver Out of Scope).
- Qwen: Ollama já existente (`/api/chat`, `qwen3.5:2b`, `think:false`, `temperature 0`, mesmo prompt de sistema do Python), `keep_alive: -1`, aquecido no arranque.
- Assinatura: certificado autoassinado "whisper-ptt local" (keychain de login, confiança para assinar código; pede a senha do Matheus uma vez). Porquê: com ad-hoc o macOS esquece as permissões a cada build.
- Arranque: LaunchAgent `~/Library/LaunchAgents/com.suardim.whisper-ptt.plist`, `RunAtLoad`, `KeepAlive.SuccessfulExit=false`. Instância única por bundle id. Escrever o LaunchAgent pode precisar do "sim" do Matheus.
- Permissões: Input Monitoring (tap de escuta) e Acessibilidade (`CGEventPost`), ambas obrigatórias. Verificar com `CGPreflightListenEventAccess` e `AXIsProcessTrusted`; se faltar alguma, o painel e o menu dizem qual e abrem os Ajustes.

**Módulos**
- `PTTCore` (biblioteca pura, sem AppKit; única costura de teste):
  - `clean(text, isLast)`: porta de `clean_text` + `collapse_repetitions`. A remoção de alucinações finais só corre com `isLast`.
  - `similarity(a, b)`: palavras `\w+` em minúsculas, `CollectionDifference` da stdlib, `ratio = 2·(|a| − remoções)/(|a|+|b|)`. `refineGuard(raw, out)`: vazio ou `< 0,8` dá raw. A mesma diferença marca as mudanças do Qwen.
  - `Vocabulary`: `parse`/`serialize`, `apply(text)`, `promptText(budgetChars)`, `learn(word, replacement) -> Learned?`, `undo(Learned)`.
  - `Session`: máquina de estados (abaixo), sem efeitos.
- `App` (AppKit, sem testes automáticos): ícone, painel, tap de teclas, WhisperKit, Ollama, colar, ficheiros.

**Máquina de estados (`Session`)**
```
loading --modelo pronto--> idle            (tecla ignorada; painel "A preparar o modelo…")
idle --press(key)--> recording(key)
recording --keyDown ou flagsChanged de outro modificador--> idle   (cancelado, nada colado)
recording --release, premido <0,3 s--> idle
recording --release--> finalizing
recording --300 s--> idle                  (watchdog)
finalizing --texto vazio--> idle ("Sem fala")
finalizing(cmd) --texto--> pasted
finalizing(opt) --texto--> refining --fim ou prazo--> pasted
pasted --clique numa palavra--> editing --Enter--> pasted | --Esc--> pasted
pasted --5 s sem rato por cima--> idle
pasted --press--> recording
finalizing/refining/editing --press--> ignorado
```
- `editing` ignora as teclas de ditado (porquê: o Option direito escreve acentos US-Intl ao editar).
- Estados sem desenho no protótipo (`loading`, "Sem fala", permissões, erro do dicionário) são só texto na linha de estado.

**Teclas**
- `CGEventTap` só de escuta: `flagsChanged` (keycode 54 ⌘ direito, 61 ⌥ direito; premir/largar pelos bits do dispositivo, confirmados nos headers do SDK), `keyDown`, `leftMouseDown`.
- Eventos da própria app marcados com `eventSourceUserData` e ignorados pelo tap. `keyDown` com o painel como janela-chave é ignorado; `leftMouseDown` fora do painel conta sempre.
- `tapDisabledByTimeout` → reativar de imediato.

**Transcrição**
- WhisperKit carregado uma vez. Um `AudioStreamTranscriber` novo por gravação (opções fixadas no `init`, com o prompt atual). O painel mostra `confirmed` a branco e `unconfirmed` a cinzento; a app guarda o último `State` do callback.
- Ao largar: ignorar callbacks seguintes, parar e esperar que a tarefa de streaming acabe. Depois, uma descodificação de `audioSamples` a partir do fim do último segmento confirmado. Texto final = confirmados + essa descodificação → `clean(isLast)` → `apply`.
- Prompt: `promptText(budgetChars)` monta histórico → termos manuais → termos aprendidos (do mais antigo ao mais recente) e corta pela frente, em fronteira de termo, até ao orçamento. A app corta, para o WhisperKit nunca cortar (ele guarda o fim, onde ficam os aprendidos). Orçamento inicial de 200 caracteres (cerca de 50 tokens), afinado no spike. Linhas do histórico passam por `apply` (porquê: um "Versel" antigo no histórico voltaria a puxar o erro).
- Idioma automático, como hoje.

**Qwen incremental (só Option)**
- Durante a gravação, cada frase confirmada que acabe em `.?!` → `clean(isLast:false)` → `apply` → Qwen, em fila série. Sem corte por número de palavras (porquê: juntar pedaços cortados a meio da frase cria pontuação errada).
- Ao largar, o resto vai ao Qwen. Prazo global: largar + 1,5 s; o que não estiver revisto segue em bruto (troca consciente: o Python esperava até 8 s). Cada pedido passa por `refineGuard`.
- Junção: pedaços pela ordem, separados por um espaço.
- Painel em `refining`: texto em bruto e "Qwen a rever…". As marcas das mudanças aparecem quando a revisão acaba (= estado 2 do protótipo), antes de colar.
- `refine-log.txt`: uma entrada por pedaço, no formato do Python, com motivo `QWEN`, `FALLBACK` (guarda ou erro) ou `PRAZO` (passou o prazo).

**Colar**
- Como no Python: o clipboard fica com o texto e envia-se ⌘V por `CGEvent`. O atraso de 0,2 s fica constante e mede-se; baixa se não falhar. Antes de qualquer `CGEventPost`, o painel deixa de ser chave.
- `history.txt`: `[AAAA-MM-DD HH:MM:SS] texto`.
- `timings.csv` (novo): `data,tecla,ms`, em que `ms` = do evento de largar até ao `CGEventPost` do ⌘V.

**Painel**
- `NSPanel` com `.nonactivatingPanel`, nível flutuante, `.canJoinAllSpaces` e `.fullScreenAuxiliary`, `becomesKeyOnlyIfNeeded = true`. Só fica chave ao editar uma palavra; Enter e Esc devolvem o foco à app anterior.
- Centrado em baixo do ecrã do rato, acima da Dock. Largura máx. 520 pt; cresce até 6 linhas e depois faz scroll para o fim.
- Fiel ao protótipo: material HUD escuro, cores do sistema (`systemRed` a gravar, `systemOrange` Qwen, `systemGreen` colado, accent a editar). Movimento só por opacidade; com `accessibilityReduceMotion`, nenhum.

**Aprender (`Vocabulary.learn(word, replacement)`)**
- Edita-se uma palavra clicada (como no protótipo); `replacement` pode ter várias palavras. Tira-se a pontuação da palavra clicada.
- Termo: `replacement` entra se tiver ≥4 letras e ainda não existir (sem distinguir maiúsculas).
- Regra `word => replacement`: só se `word` tiver ≥4 letras e for diferente sem contar maiúsculas (porquê: regras em palavras curtas, como "na"→"no", estragam outras frases). Já existe igual: nada. Existe `word => X` aprendida: passa a `replacement`. Existe `replacement => word` aprendida: é apagada (evita regras que se anulam); uma manual fica, e a aprendida ganha-lhe.
- Nada a aprender (curto ou igual): `nil`, sem "Aprendi".
- `Learned` guarda as linhas acrescentadas, alteradas e apagadas; `undo` repõe-nas.
- `apply`: numa só passagem, frases mais longas primeiro, palavra inteira, sem distinguir maiúsculas, com a capitalização de `replacement`. Uma regra aprendida ganha a uma manual com o mesmo `word`.

**Ficheiro do dicionário**
- Formato do `vocabulary.txt` atual + linhas `velho => novo`. A app só escreve na secção `# -- Aprendido --` no fim; as linhas manuais nunca se reescrevem.
- Antes de cada escrita, relê do disco (pode ter sido editado no TextEdit). Escrita atómica (temp + rename), na thread principal. Se falhar: "Não consegui gravar o dicionário", texto colado intacto.
- Dados em `~/Library/Application Support/whisper-ptt/` (`vocabulary.txt`, `history.txt`, `refine-log.txt`, `timings.csv`, `models/`). Porquê: a app instalada não depende do repo nem suja o git.

**Substituir no texto**
- Ativo se: Auto-Type ligado; desde o colar, nenhum `keyDown` nem clique fora do painel (sem contar os da app nem os feitos no painel); mesma app à frente (pid); painel aberto.
- Ação: o painel deixa de ser chave, ⌘Z (desfaz o colar) e ⌘V com o texto corrigido. Atualiza o registo do que foi colado. Risco aceite: se o colar não entrou (campo só de leitura), o ⌘Z desfaz uma alteração anterior.
- Escondido nos terminais e no Orca (apps instaladas: `com.apple.Terminal`, `com.microsoft.VSCode`, `com.stablyai.orca`). Porquê: nos terminais o ⌘Z não desfaz o colar e o ⌘V duplicaria o texto; o Orca mistura terminais e chat.

**Ícone**
- 1.º ticket: diagnosticar com `diagnosing-bugs` e reproduzir o relato (fundo escuro, barra de menus cheia). Suspeitas: ícone escondido atrás do notch (cerca de 15 apps no arranque) ou a regra de ícones por app do macOS 26. A correção depende da causa.
- `NSStatusItem` com SF Symbol `mic.fill` template, definido uma vez; o estado muda só a cor (memória: trocar a imagem crashava). `autosaveName` definido.
- Menu: estado, último texto, Auto-Type on/off, abrir dicionário, abrir histórico, abrir pasta de dados, sair.

**Migração do Python**
- Antes de começar: as alterações por commitar no checkout principal (`push-to-talk.py` com Option/Qwen, `start.command`, `tests/test_cleaning.py`, `vocabulary.txt`) entram num commit próprio.
- Script de instalação, a partir do repo:
  - copia `vocabulary.txt` e `history.txt` para a pasta de dados, se lá não existirem (correr 2× não duplica);
  - tira `start.command` dos Login Items;
  - mata `push-to-talk.py` e o `rec` órfão;
  - carrega o LaunchAgent.
- Desinstalar faz o inverso: descarrega o LaunchAgent, copia `vocabulary.txt` e `history.txt` de volta para o repo, repõe o Login Item e arranca o Python.
- Python e Swift nunca correm juntos (porquê: as teclas disparavam a dobrar).
- Apagar o Python: ticket final, só depois de o Matheus validar.

## Testing Decisions

- Costura única: `PTTCore`, por `swift test`. Testa-se só o que entra e sai, sem mocks de AppKit.
  - `clean`: os casos de `tests/test_cleaning.py` portados 1:1; `isLast:false` não corta alucinações.
  - `similarity`/`refineGuard`: os casos do Python (tradução rejeitada, pontuação e maiúsculas ignoradas, vazio dá raw).
  - `Vocabulary`:
    - termo e regra criados;
    - regra curta não criada, termo curto não criado;
    - duplicado não se duplica; a mais recente manda; `B⇒A` apaga `A⇒B`;
    - `undo` repõe o ficheiro byte a byte;
    - `apply`: palavra inteira, frase longa primeiro, capitalização, aprendida ganha a manual;
    - `promptText`: corta pela frente, aprendidos no fim, histórico passa por `apply`.
  - `Session`: cada transição da tabela.
- Custo se a costura estiver errada: os erros de ligação (teclas, painel, WhisperKit) só aparecem no uso real e corrigem-se num ticket pequeno. Aceitável para um só utilizador.
- Aceitação manual (Matheus; o agente prepara os passos):
  - Qwen cortado pelo prazo: nos últimos 20 ditados com Option, contar os `PRAZO` no `refine-log.txt`. Se forem mais de 3, o Matheus decide se alarga o prazo.
  - Rapidez: mediana dos últimos 20 ditados de cada tecla em `timings.csv` (média do 10.º e 11.º valores, por ordem). Sucesso: Command ≤ 1000 ms, Option ≤ 2000 ms.
  - Ícone: reproduzir a condição diagnosticada; o ícone vê-se.
  - Ao vivo: ao falar 10 s, o texto aparece antes de largar, com o fim a cinzento.
  - Painel: com o rato por cima, não fecha aos 5 s.
  - Foco: depois de Enter no painel, continuar a escrever no Notes sem clicar.
  - Aprender: ditar "Ollama" (não está no dicionário); se sair mal, corrigir no painel e ditar de novo; se sair certo, corrigir outra palavra para um termo inventado e confirmar que o ditado seguinte o traz. Sai "Ollama", e a regra está em `vocabulary.txt`. "Desfazer" remove-a.
  - Substituir: funciona no Notes; o botão não aparece no Orca nem no Terminal.
  - Cancelar: ⌥+⇧ direitos (acorde do Voicebox), ⌘+Tab e ⌥ direito + letra não colam nada.
  - Crash: depois de `kill -9`, a app volta em ≤10 s.
  - Login: depois de sair e voltar a entrar na sessão, `pgrep -f push-to-talk.py` não devolve nada e a app Swift está a correr.

## Out of Scope

- v2: bloquear a gravação após 3 s; parar com o silêncio (o VAD da Orca é a ideia); confirmar com uma tecla; aviso de tecla escorregada.
- Parakeet v3 (o motor da Orca): mais rápido, sem prompt. Reavaliar se a meta de rapidez falhar.
- Mudar o modelo do Qwen; tokens do Qwen ao vivo; idioma fixo; sincronizar entre Macs; Voicebox-fix.
- Apagar o Python.

## Further Notes

- 17/12/2026: Command Line Tools reinstaladas (Swift 6.3.3), aprovado pelo Matheus. `swift build` funciona. `swift test` só com swift-testing (sem XCTest nas CLT), `platforms: [.macOS(.v14)]` ou mais, e as flags `-Xswiftc -F<CLT>/Library/Developer/Frameworks`, `-Xlinker -F` e `-rpath` para essa pasta e para `<CLT>/Library/Developer/usr/lib` (verificado num pacote mínimo: 1 teste passou). Ficam num `scripts/test.sh`.
- 1.º ticket (spike):
  - `swift build` + `swift test` num pacote mínimo;
  - compilar o WhisperKit só com as Command Line Tools;
  - carregar o modelo 632MB e transcrever um WAV real em PT com prompt, para medir a latência e a truncagem e fixar o orçamento do prompt (o modelo é a variante comprimida, e o Python usa o turbo completo do MLX);
  - criar e confiar o certificado;
  - diagnosticar o ícone.

  Se o WhisperKit não compilar ou ficar abaixo da qualidade do Python, para e volta ao Matheus.
