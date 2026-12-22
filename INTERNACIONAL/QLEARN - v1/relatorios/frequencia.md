# QLEARN v1 — quantas operações por dia e com que fator de lucro (BTCUSD M15, XM)

Data: 22/12/2026. Treino e varredura no treinador do robô (fora do MT5); conferência final no Testador
da cópia portátil (`C:\tmp\xm2`), ticks reais, conta de **US$ 300**.

## Termos usados

- **PF (fator de lucro):** soma dos ganhos dividida pela soma das perdas. Acima de 1 ganha; abaixo de 1 perde.
- **R:** o resultado do trade dividido pelo que ele arriscava até o stop (perder o stop inteiro = −1R).
- **Sem custo:** a conta feita como se o spread fosse zero (compra e venda pelo mesmo preço).
- **Com custo:** a conta feita com o spread real da XM de cada minuto (o que a conta paga de verdade).
- **Limiar de entrada:** o quanto a tabela precisa "preferir" entrar em vez de ficar de fora para abrir.
  Mais baixo = entra mais vezes; mais alto = mais seletivo.
- **Teto por dia:** número máximo de entradas num mesmo dia (0 = sem teto).
- **kSL / kTP:** tamanho do stop e do alvo, em ATR.
- **ATR:** o tamanho médio de uma barra de M15; o stop e o alvo são medidos nele.
- **Situação de mercado:** a combinação de tendência/volatilidade (10 tipos) com a faixa do RSI (10
  faixas) na barra atual, ou seja, 100 situações possíveis.
- **Tabela:** o que o robô aprendeu: para cada situação de mercado, uma nota para "comprar", "vender" e
  "ficar de fora". Ele faz o que tiver a nota maior.
- **Passada:** uma leitura completa dos 4 anos de aprendizado pelo robô, ajustando a tabela trade a trade.
- **Acerto:** a porcentagem de trades que terminaram no lucro.
- **Maior queda (saldo / capital):** a maior perda, em % da conta, entre um topo e o fundo seguinte;
  "saldo" conta só trades fechados, "capital" conta também o trade aberto.
- **Lote mínimo:** o menor tamanho de ordem que a XM aceita no BTCUSD (0,01).
- **Magic:** o número que separa as operações e a tabela de cada robô; cada finalista tem o seu, para
  não misturar com o robô de produção.

## Resumo

- **Sem custo, todas as faixas de frequência têm PF bom no período em que o robô aprendeu (2021–2024):**
  de 1,24 (2 a 3 trades/dia) a 1,49 (0,3 a 0,5 trade/dia). Quanto menos trades por dia, maior o PF.
- **No período novo (2025–2026), ainda sem custo, essa vantagem quase some:** PF entre 0,96 e 1,07.
  A única faixa que fica acima de 1 é a de **0,3 a 0,5 trade/dia (PF 1,07)**, e mesmo ela fica longe de
  um PF que valha a pena. Nenhum dos 4 cenários escolhidos chegou a 1,2.
- Alguns cenários chegaram a PF ~1,25 sem custo em 2025–2026, mas eles não teriam como ser escolhidos
  (no aprendizado não eram os melhores: o melhor deles tinha PF 1,33 contra 1,49 do escolhido) e, mesmo o melhor deles (stop 0,8 / alvo 3,0 / teto 2), dá PF
  0,65 com custo.
- **Com o spread real, todas perdem:** PF entre 0,53 e 0,69. Entre os 1.073 cenários que operam de 0,3
  a 3 vezes por dia, o melhor ficou em PF 0,82 com custo em 2025–2026 (contando até os que foram mal
  no aprendizado). Mesmo abaixo de 0,3/dia, nenhum cenário com 100 trades ou mais chegou a PF 1 com custo.
- **No Testador com US$ 300**, os dois finalistas perderam e a pausa de segurança desligou os dois em
  poucas semanas (US$ −28,97 e US$ −8,30). Sem a pausa, perderiam US$ 94 e US$ 152 em dois anos.
- **O robô NÃO vai para conta real.** Esta etapa mostra quantas operações por dia são possíveis, não
  um robô lucrativo.

## 1. A tabela por faixa de frequência

Para cada faixa foi escolhido o cenário de **maior PF no período de aprendizado, sem custo**, com pelo
menos 100 trades (o período 2025–2026 não foi usado para escolher; ele só confere).

