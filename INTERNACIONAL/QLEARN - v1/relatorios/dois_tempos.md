# QLEARN no ouro com dois tempos (H1 + M1) — 23/12/2026

Pedido: dois tempos gráficos "como no método JUST": tempo longo H1 dá o contexto, tempo curto M1 dá a entrada.
Escolha do usuário: opção 1, o regime do H1 entra no estado (regime do H1 × faixa de RSI do M1, 100 estados).
Feito como opção do próprio QLEARN v1: "Dois tempos (H1 + M1): regime do H1, RSI e entrada no M1" (desligada
por padrão; desligada, o robô decide igual ao de antes — 17.347 decisões idênticas no BTC M15).

## Resumo

**Reprovado sem precisar do Testador.** Nenhum dos 36 cenários tem fator de lucro acima de 1 com custo em
nenhum dos dois períodos. Sem custo o robô fica perto de empatar (fator de lucro mediano 0,95); com o spread
cai para 0,54. No M1 o spread do ouro (US$0,34–0,50) é 26–33% do movimento de um minuto, e o QLEARN entra
demais (0,4 a 5 trades por dia).

## Conferências

- Nenhuma linha do histórico usa uma vela H1 ainda aberta (1,6 milhão de velas M1 conferidas, jun/2022 a dez/2026).
- Paridade robô no Testador × treinador, jan/2025: 100% das mesmas decisões em 29.757 velas (3 velas com estado
  diferente logo após a pausa diária do mercado, sem mudar a decisão).
- Regimes do H1: transição ~28%, alta normal ~20%, lateral calmo ~16%, baixa normal ~15%; lateral volátil 1–1,7%
  e caos 0,2–0,35% (raros).

## Treino mês a mês (janela de 6 meses, 5 sementes, com spread no treino)

36 cenários: stop 0,2 / 0,3 / 0,5 × ATR do H1; alvo 1,5 / 2 / 3 × o stop; limiar −0,025 ou 0; teto de 2 ou 5
trades por dia. Fator de lucro em R, com custo:

| Melhores em 2025–2026 (escolha) | Trades/dia | PF 2025–26 | Meses + | PF 2023–24 | Meses + |
|---|---|---|---|---|---|
| stop 0,5 / alvo 0,75 / limiar 0 / teto 5 | 4,7 | 0,73 | 4 de 24 | 0,46 | 1 de 24 |
| stop 0,5 / alvo 0,75 / limiar 0 / teto 2 | 1,9 | 0,71 | 4 de 24 | 0,50 | 5 de 24 |
| stop 0,2 / alvo 0,4 / limiar −0,025 / teto 2 | 0,7 | 0,68 | 6 de 24 | 0,47 | 5 de 24 |
| stop 0,2 / alvo 0,4 / limiar 0 / teto 2 | 0,5 | 0,67 | 8 de 24 | 0,38 | 5 de 24 |

Mediana dos 36: 0,58 em 2025–26 e 0,44 em 2023–24. Nenhum acima de 1 em nenhum período.

## Veredito

Pela regra combinada (fator de lucro ≥ 1,10 nos dois períodos no Testador) o cenário escolhido não tem como
passar: já fora do MT5 ele dá 0,73 e 0,46. Não rodei o Testador com US$300 porque só repetiria a perda.
O M1 deixa o custo grande demais para o QLEARN tabular no ouro.

Arquivos: `relatorios/cenarios_dois_tempos.csv`, `relatorios/mensal_dois_tempos_2026-12-23.csv`;
tabelas mês a mês em `C:\tmp\qlearn_dt_mensal\tabelas`.
