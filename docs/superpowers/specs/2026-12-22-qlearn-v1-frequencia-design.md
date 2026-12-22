# QLEARN v1 — frequência de operações e conta pequena (etapa 1) — desenho

Data: 22/12/2026. Complementa `2026-12-22-qlearn-v1-design.md`.

## Intenção (usuário, 22/12/2026)
- O QLEARN treinado não opera (0 trades em 2025–2026). O usuário quer que opere **um número razoável de
  vezes** numa **conta pequena de US$ 300**, no **BTCUSD M15** (H1 recusado: stop maior demais para US$ 300).
- Pediu de início 1 a 3 operações por dia, depois corrigiu: **explorar vários cenários de frequência,
  inclusive menos de 1 por dia, desde que razoável, buscando sempre um ótimo fator de lucro**.
- **Etapa 1 (este desenho): ignorar horário e spread** — achar a configuração (frequência + conta pequena)
  com o melhor PF. **Etapa 2 (depois):** recolocar o custo do spread e ver o que sobrevive.

## Metas
1. Treinar a tabela **sem spread** (o custo hoje mascara tudo e a tabela nunca entra).
2. Controlar a frequência: **limiar de entrada** (entra se Q(entrar) − Q(manter) > limiar, limiar pode ser
   negativo) e **teto de trades por dia** (0 = sem teto).
3. Varrer cenários: combinações de stop/alvo (`k_sl`, `k_tp`) × limiar × teto diário; para cada um,
   medir trades/dia, PF, soma de R, acerto, % de dias com trade, maior sequência de perdas.
4. Escolher no período de aprendizado (2021–2024) os melhores PF **por faixa de frequência**
   ([decisão de projeto] faixas: 0,3–0,5 / 0,5–1 / 1–2 / 2–3 trades por dia; abaixo de 0,3/dia ≈ 2 por
   semana não é "razoável"), e **conferir no período não visto (2025-01-01 a 2026-12-18)**.
5. Conta de US$ 300: a EA aceita o **lote mínimo** quando o lote calculado fica abaixo dele, desde que o risco
   no lote mínimo não passe de `InpRiscoMaxPct` (padrão 3% do saldo); acima disso, não opera.
6. Finalistas (2–3 cenários) rodados no Testador com **US$ 300**, ticks reais, 2025–2026 — resultado com
   spread **só como referência** para a etapa 2.

## Não-metas (etapa 1)
- Filtro de horário ou de spread. Mudar timeframe ou ativo. Mudar regimes/estados/recompensa.

## Anti-metas
- Escolher o cenário olhando o período de avaliação (2025–2026): ele só confirma.
- Forçar trade (mínimo diário obrigatório): o teto limita, nada obriga a entrar.
- Apresentar PF sem custo como se fosse lucro real: o relatório mostra os dois e diz qual é qual.

## Como (decisões)
- **Treino sem spread**: opção `--sem-spread` no `qlearn treinar`/`avaliar`/`varrer` (spread = 0 na entrada,
  nas saídas e na checagem de stops do simulador). O arquivo de aprendizado não muda de formato; o hash
  não muda (spread não está na configuração).
- **Limiar e teto** ficam no cérebro (DLL), para EA e treinador decidirem igual: dois campos novos na
  `Config`, **fora do hash** — `limiar_entrada` (padrão 0, igual ao comportamento atual) e `max_trades_dia`
  (padrão 0 = sem teto). A contagem diária usa o dia do servidor da barra; a `Obs` ganha o campo `dia`.
  Ação de entrada recusada pela execução (`acao_nao_executada`) não conta. Teto atingido → só manter/fechar,
  inclusive na exploração.
- **CSV antigo** (`#config=` com 67 valores) continua carregando, com os campos novos no padrão.
- **Varredura**: subcomando `qlearn varrer` — para cada (`k_sl`, `k_tp`) treina N épocas sem spread numa
  pasta temporária (a tabela depende do stop/alvo), depois avalia cada (limiar, teto) sem aprender, e
  escreve uma tabela CSV/Markdown com as métricas. Rápido: ~8 s por 50 épocas em 2021–2024.
- **Aprendizado atual** (2021–2024 com spread) é movido para backup, não apagado; o vencedor treinado sem
  spread vira o aprendizado da chave de produção só se o usuário aprovar.

## Abordagens consideradas
1. Forçar frequência no M15 com a tabela atual (com spread) — entradas "menos ruins", perde. Superada.
2. H1 + SL/TP maiores — recusada pelo usuário (conta de US$ 300).
3. **Escolhida:** M15, treino sem spread, limiar + teto diário, varredura por PF em faixas de frequência,
   conferência fora da amostra; spread na etapa 2.

## Fica para quem constrói
Grade exata de `k_sl`/`k_tp`/limiar (sugestão: k_sl {0.8, 1.0, 1.5}, k_tp {1.0, 1.5, 2.0, 3.0}, limiar de
−0,5 a +0,3, teto {0, 1, 2, 3}); formato do relatório; nomes dos inputs MQL5 (`InpLimiarEntrada`,
`InpMaxTradesDia`, `InpRiscoMaxPct`).
