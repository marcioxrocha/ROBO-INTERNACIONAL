# QLEARN v1 — treino estável: quanto o acaso pesa, e o mês a mês de novo (BTCUSD M15, XM)

Data: 22/12/2026. Tudo no treinador do robô (fora do MT5). Nenhum teste no Testador, nada mudou no
aprendizado de produção.

## A pergunta

O teste mês a mês (`mes_a_mes.md`) mostrou que o treino é instável: **uma única barra de 15 minutos a mais**
mudou o cenário f03_05 de 0,32 para 1,34 trade/dia. Foram feitas duas mudanças no treinador para tentar
resolver isso: treinar a mesma tabela **várias vezes** (com sementes diferentes) e usar a **média**, e exigir um
**mínimo de visitas** antes de entrar numa situação de mercado. Aqui está a medição: quanto o resultado muda
por puro acaso, se as mudanças resolveram, e como fica o mês a mês com o treino novo.

## Termos usados

- **Semente:** o número que define a sequência de "jogadas ao acaso" do treino; mesma semente e mesmos dados
  = mesma tabela; outra semente = outro treino, com os mesmos dados.
- **Tabela média:** a tabela feita juntando as tabelas de várias sementes (cada nota é a média das notas das
  sementes, pesada pelo número de visitas). É ela que decide os trades no treino novo.
- **Mínimo de visitas:** quantas vezes o treino precisa ter passado por uma situação (e testado aquela
  entrada), somando todas as passadas do treino (e todas as sementes, na tabela média), para o robô aceitar
  entrar nela; abaixo disso, fica de fora. 0 = sem mínimo (como antes). Atenção: cada passada conta de
  novo, então uma situação que apareceu **uma única vez** em 4 anos já soma 50 com 50 passadas.
- **Ruído (barulho) do treino:** quanto o resultado muda só por trocar a semente; uma diferença menor que
  isso não prova nada.
- **Desvio:** o tamanho típico da variação de uma semente para outra (desvio-padrão); a faixa mín.–máx.
  mostra os extremos.
- **PF (fator de lucro):** soma dos ganhos dividida pela soma das perdas. Acima de 1 ganha; abaixo de 1 perde.
- **R:** o resultado do trade dividido pelo que ele arriscava até o stop (perder o stop inteiro = −1R).
- **Sem custo / com custo:** a conta sem spread / pagando o spread real da XM de cada minuto.
- **Trades/dia:** número de trades dividido pelos dias do período avaliado (2025-01-01 a 2026-12-18).
- **Cenário:** uma combinação de stop / alvo / limiar de entrada / teto por dia (os mesmos de
  `mes_a_mes.md`, lista na seção 6).
- **Janela / fixa / peso por idade / % de meses positivos:** como em `mes_a_mes.md`.

## Resumo

- **O acaso do treino pesa muito.** Treinando a mesma tabela 10 vezes, só mudando a semente, o mesmo cenário
  faz de 67 a 1.180 trades em 2025–2026 (f03_05), e o PF sem custo varia ±0,04 a ±0,11 (±0,27 no
  sl08_tp3). A "barra a mais" do `mes_a_mes.md` era só isso: outra semente.
- **O mínimo de visitas não muda quase nada** (0, 10, 30 ou 100 dão o mesmo resultado), porque do jeito que
  é contado ele só bloqueia situações quase nunca vistas, que também quase não aparecem em 2025–2026. A
  instabilidade vem de outro lugar: umas poucas situações **muito frequentes** em que entrar e ficar de fora
  valem quase o mesmo; cada semente as coloca de um lado ou do outro do limiar por sorte.
- **A tabela média opera bem menos** e, com custo, perde menos (melhor caso: PF 0,82 com custo, contra 0,58
  da média das sementes), mas **ainda não é estável**: com uma barra a menos, o f03_05 ainda vai de 216
  para 69 trades e o f1_2 de 1.572 para 367.
- **Mês a mês com o treino novo:** sem custo, PF médio 0,93 a 0,99 em todas as janelas (antes 0,91 a 1,00);
  com custo, 0,54 a 0,62 (antes 0,47 a 0,53), em boa parte porque opera menos (0,7 a 1,2 trade/dia, antes
  1,7 a 2,6).
  Nenhuma janela bate a fixa; nenhuma linha chega a PF 1 com custo.
