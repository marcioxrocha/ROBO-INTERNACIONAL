# QLEARN v1 — teste mês a mês: dar mais peso ao recente ajuda? (BTCUSD M15, XM)

Data: 22/12/2026. Tudo no treinador do robô (fora do MT5). Nenhum teste no Testador, nada mudou no robô nem
no aprendizado de produção.

## A pergunta

Você sugeriu que o robô deveria dar muito mais atenção ao que aconteceu há pouco do que ao que aconteceu
há anos. Para testar isso de forma justa, cada mês de 2025 e 2026 foi tratado como um "mês ao vivo": o robô
aprendeu **só com os meses anteriores** e foi conferido **no mês seguinte, que ele nunca viu**. Isso foi
repetido para 24 meses (jan/2025 a dez/2026; dezembro de 2026 vai só até o dia 18).

## Termos usados

- **Aprendizado / avaliação:** aprendizado é o período que o robô usa para montar a tabela; avaliação é o
  período seguinte, que ele nunca viu, onde se confere se o que aprendeu funciona.
- **Janela:** quantos meses para trás o robô usa para aprender antes de cada mês (3, 6 ou 12 meses).
- **Peso por idade:** o robô aprende com todo o histórico, mas cada mês vale menos quanto mais antigo for.
- **Meia-vida:** a idade em que um mês passa a valer a metade; aqui, 6 meses (12 meses atrás vale ¼, 18 vale ⅛).
- **Tabela fixa:** o jeito de hoje: aprende uma vez com 2021–2024 e não muda mais (é a referência).
- **Varredura:** o teste anterior (`frequencia.md`), que treinou o robô uma vez em 2021–2024 e mediu
  centenas de combinações de stop, alvo, limiar e teto para achar quantas operações por dia eram possíveis.
- **Barulho (ruído) do treino:** quanto o resultado muda por acaso quando o robô é treinado de novo com
  dados quase iguais; uma diferença menor que esse barulho não prova nada.
- **PF (fator de lucro):** soma dos ganhos dividida pela soma das perdas. Acima de 1 ganha; abaixo de 1 perde.
- **R:** o resultado do trade dividido pelo que ele arriscava até o stop (perder o stop inteiro = −1R).
- **Sem custo / com custo:** a conta sem spread / pagando o spread real da XM de cada minuto.
- **% de meses positivos:** em quantos dos 24 meses a soma de R ficou acima de zero (mês sem trade não conta como positivo).
- **ATR:** o tamanho médio de uma barra de M15; o stop e o alvo são medidos nele.
- **kSL / kTP:** tamanho do stop / do alvo, em ATR (kSL 1,0 = stop de 1 ATR).
- **Limiar de entrada:** o quanto a tabela precisa "preferir" entrar em vez de ficar de fora para abrir.
  Mais baixo = entra mais vezes; negativo = entra até quando entrar parece um pouco pior que ficar de fora.
- **Teto:** número máximo de entradas num mesmo dia (sem teto = sem limite).
- **Cenário:** uma combinação de kSL / kTP / limiar / teto (lista completa na seção 7).

## Resumo

- **Dar mais peso ao recente não mostrou ganho claro.** Olhando só os 4 cenários de faixa de
  frequência (os que foram escolhidos sem olhar 2025–2026), a janela de 6 meses e a tabela fixa ficam as
  duas em PF ≈ 1,00 sem custo. As janelas de 6 meses e de peso por idade chegaram a PF ~1,11 no melhor
  cenário (f03_05), mas a tabela fixa, no mesmo cenário, fica entre 0,92 e 1,07 dependendo de um detalhe
  mínimo do treino (próximo item). A diferença é menor que o barulho do treino.