| Faixa (trades/dia) | Cenário (kSL / kTP / limiar / teto) | Aprendizado 2021–2024, sem custo | Avaliação 2025–2026, sem custo | Avaliação 2025–2026, com custo | Testador US$ 300 (com custo, pausa ligada) |
|---|---|---|---|---|---|
| **0,3 a 0,5** | 1,0 / 1,5 / −0,005 / 2 | 0,30/dia · **PF 1,49** · +54,5 R · acerto 62% | 0,31/dia · **PF 1,07** · +5,5 R · acerto 52% | PF 0,62 · −37,5 R · acerto 38% | **−US$ 28,97** · PF 0,35 · DD 9,8% · 20 trades · pausou em 20/04/2025 |
| **0,5 a 1** | 1,5 / 1,0 / 0,05 / sem teto | 0,69/dia · **PF 1,41** · +82,2 R · acerto 65% | 0,73/dia · **PF 0,988** · −1,9 R · acerto 60% | PF 0,69 · −55,9 R · acerto 50% | **−US$ 8,30** · PF 0,81 · DD 11,1% · 17 trades · pausou em 14/02/2025 |
| **1 a 2** | 1,5 / 1,5 / 0,01 / sem teto | 1,24/dia · **PF 1,33** · +79,3 R · acerto 58% | 1,18/dia · **PF 0,985** · −2,3 R · acerto 55% | PF 0,64 · −69,6 R · acerto 45% | não testado (não foi finalista) |
| **2 a 3** | 1,5 / 2,0 / −0,025 / sem teto | 2,96/dia · **PF 1,24** · +173,6 R · acerto 51% | 3,07/dia · **PF 0,96** · −18,0 R · acerto 47% | PF 0,53 · −313,0 R · acerto 36% | não testado (não foi finalista) |

O que cada coluna quer dizer, em uma linha:

- **Aprendizado 2021–2024, sem custo:** como a tabela se sai nos mesmos dados em que aprendeu, sem spread (é o número mais otimista).
- **Avaliação 2025–2026, sem custo:** a mesma tabela em dados que ela nunca viu, ainda sem spread (mostra se a "esperteza" vale fora do treino).
- **Avaliação 2025–2026, com custo:** os mesmos dados novos, agora pagando o spread real da XM (o que se ganharia de verdade).
- **Testador US$ 300:** o robô de verdade no MT5, ticks reais, conta de US$ 300, lote mínimo da XM, com a pausa de segurança ligada.

Trades por dia: no aprendizado contam só os dias com mercado aberto (1.345 dias, porque até 2021 o BTC
na XM não abria no fim de semana); na avaliação e no Testador, 2025–2026 tem 718 dias com mercado aberto.
As faixas valem pelo número de trades por dia **no aprendizado**; na avaliação o mesmo cenário pode
sair um pouco da faixa (por exemplo, 3,07/dia no cenário da faixa 2–3).

Acerto: no treinador (aprendizado e avaliação) é a fração de trades com resultado em R acima de zero;
no Testador é a fração de trades com lucro em dinheiro acima de zero, já pagando o spread. Por isso os
dois não se comparam diretamente.

Uma pista para a etapa 2 (não muda a regra de escolha): o cenário stop 0,8 / alvo 3,0 / teto 2 foi o
que melhor se manteve fora do treino sem custo (PF 1,33 no aprendizado, 1,25 na avaliação sem custo),
mas com custo ficou em 0,65.

## 2. Os finalistas no Testador (US$ 300, 01/01/2025 a 18/12/2026)

Como nenhum dos 4 cenários escolhidos chegou a PF 1,2 sem custo em 2025–2026, os finalistas foram as **2 faixas de maior PF
sem custo na avaliação**: 0,3–0,5/dia (PF 1,07) e 0,5–1/dia (PF 0,988, à frente da faixa 1–2, que
ficou em 0,985). Cada um foi treinado de novo (50 passadas, sem spread) numa chave própria e a tabela
nova repetiu exatamente os números da varredura. (A tabela do finalista 1 foi treinada mais uma vez
depois dos testes no Testador, porque um teste rápido usou o mesmo magic e gravou nela; a tabela nova
repetiu de novo os números da varredura no aprendizado e na avaliação, sem e com custo.)