- **O robô NÃO vai para conta real.**

## 1. Ruído: quanto o resultado muda de uma semente para outra

A mesma tabela fixa (2021–2024, 50 passadas, treino sem spread) foi treinada **10 vezes**, mudando só a
semente, e cada uma foi conferida em 2025–2026 (que nenhuma viu). Por cenário: a faixa de trades das 10
sementes e o desvio de trades/dia e de PF. Mínimo de visitas 0 (como antes).

| Cenário | Trades das 10 sementes (mín.–máx.) | Trades/dia: média ± desvio (faixa) | PF sem custo: média ± desvio (faixa) | PF com custo: média ± desvio (faixa) |
|---|---|---|---|---|
| f03_05 (0,3–0,5/dia) | 67 – 1.180 | 0,70 ± 0,57 (0,09 a 1,64) | 0,95 ± 0,11 (0,76 a 1,07) | 0,48 ± 0,11 (0,37 a 0,62) |
| f05_1 (0,5–1/dia) | 306 – 3.267 | 1,38 ± 1,27 (0,43 a 4,55) | 0,98 ± 0,07 (0,88 a 1,14) | 0,58 ± 0,10 (0,41 a 0,69) |
| f1_2 (1–2/dia) | 256 – 1.637 | 0,82 ± 0,62 (0,36 a 2,28) | 0,99 ± 0,05 (0,95 a 1,09) | 0,66 ± 0,12 (0,42 a 0,81) |
| f2_3 (2–3/dia) | 1.735 – 7.212 | 5,19 ± 2,35 (2,42 a 10,04) | 1,02 ± 0,04 (0,96 a 1,08) | 0,50 ± 0,07 (0,38 a 0,59) |
| sl08_tp3 | 17 – 1.409 | 0,37 ± 0,59 (0,02 a 1,96) | 1,11 ± 0,27 (0,67 a 1,46) | 0,49 ± 0,15 (0,25 a 0,70) |
| sl08_tp3_l03 (só registro) | 0 – 75 (poucos trades) | 0,04 ± 0,04 | não serve (poucos trades) | — |

O que isso mostra:

- **O número de trades é quase todo sorte.** No mesmo cenário, com os mesmos dados, uma semente faz 67
  trades e outra 1.180 (f03_05); no sl08_tp3, de 17 a 1.409. O desvio de trades/dia é do tamanho da própria
  média. As faixas de frequência "0,3–0,5/dia", "1–2/dia" etc. foram achadas com **uma** semente; com outra
  semente, o mesmo cenário cai em outra faixa.
- **A semente 0 é exatamente a tabela da varredura** (`frequencia.md`): f03_05 com 226 trades e PF 1,07,
  f1_2 com 845 e 0,99, sl08_tp3 com 388 e 1,25. E os números da "fixa deste teste" do `mes_a_mes.md`
  caem dentro da faixa das 10 sementes ou perto dela (960 e 17 dentro; 208 pouco abaixo da menor semente,
  256). Ou seja: a "barra a mais" não mudou o
  mercado que o robô viu; ela só trocou o sorteio, como se fosse outra semente.
- **O PF sem custo varia ±0,04 a ±0,11 nos 4 cenários de faixa** (±0,27 no sl08_tp3). Qualquer diferença de
  PF menor que isso, entre janelas ou cenários treinados com uma semente só, não prova nada. As vantagens de
  janela do `mes_a_mes.md` (0,04 a 0,07) estão abaixo desse ruído.
- **Nenhuma semente passa de PF 0,81 com custo**, em nenhum cenário.

### O mínimo de visitas quase não muda nada

O mesmo teste com mínimo de visitas 0, 10, 30 e 100 (médias das 10 sementes, sem custo):

