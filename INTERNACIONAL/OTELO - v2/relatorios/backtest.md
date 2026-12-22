# OTELO v2: primeiros testes (18/12/2026)

**Conclusão: no Bitcoin, operando 24/7 como o usuário decidiu, o robô faz de 29 a 40 ciclos por ano. Nenhuma das duas formas de stop do roteiro ganhou nos dois anos testados: 3 dos 4 resultados são negativos, e o único positivo (+0,16%) é ruído. Não está pronto para conta real.** Os 56 testes das funções puras passaram.

## Bitcoin 24/7

Decisão do usuário em 18/12/2026: o roteiro é 24/7, então a janela de horário fica desligada (`InpUseSessionFilter=false`). Configuração: BTCUSD, M15, ticks reais, US$ 10.000, preset `configs/BTCUSD` (banda 2%), sem nenhum ajuste.

| Stop e alvo | 2025 | 2026 |
|---|---|---|
| 0,20% / 0,40% (`CLASSIC_2_1`, padrão) | 34 ciclos, P1 em 21, −US$ 24,06 | 29 ciclos, P1 em 9, −US$ 73,82 |
| Na barra de rejeição, alvo 2R (`BAR_2X_3X`) | 40 ciclos, P1 em 28, +US$ 15,52 | 34 ciclos, P1 em 19, −US$ 232,55 |

- **Stop de 0,20% é apertado demais para o BTC.** Em 2026, 20 dos 29 ciclos tomaram stop antes da P1, em média 12 minutos depois de entrar. Somaram −US$ 97,78 contra +US$ 23,96 dos 9 que chegaram à P1. Com o BTC a US$ 45–94 mil, 0,20% vale US$ 90–190, menos que a amplitude de um candle M15. O roteiro calibra a banda do BTC (2%), mas não o stop.
- **Spread:** os ~US$ 30 consomem de 15% (BTC a US$ 95 mil, 2025) a 33% (US$ 45 mil, 2026) do stop de 0,20% logo na entrada. Isso explica parte da diferença entre os anos.
- **A EMA200 barra ~85% dos sinais** (1.668 a 1.703 por ano). O roteiro a recomenda justamente para o BTC, porque a reversão à média pura perde nesse ativo.
- **Lote:** o teto do roteiro deixa 0,03 BTC por entrada (~US$ 5 de risco). Em R, os −US$ 73,82 de 2026 equivalem a cerca de −0,5R por ciclo. Com risco de 1% por ciclo, as perdas seriam proporcionalmente maiores.

## Stop pelo ATR: protocolo (escrito antes de rodar, 18/12/2026)

Pedido do usuário: testar um stop proporcional à volatilidade e deixar o robô pronto para o otimizador do MT5.

- **Modo novo `ATR_STOP`:** stop = k × ATR(14) do M15 e alvo = R × stop. O resto do roteiro não muda: banda de 2%, EMA, Z-Score, volume, parciais, giros e 24/7.
- **Risco constante:** `InpLotCapFactor=0`, ou seja, 1% do saldo por ciclo, sem o teto sqrt. Com o teto, o lote fica preso em 0,03 BTC para qualquer k, e o resultado em dólar mediria o tamanho da posição, não o stop.
- **Grade:** k ∈ {1,0; 1,5; …; 4,0} × R ∈ {1,5; 2,0; 2,5; 3,0}, 28 passes. Otimização completa só em 2025, ticks reais, BTCUSD M15, US$ 10.000.
- **Regra de escolha:**
  - Valem só os passes com pelo menos 25 ciclos e fator de lucro (PF) > 1.
  - Entre eles, fica o que tiver mais vizinhos na grade (k ± 0,5, R ± 0,5) também com PF > 1, ou seja, o centro de um platô, não o melhor passe isolado.
  - Empate: maior PF médio da vizinhança.
  - A coluna "Result" do otimizador não é usada.
- **Confirmação:** um único teste em 2026, sem mudar nada. Se houver ticks reais de 2024 no XM, um terceiro teste em 2024. Esse é o único ano realmente cego: a ideia do ATR veio de olhar os stops de 2026.
- **Se 2025 não tiver platô positivo:** parar e reportar. Não ampliar a busca para EMA, Z-Score ou banda.

