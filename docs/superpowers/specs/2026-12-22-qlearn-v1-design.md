# QLEARN v1 — agente Q-Learning com cérebro em DLL Rust — desenho

Data: 22/12/2026
Nome do robô: **QLEARN** (usuário, 22/12/2026).
Pasta alvo: `INTERNACIONAL/QLEARN - v1/`.
Primeiro preset: **BTCUSD M15** (usuário, 22/12/2026).

## 1. Intenção e o porquê

O usuário assistiu ao vídeo "¿Puede un Bot aprender a tradear solo? Q-Learning Paso a
Paso" (Ignacio Ayago, Trading con Bots) e quer **o robô do vídeo, sem a plataforma do
vídeo** (Stratos/Strata). Os robôs da casa até aqui são de regras fixas e, quando
otimizados, os melhores passes perdem fora do período (OTELO v2, ver memória). A aposta
é um agente que **aprende com a experiência e se adapta ao regime de mercado**.

Pedidos explícitos do usuário (22/12/2026):

1. **Seguir o vídeo**: a tabela Q decide sozinha (não é filtro de uma estratégia da casa).
2. **Aprender no backtest do MT5 e na conta demo**, sabendo **diferenciar** de onde veio
   cada aprendizado.
3. **Na conta real, aplicar tudo o que aprendeu.**
4. **Alto desempenho**: o cérebro em **Rust**, numa DLL chamada pelo EA MQL5
   ("cérebro em DLL Rust", escolhido entre três caminhos — ver §5).
5. **Combinação na conta real**: média **ponderada pelo número de trades**, com a demo
   valendo mais que o backtest (escolhida a opção 2 de 3 — ver §6.6).

A IA "Jev" (modelo de decisão via API) foi considerada e **descartada**: 70–500 ms por
chamada via rede, não funciona no Testador (WebRequest bloqueado) e faria a conta real
decidir por algo diferente do que foi aprendido.

## 2. O que o vídeo descreve (base do desenho)

- **Tabela Q 100 × 4**: 100 estados de mercado × 4 ações (0 manter, 1 comprar,
  2 vender, 3 fechar). Cada célula = valor Q, atualizado a cada decisão, considerando
  também o ganho futuro.
- **10 regimes**: tendência de alta calma / normal / volátil; tendência de baixa calma /
  normal / volátil; lateral calmo; lateral volátil; caos volátil sem direção; transição.
- **Indicadores**: médias móveis (direção), ADX(14) com níveis 20/25 (força), ATR(14) e
  NATR % comparado à sua média (volatilidade), RSI(14) 30/70 (momentum), Bollinger(20, 2).
  **Sempre na barra fechada (shift 1).**
- **Codificação de estado**: tendência + volatilidade + momentum → um número 0–99.
- **Recompensa**: lucro → positiva, suavizada por **raiz quadrada**; prejuízo → penalidade
  **maior** que a recompensa equivalente; relação risco/retorno **> 1,5 → × 1,25**.
- **SL / TP / lote por regime**: tendência calma = stop curto, alvo longo; tendência
  volátil = os dois mais largos e lote menor; lateral = alvo e stop curtos; caos = stop
  largo, lote bem menor, opera menos; transição = normal com lote um pouco menor.
  SL e TP saem do ATR (SL = 1 × ATR; TP = 2 × ATR para 1:2).
- **Pausa automática** se: drawdown passa do limite; acerto abaixo do mínimo (com número
  mínimo de trades); fator de lucro abaixo do mínimo. A pausa **avisa**; quem retoma é o
  usuário.
- **ε-greedy**: com probabilidade ε ação aleatória; senão a melhor da tabela. ε começa
  alto e decai.
- **Gravação em arquivo .bin**: tabela, ε, episódios, recompensa acumulada; identificado
  pelo magic number; sobrevive a reinício e queda de energia.

O vídeo **não dá** as fórmulas (codificação de estado, α, γ, limites). Onde este
desenho precisou preencher, está marcado **[decisão de projeto]**.

## 3. Metas, não-metas, anti-metas

**Metas**
- EA MQL5 + DLL Rust que reproduzem o mecanismo do vídeo, um gráfico por ativo
  (`_Symbol`, timeframe do gráfico).
