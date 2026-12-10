# BRAVO v1 — desenho

Data: 2026-10-17
Status: aguardando aprovação

## Intenção

Operar o mini índice com a tese de **fluxo** (cadência de agressão, exaustão,
distorção à vista × futuro) sem abrir mão do que a casa já sabe fazer:
validar em cinco anos de barra e confirmar em tick real.

A tese de fluxo não pode ser testada em 2021–2025 porque o tick real só existe
desde 18/06/2026 nesta máquina. A saída não é escolher um dos dois — é o mesmo
motor lendo três níveis de fidelidade de dado.

## Fatos verificados no terminal (não são suposição)

- **WINZ26** — contrato negociável (`trade_mode=4`), feed da corretora:
  **tem flag de agressor de verdade.** Distribuição medida em 16/10:
  `BUY` 9.171 ticks, `SELL` 9.291, `BOTH` 170, mais ticks só de bid/ask.
  `volume_real` com 217 valores distintos. Balanceado e são.
- **WIN$R** — símbolo custom com tick real da B3 desde 18/06/2026:
  `bid`, `ask`, `last` e `volume_real` reais, spread mediano de 5 pts.
  **Não tem flag de agressor** (flags = 30 em 99,999% dos ticks).
  Lee-Ready medido em 15/10: 49,2% compra / 49,4% venda — o proxy funciona.
- **WIN$N** — série sintética com o histórico longo que a validação usa
  (692.783 barras M1, 2021-10-18 → 2026-10-16). Flags constantes em 1080
  (BUY ligado para todo tick), volume sintético. **Não serve para fluxo.**
- **WIN$ e WIN@D** — também sintéticas, flags constantes em 1336. Não servem
  para fluxo. (A primeira rodada do classificador deixou o WIN$ passar como
  nível A justamente por isso; a regra foi corrigida.)
- **IBOV**: 1.248 barras D1 (2021–2026).
  **DI1F27**: 1.248 barras D1 (2021–2026) e 224 mil ticks em set–out/2026.
  O módulo à vista × futuro é construível e validável.
- Não existe fonte de atribuição de corretora/player no MT5. Análise de Players
  é produto B3 fora da plataforma.

## Três níveis de fidelidade de dado

O motor de decisão é um só. O que muda é a fonte:

| Nível | Símbolo | Agressão | Janela |
|---|---|---|---|
| **A — verdade** | WINZ26 (contrato vivo) | flag `BUY`/`SELL` nativa | vida do contrato (~2 meses) |
| **B — proxy de tick** | WIN$R (custom B3) | Lee-Ready sobre bid/ask/last | 18/06/2026 → hoje |
| **C — proxy de barra** | WIN$N (histórico sintético) | `tick_volume × CLV` | 2021-10-11 → 2026-06-17 |

Consequência importante: **em produção o BRAVO lê fluxo melhor do que consegue
ser backtestado.** O nível A não tem histórico longo. Por isso os níveis B e C
são obrigatórios — são eles que provam que a tese generaliza.

`ModoDados = AUTO | TICK | BARRA` (input). O AUTO classifica a fonte pelo
discriminador real, não pela presença de flag:

1. flags com bit `BUY` ou `SELL` variando → nível A
2. sem flags, mas `bid`/`ask`/`last` coerentes e `volume_real` com variação
   (≥ 20 valores distintos) → nível B
3. resto (flags constantes, volume degenerado) → nível C

## Módulos

### 1. Fluxo (núcleo)
Buckets de 1 minuto de agressão assinada. No nível A usa a flag nativa; nos
níveis B e C usa proxy (Lee-Ready / CLV).

Métricas por janela, **todas adimensionais** para os mesmos limiares valerem
nos três níveis:
- `cadencia` — volume agressivo líquido por minuto dividido pelo volume total
  do minuto (participação assinada em [-1, +1])
- `persistencia` — fração de minutos no mesmo lado
- `aceleracao` — derivada normalizada da cadência
- `exaustao` — saldo acumulado saturado + aceleração negativa

Entrada a favor da escora quando cadência estável + persistência alta +
participação relevante. Saída principal quando a cadência cai (algoritmo
desligado).

### 2. Exaustão (proxy do módulo de varejo)
O módulo original pedia saldo de agressão por corretora de varejo — **não é
programável no MT5**. Substituído por proxy declarado como proxy: saturação do
saldo acumulado + perda de aceleração → entrada contrária, buscando a varredura
de stops. O código nomeia `proxyExaustao` e documenta no cabeçalho que **não**
é atribuição de player.

### 3. Basis à vista × futuro (10:00–10:30)
`basis = ln(WIN / IBOV)` ajustado pelo DI acumulado até o vencimento do
contrato. z-score do basis contra os últimos 20 pregões. Divergência acima do
limiar → entrada na direção da convergência.

Dividendos não são modelados: o z-score contra o próprio histórico os absorve.
Símbolo do DI é input (default `DI1F27`), porque o vencimento expira.

### 4. Fair value × fluxo (trava)
Não entra contra o fluxo dominante quando o preço está esticado (z-score do
preço contra o VWAP do dia, normalizado por ATR). Operação contra o fluxo só
com desaceleração comprovada.

### 5. Execução
No nível A/B: ordem limitada quando o lote excede uma fração do volume médio
por tick, fracionada em filhas; senão a mercado. Sem DOM, a capacidade da
primeira fila é aproximada pelo volume médio por tick.
No nível C: sempre a mercado (não existe volume por tick na barra).

## Gestão e riscos

