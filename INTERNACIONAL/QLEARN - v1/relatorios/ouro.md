# QLEARN v1 no ouro (GOLD M15, XM) — 22/12/2026

Pedido: antes de trocar para a estratégia do CCI v26, testar o mesmo QLEARN trocando só o ativo (BTCUSD → ouro),
dando prioridade aos dados mais recentes. Conta pequena de US$ 300; teto de risco no lote mínimo subido para 3%
(presets em `configs/GOLD/`).

## Resumo

**Não há vantagem confiável no ouro.** O ouro é bem mais barato que o BTC e o treino com dados recentes é claramente
melhor que a tabela fixa, mas nenhum cenário passa de PF 1 com custo de forma que se repita em outro período.

## 1. O ativo

| Ano | Preço mediano | ATR14 M15 mediano | Spread mediano | Spread / ATR | Risco do lote 0,01 com stop de 1 ATR em US$ 300 |
|---|---|---|---|---|---|
| 2021 | 1.794 | 1,89 | 0,35 | 18% | 0,6% |
| 2022 | 1.804 | 2,06 | 0,25 | 12% | 0,7% |
| 2023 | 1.945 | 1,80 | 0,25 | 14% | 0,6% |
| 2024 | 2.380 | 2,65 | 0,28 | 11% | 0,9% |
| 2025 | 3.345 | 4,83 | 0,30 | 6% | 1,6% |
| 2026 | 4.389 | 8,83 | 0,40 | 5% | 2,9% |

O custo pesa de 2 a 6 vezes menos que no BTC (20–40%). Em 2026 o lote mínimo com stop de 1 ATR arrisca ~3% de
US$ 300: com teto de 1% o robô recusaria quase tudo; por isso o teto do ouro foi para 3%.

## 2. Teste mês a mês (jan/2025 a dez/2026, cada mês nunca visto no treino)

120 cenários (stop 0,8/1,0/1,5 ATR × alvo 1,0/1,5/2,0/3,0 ATR × 5 limiares × teto diário 0 ou 2).
PF com custo, cenários com trades:

| Treino | 1 semente, sem spread no treino | 5 sementes, sem spread | 5 sementes, com spread no treino |
|---|---|---|---|
| Últimos 3 meses | mediana 0,87 (máx 1,11) | 0,82 | 0,79 |
| Últimos 6 meses | 0,83 (1,13) | 0,76 | 0,72 |
| Últimos 12 meses | 0,86 (1,14) | 0,79 | 0,81 |
| Tudo, recente pesando mais (meia-vida 6 meses) | 0,86 (1,25) | 0,71 | 0,63 |
| Fixa (treinada só até 2024) | 0,77 (0,99) | 0,48 | 0,19 |

(As colunas de 5 sementes usam só os 40 cenários dos 4 grupos de stop/alvo que se destacaram com 1 semente.)

- **Recente ganha da fixa em todas as rodadas** — no ouro, ao contrário do BTC, dar peso aos fatos recentes ajuda.
- **Os vencedores de 1 semente eram sorte de treino:** PF 1,14 / 1,14 / 1,13 / 1,11 viraram 0,79 / 0,82 / 0,88 / 0,85
  na média de 5 sementes.
- **Com spread no treino** apareceu um grupo acima de 1: stop 1,0 / alvo 2,0 / teto 2 — janela de 6 meses PF 1,15
  (298 trades, 0,59/dia, 62% dos meses positivos) e peso por idade PF 1,14 (217 trades, 67%).

## 3. Conferência fora do período (2023–2024)

O grupo acima foi escolhido olhando 2025–2026, entre 200 resultados. Rodei o mesmo treino mês a mês (5 sementes,
com spread) em 2023–2024, que ele não viu:

| Cenário | 2025–2026 | 2023–2024 |
|---|---|---|
| 6 meses, stop 1,0 / alvo 2,0 / teto 2, limiar −0,025 | PF 1,15 | **PF 0,73** |
| Peso por idade, mesmo cenário | PF 1,14 | **PF 0,70** |
| Peso por idade, limiar −0,005, sem teto | PF 1,15 | **PF 0,57** |

Mediana dos 60 resultados em 2023–2024: PF 0,80 com custo. O único grupo que ficou acima de 1 nos dois períodos
(12 meses, stop 0,8 / alvo 1,5, teto 2, limiar −0,025 ou −0,005: PF 1,06–1,07 em 2023–2024 e 1,12–1,25 em
2025–2026) faz **0,09 trade por dia** (45–47 trades em 2 anos):
pouco demais para o pedido e pouco demais para confiar.

## 4. Conclusão

- O QLEARN tabular não tem vantagem nem no BTCUSD nem no ouro M15 da XM. No ouro existe um pequeno ganho antes do
  custo em parte dos cenários, mas ele não se repete de um período para outro.
- Não levei ao Testador com US$ 300: sem PF > 1 que se repita, o resultado em dinheiro só repetiria a perda.
- **Não recomendo conta real nem demo** com o QLEARN no ouro.
- Próximo passo sugerido: usar o QLEARN como filtro de uma estratégia com vantagem comprovada (CCI v26), como
  já recomendado em `estabilidade.md`.

## 5. Como foi feito

- Dados: `QLEARN_exportar` na cópia portátil `C:\tmp\xm2` (`roda_xm2.ps1 -Ativo GOLD -Lista exp_aprender,exp_avaliar`),
  histórico do GOLD copiado do terminal principal (só leitura). Aprender: 31/12/2020 18:45 a 31/12/2024 19:45
  (94.512 barras M15, 1.416.239 M1). Avaliar: 31/12/2024 20:00 a 18/12/2026 23:30 (46.444 / 695.938).
- Mês a mês: `qlearn mensal --csv <aprender>,<avaliar> --chave GOLD_M15_20261222 --inicio 2025-01 --fim 2026-12
  --janelas 3,6,12,peso,fixa --epocas 20 --epocas-fixa 50 --meia-vida 6 --fixa-ate 2025-01 [--sem-spread]
  [--sementes 5] --cenarios relatorios/ouro_cenarios_*.csv`.
  Resultados: `ouro_mes_a_mes_2026-12-22.csv` (1 semente, sem spread), `ouro_mes_a_mes_5sementes_2026-12-22.csv`
  (5 sementes, sem spread), `ouro_mes_a_mes_5sementes_comspread_2026-12-22.csv` (5 sementes, com spread).
- Fora do período: mesmo comando com `--csv <aprender> --inicio 2023-01 --fim 2024-12 --janelas 6,12,peso
  --sementes 5 --cenarios relatorios/ouro_cenarios_holdout.csv` → `ouro_holdout_2023_2024_comspread_2026-12-22.csv`.
- A varredura fixa de 1.536 cenários (como no BTC) foi interrompida no início, a pedido de priorizar os dados recentes.
- O aprendizado de produção do BTC (magic 20261222) não foi tocado; as tabelas do ouro ficaram só nas pastas de
  trabalho em `C:\tmp\qlearn_ouro_*`.