### Resultado de 2025 (otimização com `configs/BTCUSD/otimizacao.set`, 28 passes válidos, nenhum rejeitado)

Fator de lucro por k (linhas) e R (colunas). Todos os passes tiveram ≥ 25 ciclos.

| k \ R | 1,5 | 2,0 | 2,5 | 3,0 |
|---|---|---|---|---|
| 1,0 | 0,57 | 0,53 | 0,64 | 0,60 |
| 1,5 | 0,67 | 0,68 | 0,79 | 0,85 |
| 2,0 | 0,74 | 1,09 | 1,22 | 1,32 |
| 2,5 | 1,46 | 1,56 | 1,71 | 1,61 |
| 3,0 | 1,55 | 1,41 | 1,41 | 1,46 |
| 3,5 | 1,35 | 1,44 | 1,36 | 1,30 |
| 4,0 | 1,34 | 1,32 | 1,32 | 1,31 |

- Stop curto (k ≤ 1,5) perde em todas as combinações, o que confirma o diagnóstico do stop de 0,20%. De k = 2,5 para cima há um platô positivo.
- **Escolhido pela regra: k = 3,0, R = 2,5.** Os 8 vizinhos têm PF > 1, e o PF médio da vizinhança (1,47) é o maior. Em 2025: PF 1,41, +US$ 339,21 com 1% de risco por ciclo.
- Essa grade foi feita com o motor antigo, que agia tick a tick dentro do minuto. Ela foi refeita no modo barra (abaixo), e é essa que vale.

### Modo barra: mesmo resultado em OHLC e em ticks reais (18/12/2026)

> **Desfeito em 19/12/2026 às 00:18, restaurado às 09:43 e desfeito de novo em 21/12/2026, a pedido do usuário.** O código voltou à versão de 19/12 07:59: decide tick a tick, sem `InpModoBarra`, e `InpCriterioOtim`/`InpMinCiclosOtim` voltaram a ser `input` otimizáveis. A versão com modo barra e `sinput` ficou guardada em `C:\tmp\otelo2_mb\OTELO_modobarra_sinput_0938.mq5`. Os números abaixo foram medidos com o modo barra ligado.

O usuário viu resultados muito diferentes entre "OHLC M1" e "ticks reais". A causa é o robô decidir dentro do minuto: toque, parcial, BE e saídas agiam a cada tick, e cada modelo inventa um caminho diferente dentro da barra. No OHLC, o toque direto comprava exatamente na mínima do minuto.

Com `InpModoBarra=true` (padrão), o robô só decide e envia ordens no 1º tick de cada minuto. Esse preço é a abertura do M1, igual nos dois modelos, e as decisões usam barras fechadas.

| Configuração | Modo barra | OHLC M1 | Todo tick (gerado) | Ticks reais |
|---|---|---|---|---|
| Do usuário (US$ 300, toque direto, stop na barra, jul–dez/2026) | desligado | US$ 1.178,12 | — | US$ 75,57 |
| A mesma | **ligado** | **US$ 79,56** | — | **US$ 79,80** |
| ATR k = 3, R = 2,5 (US$ 10 mil, 2026) | **ligado** | US$ 9.617,44 | US$ 9.613,57 | US$ 9.595,09 |

Sobra de diferença só o stop e o alvo do servidor atingidos dentro do minuto, e os picos de spread que só existem nos ticks reais.

### Estudo do ATR no modo barra

Grade de 2025, ticks reais, 28 passes, todos com ≥ 25 ciclos. Fator de lucro por k (linhas) e R (colunas):

| k \ R | 1,5 | 2,0 | 2,5 | 3,0 |
|---|---|---|---|---|
| 1,0 | 0,49 | 0,53 | 0,59 | 0,63 |
| 1,5 | 0,65 | 0,68 | 0,87 | 0,89 |
| 2,0 | 0,76 | 1,15 | 1,29 | 1,42 |
| 2,5 | 1,62 | 1,53 | 1,68 | 1,62 |
| 3,0 | 1,54 | **1,70** | 1,45 | 1,47 |
| 3,5 | 1,38 | 1,30 | 1,38 | 1,27 |
| 4,0 | 1,36 | 1,35 | 1,34 | 1,31 |

**Escolhido pela regra: k = 3,0, R = 2,0** (8 vizinhos com PF > 1, PF médio da vizinhança 1,51).