- Aprendizado separado por **fonte**: `backtest`, `demo`, `real`.
- Treinador offline em Rust que pré-treina sobre histórico exportado do MT5 muito mais
  rápido que o Testador.
- Tabela auditável: ferramenta que exporta a tabela (por fonte e combinada) para CSV.
- Backtest rápido: nada caro por tick (ver §9).

**Não-metas (v1)**
- Rede neural, LLM, Jev, qualquer chamada de internet.
- Vários ativos num gráfico; cesta.
- MQL5 Cloud Network (não roda DLL). Só Testador local / cópia portátil.
- Retomada automática da pausa.
- Ajustar SL/TP/lote por aprendizado (no vídeo é regra por regime, não aprendido).

**Anti-metas (falha mesmo que "funcione")**
- Conta real fazendo **escolha aleatória** (ε > 0 no real).
- Conta real **alterando a tabela que decide**.
- **Otimização gravando aprendizado** (passes paralelos com parâmetros diferentes
  corromperiam o arquivo).
- Misturar tabelas aprendidas com **configurações diferentes** de indicadores/limiares
  (o "estado 37" passa a significar outra coisa).
- Divergência entre o cérebro do EA e o do treinador (por isso o mesmo código Rust).
- Aprender e conferir no **mesmo período** e chamar isso de resultado.
- Conta netting (casa opera só hedging: o `OnInit` recusa netting).

## 4. Restrições do ambiente

- MT5 64 bits, corretora XM (ver memória "XM: armadilhas do Testador": fuso europeu,
  ouro = GOLD, logs de GB, `.ex5` novo só indexa no boot, cópia portátil `C:\tmp\xm2`).
- Rust 1.98.1, toolchain `stable-x86_64-pc-windows-msvc` já instalado.
- DLL exige "Permitir importação de DLL" no EA e no Testador.
- O Testador **bloqueia WebRequest** — irrelevante aqui (nada de rede).
- Na otimização os passes rodam em paralelo em agentes separados.

## 5. Caminhos considerados

| Caminho | Como | Prós | Contras |
|---|---|---|---|
| 1. Tudo em MQL5 | Tabela, regras e arquivo no EA | Simples; roda em qualquer Testador, inclusive nuvem | Sem Rust; sem pré-treino rápido |
| **2. Cérebro em DLL Rust (escolhido)** | Lógica de aprendizado numa crate Rust; o EA só lê indicadores, chama a DLL na barra fechada e executa; o treinador offline usa a **mesma crate** | Uma única implementação do cérebro para backtest, demo, real e treino; pré-treino em massa rápido | Exige "Permitir DLL"; sem nuvem MQL5 (a casa não usa) |
| 3. EA MQL5 + treinador Rust separados | Lógica escrita duas vezes | — | As duas versões se desencontram; o treinado não bate com o executado |

Rust **dentro** do EA quase não acelera (a tabela tem 1.200 números); o ganho real é o
treinador offline. O caminho 2 foi escolhido pelo usuário.

## 6. Desenho

### 6.1 Divisão de responsabilidades

**EA MQL5 (`estrategia/QLEARN.mq5`)** — corpo:
- cria os handles dos indicadores, lê os valores da **barra fechada** a cada nova barra;
- detecta o ambiente (§6.5) e passa à DLL;
- executa a ação devolvida pela DLL (abre com SL/TP no servidor, fecha);
- informa à DLL o fechamento de cada trade (resultado em pontos e risco inicial em pontos);
- recusa netting no `OnInit`; aviso e notificação quando a DLL pausa.

**DLL Rust (`cerebro/`, crate `cdylib`)** — cérebro:
- classifica o regime e codifica o estado a partir dos **valores brutos** dos indicadores;
- escolhe a ação (ε-greedy sobre a tabela da fonte ativa ou combinada);
- calcula os multiplicadores de SL/TP/lote do regime;
- calcula a recompensa e atualiza a tabela;
- mantém a pausa automática;
- lê e grava os arquivos `.bin`, com trava contra uso simultâneo.