| Cenário | Trades/dia (0 / 10 / 30 / 100) | PF médio (0 / 10 / 30 / 100) | Desvio do PF (0 / 10 / 30 / 100) |
|---|---|---|---|
| f03_05 | 0,70 / 0,70 / 0,70 / 0,70 | 0,95 / 0,96 / 0,96 / 0,95 | 0,11 / 0,10 / 0,10 / 0,10 |
| f05_1 | 1,38 / 1,37 / 1,37 / 1,37 | 0,98 / 0,98 / 0,98 / 0,98 | 0,07 / 0,07 / 0,07 / 0,07 |
| f1_2 | 0,82 / 0,82 / 0,81 / 0,81 | 0,99 / 0,99 / 0,99 / 1,00 | 0,05 / 0,05 / 0,05 / 0,05 |
| f2_3 | 5,19 / 5,19 / 5,19 / 5,18 | 1,02 / 1,02 / 1,02 / 1,02 | 0,04 / 0,04 / 0,04 / 0,04 |
| sl08_tp3 | 0,37 / 0,37 / 0,37 / 0,37 | 1,11 / 1,10 / 1,09 / 1,07 | 0,27 / 0,24 / 0,27 / 0,27 |

O desvio de trades/dia também é o mesmo com qualquer mínimo (0,57 / 1,27 / 0,62 / 2,35 / 0,59, nessa
ordem de cenários).

**Por que o mínimo não morde.** A contagem de visitas soma todas as atualizações do treino, em todas as 50
passadas (e, na tabela média, em todas as sementes). Assim, "100 visitas" pode ser uma situação vista
**uma vez só** em 4 anos. Exemplo: o estado 40 aparece em 1 barra por passada (50 no total por semente); a
entrada nele tem 8 a 19 visitas numa semente e 109 a 118 na tabela média — passa até pelo mínimo de 100.
De 0 a 100, a regra só barra situações quase nunca vistas, e essas também são raras em 2025–2026: por isso
muda poucos trades (em média menos de 10 por semente, em 2 anos). A suspeita do `mes_a_mes.md` ("entrar em situações que nunca viu") existe, mas pesa
pouco no número de trades.

**O que realmente causa a variação.** Olhando dentro das tabelas (f2_3, limiar −0,025): há umas poucas
situações de mercado **muito frequentes** em que a nota de entrar fica colada na de ficar de fora. O estado
64 ("lateral calmo") aparece em cerca de 1 de cada 15 barras (cerca de 442 mil visitas por semente); a
diferença entre entrar e ficar de fora vai de −0,29 a −0,011 entre as sementes, contra um limiar de −0,025.
Numa semente ele passa do limiar e o robô passa a poder entrar em boa parte dessas barras; nas outras
nove, não. O mesmo acontece
com os estados 94, 96, 93, 53 e 17 (cada um vira "entrar" em só 1 a 4 das 10 sementes). Basta uma semente
colocar um deles do lado de "entrar" para os trades por dia se multiplicarem. A tabela média, que junta as
sementes, deixa **todos** esses de fora — é por isso que no f2_3 ela cai de 5,19 para 0,64 trade/dia. No
f03_05 (limiar −0,005) acontece o mesmo com os estados 43, 96, 93, 53 e 14 (cada um entra em 1 de 10
sementes).

Para o mínimo de visitas funcionar de verdade seria preciso contar quantas vezes a situação apareceu no
mercado (e não quantas atualizações recebeu), ou usar um mínimo muito maior. Fica como possível próximo
passo; não foi testado aqui.

## 2. Tabela média contra a média das sementes

A tabela média das 10 sementes, conferida no mesmo período (2025–2026), contra a média do que as 10
sementes fizeram separadas. Mínimo de visitas 0 (com 30 o resultado é o mesmo, ±3 trades; na tabela média de
10 sementes, mínimo 30 equivale a ~3 por semente).

| Cenário | Sementes separadas: trades/dia (média) | PF sem custo | PF com custo | Tabela média: trades | trades/dia | PF sem custo | PF com custo |
|---|---|---|---|---|---|---|---|
| f03_05 | 0,70 | 0,95 | 0,48 | 70 (poucos trades) | 0,10 | 0,99 | 0,48 |
| f05_1 | 1,38 | 0,98 | 0,58 | 336 | 0,47 | 1,09 | 0,82 |
| f1_2 | 0,82 | 0,99 | 0,66 | 313 | 0,44 | 0,98 | 0,75 |
| f2_3 | 5,19 | 1,02 | 0,50 | 462 | 0,64 | 1,09 | 0,76 |
| sl08_tp3 | 0,37 | 1,11 | 0,49 | 119 | 0,17 | 1,32 | 0,59 |
| sl08_tp3_l03 (registro) | 0,04 | — | — | 2 (poucos trades) | 0,00 | — | — |