| k = 3,0, R = 2,0, sem mudar nada | Ciclos | Resultado |
|---|---|---|
| 2025 (ano da escolha) | 40 | +US$ 504,11 (+5,0%); igual ao centavo ao otimizador, determinismo OK |
| 2026 (confirmação) | 36 | **−US$ 207,53 (−2,1%)** |
| 2024 (cego: ticks reais existem desde 01/01/2024) | 61 | **−US$ 1.053,43 (−10,5%)** |

**Conclusão: o stop pelo ATR não se sustenta fora do ano usado para escolhê-lo.** O platô positivo de 2025 vira perda em 2026 e em 2024. Pelo protocolo, a busca para aqui: não se amplia para EMA, Z-Score ou banda. O OTELO v2 não está pronto para conta real.

## Antes da decisão do 24/7: com a janela de horário do roteiro (2026)

Testador do MetaTrader no XM (conta demo, hedging), M15, ticks 100% reais, de 01/01 a 17/12/2026, depósito de US$ 10.000, presets de `configs/`. Nenhum parâmetro foi otimizado.

## Desempenho do Testador

A primeira versão gastava 16 vezes o tempo do próprio Testador. O caminho de cada tick sem posição aberta fazia trabalho caro:
- conta de horário de verão com texto;
- `HistorySelect` a cada 15 s simulados;
- trava diária recalculada sem necessidade;
- sessões do ativo recalculadas a cada minuto;
- timer de 5 s.

Depois da otimização o robô roda quase na mesma velocidade de um EA vazio, e o resultado ficou idêntico (mesmos sinais, ciclos e saldo final).

| Teste | EA vazio | Antes | Depois |
|---|---|---|---|
| EURUSD, ano de 2026 (21,9 mi ticks) | 4,4 s | 73,2 s | 4,5 s |
| GOLD, mai–jul (25,3 mi ticks) | 4,9 s | 80,4 s | 5,3 s |
| BTCUSD, junho (2,0 mi ticks) | 0,6 s | 7,2 s | 0,7 s |
| GOLD, ano de 2026 (91,3 mi ticks) | — | — | 18,5 s |

## Resultado em 2026 (roteiro)

| Ativo | Sinais* | Ciclos | P1 | P2 | Giros | Escalonamentos | Resultado |
|---|---|---|---|---|---|---|---|
| EURUSD | 21 | 0 | 0 | 0 | 0 | 0 | US$ 0 |
| GOLD | 2.753 | 36 | 26 | 2 | 9 | 5 | +US$ 22,38 |
| BTCUSD | 2.188 | 4 | 0 | 0 | 0 | 0 | −US$ 17,40 |

\* Barras em que o preço estava na zona da banda com Up/Down Bar, contadas por ponta, antes dos filtros.

Onde os sinais morreram:

| Filtro | EURUSD | GOLD | BTCUSD |
|---|---|---|---|
| Fora da janela de horário | 20 | 2.340 | 2.000 |
| Contra a EMA200 | 1 | 233 | 147 |
| Mercado fechado ou perto da pausa | 0 | 66 | 0 |
| Z-Score | 0 | 49 | 21 |
| Volume | 0 | 17 | 8 |
| Meio de canal | 0 | 13 | 4 |
| Spread | 0 | 0 | 4 |

- Os valores em dólar são pequenos porque o teto de lote do roteiro (sqrt(patrimônio/10.000) × 0,1 para o ciclo inteiro) limita o GOLD a 0,033 lote por entrada.
- Nenhum ciclo atravessou o fim de semana (contador `fim de semana` = 0). Com `InpMaxTradeHours=12` isso é esperado.

## Diagnóstico: sem a janela de horário (não é recomendação)

| Ativo | Ciclos | Resultado | O que passa a barrar mais |
|---|---|---|---|
| GOLD | 69 | +US$ 145,75 | EMA200 (1.842) |
| BTCUSD | 29 | −US$ 73,82 | EMA200 (1.674) |

Tirar a janela dobra os ciclos no GOLD e multiplica por 7 no BTC, mas o BTC piora. As duas linhas foram vistas no mesmo período em que seriam escolhidas. Antes de adotar qualquer mudança, validar em outro período (2025) sem ajustar nada.

## Otimizações do usuário (18 e 19/12): por que o lucro e os trades caíram