- **O treino é instável demais para comparar janelas com segurança.** A tabela fixa foi treinada duas vezes:
  uma com os dados deste teste e outra com **uma única barra de 15 minutos a menos** (a última de 2024).
  Só isso mudou o cenário f03_05 de 0,32 para 1,34 trade/dia (226 para 960 trades) e de PF 1,07 para 0,92;
  no f1_2 o PF ficou igual (0,98 e 0,99), mas os trades caíram de 1,18 para 0,29 por dia (846 para 208).
  Qualquer vantagem de janela menor que isso pode ser sorte. (No sl08_tp3 a mudança foi ainda maior, de
  0,54 para 0,02 trade/dia, mas com só 17 trades essa linha não serve de prova.)
- **Com custo, tudo perde, em todas as janelas.** PF com custo entre 0,34 e 0,73 (só cenários com 100
  trades ou mais); nenhuma combinação chegou perto de 1. O custo tira de 0,30 a 0,66 de PF. As janelas novas
  perdem igual ou mais com custo que a fixa (média dos 5 cenários: 0,47 a 0,53 nas janelas, contra 0,52 e
  0,63 nas duas versões da fixa), em parte porque operam mais vezes.
- **O número de trades por dia não fica onde foi pedido.** Os limiares foram ajustados numa tabela de 4 anos
  e 50 passadas; numa tabela de poucos meses e 20 passadas o mesmo limiar entra muito mais (ou muito menos)
  vezes: o cenário de 2–3 trades/dia virou 6 a 8 por dia, e o de 0,5–1 virou 1,6 a 1,9.
- **O robô NÃO vai para conta real.**

## 1. Tabela principal

Para cada janela: o **melhor cenário** daquela janela (o de maior PF sem custo nos 24 meses) e a **média
dos 5 cenários**. Atenção: escolher o melhor cenário olhando 2025–2026 favorece todas as janelas; a
comparação justa é janela contra fixa **no mesmo cenário** (seção 2). Todas as linhas têm 24 meses avaliados.

| Janela | Melhor cenário | PF sem custo | PF com custo | Trades/dia | % meses + (sem / com) | Média dos 5: PF sem | PF com | Trades/dia | % meses + (sem / com) |
|---|---|---|---|---|---|---|---|---|---|
| 3 meses | sl08_tp3 | 1,15 | 0,49 | 0,68 | 38% / 17% | 0,98 | 0,48 | 2,49 | 42% / 9% |
| 6 meses | f03_05 | 1,12 | 0,54 | 0,81 | 50% / 17% | 1,00 | 0,53 | 2,20 | 42% / 11% |
| 12 meses | f2_3 | 1,05 | 0,47 | 6,13 | 54% / 0% | 0,97 | 0,47 | 2,07 | 42% / 13% |
| Peso por idade | f03_05 | 1,11 | 0,53 | 0,79 | 42% / 8% | 0,97 | 0,48 | 2,59 | 44% / 7% |
| Fixa (deste teste) | f05_1 | 1,12 | 0,73 | 0,58 | 75% / 29% | 0,91 | 0,52 | 1,73 | 45% / 12% |
| Fixa (igual à varredura, 1 barra a menos) | sl08_tp3 | 1,25 | 0,65 | 0,54 | 54% / 29% | 1,05 | 0,63 | 1,17 | 50% / 22% |

A tabela fixa "deste teste" é a do comando pedido. A "igual à varredura" é a mesma coisa sem a última barra
de 2024 (31/12/2024 23:45), que é exatamente a tabela usada em `frequencia.md`; ela repete os números de lá.
As duas são o mesmo método; a diferença entre elas mostra o tamanho do barulho do treino.

## 2. Janela contra fixa, no mesmo cenário (PF sem custo)

| Cenário | 3 meses | 6 meses | 12 meses | Peso por idade | Fixa (deste teste) | Fixa (igual à varredura) |
|---|---|---|---|---|---|---|
| f03_05 (0,3–0,5/dia) | 0,92 | **1,12** | 0,88 | **1,11** | 0,92 | 1,07 |
| f05_1 (0,5–1/dia) | 0,92 | 1,00 | 1,04 | 0,96 | 1,12 | 0,99 |
| f1_2 (1–2/dia) | 0,94 | 0,92 | 0,99 | 0,93 | 0,99 | 0,98 |
| f2_3 (2–3/dia) | 0,98 | 0,94 | **1,05** | **1,05** | 0,98 | 0,96 |
| sl08_tp3 | 1,15 | 1,02 | 0,88 | 0,78 | 0,52 (17 trades) | 1,25 |