- **A tabela média entra muito menos.** Ela fica com a média das notas, e a preferência por "entrar" que
  era sorte de uma semente se desfaz na média: os estados frequentes e "empatados" da seção 1 ficam de
  fora, e sobram as situações em que as sementes concordam. Resultado:
  bem menos trades que a média das sementes (no f2_3, 0,64/dia contra 5,19; menos até que a pior semente),
  e os cenários de faixa ficam **abaixo da faixa de frequência** para a qual o limiar foi escolhido (f03_05
  com 0,10/dia, f1_2 com 0,44, f2_3 com 0,64; o f05_1, com 0,47, fica perto do 0,5). Os limiares precisam ser escolhidos de novo na tabela média.
- **O PF da tabela média é melhor que o da média das sementes** em 4 dos 5 cenários sem custo
  (1,09 contra 0,98 no f05_1 e contra 1,02 no f2_3) e em 4 dos 5 com custo, igual no outro (0,82 contra 0,58 no f05_1; 0,76 contra 0,50
  no f2_3). Parte disso é só operar menos (paga menos spread); mesmo assim, **com custo continua abaixo de 1
  em todos**. O melhor caso com custo, 0,82 (f05_1), ainda perde.

## 3. "Uma barra a menos": antes e depois

É a prova direta. A tabela fixa foi treinada de novo do jeito novo (**média de 5 sementes, mínimo de
visitas 30**) duas vezes: com os dados completos e com **uma barra de 15 minutos a menos** (a de 31/12/2024
23:45, a mesma remoção do `mes_a_mes.md`). Se o treino estivesse estável, as duas dariam quase o mesmo
resultado. Conferido mês a mês em 2025–2026 (24 meses), totais; formato: trades / trades por dia / PF.

| Cenário | Antes: dados completos | Antes: 1 barra a menos | Depois: dados completos | Depois: 1 barra a menos | PF com custo, antes (completo / 1 a menos) | PF com custo, depois (completo / 1 a menos) |
|---|---|---|---|---|---|---|
| f03_05 | 960 / 1,34 / 0,92 | 226 / 0,32 / 1,07 | 216 / 0,30 / 1,09 | 69 / 0,10 / 0,85 (poucos trades) | 0,51 / 0,62 | 0,59 / 0,42 |
| f05_1 | 414 / 0,58 / 1,12 | 524 / 0,73 / 0,99 | 341 / 0,48 / 1,05 | 382 / 0,53 / 1,08 | 0,73 / 0,69 | 0,84 / 0,83 |
| f1_2 | 208 / 0,29 / 0,99 | 846 / 1,18 / 0,98 | 1.572 / 2,19 / 0,94 | 367 / 0,51 / 1,02 | 0,67 / 0,64 | 0,64 / 0,77 |
| f2_3 | 4.595 / 6,41 / 0,98 | 2.202 / 3,07 / 0,96 | 688 / 0,96 / 0,98 | 528 / 0,74 / 1,04 | 0,46 / 0,53 | 0,51 / 0,70 |
| sl08_tp3 | 17 / 0,02 / 0,52 (poucos trades) | 388 / 0,54 / 1,25 | 84 / 0,12 / 0,89 (poucos trades) | 77 / 0,11 / 1,25 (poucos trades) | 0,22 / 0,65 | 0,53 / 0,60 |
| sl08_tp3_l03 (registro) | 0 | 75 (poucos trades) | 14 (poucos trades) | 14 (poucos trades) | — | — |

- **Parece ter melhorado em 2 cenários** (uma comparação só em cada, então é indício, não prova): no f05_1 (341 contra 382 trades, PF 1,05 e 1,08) e no f2_3 (688 contra 528,
  PF 0,98 e 1,04) a barra a mais quase não muda mais o resultado. No sl08_tp3 o número de trades ficou
  parecido (84 e 77), mas o PF ainda pula de 0,89 para 1,25; com menos de 100 trades, não dá para julgar.
- **Não melhorou em 2:** no f03_05 os trades ainda triplicam (69 → 216) e o PF vai de 0,85 para 1,09 — uma
  diferença de PF **maior** que a de antes (0,24 contra 0,15). No f1_2 os trades ainda quadruplicam
  (367 → 1.572), como antes (208 → 846, ao contrário).
- O mínimo de visitas não tem papel nisso: com mínimo 0, os resultados da "1 barra a menos" ficam iguais
  (diferença de no máximo 3 trades; arquivo `estabilidade_min0_2026-12-22.csv`).