O EA **não** classifica nem codifica nada: quem faz é a DLL, para o treinador usar
exatamente o mesmo código. Os indicadores, porém, são **calculados pelo MT5** (no EA e
no exportador), para não depender de reimplementar ADX/ATR do MT5 em Rust.

### 6.2 Regimes **[decisão de projeto]**

Entradas (barra fechada): EMA rápida, EMA lenta, fechamento, ADX, ATR, RSI, Bollinger
superior/inferior, e a média do NATR nas últimas `InpJanelaVol` barras (100).

- `razaoVol = NATR / média(NATR)`: calma < 0,8 ≤ normal ≤ 1,3 < volátil (limiares em input).
- Direção: alta se EMA rápida > EMA lenta **e** fechamento > EMA lenta; baixa no espelho;
  senão "sem direção".
- Regime:
  - ADX ≥ 25 e direção definida → tendência (alta/baixa) × (calma/normal/volátil): 0–5.
  - ADX < 20 e razaoVol ≤ 1,3 → 6 lateral calmo.
  - ADX < 20 e 1,3 < razaoVol ≤ 1,8 e fechamento dentro das Bollinger → 7 lateral volátil.
  - ADX < 20 e (razaoVol > 1,8 ou fechamento fora das Bollinger) → 8 caos.
  - qualquer outro caso (ADX entre 20 e 25, ou ADX ≥ 25 sem direção) → 9 transição.

### 6.3 Estado **[decisão de projeto]**

`estado = regime × 10 + faixaRSI`, com `faixaRSI = min(9, floor(RSI / 10))`.
Tendência e volatilidade vêm do regime; momentum vem do RSI. 10 × 10 = 100 estados,
legível na auditoria ("estado 37 = tendência de baixa calma, RSI 70–80").

### 6.3b Três tabelas por lado da posição (usuário, 22/12/2026)

A tabela do vídeo não sabe se o robô está comprado, vendido ou sem posição: "fechar" no estado
37 misturaria fechar compra com fechar venda, e "manter" misturaria ficar de fora com segurar
um trade. Por isso há **três cópias da tabela 100 × 4**, uma por lado: **sem posição,
comprado, vendido** (Q[lado][estado][ação], 1.200 células). Os 100 estados e as 4 ações
continuam os do vídeo. A combinação de §6.6 e o hash valem célula a célula, iguais.

### 6.4 Ações, decisão e atualização **[decisão de projeto]**

- Uma posição por robô (magic). Decisão **só na abertura de nova barra** do timeframe
  do gráfico.
- Ações válidas: lado sem posição → {manter, comprar, vender}; comprado ou vendido → {manter, fechar}.
  Ação inválida escolhida na exploração é sorteada só entre as válidas; na explotação, a
  melhor **entre as válidas**. Empate → manter.
- Regime caos: comprar/vender só se `Q(ação) > Q(manter) + InpMargemCaos` (o vídeo diz
  "opera menos").
- Atualização Q clássica a cada passo:
  `Q(s,a) ← Q(s,a) + α · (r + γ · max_a' Q(s',a') − Q(s,a))`, α = 0,10, γ = 0,95 (inputs).
  `r = 0` nos passos sem fechamento; no passo em que o trade fecha (por SL, TP ou ação
  fechar), `r` = recompensa do trade (§6.7). Fechamento por SL/TP entre barras é
  creditado ao passo da barra em que ocorreu.
- **ε**: `ε = max(ε_min, ε_inicial · decaimento^episódios)`, episódio = trade fechado.
  Padrões: backtest 0,5 / 0,05 / 0,995; demo começa em `InpEpsilonDemo` (0,2) porque já
  **decide** pela tabela combinada, que contém o backtest.
- Risco conhecido: com `r = 0` em "manter" e penalidade maior nas perdas, o agente pode
  aprender a **não operar**. O relatório de avaliação deve mostrar o nº de trades.

### 6.5 Ambientes e fontes

| Ambiente (detecção) | Fonte que grava | Tabela que decide | ε | Grava? | Pausa |
|---|---|---|---|---|---|
| Otimização (`MQL_OPTIMIZATION`) | nenhuma | backtest | 0 | **nunca** | desligada |
| Testador, modo **APRENDER** (`MQL_TESTER` + input) | `backtest` | backtest | decai | sim | desligada (input) |
| Testador, modo **AVALIAR** | nenhuma | **combinada** (igual ao real) | 0 | não | ligada |
| Conta demo / concurso (`ACCOUNT_TRADE_MODE`) | `demo` | **combinada** | decai (demo) | sim | ligada |
| Conta real | `real` (só registro) | **combinada, do pacote** (§6.12) | **0** | só o registro | ligada |