Em negrito, quando a janela ficou acima **das duas** fixas. Só aconteceu em 2 dos 5 cenários, e por pouco
(0,04 a 0,07 de PF acima da melhor das duas fixas), bem menos que a diferença entre as duas fixas no f03_05
(0,15 de PF, com 4 vezes mais trades numa do que na outra). Nos 4 cenários de faixa, a média do PF sem custo
fica em 0,94 (3 meses), 1,00 (6 meses), 0,99 (12 meses), 1,01 (peso por idade), 1,00 (fixa deste teste) e
1,00 (fixa da varredura): praticamente iguais. Mês a mês,
a janela ganhou da fixa (em soma de R, sem custo) em cerca de metade dos meses na maioria dos casos (de 5 a 19 de 24). Os melhores: 6 meses no f03_05, 17 de 24
contra a fixa deste teste e 13 de 24 contra a fixa da varredura; peso por idade no f2_3, 18 e 19 de 24
(o melhor caso, mas com custo esse cenário perde em todos os meses).

## 3. Mês a mês: janela de 6 meses contra a fixa (cenário f03_05)

A janela de 6 meses foi, entre as janelas novas, a de melhor média nos 5 cenários (PF 1,00 sem custo; ainda
abaixo da fixa igual à varredura, 1,05), e o f03_05 o seu melhor cenário. "Sem perdas"
= mês só com ganhos; PF 0,00 = mês só com perdas.

| Mês | 6 meses: PF sem custo | trades | R | PF com custo | Fixa (deste teste): PF sem custo | trades | R | Fixa (varredura): PF sem custo | trades | R |
|---|---|---|---|---|---|---|---|---|---|---|
| 2025-01 | 4,98 | 15 | +7,8 | 3,31 | 1,33 | 38 | +3,3 | 0,24 | 4 | −0,9 |
| 2025-02 | 1,17 | 27 | +1,1 | 0,85 | 1,06 | 35 | +0,7 | 1,00 | 5 | +0,0 |
| 2025-03 | 0,87 | 52 | −2,1 | 0,45 | 0,75 | 45 | −4,0 | 0,67 | 11 | −1,7 |
| 2025-04 | 1,60 | 60 | +7,9 | 0,49 | 0,75 | 42 | −2,6 | 48,05 | 9 | +5,0 |
| 2025-05 | 1,14 | 45 | +2,1 | 0,57 | 0,79 | 46 | −3,5 | 1,45 | 13 | +1,8 |
| 2025-06 | 0,95 | 42 | −0,7 | 0,36 | 1,52 | 42 | +4,0 | 0,64 | 6 | −0,9 |
| 2025-07 | 0,03 | 3 | −0,4 | 0,00 | 1,13 | 41 | +1,2 | 1,53 | 19 | +2,7 |
| 2025-08 | 1,32 | 37 | +3,5 | 0,61 | 1,34 | 41 | +3,5 | 2,84 | 9 | +2,6 |
| 2025-09 | 2,07 | 25 | +6,5 | 0,80 | 0,23 | 43 | −13,1 | 0,34 | 9 | −2,6 |
| 2025-10 | 0,10 | 6 | −3,8 | 0,07 | 0,71 | 46 | −4,6 | 0,78 | 15 | −0,8 |
| 2025-11 | 1,24 | 20 | +1,5 | 0,74 | 1,07 | 40 | +0,8 | 0,96 | 5 | −0,1 |
| 2025-12 | 1,44 | 17 | +2,2 | 0,30 | 1,09 | 39 | +0,7 | 6,13 | 9 | +5,1 |
| 2026-01 | 2,30 | 24 | +5,7 | 1,80 | 1,09 | 49 | +1,2 | 0,01 | 9 | −6,6 |
| 2026-02 | 0,99 | 43 | −0,1 | 0,58 | 1,15 | 36 | +1,7 | 3,50 | 9 | +3,4 |
| 2026-03 | 1,87 | 18 | +2,6 | 1,03 | 0,98 | 38 | −0,2 | 0,90 | 6 | −0,1 |
| 2026-04 | 0,25 | 9 | −3,0 | 0,14 | 0,44 | 35 | −5,6 | 0,30 | 12 | −4,4 |
| 2026-05 | 1,34 | 23 | +1,5 | 0,82 | 1,09 | 42 | +1,1 | 1,48 | 13 | +2,0 |
| 2026-06 | 0,65 | 11 | −1,3 | 0,52 | 0,49 | 40 | −8,7 | 0,07 | 9 | −6,0 |
| 2026-07 | 0,00 | 1 | −1,0 | 0,00 | 0,65 | 42 | −3,4 | 1,24 | 6 | +0,5 |
| 2026-08 | sem perdas | 2 | +1,9 | sem perdas | 1,74 | 43 | +7,4 | 1,44 | 13 | +1,9 |
| 2026-09 | 0,46 | 26 | −5,0 | 0,30 | 1,03 | 37 | +0,3 | 5,32 | 10 | +4,3 |
| 2026-10 | 0,74 | 61 | −4,6 | 0,24 | 0,65 | 45 | −5,8 | 1,33 | 13 | +1,1 |
| 2026-11 | 0,71 | 14 | −1,0 | 0,51 | 1,08 | 38 | +0,9 | 0,90 | 8 | −0,4 |
| 2026-12 (até 18/12) | 0,00 | 2 | −2,0 | 0,00 | 1,67 | 17 | +2,3 | 0,60 | 4 | −0,4 |