- **Conclusão desta seção: o treino ainda não está estável.** A média de 5 sementes diminui o salto em
  alguns cenários, mas não em todos; o número de trades de uma estratégia ainda pode mudar 3 a 4 vezes por
  causa de um detalhe dos dados.

## 4. Mês a mês com o treino novo, contra o mês a mês anterior

O mesmo teste do `mes_a_mes.md` (cada mês de 2025–2026 avaliado com uma tabela treinada só com o passado),
agora com **média de 5 sementes e mínimo de visitas 30**. Os 24 meses foram avaliados em todas as linhas.

### Média dos 5 cenários, por janela

| Janela | Antes: PF sem custo | PF com custo | Trades/dia | Depois: PF sem custo | PF com custo | Trades/dia |
|---|---|---|---|---|---|---|
| 3 meses | 0,98 | 0,48 | 2,49 | 0,93 | 0,54 | 1,24 |
| 6 meses | 1,00 | 0,53 | 2,20 | 0,96 | 0,55 | 0,80 |
| 12 meses | 0,97 | 0,47 | 2,07 | 0,99 | 0,59 | 0,73 |
| Peso por idade | 0,97 | 0,48 | 2,59 | 0,94 | 0,54 | 1,00 |
| Fixa | 0,91 | 0,52 | 1,73 | 0,99 | 0,62 | 0,81 |

Só nos 4 cenários de faixa (sem o sl08_tp3), PF sem custo depois: 3 meses 0,93, 6 meses 0,93, 12 meses 1,00,
peso por idade 0,95, fixa 1,02 (antes: 0,94 / 1,00 / 0,99 / 1,01 / 1,00).

### Por janela e cenário (totais dos 24 meses)

"Poucos trades" = menos de 100 trades nos 24 meses. % meses + = meses com soma de R acima de zero.

