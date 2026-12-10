# FALCON v1 — desenho

> **SUBSTITUÍDO em 24/11/2026.** Este desenho (trava de risco R$100, teto do dia, cooldown,
> amostragem em blocos, janelas manhã/tarde, SL com folga no extremo) NÃO é o que está no
> código. O FALCON.mq5 foi reescrito seguindo o roteiro literalmente; o cabeçalho do
> próprio .mq5 é a referência. A versão antiga do código está guardada fora do repositório.

Data: 24/11/2026
Pasta alvo: `DEV/FALCON - v1/` (magic **150015**)

## 1. Intenção e o porquê

O usuário trouxe um roteiro pronto (método JUST / scalp de 15 s no ouro e mini índice)
e pediu um EA MT5 que o implemente **seguindo os padrões dos robôs deste projeto**.
O objetivo é ter mais um robô na esteira da casa — não um experimento isolado — com
as mesmas garantias que os outros: BASE, horários reais da B3, fechamento do dia,
amostragem estatística e critério de otimização composto.

O roteiro foi escrito para ouro (lote 0.10). Aqui ele roda em **WIN com contrato
inteiro**, que é como a casa opera índice.

## 2. O que é o método (leitura literal do roteiro de 24/11)

1. **Estrutura no M5 (topo e fundo) — preço puro.** Na janela de `InpPeriodoEstruturaM5`
   (50) candles M5, achar o último Topo e o último Fundo com `iHighest`/`iLowest`.
   Nada de indicador: sem média, sem RSI/MACD/Bollinger/Estocástico, **sem `iFractals`**.
   - **Viés comprador:** queda ≥ `InpVariacaoMinimaPercentual` (0,5%) a partir do último
     Topo, **e/ou** preço dentro de `InpToleranciaZonaPontos` (150) do último Fundo.
   - **Viés vendedor:** alta ≥ 0,5% a partir do último Fundo, **e/ou** preço dentro da
     tolerância do último Topo.
   - **Regra de ouro:** atingir a variação ou tocar a zona **não** abre nada; só libera
     o viés para o gatilho de 15 s. A zona é permissão, não sinal.
2. **Entrada de 15 s + volume.** Com o viés liberado, aguardar o fechamento de um candle
   de 15 s cujo **extremo** rompe o extremo dos últimos N candles de 15 s — compra:
   máxima maior que a máxima das N anteriores; venda: mínima menor que a mínima das N
   anteriores (`InpCandlesConfirmacao`, 3). Se `InpUsarFiltroVolume`, o volume do candle
   de rompimento precisa ser ≥ `InpFatorVolume` (1,2) × média de `InpPeriodoVolume` (10)
   candles anteriores. Só então a ordem a mercado com o lote inicial.
3. **Médio técnico.** Preço recua `InpDistanciaMedioPontos` (100) **e** aparece novo
   gatilho de 15 s a favor da posição (rompimento + volume válido) → entra o lote
   adicional e o médio é recalculado.
4. **Parcial de proteção.** Com 2+ lotes e o preço `InpParcialPontos` (80) além da
   entrada do lote adicional → fecha exatamente o lote adicional e puxa o SL do residual
   para o novo preço médio (ou BE + folga). Risco zero no resto.
5. **Residual.** Vai até `InpTakeProfitPontos` (600) ou é conduzido por trailing
   estrutural nas mínimas/máximas do M5.

## 3. Goals / non-goals / anti-goals

**Goals**
- EA compilável em `DEV/FALCON - v1/estrategia/FALCON.mq5`, usando `BASE/base.bot.mqh`.
- Operar WIN: contrato inteiro, R$ 0,20/ponto/contrato, comissão R$ 0,51/contrato.
- Testável nos 5 anos de WIN$ OHLC **e** validável no tick real do WIN@R.
- Deixar expostos os números do roteiro como inputs, sem esconder decisão dentro do código.

**Non-goals**
- Não é uma cópia do TANGO nem do QUEN. Não herda OTR, JUST (variações 0,40/0,60/1,00%)
  nem o retângulo de sessão.
- Não otimiza nada nesta entrega. Só compila, roda e deixa o set pronto para a bateria.
- Não liga na conta real nem entra em `VERIFICADOS`.