- No real, o arquivo `real` guarda a lista de trades e o estado da pausa; **não** é usado
  para decidir. Serve para a pausa e para auditoria.
- Na demo, a tabela `demo` **começa vazia** (Q = 0, N = 0) e só recebe atualizações de
  trades da demo. **[decisão de projeto]** No alvo da atualização, o termo
  `max_a' Q(s',a')` é lido da tabela **combinada** (senão a demo leria 0 em quase todo
  estado por muito tempo e puxaria para "manter"); a atualização é gravada só em Q_d/N_d.
  Assim N_d conta apenas experiência da demo e a fórmula de §6.6 não conta o backtest
  duas vezes.
- **[decisão de projeto]** Modo AVALIAR decide por `InpTabelaAvaliar` = **BACKTEST**
  (padrão) ou COMBINADA. O padrão é só backtest porque a demo aprende em dados recentes,
  que costumam cair dentro do período de avaliação.
- **[decisão de projeto]** O EA da demo **relê** o arquivo `backtest`, sem trava e só para leitura, quando a data de modificação muda, checado no
  máximo uma vez por barra; hash diferente na releitura → mantém a tabela anterior e avisa.
- **[decisão de projeto]** A chave do arquivo usa `InpChaveSimbolo` (padrão: `_Symbol`),
  para o caso de a conta real e a demo nomearem o ativo com sufixos diferentes.
- Real sem pacote válido (§6.12) → `OnInit` falha com mensagem.
- Modo AVALIAR serve para conferir o aprendizado num **período não visto**.

### 6.6 Combinação backtest + demo (escolha do usuário: opção 2)

Por célula: `Q = (N_b·Q_b + w·N_d·Q_d) / (N_b + w·N_d)`; se `N_b + w·N_d = 0`, Q = 0.
`N` = número de atualizações daquela célula na fonte (para comprar/vender, igual ao nº de
trades abertos naquele estado). `w = InpPesoDemo`, padrão **3**.

### 6.7 Recompensa

Em múltiplos de risco (R), para valer em qualquer ativo: `R = resultado_pts / risco_pts`
(risco = distância inicial do SL; resultado líquido de spread/comissão/swap).
- Ganho: `r = sqrt(R)`; se `R > 1,5`: `r × 1,25`.
- Perda: `r = −k · sqrt(|R|)`, `k = InpPesoPerda` = 1,5 **[decisão de projeto]**.

### 6.8 SL / TP / lote por regime **[decisão de projeto; valores em input]**

Base: SL = `InpKSL`(1,0) × ATR; TP = `InpKTP`(2,0) × ATR; lote pelo risco `InpRiscoPct`
(1% do saldo) até o SL. Multiplicadores (SL, TP, lote):

| Regime | SL | TP | Lote |
|---|---|---|---|
| Tendência calma | 0,8 | 1,5 | 1,0 |
| Tendência normal | 1,0 | 1,0 | 1,0 |
| Tendência volátil | 1,5 | 1,5 | 0,5 |
| Lateral calmo / volátil | 0,8 | 0,6 | 1,0 / 0,7 |
| Caos | 1,5 | 1,0 | 0,3 |
| Transição | 1,0 | 1,0 | 0,8 |

Lote arredondado ao passo do ativo; abaixo do mínimo → não opera (não força o mínimo).

### 6.9 Pausa automática

Sobre os últimos `InpJanelaPausa` (30) trades da **fonte ativa**: pausa se drawdown dos
trades fechados > `InpDDMaxPct`; ou, com ≥ `InpMinTradesPausa` (20) trades, acerto <
`InpAcertoMin` ou fator de lucro < `InpPFMin`. Pausado = não abre; a posição aberta segue
com SL/TP. A pausa e o motivo ficam gravados no arquivo (sobrevive a reinício). Só sai
com `InpLiberarPausa = true` no próximo `OnInit`. Aviso: `Alert` + `SendNotification`.