Lidas dos caches `Tester\cache\OTELO.BTCUSD.M15.20260718.*.opt` com `C:\tmp\cmpo2\opt\opt_res.py`. Todas usaram depósito de 300, alavancagem 1:100 e o genético sobre os mesmos 57 parâmetros, com as mesmas faixas.

| Otimização | Versão | Modelo | Passes | Melhor lucro (ciclos) | Ciclos, mediana | Critério dominante nos últimos 500 passes |
|---|---|---|---|---|---|---|
| 18/12 23:47 | modo barra ligado | OHLC | 5.560 | 227,37 (330) | 28 | CASA (466) |
| 19/12 00:19 | modo barra desligado | ticks reais | 2.348 | 128,03 (142) | 142 | CICLOS (470) |
| 19/12 01:45 | desfeita | ticks reais | 7.416 | 97,87 (89) | 10 | CASA (471) |
| 19/12 07:59 | desfeita | OHLC | 2.512 | 135,20 (103) | 94 | CICLOS (396) |

1. Em ticks reais, o código não reduziu o resultado. O melhor passe de 00:19, rodado na versão desfeita (sem o modo barra), dá exatamente 128,03 com 142 ciclos. Rodei numa cópia separada do MT5 (`C:\tmp\xm2`), com os mesmos ticks. Naquela otimização o `InpModoBarra` estava desligado, então ela já rodava a lógica de agora.

   No OHLC, as duas rodadas não são comparáveis. A de 23:47 rodou com o modo barra ligado, decidindo no 1º tick de cada minuto. A de 07:59 rodou sem ele e teve menos da metade dos passes. Aí desfazer o modo barra mudou a execução, além da deriva do critério.
2. A causa é o `InpCriterioOtim` estar entre os parâmetros otimizados. O genético maximiza o OnTester, e cada critério devolve uma escala diferente:
   - **CASA:** de −60.015 a quase 1 milhão. Com depósito de 300, o termo −100 × (saldo mínimo + patrimônio mínimo) já parte de −60.000.
   - **CICLOS:** de 0 a 667.
   - **PF:** de 0 a 2,3.

   O genético fica preso ao critério que estiver dando o número maior. Em 00:19 terminou em CICLOS, que premia a quantidade de ciclos. Em 01:45 terminou em CASA, que premia poucos trades com pouco drawdown. Por isso a mediana caiu de 142 para 10 ciclos.
3. Fora da amostra (jan–jul/2026, ticks reais, sem o modo barra), nenhum dos melhores passes se sustenta:

| Passe | Jul–dez/2026 (otimizado) | Jan–jul/2026 |
|---|---|---|
| Melhor de 00:19 | +128,03 (142) | −31,35 (175) |
| Melhor de 01:45 | +97,87 (89) | +9,56 (98) |
| Melhor OHLC de 07:59 | +94,99 (99) em ticks reais; o OHLC mostrava 135,20 | −52,90 (66) |
| Melhor OHLC de 23:47 | −132,85 (184) em ticks reais, sem o modo barra | −215,12 (307), sem o modo barra |

O passe de 23:47 foi achado com o modo barra ligado. As duas linhas dele medem o passe sem o modo barra; com ele, ver "Modo barra restaurado".

4. O depósito de 300 também corta trades, independente do modo barra. O melhor passe de 00:19 arrisca 2% por ciclo com trava diária de 2%, então um stop trava o dia:
   - a trava diária disparou em 104 dias e recusou 544 barras;
   - o lote mínimo recusou outras 235.

O que fazer:
- Fixar o critério e o mínimo de ciclos, sem otimizar `InpCriterioOtim` nem `InpMinCiclosOtim`.
- Otimizar poucos parâmetros. Com 57 de uma vez em 5 meses de dados, o genético acha combinações que só servem naquele trecho.
- Usar o forward do Testador e aceitar só passes que lucram nos dois trechos.
- Decidir em ticks reais. Sem o modo barra, o toque direto faz o OHLC inflar o resultado.
- Otimizar com US$ 10 mil, como nos estudos anteriores, ou tirar `InpRiskPerTradePct` e `InpMaxDailyLossPct` da otimização.

## Modo barra restaurado (19/12/2026, 09:43)