| Cenário | Janela | Antes: trades | trades/dia | PF sem | PF com | % meses + (sem / com) | Depois: trades | trades/dia | PF sem | PF com | % meses + (sem / com) |
|---|---|---|---|---|---|---|---|---|---|---|---|
| f03_05 | 3 meses | 487 | 0,68 | 0,92 | 0,47 | 46% / 12% | 369 | 0,51 | 0,92 | 0,57 | 46% / 17% |
| f03_05 | 6 meses | 583 | 0,81 | 1,12 | 0,54 | 50% / 17% | 284 | 0,40 | 0,86 | 0,46 | 33% / 12% |
| f03_05 | 12 meses | 511 | 0,71 | 0,88 | 0,42 | 33% / 12% | 196 | 0,27 | 0,98 | 0,62 | 42% / 25% |
| f03_05 | peso por idade | 565 | 0,79 | 1,11 | 0,53 | 42% / 8% | 251 | 0,35 | 1,02 | 0,56 | 46% / 25% |
| f03_05 | fixa | 960 | 1,34 | 0,92 | 0,51 | 58% / 4% | 216 | 0,30 | 1,09 | 0,59 | 54% / 38% |
| f05_1 | 3 meses | 1354 | 1,89 | 0,92 | 0,51 | 38% / 8% | 1080 | 1,51 | 0,97 | 0,62 | 42% / 4% |
| f05_1 | 6 meses | 1223 | 1,71 | 1,00 | 0,62 | 42% / 12% | 595 | 0,83 | 0,88 | 0,56 | 29% / 12% |
| f05_1 | 12 meses | 1164 | 1,62 | 1,04 | 0,56 | 58% / 25% | 564 | 0,79 | 1,00 | 0,67 | 42% / 29% |
| f05_1 | peso por idade | 1335 | 1,86 | 0,96 | 0,51 | 50% / 8% | 645 | 0,90 | 0,89 | 0,63 | 33% / 17% |
| f05_1 | fixa | 414 | 0,58 | 1,12 | 0,73 | 75% / 29% | 341 | 0,48 | 1,05 | **0,84** | 54% / 33% |
| f1_2 | 3 meses | 1189 | 1,66 | 0,94 | 0,48 | 42% / 8% | 1171 | 1,63 | 0,91 | 0,58 | 38% / 17% |
| f1_2 | 6 meses | 1111 | 1,55 | 0,92 | 0,51 | 29% / 4% | 732 | 1,02 | 1,03 | 0,63 | 46% / 8% |
| f1_2 | 12 meses | 997 | 1,39 | 0,99 | 0,55 | 46% / 21% | 537 | 0,75 | 0,98 | 0,67 | 54% / 38% |
| f1_2 | peso por idade | 1062 | 1,48 | 0,93 | 0,52 | 42% / 12% | 820 | 1,14 | 0,98 | 0,54 | 50% / 17% |
| f1_2 | fixa | 208 | 0,29 | 0,99 | 0,67 | 42% / 21% | 1572 | 2,19 | 0,94 | 0,64 | 38% / 8% |
| f2_3 | 3 meses | 5402 | 7,53 | 0,98 | 0,44 | 50% / 0% | 1490 | 2,08 | 0,93 | 0,51 | 50% / 0% |
| f2_3 | 6 meses | 4733 | 6,60 | 0,94 | 0,43 | 33% / 0% | 986 | 1,38 | 0,94 | 0,56 | 50% / 21% |
| f2_3 | 12 meses | 4395 | 6,13 | 1,05 | 0,47 | 54% / 0% | 1072 | 1,50 | 1,02 | 0,56 | 54% / 17% |
| f2_3 | peso por idade | 5993 | 8,36 | 1,05 | 0,48 | 62% / 0% | 1605 | 2,24 | 0,92 | 0,48 | 46% / 4% |
| f2_3 | fixa | 4595 | 6,41 | 0,98 | 0,46 | 42% / 0% | 688 | 0,96 | 0,98 | 0,51 | 54% / 12% |
| sl08_tp3 | 3 meses | 484 | 0,68 | 1,15 | 0,49 | 38% / 17% | 346 | 0,48 | 0,91 | 0,42 | 42% / 17% |
| sl08_tp3 | 6 meses | 249 | 0,35 | 1,02 | 0,56 | 54% / 21% | 275 | 0,38 | 1,07 | 0,53 | 50% / 21% |
| sl08_tp3 | 12 meses | 342 | 0,48 | 0,88 | 0,36 | 21% / 8% | 241 | 0,34 | 0,97 | 0,45 | 46% / 25% |
| sl08_tp3 | peso por idade | 345 | 0,48 | 0,78 | 0,34 | 25% / 8% | 262 | 0,37 | 0,89 | 0,52 | 38% / 25% |
| sl08_tp3 | fixa | 17 (poucos trades) | 0,02 | 0,52 | 0,22 | 8% / 4% | 84 (poucos trades) | 0,12 | 0,89 | 0,53 | 42% / 29% |
| sl08_tp3_l03 | 3 meses | 131 | 0,18 | 0,79 | 0,33 | 21% / 8% | 103 | 0,14 | 0,81 | 0,40 | 29% / 17% |
| sl08_tp3_l03 | 6 meses | 29 (poucos trades) | 0,04 | 1,12 | 0,65 | 25% / 12% | 41 (poucos trades) | 0,06 | 1,11 | 0,40 | 29% / 17% |
| sl08_tp3_l03 | 12 meses | 57 (poucos trades) | 0,08 | 0,63 | 0,33 | 21% / 17% | 42 (poucos trades) | 0,06 | 0,49 | 0,22 | 21% / 12% |
| sl08_tp3_l03 | peso por idade | 30 (poucos trades) | 0,04 | 0,73 | 0,38 | 17% / 4% | 21 (poucos trades) | 0,03 | 0,41 | 0,27 | 4% / 0% |
| sl08_tp3_l03 | fixa | 0 (poucos trades) | 0,00 | — | — | 0% / 0% | 14 (poucos trades) | 0,02 | 1,12 | 0,40 | 25% / 17% |

O que dá para ler:

- **O robô opera menos** (de 1,7 a 2,6 trades/dia em média para 0,7 a 1,2), porque a tabela média só entra onde
  as sementes concordam. No f2_3 as janelas caíram de 6–8 trades/dia para 1–2.
- **Sem custo, nada mudou de verdade:** a média dos 5 cenários continua entre 0,93 e 0,99 em todas as
  janelas. Nenhuma janela fica acima da fixa (1,02 nos 4 de faixa) por mais que o ruído do treino.
  **Dar mais peso ao recente continua sem mostrar ganho.**