### 6.10 Arquivos

`<CommonData>\Files\QLEARN\<símbolo>_<tf>_<magic>_<fonte>.bin` (o EA passa
`TERMINAL_COMMONDATA_PATH` à DLL). Conteúdo: assinatura + versão do formato; **hash da
configuração** (períodos, limiares, versão da codificação de estado); símbolo e tf;
Q[3][100][4] (f64); N[3][100][4] (u32); ε; episódios (separando treinador offline e Testador);
recompensa acumulada; pausa + motivo; últimos 200 trades (R, pontos, horário).

- Gravação **atômica** (arquivo temporário + renomear) após cada trade fechado e no
  `OnDeinit`.
- Hash diferente → **não mistura**: em modo de aprendizado, o arquivo antigo vira `.bak`
  e começa um novo (com aviso); em AVALIAR e no real, `OnInit` falha.
- **O que entra no hash [decisão de projeto]**: o que muda o significado do estado ou da
  recompensa — períodos dos indicadores, limiares de regime e de RSI, versão da
  codificação, `InpPesoPerda` e o bônus de R/R. **Fora do hash**: risco %, multiplicadores
  de SL/TP/lote, pausa, ε, α, γ, peso da demo. A otimização serve para ajustar só esses
  inputs de fora; um passe que mude um input do hash falha no `OnInit` com
  `INIT_PARAMETERS_INCORRECT` e mensagem clara.
- **Trava**: arquivo `.lock` exclusivo por fonte. Se já travado (dois gráficos iguais,
  dois backtests ao mesmo tempo), a instância segue **sem gravar** e avisa.

### 6.11 Exportador e treinador offline

- **Script MQL5 `exportar`**: para símbolo, tf e período, grava CSV com, por barra do tf:
  horário, OHLC, spread e **os mesmos indicadores do EA** (mesmos handles e parâmetros,
  shift 1); e as barras M1 do período para resolver SL/TP dentro da barra.
- **Binário Rust `treinar`** (mesma crate): repete o período por `--epocas`, decide com o
  mesmo cérebro, entra na abertura da barra seguinte com spread, resolve SL/TP nas M1;
  SL e TP na mesma M1 → conta como **SL** (pessimista). Grava na fonte **`backtest`**
  (contador de episódios offline separado). Recusa se o hash da configuração do CSV não
  bater com o do arquivo.
- **Binário Rust `inspecionar`**: exporta a tabela (por fonte e combinada, com N por
  célula, regime e faixa de RSI legíveis) para CSV.

### 6.12 Transporte do aprendizado entre máquinas

Usuário (22/12/2026): **o treinamento é feito numa máquina** e o aprendizado **deve poder
ser levado para outras máquinas**; e **deve ser possível começar o treinamento numa
máquina e continuá-lo em outra**.

- **Máquina de treino**: treinador offline, Testador (APRENDER/AVALIAR) e conta demo.
  Gera os arquivos `backtest` e `demo`.
- **Pacote [decisão de projeto]**: o binário Rust `empacotar` junta os arquivos `backtest`
  e `demo` da chave (símbolo, tf, magic) num único arquivo
  `QLEARN_<chave>.qpack` com: hash da configuração, data de criação, nº de episódios por
  fonte, versão do formato, **geração** e **checksum**. Um arquivo só, para copiar sem
  esquecer parte. O pacote leva o **estado completo de cada fonte** (Q, N, ε, episódios,
  recompensa acumulada, pausa, últimos trades), não só as tabelas, para servir tanto
  para usar quanto para continuar treinando.