O que dá para ler: a janela de 6 meses foi bem no 1º ano (2025: +25,6 R sem custo) e mal no 2º (2026:
−6,3 R). Não há sinal de que "o recente" vá melhorando com o tempo. O número de trades da janela muda muito
de um mês para o outro (de 1 a 61), porque cada mês é uma tabela nova; a fixa é mais estável (35 a 49 nos meses completos).
Com custo, a janela de 6 meses só ficou acima de PF 1 em 4 dos 24 meses (um deles com só 2 trades).

## 4. Tabela completa (janela × cenário, 24 meses)

"Poucos trades" = menos de 100 trades nos 24 meses: o PF dessas linhas não serve para tirar conclusão.

| Cenário | Janela | Trades | Trades/dia | PF sem custo | R sem custo | % meses + (sem) | PF com custo | R com custo | % meses + (com) |
|---|---|---|---|---|---|---|---|---|---|
| f03_05 | 3 meses | 487 | 0,68 | 0,92 | -13,4 | 46% | 0,47 | -128,2 | 12% |
| f03_05 | 6 meses | 583 | 0,81 | 1,12 | 19,3 | 50% | 0,54 | -107,9 | 17% |
| f03_05 | 12 meses | 511 | 0,71 | 0,88 | -20,0 | 33% | 0,42 | -131,8 | 12% |
| f03_05 | peso por idade | 565 | 0,79 | 1,11 | 18,4 | 42% | 0,53 | -110,2 | 8% |
| f03_05 | fixa (deste teste) | 960 | 1,34 | 0,92 | -22,5 | 58% | 0,51 | -179,4 | 4% |
| f03_05 | fixa (igual à varredura) | 226 | 0,32 | 1,07 | 5,5 | 50% | 0,62 | -37,5 | 33% |
| f05_1 | 3 meses | 1354 | 1,89 | 0,92 | -35,7 | 38% | 0,51 | -273,7 | 8% |
| f05_1 | 6 meses | 1223 | 1,71 | 1,00 | 1,5 | 42% | 0,62 | -168,1 | 12% |
| f05_1 | 12 meses | 1164 | 1,62 | 1,04 | 13,9 | 58% | 0,56 | -197,6 | 25% |
| f05_1 | peso por idade | 1335 | 1,86 | 0,96 | -15,0 | 50% | 0,51 | -254,7 | 8% |
| f05_1 | fixa (deste teste) | 414 | 0,58 | 1,12 | 12,2 | 75% | 0,73 | -33,7 | 29% |
| f05_1 | fixa (igual à varredura) | 524 | 0,73 | 0,99 | -1,3 | 50% | 0,69 | -55,2 | 29% |
| f1_2 | 3 meses | 1189 | 1,66 | 0,94 | -18,5 | 42% | 0,48 | -239,2 | 8% |
| f1_2 | 6 meses | 1111 | 1,55 | 0,92 | -23,7 | 29% | 0,51 | -201,4 | 4% |
| f1_2 | 12 meses | 997 | 1,39 | 0,99 | -3,3 | 46% | 0,55 | -153,8 | 21% |
| f1_2 | peso por idade | 1062 | 1,48 | 0,93 | -19,7 | 42% | 0,52 | -166,5 | 12% |
| f1_2 | fixa (deste teste) | 208 | 0,29 | 0,99 | -0,8 | 42% | 0,67 | -27,5 | 21% |
| f1_2 | fixa (igual à varredura) | 846 | 1,18 | 0,98 | -3,2 | 46% | 0,64 | -70,5 | 21% |
| f2_3 | 3 meses | 5402 | 7,53 | 0,98 | -27,5 | 50% | 0,44 | -1086,8 | 0% |
| f2_3 | 6 meses | 4733 | 6,60 | 0,94 | -63,8 | 33% | 0,43 | -951,7 | 0% |
| f2_3 | 12 meses | 4395 | 6,13 | 1,05 | 44,1 | 54% | 0,47 | -760,6 | 0% |
| f2_3 | peso por idade | 5993 | 8,36 | 1,05 | 76,7 | 62% | 0,48 | -1127,2 | 0% |
| f2_3 | fixa (deste teste) | 4595 | 6,41 | 0,98 | -20,5 | 42% | 0,46 | -984,3 | 0% |
| f2_3 | fixa (igual à varredura) | 2202 | 3,07 | 0,96 | -18,6 | 50% | 0,53 | -313,6 | 0% |
| sl08_tp3 | 3 meses | 484 | 0,68 | 1,15 | 25,0 | 38% | 0,49 | -127,9 | 17% |
| sl08_tp3 | 6 meses | 249 | 0,35 | 1,02 | 1,7 | 54% | 0,56 | -43,5 | 21% |
| sl08_tp3 | 12 meses | 342 | 0,48 | 0,88 | -16,0 | 21% | 0,36 | -121,3 | 8% |
| sl08_tp3 | peso por idade | 345 | 0,48 | 0,78 | -26,3 | 25% | 0,34 | -103,8 | 8% |
| sl08_tp3 | fixa (deste teste) | 17 (poucos trades) | 0,02 | 0,52 | -4,8 | 8% | 0,22 | -9,7 | 4% |
| sl08_tp3 | fixa (igual à varredura) | 388 | 0,54 | 1,25 | 27,6 | 54% | 0,65 | -53,1 | 29% |
| sl08_tp3_l03 | 3 meses | 131 | 0,18 | 0,79 | -9,6 | 21% | 0,33 | -46,0 | 8% |
| sl08_tp3_l03 | 6 meses | 29 (poucos trades) | 0,04 | 1,12 | 1,0 | 25% | 0,65 | -4,5 | 12% |
| sl08_tp3_l03 | 12 meses | 57 (poucos trades) | 0,08 | 0,63 | -8,4 | 21% | 0,33 | -20,5 | 17% |
| sl08_tp3_l03 | peso por idade | 30 (poucos trades) | 0,04 | 0,73 | -3,1 | 17% | 0,38 | -9,3 | 4% |
| sl08_tp3_l03 | fixa (deste teste) | 0 (poucos trades) | 0,00 | — | 0,0 | 0% | — | 0,0 | 0% |
| sl08_tp3_l03 | fixa (igual à varredura) | 75 (poucos trades) | 0,10 | 1,18 | 7,8 | 42% | 0,57 | -25,6 | 25% |

