# whisper-ptt em Swift: painel flutuante, mais rapidez e dicionário que aprende

Issue: suardim/whisper-ptt#1 (decisões do grill no 1.º comentário). Protótipo: `docs/design/prototipos/2026-12-17-painel-flutuante.html`.

## Resumo

- A janela, as teclas e o ícone passam para Swift. O motor de voz de hoje fica, mas sempre carregado. As teclas mantêm-se: Command direito só com Whisper, Option direito com Whisper + Qwen.
- Ao carregar numa tecla, aparece uma barra escura em baixo no ecrã. Mostra o texto enquanto falas e se o Qwen está a rever.
- Clicas numa palavra mal ouvida e corriges. A app grava a correção no dicionário sozinha, com "Desfazer", e oferece "Substituir no texto".
- Mais rápido: o modelo deixa de recarregar a cada ditado e o Qwen revê enquanto ainda falas. Meta: o texto aparece até 1 s depois de largares o Command, ou 2 s depois do Option.
- Fica para a v2: gravação que se bloqueia sozinha, paragem quando te calas, aviso de tecla escorregada. O Python só se apaga depois de validares a versão Swift.

## Problem Statement

- Ícone da barra de menus some com fundo escuro. Causa por diagnosticar: o Python já usa imagem template, definida uma vez, com estado só por cor (`push-to-talk.py` `sf_symbol`, `_set_sf_icon`, `_set_state_tint`).
- Option lento. Medido 17/12/2026: Whisper num processo novo por ditado, recarrega o modelo (2,6 s para 18 s de áudio); Qwen `qwen3.5:2b` p50 1,8 s, p90 4,6 s, máx. 8 s (400 entradas de `refine-log.txt`). Ditado p50 72 palavras, p90 154 (`history.txt`).
- Não vê o texto enquanto fala nem se o Qwen trabalha.
- Palavras mal ouvidas repetem-se: `vocabulary.txt` só se edita à mão e ninguém o faz.

## Solution

App Swift nativa de menu bar, painel flutuante sem roubar foco. Whisper de hoje (`mlx_whisper`) num processo Python à parte, sempre carregado; ao vivo por re-transcrição da cauda ainda não fechada. Qwen revê frases já fechadas durante a fala. Correção de uma palavra no painel grava regra e termo no dicionário.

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
9. Tecla de ditado + outra tecla ou modificador (US-Intl, atalho, ⌘+Tab) cancela em silêncio. Exceção (22/12/2026): ⇧ direito bloqueia a gravação, como o 🔒; o ⇧ esquerdo cancela.
10. Ícone sempre visível.
11. Arranca no login e volta se crashar.

## Implementation Decisions