- Stop rígido por ATR na entrada (piso em pontos), igual nos três níveis. É
  proteção de risco, **não** a saída da tese — a saída continua sendo cadência.
- Contratos = `floor(risco / (stop_pts × 0,20))`, com custo somado ao risco.
- Uma posição por vez. Enquanto o fluxo estiver vivo e a favor, o módulo de
  exaustão não abre contra. Exaustão só atua com o robô flat.
- Risco de R$ 100 por operação, teto de 10 contratos. Agregado por operação,
  não por módulo (regra da casa).

## Protocolo de dados e validação (o mesmo dos outros robôs)

- **IS** (única janela onde se otimiza): WIN$N M1 OHLC 2021-10-11 → 2024-12-31
- **OOS A** (selado): 2025-01-01 → 2026-06-17
- **OOS B** (selado): WIN$R tick real 18/06/2026 → hoje
- Conta R$ 2.600, risco R$ 100, teto de 10 contratos
- Custo de R$ 0,51 por contrato descontado na análise
- Valor do ponto R$ 0,20 por contrato

## Critérios de reprovação (os mesmos da casa)

Reprovado se qualquer um ocorrer:

1. Algum ano destrói a conta (como o FOCA v22 em 2024)
2. Fator de lucro ≤ 1 no OOS
3. O conjunto otimizado perde para o CTRL no cego
4. O edge só aparece num nível de fidelidade e desaparece nos outros

## Fase 0 — medição antes de codificar entrada

Antes do EA, medir com o log de MFE/MAE da casa, no nível C sobre os cinco
anos: para cada sinal de fluxo, a distribuição de excursão a favor e contra.

Portão numérico (**minha escolha, ajustável**):
- `P(MFE ≥ 1R) − P(MAE ≤ −1R) ≥ +10 p.p.`, e
- máximo de excursão a favor ≥ 1R em pelo menos 35% dos sinais, e
- pelo menos 200 sinais, e
- resultado positivo em no mínimo 4 dos 5 anos

Foi esse tipo de teste que reprovou a reversão do TANGO v4 (P(MAE ≤ −1R) = 94%
contra P(MFE ≥ 1R) = 44%) e aprovou a continuação. Se o BRAVO não passar, **não
existe EA** — e a resposta sai antes de 1.500 linhas de código.

## Escopo decidido: os cinco módulos no v1

Decisão do dono do projeto em 17/10/2026. A alternativa de construir só o
núcleo primeiro foi apresentada e descartada.

Mitigação obrigatória, porque três teses num binário só não se deixam separar
depois de um resultado ruim:

- **Chave liga/desliga por módulo** (`InpUsaFluxo`, `InpUsaExaustao`,
  `InpUsaBasis`, `InpUsaTravaFairValue`) — permite rodar cada tese isolada sem
  recompilar.
- **Log de sinal por módulo**: cada sinal gravado com a origem
  (fluxo/exaustão/basis), para atribuir o resultado a quem gerou.
- **A Fase 0 continua obrigatória por módulo**, não só para o fluxo: exaustão e
  basis passam pelo mesmo portão MFE/MAE antes de qualquer otimização.

Sem essas três, um v1 negativo não ensina nada.

## Infra da casa (reutilizada — nada novo é inventado)

### Código
- **BASE forkada** de `DEV/TANGO - v4/BASE` — é a cópia mais nova (16/10 22:07,
  `base.bot.mqh` com 73 KB). `gerencia.risco.mqh`, `types.mqh` e `backtest.mqh`
  são idênticos ao `DEV/BASE` compartilhado; `base.bot.mqh` e `painel.mqh` do
  TANGO v4 estão à frente. Todo robô da casa carrega seu próprio fork — o BRAVO
  faz igual.
- Estrutura idêntica: `DEV/BRAVO - v1/{BASE, estrategia, configs/1}`
- `config.set` no mesmo formato (UTF-16, com os comentários de cabeçalho e o
  bloco de otimização) em `configs/1/`
- `OnTester` composto **não é alterado**
- Horários sempre `ENUM_TIMES`; `PrecoSano()` nos dados; timer de 60s fora do
  tester para a troca de contrato do WIN
- Include novo `fluxo.mqh`, isolado para ser medido sem o robô

### Teste e análise
- **MT5 MCP** (`127.0.0.1:22346`, 67 ferramentas, no ar): configuração por
  `tester_prepare_config` / `tester_prepare_inputs`, execução por
  `tester_run_backtest` e `tester_run_optimization`, leitura por
  `tester_get_report` e `tester_get_tester_journal`
- Ponte `c:\tmp\mt5mcp\mcp_fetch.py` para chamar as ferramentas e gravar o texto
  completo sem truncar
- Análise pelas receitas existentes: `*_risco.py` (risco), `wf_avaliar.py`
  (walk-forward), `*_busca_opt.py` + `otim_xml.py` (otimização),
  `quen_diag.py` como modelo de diagnóstico
- Promoção por `montar_verificado.py`; relatório por `gerar_pdfs.py` +
  `graficos_robo.py` — **PDF, nunca .md**

### Regra de dados que já vale para todos
- Tick real só no WIN$R (custom) e no contrato vivo; histórico longo = WIN$N
  M1 OHLC
- Custo de R$ 0,51 por contrato descontado na análise, porque o MT5 testa com
  comissão zero

## Fora de escopo

- Atribuição de player/corretora
- Livro de ofertas (o broker não fornece)
- Operação fora do horário regular
- Qualquer setup puramente gráfico