| | Finalista 1 (0,3–0,5/dia) | Finalista 2 (0,5–1/dia) |
|---|---|---|
| Configuração do Testador | `configs/BTCUSD/freq_1.ini` (magic 20261301) | `configs/BTCUSD/freq_2.ini` (magic 20261302) |
| Lucro | −US$ 28,97 | −US$ 8,30 |
| PF | 0,35 | 0,81 |
| Maior queda (saldo / capital) | 9,8% / 10,3% | 11,1% / 12,2% |
| Trades / acerto | 20 / 20% | 17 / 53% |
| Trades por dia (até a pausa) | 0,18 | 0,38 |
| Dias com recusa porque o risco no lote mínimo passava de 3% do saldo (o log registra no máximo 1 por dia) | 3 | 7 |
| Pausa de segurança | disparou em **20/04/2025** (acerto abaixo de 30%) e o robô não operou mais | disparou em **14/02/2025** (queda acima de 10%) e o robô não operou mais |

Para ver o período inteiro, os dois também rodaram **sem a pausa** (só para informação;
`freq_1_sempausa.ini` e `freq_2_sempausa.ini`):

| Sem pausa (2 anos) | Finalista 1 | Finalista 2 |
|---|---|---|
| Lucro | −US$ 93,65 | −US$ 152,13 |
| PF | 0,70 | 0,70 |
| Maior queda (saldo) | 32,8% | 55,7% |
| Trades / por dia / acerto | 214 / 0,30 / 37% | 316 / 0,44 / 47% |
| Dias com recusa pelo risco no lote mínimo (o log registra no máximo 1 por dia) | 12 | 113 |

O PF sem pausa (0,70) fica perto do PF "com custo" do treinador (0,62 e 0,69): o treinador e o Testador
contam a mesma história. O finalista 2 usa stop de 1,5 ATR; numa conta de US$ 300, o lote mínimo
(0,01) com esse stop passa de 3% do saldo com frequência, por isso houve recusa em 113 dias.

Teto de risco no lote mínimo: os testes acima usaram 3%; o arquivo da conta real (`real.set`) agora usa
1%, igual ao risco por trade. Aceitar um risco maior no lote mínimo é escolha do usuário (input
`InpRiscoMaxPct`): com US$ 300, 1% é US$ 3,00; um trade que no lote mínimo arrisca de US$ 3,40 a
US$ 4,82 abre com 3%, mas não abre com 1%.

## 3. Conclusão

- **Qual faixa vale a pena sem custo?** Só a de **0,3 a 0,5 trade por dia** fica no lucro sem custo nos
  dados novos, e com PF de apenas 1,07 (no aprendizado era 1,49). As outras ficam em torno de 1,0, ou
  seja, sem vantagem nenhuma. Entrar menos vezes ajuda um pouco, mas a vantagem que a tabela mostra no
  treino **não se repete fora dele**: nos 1.396 cenários com pelo menos 100 trades no aprendizado, a
  correlação entre o PF do aprendizado e o PF da avaliação (os dois sem custo) é de só 0,20 (vai de 0,
  nenhuma relação, a 1, relação perfeita); olhando só os 1.205 que operam 0,3 por dia ou mais (e com
  pelo menos 50 trades na avaliação), cai para 0,05. Ou seja, um PF alto no aprendizado quase não diz
  nada sobre o PF nos dados novos.
- **Quanto o spread tira?** Entre 0,08 e 0,19 R por trade, o que derruba o PF em 0,3 a 0,45. Um robô
  que fica "no zero a zero" sem custo vira PF 0,5–0,7 com custo. Para sobrar lucro depois do spread, a
  tabela precisaria de PF bem acima de 1,3 **nos dados novos e sem custo**, e hoje está em 1,07 no melhor caso.
- **O que a etapa 2 precisa resolver:**
  1. **Fazer a vantagem valer fora do treino.** Nas tabelas dos dois finalistas, só 66 das 100
     situações de mercado apareceram alguma vez com o robô fora do mercado nos 4 anos de aprendizado
     (contagem feita na própria tabela), e a diferença de nota entre "entrar" e "ficar de fora" é
     minúscula na maioria delas; o que ela aprende em
     2021–2024 não se repete em 2025–2026. É preciso uma descrição do mercado que diga algo de útil,
     não só mais passadas de treino.
  2. **Pagar o spread.** Trades que buscam alvos de 1 a 2 ATR em M15 pagam um spread que é uma fração
     grande do alvo. Alvos maiores (ou um tempo gráfico maior) e o spread no treino são o caminho.
  3. **Conta pequena.** Com US$ 300 e lote mínimo de 0,01, stops largos (1,5 ATR) fazem o robô recusar
     muitas entradas pelo teto de risco de 3%.