O usuário esclareceu que queria o modo barra de volta. Eu tinha lido "não volte de novo com a alteração" como "não traga de volta"; era "não, volte de novo".
- As 7 edições de 18/12 23:27 foram reaplicadas sem mudança, com `InpModoBarra=true` como padrão. A linha voltou aos presets EURUSD, GOLD e `otimizacao.set`.
- `InpCriterioOtim` e `InpMinCiclosOtim` viraram `sinput`, a pedido do usuário. O otimizador não os varia mais. O padrão continua CRIT_CASA.
- Compilado no XM com 0 erros e 0 avisos.

Conferência com o binário do XM na cópia portátil `C:\tmp\xm2`, jul–dez/2026, resultado e ciclos:

| Teste | OHLC M1 | Ticks reais |
|---|---|---|
| Passe 2168 (00:19), modo barra desligado, US$ 300 | — | +128,03 (142), igual ao cache |
| Passe 2168, modo barra ligado, US$ 300 | +117,03 (132) | +115,96 (131) |
| Passe 2095 (23:47), modo barra ligado, US$ 300 | +227,37 (330), igual ao cache | **−124,15 (193)** |
| Passe 2095, modo barra ligado, US$ 10 mil | +344,69 (400) | +271,13 (400) |
| Passe 2095, modo barra ligado, US$ 300, jan–jul/2026 | −209,04 (328) | −213,11 (321) |

- **Com US$ 10 mil, as 400 entradas são idênticas nos dois modelos:** mesmo minuto e mesmo preço. A diferença de US$ 73,56 está toda nas saídas executadas pelo servidor.
  - No OHLC, o stop sai exatamente no preço.
  - Nos ticks reais, o preço pula o nível entre um tick e outro, e o stop sai em média US$ 7,18 pior, no máximo US$ 52,41.
  - Somando: −96,29 nos stops e +22,73 nos alvos.
- **Com US$ 300, o passe 2095 se separa por causa do lote mínimo.**
  - Julho é igual nos dois modelos.
  - Em agosto, os ticks reais perdem uns US$ 28 a mais, pela derrapagem dos stops, e o saldo chega a ~US$ 119.
  - O passe tem risco de 2% e stop de 0,3% (~US$ 200 com o BTC entre US$ 65 e 70 mil). Com esse saldo, o lote calculado fica abaixo de 0,01, e o robô recusa a entrada: 1.093 recusas por lote, contra 0 no OHLC.
  - Setembro tem 2 entradas e outubro nenhuma, contra 65 e 61 no OHLC. O ganho de novembro não acontece.
  - Com US$ 10 mil o lote fica sempre no teto de 0,04 (`InpMaxPositionLots`), e esse efeito some.
- **Por que lucro e trades caem com o modo barra:**
  - No OHLC, o motor antigo comprava na mínima exata do minuto, que o Testador fabrica. Esse lucro não existia nos ticks reais: na configuração do usuário eram US$ 1.178 contra US$ 75,57.
  - Nos ticks reais, o modo barra custa pouco. O passe 2168 vai de +128,03 (142) para +115,96 (131), porque o robô entra na abertura do minuto seguinte e decide uma vez por minuto.
- O passe 2095 perde em jan–jul/2026 nos dois modelos e não serve para operar.

O que fazer:
- Otimizar com o modo barra ligado em OHLC, que é rápido, com US$ 10 mil para comparar configurações sem o lote mínimo atrapalhar.
- Conferir os finalistas em ticks reais com o depósito que vai operar. Com US$ 300, o lote mínimo desliga o robô também na conta real. Esperar um pouco menos que no OHLC, por causa da derrapagem dos stops.
- Fixar o critério em CRIT_PF com mínimo de 25 ciclos.

## Otimização com US$ 10 mil e CRIT_PF (19/12/2026)

Pedida pelo usuário depois de uma otimização sem nenhum resultado positivo.

**Por que a otimização dele (19/12 10:16, todo tick, 57 inputs) não deu resultado positivo:**
- O depósito era de US$ 300, não de US$ 10 mil.
- O Testador ainda tinha a lista de inputs antiga: o perfil salvo não tem `InpModoBarra`. Por isso o `InpCriterioOtim` continuou sendo otimizado, apesar do `sinput`.
  - O genético foi para CRIT_CICLOS, que premia quantidade de ciclos.
  - Resultado: mediana de 593 trades e lucro mediano de −184. Só 203 de 4.951 passes lucraram.