- **Continuar o treino em outra máquina [decisão de projeto]**: o binário `desempacotar`
  recria os arquivos `backtest` e `demo` a partir do pacote na máquina nova; o Testador, o
  treinador e a demo continuam de onde pararam (mesmo ε, mesmos contadores).
  - Se a máquina nova já tem arquivos dessa chave, `desempacotar` **recusa**; com
    `--substituir`, guarda os atuais como `.bak` e substitui.
  - **Geração**: cada `empacotar` grava geração = geração dos arquivos + 1, e
    `desempacotar` grava essa geração nos arquivos. Desempacotar um pacote de geração
    **menor** que a dos arquivos existentes exige `--substituir` e avisa que é aprendizado
    mais antigo.
  - **Não há mescla** de dois treinos feitos em paralelo em máquinas diferentes: o treino
    é passado de uma máquina para a outra, como um bastão. Mesclar treinos divergentes fica
    fora da v1.
  - Os CSVs exportados do histórico não vão no pacote: a máquina nova roda o script
    `exportar` (ou copia os CSVs à parte). O hash da configuração do CSV continua sendo
    conferido pelo treinador.
- **Outras máquinas (conta real)**: o EA lê o pacote de `InpPastaPacote` (padrão
  `<CommonData>\Files\QLEARN\`; pode apontar para uma pasta sincronizada, como
  OneDrive ou Dropbox). Decide pela combinação de §6.6 feita com as tabelas do pacote.
  O arquivo `real` (registro de trades e pausa) continua **local** em cada máquina.
- **Atualização**: o EA relê o pacote quando a data de modificação muda (no máximo uma
  vez por barra). Checksum inválido (cópia ou sincronização pela metade) ou hash
  diferente → mantém o pacote anterior e avisa. Sem pacote válido no `OnInit` → falha.
- O EA mostra no log e no painel qual pacote está em uso (data de criação e episódios),
  para saber qual aprendizado a conta real está aplicando.
- Na própria máquina de treino, a conta real (se houver) também pode usar o pacote.
  As tabelas soltas `backtest`/`demo` servem só para aprender.

### 6.13 Interface DLL (forma, não assinatura final)

`extern "C"`, `#[no_mangle]`; strings do MQL5 chegam em UTF-16; nenhuma `panic`
atravessa a fronteira (captura e devolve código de erro); um *handle* inteiro por
instância (um por gráfico); CRT estático (sem dependência do runtime do VC). Funções:
abrir (caminho, chave, ambiente, configuração), decidir (valores da barra, tem posição)
→ ação + multiplicadores + regime + estado + se foi exploração, trade fechado (resultado,
risco), status (pausa, ε, episódios), fechar.

## 7. Validação

1. Testes unitários Rust: regimes, estado, recompensa, atualização Q, combinação,
   gravação/leitura, gravação atômica, trava, hash.
2. EA vazio × EA com DLL: tempo de backtest no mesmo período (custo da DLL).
3. Treinador e Testador APRENDER no mesmo período com ε = 0 a partir da mesma tabela
   devem decidir igual na maioria das barras (diferenças só por execução intrabarra).
4. Ciclo honesto: aprender em um período (ex.: 2022–2024, treinador + Testador), **AVALIAR**
   em outro (2025–2026) e comparar com o mesmo robô **com ε = 1** (ações aleatórias, mesmo
   SL/TP/lote) — mostra se a tabela aprendeu algo.
5. Demo: rodar e conferir que grava só em `demo` e que o real se recusa sem pacote.
6. Pacote: gerar, copiar para outra pasta, corromper uma cópia e conferir que o EA
   mantém o anterior; trocar o pacote com o EA rodando e conferir a releitura.
7. Continuar treino: treinar N épocas, empacotar, desempacotar em outra pasta de dados
   (simulando outra máquina), treinar mais N; o resultado deve ser idêntico a treinar 2N
   épocas direto (mesma semente).

## 8. Fica para quem constrói

- Períodos das EMAs, limiares exatos e defaults de input, desde que expostos.
- Estrutura interna da crate, nomes de funções, formato exato do `.bin`.
- Se usa `INTERNACIONAL/BASE/base.bot.mqh` ou um EA enxuto (exigências: hedging, magic,
  sem custo por tick).
- Magic number livre (conferir os usados na casa).
- Onde a DLL fica para o terminal e para a cópia portátil (`MQL5\Libraries`) e script de
  build/cópia.

## 9. Desempenho

Por tick o EA só testa "barra nova?". A DLL é chamada uma vez por barra e uma vez por
trade fechado. Log só por trade (decisões barra a barra só com `InpLogDetalhado`), por
causa dos logs de GB no Testador.

## 10. Pendências com o usuário

Nenhuma.