**Anti-goals (o que faria isto ser um fracasso mesmo compilando)**
- Lucro que vem só de preenchimento impossível (o histórico de QUEN v35/v37/v39).
- SL do médio que transforma reentrada em risco exponencial.
- Fechamento de dia que cancela pendentes mas não fecha posição.

## 4. Restrições do projeto que moldam a solução

| Restrição | Consequência no FALCON |
|---|---|
| Roteiro proíbe indicadores (preço puro + % + volume) | nada de `iMA`/`iRSI`/`iMACD`/`iBands`/`iStochastic`/**`iFractals`**; só OHLC, `iHighest`/`iLowest` e volume |
| MT5 não tem timeframe de 15 s | subvelas são montadas em memória a partir dos ticks |
| WIN$ só existe em OHLC; tick real só no WIN@R desde 18/06/2026 | o detalhe de 15 s é aproximado no OHLC; a validação fina é WIN@R |
| `base.bot.mqh` recusa `novaCompraStop/novaVendaStop` com SL normal | entradas a mercado por `m_bot.m_trade.Buy/Sell` |
| Horários sempre `ENUM_TIMES` + `retornaData()` | todas as janelas em `ENUM_TIMES` |
| Fechar o dia = cancelar pendentes **e** fechar posição | `termino` faz as duas coisas |
| Contrato WIN troca 1 dia útil antes do vencimento | `OnTimer` chamando `AtualizaAtivoWINGrafico()` |
| Custo real por contrato | `InpCustoPorTrade = 0.51` descontado na **amostragem** (blocos de trades) |
| `OnTester` composto é intocável | copiado do TANGO v5 **literal**, sem desconto de custo; o custo se desconta na análise dos deals |

## 5. Abordagens consideradas

**A — 15 s literal (timer de 250 ms montando buckets de tick).** Fiel ao roteiro, mas o
único dado que reproduz isso é o tick real do WIN@R: ~3 meses. Os outros robôs têm 5 anos
de histórico; este nasceria sem passado. Descartada.

**B — subvela de N segundos com fallback M1 (escolhida).** A subvela é montada a partir
dos ticks que chegam, em buckets de `InpGatilhoSegundos` (padrão 15), com a opção
`InpGatilhoModo=1` para usar o candle M1 como gatilho. Roda nos 5 anos de WIN$ OHLC e
continua fiel no tick real. O usuário escolheu esta, e o roteiro de 24/11 passou a
prever explicitamente a seleção de M1 no testador.

**C — só candle M1, sem bucket.** A mais simples e a mais testável, mas joga fora o
"15 segundos" do roteiro. Descartada por não ser o que foi pedido.

## 6. Como é construído

### 6.1 Estrutura de pastas
```
DEV/FALCON - v1/
├── BASE/               (cópia dos 5 .mqh de DEV/BASE)
├── estrategia/FALCON.mq5
└── configs/1/config.set
```

### 6.2 Subvelas de 15 s (`Update15sCandles` / `CheckTrigger15s`)
- `g_bucketIni = TimeCurrent() - (TimeCurrent() % InpGatilhoSegundos)`.
- A cada tick (`OnTick`) e, fora do tester, a cada 250 ms (`OnTimer`), atualiza
  `open/high/low/close` **e o volume** do bucket corrente (volume = número de ticks
  do bucket, que é o `tick_volume` do MT5; WIN não publica volume real na demo).
- Quando o bucket vira, o bucket fechado entra num ring buffer de `InpCandlesConfirmacao + 1`.
- Gatilho comprador: `high[último bucket fechado] > max(high) dos N buckets anteriores`.
  Gatilho vendedor: `low[...] < min(low) dos N anteriores`. É o **extremo** da subvela
  que rompe, não o fechamento.
- Filtro de volume (`CheckVolumeFilter`): `volume[bucket] >= InpFatorVolume × média
  (volume dos InpPeriodoVolume buckets anteriores)`. Vale para a entrada **e** para o
  gatilho do médio. `InpUsarFiltroVolume=false` desliga.
- `InpGatilhoModo=1` troca o bucket pelo candle `InpTimeframeExecucao` (M1) fechado —
  é a opção que o próprio roteiro novo autoriza para o testador.
- **No tester o timer de 250 ms não é ligado** (`EventSetMillisecondTimer` só fora do
  tester): 250 ms ao longo de 5 anos inviabiliza a passada. No tester os ticks alimentam
  os buckets; em produção o timer garante amostragem mesmo sem tick.

### 6.3 Estrutura M5 e viés (`CheckContextM5`) — preço puro
- Janela de `InpPeriodoEstruturaM5` (50) candles M5. Último Topo e último Fundo obtidos
  com `iHighest`/`iLowest` sobre os arrays de `high`/`low` da janela. **Nenhum indicador**
  entra aqui — a regra fundamental do roteiro proíbe.
- **Compra:**
  - `quedaPct = (Topo − preço) / Topo × 100 >= InpVariacaoMinimaPercentual`, **ou**
  - `preço − Fundo <= InpToleranciaZonaPontos`.
- **Venda:**
  - `altaPct = (preço − Fundo) / Fundo × 100 >= InpVariacaoMinimaPercentual`, **ou**
  - `Topo − preço <= InpToleranciaZonaPontos`.
- `InpVariacaoMinimaPercentual = 0` desliga só o critério percentual.
- **Conflito:** as duas condições podem ficar ativas ao mesmo tempo (mercado entre topo e
  fundo, já variado dos dois lados). Regra de desempate: vence o lado que satisfez o
  **critério percentual**; se os dois satisfizeram, vence a variação percentual maior;
  empate → **sem viés**, não opera.
- **Regra de ouro respeitada:** a zona/variação **não** dispara ordem. Só libera o viés;
  quem dispara é o gatilho de 15 s + volume. `InpUsarFiltroM5=false` desliga o viés e o
  robô opera os dois lados só pelo gatilho.

### 6.4 Entrada e risco
- `Entra(dir)`: mercado, SL e TP calculados a partir do preço médio corrente.
- `InpStopLossPontos` (300) e `InpTakeProfitPontos` (600) medidos do **preço médio**.
- **Folga além do extremo imediato.** O roteiro novo pede o SL "com folga além da
  mínima/máxima imediata para evitar violações de liquidez". Então a distância do SL é
  `max(InpStopLossPontos, distância até a mínima imediata + InpFolgaExtremoPts)` — sempre
  o mais distante dos dois. Consequência a registrar: isso pode passar de 300 pts e,
  portanto, encarecer a operação e esbarrar na trava de risco.
- Contratos: `InpContratosIniciais` (1) e `InpContratosAdicionais` (1), inteiros.
- **Spread:** `InpSpreadMaximo` (30 pontos) barra a ordem. Complementa (não substitui) o
  `PrecoSano()`, que barra quote corrompido — os dois problemas que já nos morderam.
- Trava de risco (padrão da casa): antes de cada ordem,
  `contratos × distSL × InpValorPonto ≤ InpMaxFinancialRisk - RiscoAberto()`.
  Se não couber, **não opera** e loga. `InpMaxFinancialRisk = 0` desliga a trava.
- **A checagem é prospectiva.** Como o SL é medido do preço médio, acrescentar um lote
  move o médio e o SL, e o risco somado cresce depois da ordem. Então a trava do FALCON
  não olha só a folga de agora: calcula o risco **depois** da adição, com o SL já
  reancorado no novo médio, e recusa se passar do teto. Sem isso, teto de R$100 aceitaria
  a adição com R$60 livres e terminaria com R$120 em risco — estouro silencioso.
- **Com `InpMaxFinancialRisk = 100` (set inicial):** pós-adição o risco é
  `2 × 300 × 0,20 = R$120 > R$100`, então **o médio é recusado**. Na prática o FALCON
  roda com 1 contrato, e o passo 4 (parcial de proteção) nunca dispara, porque a parcial
  é ancorada no lote adicional. O robô fica com metade do método; é o que o teto de
  R$100 compra. Com `InpMaxFinancialRisk = 120` o ciclo completo roda.
- `InpMaxPosicoes` (2) limita o número de lotes abertos.
- `PrecoSano()` antes de toda ordem; `pulaOrdem()` do harness de backtest.

### 6.5 Médio e parcial
- `MedioTecnico()`: exige recuo `InpDistanciaMedioPontos` **e** rejeição na subvela
  (fechamento a favor da posição), e que o preço ainda não tenha alcançado o SL.
- `ExecutePartialProtection()` — **ancorada na entrada do lote adicional**, como o roteiro
  diz ("o preço ultrapassar a entrada do lote adicional por `inp_ParcialPontos`"), e não no
  preço médio da posição inteira como faz o TANGO. Consequências, que são intencionais:
  - a parcial **só existe se houve médio** (sem lote adicional não há âncora) — não há
    ramo de breakeven com 1 contrato;
  - fecha **exatamente o lote adicional**, não uma porcentagem do volume; o residual é
    sempre o lote inicial;
  - move o SL do residual:
    - `InpModoRiscoZero = 1` (padrão): SL no "preço médio do Profit" — a perda do residual
      iguala o ganho já realizado. Risco financeiro zero.
    - `InpModoRiscoZero = 0`: SL no médio do residual + `InpBEOffsetPts`.
- A mecânica de fechar lote e mover SL é a mesma do TANGO (`FechaParcial` + `AplicaSLTP`),
  mas o **gatilho e o alvo da parcial são os do roteiro**, não os do `GerenciaPosicao`.

### 6.6 Residual e trailing
- TP no preço médio + `InpTakeProfitPontos`.
- `InpTrailingM5` (padrão false): SL colado na mínima (compra) / máxima (venda) das
  últimas `InpTrailingBarras` barras M5 menos `InpTrailingBufferPts`, só apertando.

### 6.7 Rotina de dia
- `manha_inicio` / `manha_termino`, `tarde_inicio` / `tarde_termino` (ENUM_TIMES):
  janelas de **novas entradas**.
- `termino` (ENUM_TIMES, padrão `TIME_1730`): cancela todas as ordens **e** fecha todas
  as posições. Gestão (parcial, trailing) continua fora das janelas.
- Virada do dia zera estado.

### 6.8 Amostragem e otimização
- 1 trade = ciclo zerado→zerado, parciais somando no mesmo trade, líquido de
  `InpCustoPorTrade × contratos`.
- Contador em variáveis globais (`FALCON_<magic>_n`…), com hash dos inputs detectando
  edição no meio do bloco. `InpTravaParametros` recusa iniciar se mudou.
- `OnTester` copiado do TANGO v5 **literal** (score composto), sem desconto de custo —
  regra da casa (`OnTester da casa`, MEMORY.md). Conferido no código: o `OnTester` do
  TANGO não lê `g_contratosTeste`, `InpCustoPorTrade`, `InpMinTradesOtim` nem
  `InpCriterioOtim`. Por isso o FALCON **não declara** `InpMinTradesOtim`,
  `InpCriterioOtim` nem acumula `g_contratosTeste`: input morto já foi tratado como bug
  na casa (BRAVO v1, `InpTrailingStop`). `InpCustoPorTrade` **fica**, porque é usado na
  amostragem, não no `OnTester`.

### 6.9 Painel e logs
- `Print` por fase: entrada, médio, parcial, SL movido, recusa de margem/spread/risco.

## 7. Inputs (resumo)

| Grupo | Inputs |
|---|---|
| Geral | `InpMagicNumber` (150015), `InpOrderComment` (FALCON_v1), `nmAtivo`, `InpTravaParametros`, `InpReiniciaAmostra` |
| Ativo/TF | `InpTimeFrame` (M5, contexto), `InpTimeframeExecucao` (M1), `InpGatilhoSegundos` (15), `InpGatilhoModo` (0/1) |
| Estrutura M5 | `InpUsarFiltroM5` (true), `InpPeriodoEstruturaM5` (50), `InpToleranciaZonaPontos` (150), `InpVariacaoMinimaPercentual` (0.5) |
| Volume | `InpUsarFiltroVolume` (true), `InpPeriodoVolume` (10), `InpFatorVolume` (1.2) |
| Lotes | `InpContratosIniciais` (1), `InpContratosAdicionais` (1), `InpMaxPosicoes` (2), `InpMaxContratos` (10), `InpValorPonto` (0.20), `InpMaxFinancialRisk` (**100**, escolha do usuário), `InpCustoNoRisco` (false) |
| Distâncias | `InpDistanciaMedioPontos` (100), `InpParcialPontos` (80), `InpStopLossPontos` (300), `InpTakeProfitPontos` (600), `InpFolgaExtremoPts` (50), `InpSignificadoPontos` (pontos crus) |
| Gatilho | `InpCandlesConfirmacao` (3) |
| Segurança | `InpSpreadMaximo` (30 pontos) |
| Parcial | `InpModoRiscoZero` (1), `InpBEOffsetPts` |
| Trailing | `InpTrailingM5`, `InpTrailingBarras`, `InpTrailingBufferPts` |
| Horários | `manha_inicio`, `manha_termino`, `tarde_inicio`, `tarde_termino`, `termino` |
| Slippage | `InpSlippage`, `InpSlippageMin`, `slippage_rand`, `a_cada`, `a_cada_ordens`, `perde_tantas_ordens` |
| Otimização | `InpCustoPorTrade` (0.51) — usado na amostragem, não no `OnTester` |
| Amostragem | `InpSampleTradeCount` (40) |

## 8. Decisões minhas (corrigíveis)

1. **Timer de 250 ms desligado no tester.** Custo de passada inviabilizaria a otimização;
   os ticks já bastam. Em produção o timer roda como o roteiro pede.
2. **Contrato inteiro, não lote fracionado.** É o WIN; `0.10` do roteiro era ouro.
3. **Trava de risco financeiro somada, além do roteiro.** Com SL medido do médio,
   o roteiro puro deixa o risco crescer a cada reentrada — a trava impede.
4. **Parcial no modo "preço médio do Profit" por padrão.** É o que zera risco de verdade
   no MT5, onde realizar parcial não move o preço médio da posição.
5. **`InpTrailingM5` desligado por padrão.** O roteiro oferece "alvo OU trailing";
   ligar os dois muda a natureza do trade. Fica como A/B.
6. **Magic 150015** (o do roteiro), verificado livre no repositório.
7. **Desempate quando os dois vieses ficam ativos.** O roteiro usa "e/ou" e não diz o
   que fazer quando compra e venda estão liberadas juntas. Regra: vence o lado que
   satisfez o critério percentual; se os dois, vence a variação maior; empate → não opera.
   Sem isso o robô poderia abrir os dois lados no mesmo candle.
15. **Volume = `tick_volume`, não volume real.** O WIN na demo não publica volume real;
   o único volume disponível é a contagem de ticks. O filtro funciona, mas num bucket de
   15 s no modo OHLC ele é sintético — mais um motivo para a validação fina ser WIN@R.
8. **Parcial ancorada na entrada do lote adicional**, não no preço médio. É o que o
   roteiro descreve; copiar o `GerenciaPosicao` do TANGO ancoraria no médio e permitiria
   parcial sem médio, que o roteiro não prevê.
9. **`OnTester` literal, sem inputs mortos.** Não entra desconto de custo no `OnTester`
   (regra da casa) e não são declarados os inputs que o `OnTester` do TANGO não lê.
10. **"Pontos" = pontos crus.** O WIN tem ponto = 1,0 e tick = 5,0; um alvo de 600 só
    faz sentido em pontos crus. `InpSignificadoPontos` fica como input para o A/B.
11. **Risco por operação = R$100**, escolhido pelo usuário. Consequência aceita: o lote
    adicional é recusado pela trava (risco pós-adição R$120 > R$100), então o set inicial
    opera 1 contrato e não executa parcial. O teto é um input; R$120 devolve o ciclo
    completo.
12. **Gatilho pelo extremo da subvela, não pelo fechamento.** O roteiro novo mudou:
    compra quando a **máxima** da subvela rompe a máxima das N anteriores. Mais sensível
    que fechar acima — e, por isso, mais exposto a pavio; é o que está escrito.
13. **SL com folga além do extremo imediato** (`InpFolgaExtremoPts` = 50). Pode empurrar
    o stop para além dos 300 pts e, com o teto de R$100, fazer a operação ser recusada.
    Se isso aparecer muito no backtest, o ajuste é o teto ou a folga — não o SL fixo.
14. **Subvela de 15 s com modo M1 é agora sancionada pelo próprio roteiro**
    ("ou permitir seleção de M1 caso o usuário prefira no testador"). A abordagem B deixou
    de ser desvio; virou a opção que o roteiro prevê.

## 9. O que fica para a implementação

- Escrever `config.set` inicial com os números do roteiro, sem otimizar.
- Compilar com F7 (o CLI não atualiza o cache do MetaEditor; F7 atualiza).
- Depois da entrega: bateria de backtest é pedido separado (regra "testar só o robô pedido").