- 3.447 passes falharam com "incorrect input parameters", provavelmente por `InpOperaCompra` e `InpOperaVenda` desligados juntos. Essa combinação é 25% do espaço, e o genético a sorteou mais.
- Conferido na cópia portátil com o binário atual, num terminal recém-aberto: com `InpCriterioOtim` marcado Y no `.ini`, o Testador rodou 2 passes, e não 6. O `sinput` funciona com o terminal reaberto. Selecionar o robô de novo sem reabrir o XM não foi testado.

**Configuração:** cópia portátil `C:\tmp\xm2`, `cfg\opt_pf10k.ini`. O preset igual é `configs/BTCUSD/otimizacao_pf10k.set`.
- Faixas da otimização do usuário.
- CRIT_PF fixo, com mínimo de 25 ciclos.
- Compra e venda ligadas, janela de horário desligada.
- Risco, teto sqrt, trava e meta diária fixos: com US$ 10 mil e lote até 0,04, eles não mudam o resultado.
- 45 inputs, genético, OHLC M1 com modo barra, 18/07 a 19/12/2026. Terminou no passe 19.968, em 12 minutos.

**Dentro da amostra:** 11.387 passes executados, 8.121 lucrativos (80%), PF mediano 2,04.

Validação dos 15 melhores (sem repetir resultado), US$ 10 mil, resultado em US$ e ciclos:

| Passe | OHLC, jul–dez (PF) | Ticks reais, jul–dez | Ticks reais, jan–jul/2026 |
|---|---|---|---|
| 10857 | +291,57 (6,22) | +291,97 (25) | −114,61 (43) |
| 11095 | +274,17 (6,13) | +274,27 (25) | −58,24 (43) |
| 11340 | +283,21 (6,07) | +283,54 (25) | −107,23 (43) |
| 11359 | +281,21 (6,04) | +281,53 (25) | −80,01 (43) |
| 11129 | +275,67 (5,94) | +275,90 (25) | −82,36 (43) |
| 3433 | +525,36 (1,84) | +519,70 (36) | +1,67 (51) |
| 1053 | +523,96 (1,19) | +489,38 (162) | −248,47 (215) |
| 3616 | +521,77 (2,21) | +514,45 (46) | −348,17 (52) |
| 7996 | +514,44 (3,19) | +516,55 (41) | −398,15 (66) |
| 365 | +510,00 (1,17) | +473,01 (202) | −30,91 (282) |
| 1826 | +489,31 (1,16) | +449,28 (211) | −30,66 (295) |
| 1052 | +466,25 (1,16) | +433,15 (196) | +42,07 (283) |
| 4026 | +445,06 (1,95) | +445,35 (77) | −812,44 (126) |
| 5816 | +431,53 (1,55) | +423,91 (83) | −192,68 (132) |
| 2060 | +431,47 (1,16) | +396,40 (165) | −294,99 (218) |

**Conclusão:**
- Dentro da amostra, OHLC e ticks reais batem: o modo barra funciona.
- Fora dela, 13 de 15 perdem. Os 2 positivos ficam perto de zero: +1,67 e +42,07, no máximo +0,4% em 6,5 meses.
- Com 45 inputs e 5 meses de dados, o genético acha combinações que só servem naquele trecho. Não há passe para operar.

**Próximo passo proposto:**
- Otimizar poucos inputs num período longo, por exemplo 2024–2025, e conferir em 2026, ou usar o forward do Testador.
- Subir o mínimo de ciclos para 80 ou mais. Os 5 passes de PF ~6 dão exatamente 25 ciclos em ticks reais, o piso do `InpMinCiclosOtim`. O CRIT_PF empurra o genético para combinações que mal passam do mínimo.

## Pendente

- Janela de horário: decidido, fica desligada (24/7).
- Decidir sobre o teto de lote (`InpLotCapFactor`). Ele não muda o sinal de nenhum resultado, só o tamanho.
- O stop de 0,20% não serve para o BTC. Mudá-lo é uma decisão nova, fora do roteiro, e teria de ser escolhida num ano e confirmada no outro.
- EURUSD e GOLD em 24/7: ainda não rodaram; o foco é o Bitcoin.