## 5. Conclusão

O teste não mostrou que dar mais peso ao recente melhore o robô: no mesmo cenário, as janelas de 3, 6 e
12 meses e o peso por idade ficam ora um pouco acima, ora abaixo da tabela fixa, e nos 4 cenários de faixa
a média de todas fica perto de PF 1,00 sem custo. Quando uma janela fica acima das duas versões da fixa, a
vantagem (0,04 a 0,07 de PF sem custo) é menor que a diferença que **uma única barra a mais** no treino
provoca na própria tabela fixa (no f03_05: 0,15 de PF e de 0,32 para 1,34 trade/dia). Por isso não dá para
apontar "a melhor janela": a escolha seria decidida pelo acaso do treino, não pela janela. O custo continua
sendo o problema maior: ele tira de 0,30 a 0,66 de PF (0,38 na melhor linha, a fixa deste teste no f05_1), e
as janelas novas, que operam mais, perdem igual ou mais com spread que a fixa. Para a etapa 2 isso quer dizer
que o robô primeiro precisa de uma tabela **estável** (que não mude de comportamento com um detalhe dos
dados) e de trades que paguem o spread; só depois faz sentido voltar a testar o peso do recente.
**Não recomendo conta real.**

## 6. O que a investigação mostrou sobre a instabilidade