- **Com custo melhorou um pouco, em boa parte porque opera menos:** a média passou de 0,47–0,53 para 0,54–0,62, e
  o % de meses positivos com custo subiu em muitas linhas. Mesmo assim, **nenhuma linha chega a PF 1 com
  custo**; a melhor é a fixa no f05_1, com 0,84 (341 trades em 2 anos).
- O mínimo de visitas 30 corta pouco também aqui: repetindo a avaliação com mínimo 0 (as mesmas tabelas;
  arquivo `estabilidade_min0_2026-12-22.csv`),
  os trades sobem no máximo ~10% (nas janelas de 3 e 6 meses) e o PF muda no máximo 0,08 (fora as linhas
  de poucos trades).

## 5. Conclusão

- **O treino ficou estável? Não.** Treinar várias sementes e usar a média ajuda (o robô fica mais calmo,
  opera menos e o resultado deixa de pular em 2 dos 5 cenários), mas no teste da "barra a menos" o
  f03_05 ainda vai de 69 para 216 trades e o f1_2 de 367 para 1.572. Uma estratégia ainda pode mudar 3 a 4
  vezes de frequência por um detalhe dos dados.
- **Qual mínimo de visitas equilibra estabilidade e número de trades? Nenhum dos valores testados (0 a
  100) faz diferença**, porque contado assim ele só barra situações quase nunca vistas. A instabilidade vem de
  poucas situações muito frequentes em que entrar e ficar de fora quase empatam. O mínimo de 30 pode ficar
  (não atrapalha), mas não resolve.
- **Sobrou vantagem sem custo? Não dá para afirmar.** Nos 4 cenários de faixa, as tabelas médias (ruído e
  mês a mês) ficam entre PF 0,86 e 1,09 sem custo, dentro do ruído do treino (±0,04 a ±0,11). O 1,09 da fixa
  no f03_05 vira 0,85 com uma barra a menos. O sl08_tp3 chega a 1,32 (119 trades), mas oscila entre 0,89 e
  1,25 com poucos trades, e foi escolhido por ter ido bem em 2025–2026.
- **O custo ainda come tudo? Sim.** Nenhuma semente, nenhuma tabela média e nenhuma janela passou de PF
  0,84 com custo. Operar menos reduz o estrago, mas não o transforma em lucro.
- **O que vem a seguir (etapa 2):**
  1. Fazer as notas assentarem: reduzir a exploração e o passo de correção ao longo do treino, para a
     tabela parar de oscilar; medir de novo com `qlearn ruido` e com o teste da barra a menos.
  2. Tratar os estados frequentes e "empatados" (seção 1): só entrar quando a vantagem for clara: em vez de um limiar fixo pequeno, exigir que entrar seja melhor
     que ficar de fora **com folga maior que a variação entre as sementes** (por exemplo, todas as sementes
     concordarem).
  3. Possível: contar quantas vezes a situação apareceu no mercado, e não as atualizações, para o mínimo
     de visitas morder (não testado).
  4. Escolher os limiares de novo na tabela média (as faixas de frequência antigas não valem mais).
  5. Atacar o custo: trades que paguem o spread (alvos maiores em relação ao spread, ou filtrar horários
     de spread alto). Sem isso, nenhuma estabilidade vira lucro.
  6. Só depois voltar a comparar janelas e peso do recente.
- **O robô NÃO vai para conta real.**

## 6. Como foi feito

Tudo com `INTERNACIONAL/QLEARN - v1/cerebro/target/release/qlearn.exe`, rodando de `INTERNACIONAL/QLEARN - v1`
(`<dados>` = `%APPDATA%\MetaQuotes\Terminal\Common\Files\QLEARN\dados`). Os três testes rodaram ao mesmo tempo
(cada um usa um núcleo).

- **Ruído** (6 min 47 s):
  `qlearn ruido --csv <dados\aprender> --csv-aval <dados\avaliar> --chave BTCUSD_M15_20261222 --epocas 50
  --sementes 10 --cenarios relatorios/cenarios_mes_a_mes.csv --min-visitas 0,10,30,100 --sem-spread
  --saida relatorios/ruido_2026-12-22.csv --trabalho C:\tmp\qlearn_ruido\20261222-1644`.
  Treino 2021–2024 (sem spread), 10 sementes por par de stop/alvo; cada semente e a tabela média avaliadas
  em 2025–2026, sem e com custo. O `ruido_2026-12-22.csv` tem uma linha por cenário × mínimo × tabela (`s0` a
  `s9`, `media`) × custo, e uma linha `resumo` com média, desvio, mínimo e máximo das sementes.