**Stack (tudo novo)**
- Swift 6 + SwiftPM, Command Line Tools, sem Xcode. Executável + `.app` montada por script: Info.plist com `CFBundleIdentifier` `com.suardim.whisper-ptt`, `LSUIElement`, `NSMicrophoneUsageDescription`. Instalada em `~/Applications/WhisperPTT.app`.
- Sem dependências Swift novas. Motor: worker Python (abaixo) com `mlx_whisper` e `mlx-community/whisper-large-v3-turbo`, já instalados e em cache (`~/.cache/huggingface`); nada a descarregar.
- Recusados (spike #3, PR #13): WhisperKit v1.1.1 (com prompt perde texto acima de 30 s; ~2× mais lento); mlx-swift (precisa do compilador Metal do Xcode); Parakeet (sem prompt; ver Out of Scope).
- Qwen: Ollama já existente (`/api/chat`, `qwen3.5:2b`, `think:false`, `temperature 0`, mesmo prompt de sistema do Python), `keep_alive: -1`, aquecido no arranque.
- Assinatura: certificado autoassinado "whisper-ptt local" (keychain de login, confiança para assinar código; pede a senha do Matheus uma vez). Porquê: com ad-hoc o macOS esquece as permissões a cada build.
- Áudio: a app grava com `AVAudioEngine` (16 kHz mono float32). Sem `rec`/sox. A permissão de microfone é da app (persiste entre builds com o certificado; provado no spike).
- Arranque: LaunchAgent `~/Library/LaunchAgents/com.suardim.whisper-ptt.plist`, `RunAtLoad`, `KeepAlive.SuccessfulExit=false`. Instância única por bundle id. Escrever o LaunchAgent pode precisar do "sim" do Matheus.
- Permissões: Input Monitoring (tap de escuta) e Acessibilidade (`CGEventPost`), ambas obrigatórias. Verificar com `CGPreflightListenEventAccess` e `AXIsProcessTrusted`; se faltar alguma, o painel e o menu dizem qual e abrem os Ajustes.

**Módulos**
- `PTTCore` (biblioteca pura, sem AppKit; única costura de teste):
  - `clean(text, isLast)`: porta de `clean_text` + `collapse_repetitions`. A remoção de alucinações finais só corre com `isLast`.
  - `similarity(a, b)`: palavras `\w+` em minúsculas, `CollectionDifference` da stdlib, `ratio = 2·(|a| − remoções)/(|a|+|b|)`. `refineGuard(raw, out)`: vazio, `< 0,8` ou contagem diferente de algum termo de negação, termo a termo (não, nunca, nem, nada, ninguém, jamais, not, never, no) dá raw (porquê: apagar um "não" passa nos 0,8 e inverte o sentido; #7). A mesma diferença marca as mudanças do Qwen.
  - `Vocabulary`: `parse`/`serialize`, `apply(text)`, `promptText(budgetChars)`, `learn(word, replacement) -> Learned?`, `undo(Learned)`.
  - `Session`: máquina de estados (abaixo), sem efeitos.
  - `stablePrefix(prev, cur)`: palavras iguais no início das duas hipóteses.
  - `closedSegments(prev, cur)`: tempos em amostras absolutas (ver Transcrição). Ignora segmentos de texto vazio. Emparelha, pela ordem e a partir do início, os segmentos de `cur` (exceto o último com texto) iguais em texto e fim (±0,3 s) aos de `prev`; para no primeiro que difere. Devolve os fechados e as duas hipóteses sem eles (porquê: um par com fins 4,20 s e 4,00 s ficava na hipótese anterior e travava o fecho seguinte).
  - `sentences(text)`: corte em `.?!` seguido de espaço.
- `App` (AppKit, sem testes automáticos): ícone, painel, tap de teclas, áudio, worker, Ollama, colar, ficheiros.
- `worker/transcribe.py` (Python, ~40 linhas): protocolo em **Worker**.

**Máquina de estados (`Session`)**
```
loading --1.º ready do worker--> idle      (só no arranque da app; tecla ignorada; painel "A preparar o modelo…")
idle --press(key)--> recording(key)
recording --keyDown ou flagsChanged de outro modificador--> idle   (cancelado, nada colado)
recording --release, premido <0,3 s--> idle
recording --release--> finalizing
finalizing --texto vazio--> idle ("Sem fala")
finalizing --desistiu--> idle              ("Ditado guardado" ou "Não consegui guardar"; nada colado)
finalizing(cmd) --texto--> pasting
finalizing(opt) --texto--> refining --fim ou prazo--> pasting
pasting --⌘V enviado--> pasted
pasting --app da frente mudou ou Auto-Type desligado--> copied   (só clipboard; sem "Substituir" nem edição)
copied --5 s--> idle
copied --press--> recording
pasted --clique numa palavra--> editing --Enter--> pasted | --Esc--> pasted
pasted --5 s sem rato por cima--> idle
pasted --press--> recording
finalizing/refining/pasting/editing --press--> ignorado
```
- `pasting` dura o atraso antes do ⌘V; não aceita cliques nem teclas (porquê: editar ou ditar antes do ⌘V colava texto trocado). O pid da app da frente confere-se imediatamente antes do `CGEventPost`.
- `editing` ignora as teclas de ditado (porquê: o Option direito escreve acentos US-Intl ao editar).
- O estado do worker (pronto, a reiniciar) é separado da `Session`. Gravar, largar e cancelar funcionam igual com o worker a reiniciar: a gravação continua sem texto ao vivo e o pedido final espera pelo `ready`. Cancelar apaga o áudio e o ficheiro do pedido.
- Estados sem desenho no protótipo (`loading`, "Sem fala", "Ditado guardado", "Copiado", permissões, erro do dicionário) são só texto na linha de estado.

**Teclas**
- `CGEventTap` só de escuta: `flagsChanged` (keycode 54 ⌘ direito, 61 ⌥ direito, 60 ⇧ direito só para bloquear; premir/largar pelos bits do dispositivo, confirmados nos headers do SDK), `keyDown`, `leftMouseDown`.
- Eventos da própria app marcados com `eventSourceUserData` e ignorados pelo tap. `keyDown` com o painel como janela-chave é ignorado; `leftMouseDown` fora do painel conta sempre.
- `tapDisabledByTimeout` → reativar de imediato.

**Worker**
- A app lança `<python> Contents/Resources/transcribe.py` no arranque (`Process` + pipes), com `HF_HUB_OFFLINE=1` (o modelo já está na cache; sem rede). `<python>` = `/Users/user/.pyenv/versions/3.11.9/bin/python3`, constante no código. `scripts/build-app.sh` copia `worker/transcribe.py` para `Contents/Resources/` antes de assinar.
- Protocolo: uma linha JSON UTF-8 por mensagem, `flush` a cada linha. stdout só leva JSON; stderr vai para `worker.log` na pasta de dados.
  - Arranque: carrega o modelo, aquece com 1 s de silêncio, escreve `{"ready":true}`.
  - Pedido: `{"id":n,"audio":"<ficheiro>","prompt":"...","language":null|"pt"|...}`. Ficheiro float32 little-endian (`<f4`), mono, 16 kHz, em `NSTemporaryDirectory()` (privado do utilizador), escrito antes e nunca alterado depois; a app apaga-o quando o pedido acaba com sucesso, quando o ditado é cancelado, quando é um pedido ao vivo descartado, ou ao desistir (o que se guarda em `falhados/` é o buffer inteiro, ver abaixo). Um `error` não o apaga, porque o reenvio precisa dele.
  - Resposta: `{"id":n,"text":"...","language":"pt","segments":[{"start":s,"end":s,"text":"..."}]}` (tempos relativos ao início do ficheiro), ou `{"id":n,"error":"..."}`. JSON inválido: `{"id":null,"error":"..."}`, e o worker continua.
  - Frases inventadas em silêncio: segmento de 20 s ou mais, até 3 palavras e sem pico de som (nível máximo ≤ 3× a mediana) não sai na resposta.
  - `np.fromfile(dtype='<f4')` → `mlx_whisper.transcribe(array, initial_prompt=prompt, language=language, condition_on_previous_text=False, path_or_hf_repo="mlx-community/whisper-large-v3-turbo")`. Um pedido de cada vez.
- Prazos: `ready` em 120 s; resposta em 10 s + duração do áudio. Passou: mata e relança.
- A app guarda no máximo um pedido ao vivo em curso e um pedido final pendente (o do ditado atual); não há fila. Worker morre ou passa o prazo: relança logo (a partir do 3.º falhanço seguido, espera 5 s entre tentativas); o pedido ao vivo descarta-se, o final reenvia-se no `ready`.
- Falhanço = morte, prazo ou `error` no pedido final. `error` com o worker vivo: reenvia logo o mesmo pedido. 4 falhanços seguidos do mesmo pedido final: desiste. O áudio inteiro do ditado (o buffer em memória, não o ficheiro do pedido, que em Cauda só tem o fim) vai para `falhados/<UUID>.f32` na pasta de dados; só depois de a escrita ser confirmada se apaga o temporário e se diz "Ditado guardado". Se a escrita falhar, o buffer fica em memória pelo UUID, o painel diz "Não consegui guardar o ditado" e o menu oferece "Tentar de novo" (nova transcrição ou nova escrita) até a app sair. Em ambos os casos, o menu mostra o erro do worker e nada se cola.
- Só a resposta ao pedido final ativo fecha o ditado e consome-se uma vez: Command → `pasting`; Option → `refining` e depois `pasting`. Cada ditado cola no máximo uma vez. Se a app da frente mudou desde que largou (pid), vai para `copied`: o texto fica no clipboard e o painel diz "Copiado".
- A app ao sair termina o worker. Worker órfão (stdin fechado) sai sozinho.

**Transcrição**
- Áudio acumulado em memória. `committed` = texto já fechado; `start` = amostra absoluta onde começa a cauda (0 ao começar). Cada pedido leva o UUID do ditado e guarda a sua origem (`start` no momento do pedido) e o seu comprimento. Tempos dos segmentos em amostras absolutas: `origem + round(t × 16000)`. Um segmento que acabe depois do fim do áudio enviado nunca fecha (o MLX pode devolver fins da janela com silêncio).
- Ao vivo: com o worker livre e ≥1 s de áudio novo desde o último pedido, pede a transcrição de `audio[start:]`. Uma resposta ao vivo só se aplica se for do ditado ativo e a `Session` estiver em `recording` (porquê: um parcial de um ditado cancelado entraria no seguinte). Com a resposta: `closedSegments(anterior, atual)` passam para `committed` e `start` avança para o fim absoluto do último fechado. Painel: `committed` + `stablePrefix` da cauda a branco, o resto a cinzento. Porquê só a cauda: re-transcrever o áudio todo custava 4 s aos 113 s (spike), e o tempo de cada pedido cresceria sem limite.
- Ao largar: ignora respostas ao vivo que ainda cheguem; espera pelo pedido em curso e pede a transcrição final de `audio[start:]`. Texto final = `committed` + texto final da cauda → `clean(isLast)` → `apply`.
- Idioma: automático até um pedido com ≥5 s de áudio devolver texto; esse `language` fixa-se para os pedidos seguintes do mesmo ditado (medido no #5: com 1 s de áudio o modelo deteta "ru", e forçar essa língua dá lixo e 6× mais tempo) (porquê: uma cauda curta ou com um termo inglês podia mudar a deteção). Novo ditado volta a automático.
- Prompt: `promptText(budgetChars)` monta histórico → termos manuais → termos aprendidos (do mais antigo ao mais recente) e corta pela frente, em fronteira de termo. Orçamento de 500 caracteres (o do Python; o `mlx_whisper` guarda os últimos 223 tokens e não corta texto com ele, provado no spike). Aprendidos no fim porque o Whisper guarda o fim de um prompt longo. Linhas do histórico passam por `apply` (porquê: um "Versel" antigo no histórico voltaria a puxar o erro). Com `condition_on_previous_text=False`, o prompt só vale na primeira janela de 30 s de cada pedido; com caudas curtas, isso cobre quase tudo.
- Modo da transcrição final, escolhido no 1.º passo do #5, antes de integrar o resto:
  - **Cauda** (o descrito acima). **Escolhido a 17/12** (métricas no #5: mediana 580–809 ms até 114 s; integral 1,9–2,9 s acima de 60 s).
  - Rede da Cauda: se o texto final da cauda tiver sinais de alucinação, refaz no modo Integral nesse ditado. Sinais: `collapseRepetitions` muda o texto, ou mais de 5 palavras por segundo de áudio da cauda. Porquê: numa de 11 corridas, uma cauda de 2,6 s entrou em repetição e perdeu a última frase. `timings.csv` regista `modo=integral` nesses casos.
  - Toque curto sem fala: num ditado com menos de 5 s, o detetor de sons do macOS (`SoundAnalysis`) ouve o áudio ao largar, sem esperar pelo pedido ao vivo em curso. Se a confiança ficar abaixo de 0,15 (menos de 1 s) ou de 0,3 (1 s ou mais) e nenhum bloco de 50 ms chegar a 0,02 RMS, acaba em "Sem fala" sem chamar o Whisper. Abaixo de 0,003 RMS é sempre "Sem fala", porque o detetor chega a dar 0,23 de confiança em silêncio puro. Se o som for mais alto, ou o detetor não responder em 1 s, transcreve sem dicionário. Porquê: com áudio quase vazio, o Whisper repete o dicionário que recebe no pedido; e o detetor sozinho perde palavras de uma sílaba.
  - Repetição sobre o mesmo áudio: se o Integral vai reenviar exatamente o áudio que já falhou, o pedido segue sem dicionário. Num ditado com menos de 5 s, se a segunda resposta também for uma repetição, acaba em "Sem fala".
  - **Integral** (reserva): o pedido final é o áudio todo e o texto final é só essa resposta; `committed` serve só para o painel. No Option, o Qwen ao vivo fica desligado e, ao largar, revê o texto final inteiro dentro do prazo que sobrar.
  - Prova (script com o worker real e gravações do Matheus fora do git; ≈18, 60 e 120 s; 3 repetições cada): simula a cadência ao vivo (pedido a cada 1 s de áudio novo) e larga com um pedido ao vivo em curso. Publica, por duração, espera, `final_ms` e soma, nos dois modos. Cauda aceita-se se: `similarity` ≥ 0,95 com o integral em todas; nenhuma palavra perdida ou duplicada nas junções (diff de palavras à volta de cada fronteira, sem contar pontuação nem maiúsculas); mediana de espera + `final_ms` ≤ 800 ms em cada duração, não no conjunto. Senão, integral; se o integral também passar os 800 ms, o Matheus decide antes de seguir (ver Latência).
- Latência: o que sobra ao largar é a cauda por fechar (normalmente alguns segundos) mais o pedido em curso. A meta de rapidez é a mediana dos ditados reais (`timings.csv`), qualquer duração. Se falhar, o Matheus decide (Parakeet, prazo, ou aceitar).

**Qwen incremental (só Option)**
- Durante a gravação, cada frase de `committed` que acabe em `.?!` → `clean(isLast:false)` → `apply` → Qwen, em fila série. `committed` já não muda, por isso a frase revista é final. Sem corte por número de palavras (porquê: juntar pedaços cortados a meio da frase cria pontuação errada).
- Só no modo Cauda; no modo Integral, o Qwen revê só o texto final inteiro (ver Modo).
- Ao largar, a referência é o texto final limpo (`committed` + cauda → `clean(isLast)` → `apply`), dividido em `sentences`. Cada frase reaproveita a revisão em cache se o texto for igual à chave; as outras vão ao Qwen. Assim, o que a limpeza final tirar (por exemplo, uma alucinação no fim) nunca volta por uma revisão antiga. Se a cauda final só chegar depois do prazo, o resto não vai ao Qwen e cola-se logo.
- Resultados por ditado, com chave = texto enviado ao Qwen; pedidos iguais não se repetem; respostas de um ditado já colado ou cancelado ignoram-se. Prazo global: largar + 1,5 s; no prazo, o resultado fixa-se, o que não estiver revisto segue em bruto e as respostas seguintes ignoram-se (troca consciente: o Python esperava até 8 s). Cada pedido passa por `refineGuard`.
- Junção: pedaços pela ordem, separados por um espaço.
- Painel em `refining`: texto em bruto e "Qwen a rever…". As marcas das mudanças aparecem quando a revisão acaba (= estado 2 do protótipo), antes de colar.
- Cada ditado recebe um UUID ao começar a gravar, igual em `refine-log.txt` e `timings.csv`; a hora de largar fica noutra coluna.
- Escrever `history.txt`, `refine-log.txt` ou `timings.csv` nunca bloqueia nem atrasa o colar: escreve-se depois do ⌘V ou da cópia (`copied`), e uma falha só vai para o `worker.log`. `copied` também entra no histórico e na contagem de `PRAZO`; em `timings.csv` fica com `total_ms` vazio.
- `refine-log.txt`: uma entrada por pedaço, no formato do Python mais `ditado=<id>`, com motivo `QWEN`, `FALLBACK` (guarda ou erro) ou `PRAZO` (passou o prazo, incluindo quando o prazo impediu o envio). A aceitação conta ditados com pelo menos um `PRAZO`, não pedaços.

**Colar**
- Como no Python: o clipboard fica com o texto e envia-se ⌘V por `CGEvent`. O atraso de 0,2 s fica constante e mede-se; baixa se não falhar. Antes de qualquer `CGEventPost`, o painel deixa de ser chave.
- `history.txt`: `[AAAA-MM-DD HH:MM:SS] texto`.
- `timings.csv` (novo): `ditado,largou,tecla,modo,duracao_s,espera_ms,final_ms,qwen_ms,total_ms`. `espera` = pedido ao vivo em curso ao largar; `final` = pedido final do modo em uso (cauda ou integral); `qwen` = só Option; `total` = do evento de largar até ao `CGEventPost` do ⌘V.

**Painel**
- `NSPanel` com `.nonactivatingPanel`, nível flutuante, `.canJoinAllSpaces` e `.fullScreenAuxiliary`, `becomesKeyOnlyIfNeeded = true`. Só fica chave ao editar uma palavra; Enter e Esc devolvem o foco à app anterior.
- Centrado em baixo do ecrã do rato, acima da Dock. Largura máx. 520 pt; cresce até 6 linhas e depois faz scroll para o fim.
- Fiel ao protótipo: material HUD escuro, cores do sistema (`systemRed` a gravar, `systemOrange` Qwen, `systemGreen` colado, accent a editar). Movimento só por opacidade; com `accessibilityReduceMotion`, nenhum.

**Aprender (`Vocabulary.learn(word, replacement)`)**
- Edita-se uma palavra clicada (como no protótipo); `replacement` pode ter várias palavras. Tira-se a pontuação da palavra clicada. No texto do painel, a correção muda de uma vez todas as ocorrências iguais (palavra ou trecho inteiro, sem distinguir maiúsculas), mesmo sem regra a aprender; se só mudou pontuação, ficou vazia, a palavra tem menos de 3 letras ("e" → "é") ou a forma certa já aparece por cima da errada ("base" → "base azul" com "base azul" no texto), muda só a clicada.
- Termo: `replacement` entra se tiver ≥4 letras e ainda não existir (sem distinguir maiúsculas).
- Regra `word => replacement`: só se `word` tiver ≥4 letras e for diferente sem contar maiúsculas (porquê: regras em palavras curtas, como "na"→"no", estragam outras frases). Já existe igual: nada. Existe `word => X` aprendida: passa a `replacement`. Existe `replacement => word` aprendida: é apagada (evita regras que se anulam); uma manual fica, e a aprendida ganha-lhe.
- Nada a aprender (curto ou igual): `nil`, sem "Aprendi".
- `Learned` guarda as linhas acrescentadas, alteradas e apagadas; `undo` repõe-nas.
- `apply`: numa só passagem, frases mais longas primeiro, palavra inteira, sem distinguir maiúsculas, com a capitalização de `replacement`. Uma regra aprendida ganha a uma manual com o mesmo `word`.

**Ficheiro do dicionário**
- Formato do `vocabulary.txt` atual + linhas `velho => novo`. A app só escreve na secção `# -- Aprendido --` no fim; as linhas manuais nunca se reescrevem.
- Antes de cada escrita, relê do disco (pode ter sido editado no TextEdit). Escrita atómica (temp + rename), na thread principal. Se falhar: "Não consegui gravar o dicionário", texto colado intacto.
- Dados em `~/Library/Application Support/whisper-ptt/` (`vocabulary.txt`, `history.txt`, `refine-log.txt`, `timings.csv`). Porquê: a app instalada não depende do repo nem suja o git.

**Substituir no texto**
- Ativo se: Auto-Type ligado; desde o colar, nenhum `keyDown` nem clique fora do painel (sem contar os da app nem os feitos no painel); mesma app à frente (pid); painel aberto.
- Ação: o painel deixa de ser chave, ⌘Z (desfaz o colar) e ⌘V com o texto corrigido. Atualiza o registo do que foi colado. Risco aceite: se o colar não entrou (campo só de leitura), o ⌘Z desfaz uma alteração anterior.
- Escondido nos terminais e no Orca (apps instaladas: `com.apple.Terminal`, `com.microsoft.VSCode`, `com.stablyai.orca`). Porquê: nos terminais o ⌘Z não desfaz o colar e o ⌘V duplicaria o texto; o Orca mistura terminais e chat.

**Ícone**
- Diagnóstico (#4, 17/12): o ícone só desaparece ao gravar. Suspeita: a cor de estado aplicada ao template torna-o invisível no macOS 26. Decisão do Matheus: não investigar mais, porque o painel mostra o estado.
- `NSStatusItem` com SF Symbol `mic.fill` template, definido uma vez e sempre igual: sem cor de estado nem troca de imagem (memória: trocar a imagem crashava). `autosaveName` definido.
- Menu: estado, último texto, Auto-Type on/off, abrir dicionário, abrir histórico, abrir pasta de dados, sair.

**Migração do Python**
- Versão Python de referência guardada no main (`4fedbfa`, #12).
- Script de instalação, a partir do repo:
  - copia `vocabulary.txt` e `history.txt` para a pasta de dados, se lá não existirem (correr 2× não duplica);
  - tira `start.command` dos Login Items;
  - mata `push-to-talk.py` e o `rec` órfão;
  - carrega o LaunchAgent.
- Desinstalar faz o inverso: descarrega o LaunchAgent, copia `vocabulary.txt` e `history.txt` de volta para o repo, repõe o Login Item e arranca o Python.
- Python e Swift nunca correm juntos (porquê: as teclas disparavam a dobrar).
- Apagar o Python: ticket final, só depois de o Matheus validar.

## Testing Decisions

- Costura principal: `PTTCore`, por `swift test`. Testa-se só o que entra e sai, sem mocks de AppKit.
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
  - `stablePrefix`, `closedSegments`, `sentences`: hipótese que encolhe, último segmento nunca fechado, origens diferentes entre os dois pedidos.
  - Prazo do Qwen: cauda que chega depois do prazo; resposta entre o prazo e o ⌘V ignorada.
  - `refineGuard`: "Eu não autorizo a transferência" → "Eu autorizo a transferência" dá raw; trocar um "não" por um segundo "nunca" também dá raw.
  - `closedSegments`: `[fala, vazio]` não fecha a fala; fim além do áudio enviado não fecha.
  - Parcial de um ditado cancelado A que chega com B a gravar: ignorado.
  - Option em Cauda: frase fechada "Teste." + cauda "Thanks for watching.": o texto final não traz o sufixo, com o Qwen a devolver a entrada e com o prazo passado.
  - Desistência com `start > 0` (4 erros no mesmo ditado): `falhados/<UUID>.f32` tem o áudio inteiro; com a escrita a falhar, o buffer fica disponível para "Tentar de novo".
  - Auto-Type desligado e mudança de app: linha em `history.txt`, `total_ms` vazio.
  - Falha ao escrever os registos: o texto cola na mesma.
  - `Session`: tecla e clique em `pasting` ignorados; `copied` sem "Substituir" nem edição; Auto-Type desligado vai para `copied`; Option em Integral passa por `refining`.
  - Worker: 4 `error` seguidos ao mesmo pedido final, depois de `ready`, levam a `falhados/`; o ficheiro existe em cada reenvio.
- Worker: `tests/test_worker.py` lança-o, envia JSON inválido e depois 1 s de silêncio; espera `ready`, `{"id":null,"error"}` e resposta ao pedido válido seguinte, sem o processo morrer. Depois, o mesmo pela `.app` assinada e instalada, com `HF_HUB_OFFLINE=1` (critério do #5). Corre com o Python do worker (usa o modelo real; lento, fora do `swift test`).
- Custo se a costura estiver errada: os erros de ligação (teclas, painel, áudio, worker) só aparecem no uso real e corrigem-se num ticket pequeno. Aceitável para um só utilizador.
- Aceitação manual (Matheus; o agente prepara os passos):
  - Qwen cortado pelo prazo: nos últimos 20 ditados com Option, contar os ditados com `PRAZO` no `refine-log.txt`. Se forem mais de 3, o Matheus decide se alarga o prazo.
  - Rapidez: mediana de `total_ms` dos últimos 20 ditados de cada tecla em `timings.csv` (média do 10.º e 11.º valores, por ordem). Sucesso: Command ≤ 1000 ms, Option ≤ 2000 ms.
  - Ícone: reproduzir a condição diagnosticada; o ícone vê-se.
  - Ao vivo: ao falar 10 s, o texto aparece antes de largar, com o fim a cinzento.
  - Painel: com o rato por cima, não fecha aos 5 s.
  - Foco: depois de Enter no painel, continuar a escrever no Notes sem clicar.
  - Aprender: ditar "Ollama" (não está no dicionário); se sair mal, corrigir no painel e ditar de novo; se sair certo, corrigir outra palavra para um termo inventado e confirmar que o ditado seguinte o traz. Sai "Ollama", e a regra está em `vocabulary.txt`. "Desfazer" remove-a.
  - Substituir: funciona no Notes; o botão não aparece no Orca nem no Terminal.
  - Bloquear: ⌥+⇧ direitos continua a gravar depois de largar; ⌥ direito outra vez cola.
  - Cancelar: ⌥ direito + ⇧ esquerdo, ⌘+Tab e ⌥ direito + letra não colam nada.
  - Crash: depois de `kill -9` à app, volta em ≤10 s; `kill -9` ao worker durante a gravação, ao largar e com o pedido final em curso: o ditado cola uma só vez em cada caso. Worker morto 4 vezes seguidas com um pedido final pendente: áudio em `falhados/`, nada colado.
  - Login: depois de sair e voltar a entrar na sessão, `pgrep -f push-to-talk.py` não devolve nada e a app Swift está a correr.

## Out of Scope

- v2: bloquear a gravação após 3 s; parar com o silêncio (o VAD da Orca é a ideia); confirmar com uma tecla; aviso de tecla escorregada.
- Parakeet v3 (o motor da Orca): mais rápido, sem prompt. Reavaliar se a meta de rapidez falhar.
- WhisperKit: reavaliar quando sair versão com a correção do filtro (commit `5f9cca623`), publicada há ≥7 dias.
- Mudar o modelo do Qwen; tokens do Qwen ao vivo; idioma fixo; sincronizar entre Macs; Voicebox-fix.
- Apagar o Python.

## Further Notes

- 17/12/2026: Command Line Tools reinstaladas (Swift 6.3.3), aprovado pelo Matheus. `swift build` funciona. `swift test` só com swift-testing (sem XCTest nas CLT), `platforms: [.macOS(.v14)]` ou mais, e as flags `-Xswiftc -F<CLT>/Library/Developer/Frameworks`, `-Xlinker -F` e `-rpath` para essa pasta e para `<CLT>/Library/Developer/usr/lib` (verificado num pacote mínimo: 1 teste passou). Ficam num `scripts/test.sh`.
- Spike #3 (PR #13, 17/12): WhisperKit compila só com as CLT, mas foi recusado (motivos na Stack). Ficam: `scripts/test.sh`, `scripts/make-cert.sh`, `scripts/build-app.sh`, certificado "whisper-ptt local" confiado, microfone persistente entre builds.
- Ícone: diagnóstico fechado (#4).