Por que uma barra a mais muda tanto o robô? Três motivos, que se somam:

- **O sorteio do treino é uma sequência só.** Durante o treino o robô às vezes faz uma jogada ao acaso para
  experimentar; esses sorteios saem de uma única sequência que corre do primeiro ao último dia. Uma barra a
  mais no fim da 1ª passada empurra a sequência, e todas as passadas seguintes recebem sorteios diferentes:
  é como treinar com outra "semente" de sorte.
- **O robô nunca para de experimentar nem de corrigir.** Até o fim do treino ele ainda faz 5% de jogadas ao
  acaso e cada trade continua mexendo na nota com o mesmo peso (10%). As notas não se assentam; ficam
  oscilando em volta de um valor, e as diferenças entre "entrar" e "ficar de fora" são minúsculas
  (milésimos), menores que essa oscilação.
- **Com limiar negativo, o robô entra em situações que nunca viu.** Uma situação de mercado que não
  apareceu no treino fica com nota 0 para tudo; como 0 é maior que um limiar negativo (−0,005, −0,025), o
  robô entra nela. Basta o treino ver ou deixar de ver algumas situações para o número de trades por dia
  pular (é o que fez o f03_05 ir de 0,32 para 1,34 por dia).

O que a etapa 2 deve testar primeiro:

1. **Medir o barulho:** treinar a mesma tabela várias vezes nos mesmos dados, mudando só a semente de
   sorteio, e ver quanto o PF e os trades por dia variam. Só uma diferença maior que essa variação conta.
2. **Não entrar no escuro:** exigir um número mínimo de vezes que a situação apareceu no treino antes de
   entrar (ou usar só limiar positivo), para que situações nunca vistas fiquem de fora.

## 7. Como foi feito

- Comando do teste principal (tempo total: 9 min 34 s):
  `qlearn mensal --csv <dados\aprender>,<dados\avaliar> --chave BTCUSD_M15_20261222 --inicio 2025-01
  --fim 2026-12 --janelas 3,6,12,peso,fixa --epocas 20 --epocas-fixa 50 --meia-vida 6 --fixa-ate 2025-01
  --sem-spread --cenarios relatorios/cenarios_mes_a_mes.csv --saida relatorios/mes_a_mes_2026-12-22.csv`
  (`<dados>` = `%APPDATA%\MetaQuotes\Terminal\Common\Files\QLEARN\dados`).