- **Mês a mês estável** (52 min 14 s):
  `qlearn mensal --csv <dados\aprender>,<dados\avaliar> --chave BTCUSD_M15_20261222 --inicio 2025-01
  --fim 2026-12 --janelas 3,6,12,peso,fixa --epocas 20 --epocas-fixa 50 --meia-vida 6 --fixa-ate 2025-01
  --sem-spread --sementes 5 --min-visitas 30 --cenarios relatorios/cenarios_mes_a_mes.csv
  --saida relatorios/mes_a_mes_estavel_2026-12-22.csv --trabalho C:\tmp\qlearn_mensal_estavel\20261222-1644`
  (o mesmo comando do `mes_a_mes.md` §7, com 5 sementes e mínimo 30). Mesmo formato do `mes_a_mes_2026-12-22.csv`.
- **Formato dos arquivos mês a mês** (os três): para cada cenário e custo há 24 linhas de mês (2025-01 a
  2026-12) e mais uma linha `TOTAL` com o resultado dos 24 meses — por isso aparecem 25 rótulos em `mes`, e
  somar todas as linhas dá o dobro; use só a `TOTAL` ou só os meses.
- **Uma barra a menos** (3 min 12 s): cópia dos dois arquivos de `dados\avaliar` em
  `C:\tmp\qlearn_umabarra_20261222-1644\avaliar`, sem as linhas com `tempo` < 1735689600 (sai 1 linha de
  barras e 15 de M1, como no `mes_a_mes.md` §7; os originais não foram mexidos), e
  `qlearn mensal --csv <dados\aprender>,<copia> ... --janelas fixa --epocas 20 --epocas-fixa 50
  --fixa-ate 2025-01 --sem-spread --sementes 5 --min-visitas 30 ...`. Resultado em
  `relatorios/uma_barra_a_menos_estavel_2026-12-22.csv`. O lado "dados completos" é a fixa do teste mês a
  mês estável.
- **Separar o efeito do mínimo de visitas:** as mesmas tabelas (mês a mês estável e barra a menos) foram
  avaliadas de novo com `--min-visitas 0 --continuar` (só avaliação, sem treinar; 8 s e 3 s). Resultado em
  `relatorios/estabilidade_min0_2026-12-22.csv` (mesmo formato do mês a mês, com uma coluna `teste` na
  frente: `mes_a_mes` ou `uma_barra_a_menos`).
- **Conferência:** a semente 0 do ruído repete exatamente a varredura de `frequencia.md` (f03_05: 226
  trades, PF 1,07; f1_2: 845, 0,99; sl08_tp3: 388, 1,25).
- **Detalhe do mínimo de visitas na tabela média:** a contagem de visitas da tabela média é a **soma** das
  sementes e de todas as passadas do treino; com 10 sementes, mínimo 30 equivale a ~3 visitas por semente, somando as 50 passadas.
  Como o mínimo quase não muda nada nem numa semente só, isso não altera as conclusões.
- **Olhar dentro das tabelas (seção 1):** `qlearn inspecionar --dados C:\tmp\qlearn_ruido\20261222-1644\<par>\s0..s9`
  (e a pasta do par para a tabela média) `--chave BTCUSD_M15_20261222 --saida <csv>`, para os pares 1_1.5
  (f03_05) e 1.5_2 (f2_3); para cada estado, sem posição, compara a melhor nota de entrar com a de ficar de
  fora contra o limiar do cenário, e conta as visitas.
- Cenários (kSL / kTP / limiar / teto): f03_05 = 1,0 / 1,5 / −0,005 / 2; f05_1 = 1,5 / 1,0 / 0,05 / sem teto;
  f1_2 = 1,5 / 1,5 / 0,01 / sem teto; f2_3 = 1,5 / 2,0 / −0,025 / sem teto; sl08_tp3 = 0,8 / 3,0 / −0,001 / 2;
  sl08_tp3_l03 = 0,8 / 3,0 / 0,3 / 2 (só registro, fora das médias). Detalhes em `mes_a_mes.md` §7.