- **Não recomendo conta real** com nenhum destes cenários.

## 4. Como foi feito

- Dados: os mesmos exportados da XM para a validação anterior. Aprendizado: 31/12/2020 18:45 a
  31/12/2024 23:44 (128.812 barras de M15). Avaliação: 31/12/2024 23:45 a 18/12/2026 23:44 (68.720
  barras). As poucas horas antes de 01/01 são o aquecimento dos indicadores.
- Varredura: 3 stops (0,8 / 1,0 / 1,5 ATR) × 4 alvos (1,0 / 1,5 / 2,0 / 3,0 ATR), cada combinação
  treinada 50 passadas sem spread; depois, para cada uma, 32 limiares × 4 tetos (0, 1, 2, 3) = 1.536
  cenários, cada um medido nos 3 períodos/custos. Resultado completo: `relatorios/varredura_2026-12-22.csv`.
- Limiares usados: −0,5 −0,4 −0,3 −0,2 −0,1 −0,07 −0,05 −0,04 −0,03 −0,025 −0,02 −0,015 −0,012 −0,01
  −0,008 −0,006 −0,005 −0,004 −0,003 −0,002 −0,001 0 0,001 0,002 0,005 0,01 0,02 0,03 0,05 0,1 0,2 0,3.
  A grade do plano (−0,5 a 0,3, de 0,1 em 0,1) não chegava bem às faixas pedidas: sem teto, com limiar
  até −0,05 a tabela entra de 4 a 52 vezes por dia, e com limiar 0 ou mais cai para 0 a 2,7 por dia,
  dependendo do stop/alvo. Por isso foram acrescentados os pontos entre −0,05 e 0,05. A frequência muda em degraus: vários
  limiares vizinhos dão exatamente o mesmo resultado; nesses casos foi usado um valor do meio do degrau.
- Faixas: 0,3 ≤ x < 0,5; 0,5 ≤ x < 1; 1 ≤ x < 2; 2 ≤ x ≤ 3 trades por dia (no aprendizado).
- Testador: modo AVALIAR, ticks reais, depósito US$ 300, risco 1% por trade, teto de risco no lote
  mínimo 3%, pausa ligada, sem exploração.
- O aprendizado de produção (magic 20261222) não foi alterado. As tabelas dos finalistas ficaram em
  `Common\Files\QLEARN\BTCUSD_M15_20261301_backtest.bin` e `BTCUSD_M15_20261302_backtest.bin`
  (o usuário decide se ficam ou saem). Os testes rápidos do teto e do risco usam o magic **20261309**,
  só para teste.

## 5. Conferir o teto por dia quando o robô é reiniciado no meio do dia (conta demo)

Ao ser recolocado no gráfico, o robô conta no histórico as entradas que já fez hoje, para o teto por
dia continuar valendo. Para conferir:

1. Numa conta **demo** (hedging), gráfico BTCUSD M15, colocar o robô com o magic de teste **20261309**,
   teto por dia 2 e limiar −1 (entra quase toda barra). Na aba Experts deve aparecer a linha
   `entradas hoje (desde AAAA.MM.DD 00:00): 0; teto por dia 2`.
2. Depois da 1ª entrada do dia, tirar o robô do gráfico e colocá-lo de novo com os mesmos ajustes, **no
   mesmo tempo gráfico** (em outro tempo gráfico ele usa outra tabela). A linha deve dizer
   `entradas hoje (desde ...): 1; teto por dia 2`.
3. Depois da 2ª entrada, reiniciar de novo: a linha deve dizer `entradas hoje (desde ...): 2`, e o robô
   não abre mais nada até a meia-noite do servidor. Depois dela, volta a entrar.
4. No fim, tirar os arquivos `BTCUSD_M15_20261309_*` da pasta `Common\Files\QLEARN` (mover para uma
   pasta de backup), para não misturar com outros testes.