- Os dois arquivos de dados (2021–2024 e 2025–2026) foram lidos juntos como um só histórico. Para cada mês e
  cada janela, uma tabela **nova** (sem herdar a do mês anterior), 20 passadas, treino sem spread; a fixa,
  uma vez, 50 passadas em tudo antes de 01/01/2025. Avaliação mês a mês, sem e com o spread real.
- **Por que a fixa deste teste é diferente da varredura:** o arquivo de 2025–2026 (`dados\avaliar`) começa
  em 31/12/2024 23:45. Lido junto com 2021–2024 e cortado em 01/01/2025 00:00, essa barra de M15 (e os seus
  15 minutos de M1, 23:45 a 23:59) entra no treino da fixa. Na varredura ela não entrava, porque lá o treino
  usava só `dados\aprender`, que termina em 31/12/2024 23:30.
- **A fixa "igual à varredura"** (`relatorios/mes_a_mes_fixa_varredura_2026-12-22.csv`) foi rodada à parte:
  1. Cópia dos dois arquivos de `dados\avaliar` (`BTCUSD_M15_20261222_barras.csv` e `_m1.csv`) numa pasta
     nova, mantendo as linhas de cabeçalho (`#`) e só as linhas com `tempo` ≥ 1735689600 (01/01/2025 00:00,
     hora do servidor). Saem 1 linha do arquivo de barras (tempo 1735688700 = 31/12/2024 23:45) e 15 do
     de M1. Por exemplo:
     `awk -F';' '/^#/ || $1+0>=1735689600' <dados\avaliar>\BTCUSD_M15_20261222_barras.csv > <copia>\BTCUSD_M15_20261222_barras.csv`
     (o mesmo para `_m1.csv`).
  2. `qlearn mensal --csv <dados\aprender>,<copia> --chave BTCUSD_M15_20261222 --inicio 2025-01 --fim 2026-12
     --janelas fixa --epocas 20 --epocas-fixa 50 --fixa-ate 2025-01 --sem-spread
     --cenarios relatorios/cenarios_mes_a_mes.csv --saida relatorios/mes_a_mes_fixa_varredura_2026-12-22.csv`
  - As tabelas treinadas assim são idênticas, byte a byte, às da varredura, e o resultado repete
    `frequencia.md` (diferenças de até 0,01 de PF, por cortar a avaliação no fim de cada mês).
- Cenários (`relatorios/cenarios_mes_a_mes.csv`), kSL / kTP / limiar / teto:
  - f03_05 = 1,0 / 1,5 / −0,005 / 2; f05_1 = 1,5 / 1,0 / 0,05 / sem teto; f1_2 = 1,5 / 1,5 / 0,01 / sem
    teto; f2_3 = 1,5 / 2,0 / −0,025 / sem teto (os vencedores de faixa de `frequencia.md`).
  - sl08_tp3 = 0,8 / 3,0 / −0,001 / 2: o cenário citado em `frequencia.md` (PF 1,33 no aprendizado, 1,25
    na avaliação sem custo, 0,65 com custo). O limiar não estava escrito lá; esses números só acontecem com
    limiar de −0,005 a 0,002 (todos dão o mesmo resultado na varredura), e foi usado −0,001, do meio. Este
    cenário foi lembrado justamente por ter ido bem em 2025–2026, então ele favorece quem o usa.
  - sl08_tp3_l03 = 0,8 / 3,0 / 0,3 / 2: a regra combinada para o caso de o limiar não estar escrito era
    pegar o de maior PF no aprendizado; ela dá limiar 0,3, mas com só 85 trades em 4 anos (0,06/dia) e não
    é o cenário que `frequencia.md` descreve. Fica na tabela só para registro; não entra na média dos 5
    nem na escolha do melhor cenário.
- Arquivos de resultado: `relatorios/mes_a_mes_2026-12-22.csv` (teste principal: uma linha por janela ×
  cenário × mês × custo, mais o total) e `relatorios/mes_a_mes_fixa_varredura_2026-12-22.csv` (só a fixa
  igual à varredura, mesmo formato).
