# QLEARN v1 — validação (BTCUSD M15, XM)

Data: 22/12/2026. Tudo rodado na cópia portátil do MT5 (`C:\tmp\xm2`), conta demo hedging, US$ 10.000.

## Resumo

- **Funciona tecnicamente:** a exportação bate barra a barra com o MT5, e o treinador e o Testador
  enxergam o mesmo mercado em 100% das barras. O robô roda tão rápido quanto um EA vazio.
- **Decisões iguais (treinador × Testador), com ressalvas:**
  - **100% com a tabela treinada.** Esse resultado é fácil de bater, porque a decisão foi "manter"
    em todas as barras.
  - **99,95% com ações ao acaso.** Só vale enquanto dinheiro e lote mínimo não interferem: 5 semanas,
    com depósito de US$ 1 milhão.
  - **71% a 79% no semestre inteiro.** O treinador não simula o tamanho do lote nem o lote mínimo, e
    o Testador deixa de abrir ordens quando a conta encolhe. Detalhes na seção 4.
- **Não serve para operar ainda:** treinado de set/2017 a dez/2024, o robô aprendeu que, para ele,
  **o melhor é não operar**. Na avaliação de 2025 a 2026 a tabela fez **0 trades**.
- O "aleatório" (mesmo robô, ações ao acaso, mesmo SL/TP/lote) **perde a conta inteira** em 2025–2026
  (−99,6%) quando a pausa está desligada.
- **Conclusão: a tabela não bate o aleatório de forma útil.** Ela só "ganha" porque fica parada; não
  achou nenhuma situação com vantagem depois dos custos.
- **Causa principal:** no BTCUSD M15 da XM o spread é grande perto do tamanho do stop. Em 2018–2020 o
  spread médio foi **maior que o ATR de M15** (cada trade já nascia perdendo mais de 1R). De 2021 a
  2026 ele ficou entre 20% e 40% do ATR. Detalhes na seção 6.

## 1. Histórico disponível na XM

| Trecho | O que tem | Uso |
|---|---|---|
| 2013 a 2016 | ~17 barras por mês (praticamente só uma por dia) | descartado |
| jan a ago/2017 | o Testador **trava** carregando esse trecho (passou de 28 GB de memória sem começar) | descartado |
| set/2017 em diante | M15 completo, com M1 | **usado** |

O Testador diz "history data begins from 2013.01.02", mas na prática o histórico útil começa em
**01/09/2017**. Até 2021 o BTC na XM só negociava de segunda a sexta (cerca de 2.100 barras de M15
por mês). Depois passou a ser 7 dias por semana.

Períodos usados:

- **Aprendizado:** 01/09/2017 a 31/12/2024.
- **Avaliação:** 01/01/2025 a 18/12/2026.

## 2. Exportação (dados para o treinador)

O exportador roda no Testador (OHLC M1) com os mesmos parâmetros do robô e grava as barras de M15
(com os indicadores) e as barras de M1.

| Conjunto | Período | Barras M15 | Conferência com o MT5 | Barras M1 | Conferência | Tempo |
|---|---|---|---|---|---|---|
| aprendizado | 01/09/2017 – 31/12/2024 | 210.820 | 210.820 (igual) | 3.124.047 | 3.124.047 (igual) | 27 s |
| paridade (pausa desligada) | 01/01/2025 – 30/06/2025 | 17.347 | 17.347 (igual) | 259.800 | 259.800 (igual) | 3 s |
| avaliação | 01/01/2025 – 18/12/2026 | 68.720 | 68.720 (igual) | 1.029.207 | 1.029.207 (igual) | 10 s |

Os arquivos ficam em `...\Common\Files\QLEARN\dados\<conjunto>\`, por volta de 410 MB no total, e não
vão para o git.

Observação: no Testador a data final é exclusiva. Para incluir o dia 31/12/2024, a config usa 01/01/2025.

## 3. Velocidade (robô × EA vazio)

O EA vazio tem os mesmos indicadores e a mesma leitura por barra, mas não usa a DLL e não envia
ordens. O teste usou 2025 inteiro, ticks reais (20,9 milhões de ticks, 34.985 barras).

| Run | Tempo do Testador |
|---|---|
| EA vazio (1ª vez, aquecendo) | 4,80 s |
| QLEARN (avaliar) | 4,69 s |
| EA vazio | 4,68 s |
| QLEARN (avaliar) | 4,88 s |

**Diferença: de +0,1% a +4,3% (meta: menos de 10%).** O custo de consultar a DLL uma vez por barra
some no ruído.

Ressalva: com a tabela treinada o robô não abriu trades nesse ano. O teste mede o custo das decisões,
não o de enviar ordens. As ordens só aparecem no Testador quando há trade, e isso acontece no máximo
uma vez por barra.

## 4. Paridade: treinador × Testador

O teste roda o mesmo período (01/01 a 30/06/2025, 17.346 barras) com a mesma tabela e a pausa desligada
nos dois lados. Depois compara a decisão de cada barra.

| Teste | Mesmo estado de mercado | Mesma posição | Mesma ação |
|---|---|---|---|
| Tabela treinada, ε = 0 (como no real), semestre | **100,00%** | 100,00% | **100,00%** |
| Ações ao acaso (ε = 1), depósito US$ 1 milhão, 01/01 a 07/02/2025 (3.643 barras, ~1.400 trades) | 100,00% | 99,95% | **99,95%** |
| Ações ao acaso (ε = 1), depósito US$ 1 milhão, semestre inteiro | 100,00% | 75,09% | 79,30% |
| Ações ao acaso (ε = 1), depósito US$ 10 mil, semestre inteiro | 100,00% | 65,33% | 71,07% |

- **Com a tabela treinada (o caso real): 100% de decisões iguais.** O resultado é fácil de bater,
  porque a decisão foi "manter" em todas as barras. O que ele prova de fato é que o estado de mercado
  (regime + faixa de RSI) calculado pelo treinador é **idêntico** ao do robô em 100% das barras. Os
  indicadores exportados são os mesmos do gráfico.
- **Com ações ao acaso** (para forçar muitos trades), o resultado é **99,95% de decisões iguais**
  enquanto a conta do Testador tinha dinheiro para o lote mínimo. Foram cerca de 1.400 trades com as
  mesmas entradas e as mesmas saídas por SL/TP, barra a barra. Só 2 barras divergiram, as duas por
  execução no início da barra:
  1. **26/01 00:30.** O preço abriu a barra já além do stop. O Testador sai no primeiro tick, antes
     de o robô decidir; o treinador só confere o stop depois de decidir.
  2. **01/02 10:30.** Aos sábados o histórico da XM tem um buraco de 10:05 a 10:34, sem nenhuma barra.
     O primeiro tick depois do buraco bateu o alvo no Testador antes da decisão.
- Sempre que os dois estavam na mesma posição, a ação foi igual em **100%** das barras do semestre.
- No semestre inteiro a taxa cai (79% com US$ 1 milhão; 71% com US$ 10 mil) por causa de dinheiro, que
  o treinador não simula. Comprando e vendendo ao acaso com 1% de risco, o spread consome a conta
  (US$ 1 milhão viraram US$ 22 mil em janeiro e US$ 800 em fevereiro). Com a conta pequena, o lote
  calculado fica abaixo de 0,01 e o Testador não abre a ordem; o treinador abre. Das 2.588 vezes em que
  as posições se separaram, 2.585 foram entradas que o Testador não executou. Também houve cerca de 97
  recusas "invalid stops", quando a distância do stop é menor que o spread: a corretora recusa, e o
  treinador abre e sai no stop.
- Em todos esses casos o Testador é o **mais realista**.

## 5. Ciclo honesto: aprende num período, avalia em outro

**Treino:**

1. Treinador, 50 passadas sobre set/2017–dez/2024:

   | Passada | Trades | Soma de R | Acerto |
   |---|---|---|---|
   | 1ª | 7.014 | −11.647 | 13,2% |
   | 50ª | 6.968 | −11.556 | 13,8% |

   As 50 passadas levaram 14 segundos.

2. Testador APRENDER no mesmo período (OHLC M1), continuando a mesma tabela: 1.243 trades, acerto
   15,2%, PF 0,12. A conta foi de US$ 10.000 a **US$ 32,94** (−99,7%).

**Avaliação** de 01/01/2025 a 18/12/2026 (ticks reais, US$ 10.000, pausa ligada como no real):

| | Tabela (ε = 0) | Aleatório (ε = 1) | Aleatório sem pausa (complemento) |
|---|---|---|---|
| Lucro líquido | US$ 0,00 | −US$ 839,31 | −US$ 9.959,50 |
| Fator de lucro | — | 0,32 | 0,30 |
| Drawdown máximo | 0,00% | 9,14% | 99,60% |
| **Nº de trades** | **0** | **20** | 1.396 |
| Acerto | — | 25,0% | 24,4% |

- **A tabela não operou nenhuma vez em quase dois anos.** Das 100 situações de mercado sem posição,
  só uma, transição com RSI na faixa mais baixa, dá vantagem para entrar (vender). Ela não apareceu
  em 2025–2026. O valor médio aprendido para "entrar" é −0,93 contra cerca de 0 para "manter".
- **O aleatório pausou no primeiro dia** (01/01/2025 12:00, acerto abaixo de 30% depois de 20 trades)
  e ficou parado o resto do período. Por isso foram só 20 trades. A pausa automática funcionou como
  previsto.
- Para mostrar o custo de operar ao acaso, a coluna "sem pausa" foi um run extra: ela perde a conta
  inteira.
- **Conclusão em uma frase: a tabela não bate o aleatório em nada que importe. Ela "perde menos"
  apenas por não operar, porque com estes custos de spread não encontrou nenhuma situação vantajosa.**

## 6. Por que o robô aprendeu a ficar parado

O SL padrão é de 0,8 a 1,5 × o ATR de M15. A entrada paga o spread. Média por ano nos dados exportados:

| Ano | Spread médio | ATR M15 médio | Spread / ATR |
|---|---|---|---|
| 2017 (set–dez) | US$ 34 | US$ 72 | 0,47 |
| 2018 | US$ 57 | US$ 47 | **1,20** |
| 2019 | US$ 91 | US$ 37 | **2,45** |
| 2020 | US$ 127 | US$ 53 | **2,39** |
| 2021 | US$ 130 | US$ 321 | 0,41 |
| 2022 | US$ 42 | US$ 128 | 0,33 |
| 2023 | US$ 34 | US$ 81 | 0,42 |
| 2024 | US$ 84 | US$ 243 | 0,35 |
| 2025 | US$ 62 | US$ 298 | 0,21 |
| 2026 | US$ 46 | US$ 221 | 0,21 |

- **2018–2020 (três dos sete anos de treino):** o spread era maior que o stop. Todo trade começava
  perdendo mais de 1R. Isso ensina "não entre" com muita força.
- **2025–2026:** o spread caiu para 21% do ATR. Mesmo assim, um trade de 1 ATR de stop já começa
  em −0,2R.

Caminhos possíveis (a decidir com você, nada foi mudado):

- Treinar só de 2021 em diante.
- Usar um tempo gráfico maior (H1), onde o ATR é maior em relação ao spread.
- Usar SL/TP maiores (InpKSl/InpKTp).
- Rever a exploração. O ε cai a cada trade fechado: com o decaimento de 0,995, ele chega ao mínimo de
  0,05 depois de cerca de 460 trades, ainda na primeira passada. Na prática o treino todo explorou só
  5% das vezes, e `InpEpsIni`/`InpEpsDecai` quase não tiveram efeito. Mesmo assim, entrar foi testado
  cerca de 347 mil vezes, e o resultado médio de entrar ficou negativo. A conclusão de "sem vantagem
  depois do spread" não muda.

## 7. Onde está o aprendizado

- **O treino real até 2024 foi mantido na chave de produção** `BTCUSD_M15_20261222`, em
  `C:\Users\marci\AppData\Roaming\MetaQuotes\Terminal\Common\Files\QLEARN\BTCUSD_M15_20261222_backtest.bin`.
  São 346.954 episódios de backtest (treinador + Testador APRENDER), geração 0.
- **Pacote** gerado com `qlearn empacotar`, **geração 1**:
  `...\Common\Files\QLEARN\QLEARN_BTCUSD_M15_20261222.qpack`. O desempacotar foi testado numa pasta
  à parte e recriou o arquivo backtest com geração 1.
- A tabela legível (por situação de mercado, ação, valor e nº de visitas) está em
  `relatorios/tabela_BTCUSD_M15_20261222.csv` (abre no Excel, separador `;`).
- Cópias de segurança: `C:\tmp\qlearn_val\bak_treinar50\` (só o treinador) e
  `C:\tmp\qlearn_val\bak_pos_aprender\` (treinador + Testador).

## 8. Roteiro manual: demo e pacote (não executado; depende do seu gráfico)

**Instalar**

1. Feche os gráficos e o Testador que usam o QLEARN.
2. Rode `ferramentas\instalar.ps1`. Ele compila a DLL, copia para `MQL5\Libraries` e compila o
   robô, o exportador e o EA vazio.
3. No MT5, marque "Permitir importação de DLL".

**Demo (aprende e grava só a tabela demo)**

1. Abra um gráfico BTCUSD M15 na conta demo hedging. Ligue o QLEARN com o preset
   `configs\BTCUSD\real.set`, que usa os valores padrão.
2. No log (aba Experts) deve aparecer `QLEARN init: ambiente=DEMO chave=BTCUSD_M15_20261222 ...` com
   `episodios backtest=346954`.
3. Depois de alguns trades (linhas `QLEARN trade ...`), confira em `...\Common\Files\QLEARN\`:
   - só o `BTCUSD_M15_20261222_demo.bin` muda de data;
   - o `_backtest.bin` continua com a data de 22/12/2026 12:38.
4. Atenção: com a tabela atual a demo também tende a quase não operar. Na demo o ε começa em 0,2,
   então haverá algumas entradas de exploração.

**Conta real**

**Isto não dá para conferir sem uma conta real.** O robô **não deve ir para conta real** enquanto a
avaliação (seção 5, ciclo honesto) não mostrar vantagem. Hoje ela mostra **zero trades**.

O comportamento do modo real já está coberto por testes automáticos do cérebro (rodam com `cargo test`, na pasta `cerebro`):

| O que o teste confere | Teste |
|---|---|
| sem pacote, o robô recusa iniciar | `real_sem_pacote_falha` |
| pacote inválido ou de outro hash, recusa | `real_pacote_invalido_ou_hash_diferente_falha` |
| pacote novo pela metade, mantém o anterior | `real_mantem_pacote_anterior_se_novo_truncado` |
| pacote novo válido, relê | `real_rele_pacote_novo` |
| no real, ε = 0 e a tabela nunca é alterada | `real_eps_zero_e_nao_muda_tabela` |

*Para o futuro (só quando a avaliação mostrar vantagem):* ao ligar na conta real, conferir no log
de início (aba Experts):

- `ambiente=REAL` e `epsilon=0.0000`;
- o pacote em uso: geração e data, também no painel ("pacote: geracao N de ...");
- sem `.qpack` na pasta do pacote, o robô **recusa** iniciar (`ql_abrir falhou`).

**Levar o treino para outra máquina**

1. Na máquina de treino:
   `qlearn empacotar --dados "%APPDATA%\MetaQuotes\Terminal\Common\Files\QLEARN" --chave BTCUSD_M15_20261222 --destino <pasta>`.
2. Copie o `QLEARN_BTCUSD_M15_20261222.qpack`. É um arquivo só, e o checksum pega cópia pela metade.
3. Na outra máquina, para **usar** na conta (só quando a avaliação mostrar vantagem), basta colocar o `.qpack` em
   `...\Common\Files\QLEARN\` (ou na pasta de `InpPastaPacote`).
4. Para **continuar treinando** na outra máquina:
   `qlearn desempacotar --pacote <arquivo.qpack> --dados "%APPDATA%\MetaQuotes\Terminal\Common\Files\QLEARN"`.
   Se já houver aprendizado dessa chave lá, ele recusa; com `--substituir`, guarda o atual como `.bak`.
5. Os CSVs de histórico não vão no pacote: na máquina nova, rode de novo o exportador
   (`configs\BTCUSD\exp_aprender.ini`).

## 9. Presets

Os presets estão em `configs\BTCUSD\` e carregam pelo botão "Carregar" da janela de parâmetros. Todos
usam os valores padrão do robô.

| Arquivo | Uso | Diferença |
|---|---|---|
| `aprender.set` | Testador, aprender | modo Aprender |
| `avaliar.set` | Testador, avaliar | modo Avaliar, ε = 0, pausa ligada |
| `real.set` | gráfico de demo/real | o robô detecta a conta sozinho; ε = 0 no real, pausa ligada |

## 10. Configs do Testador usadas (`configs\BTCUSD\*.ini`)

| Config | O que faz |
|---|---|
| `exp_aprender`, `exp_paridade`, `exp_avaliar` | exportação |
| `ql_confere` | uma semana em Avaliar, para conferir que a tabela carrega |
| `ql_aprender_hist` | Testador APRENDER 2017–2024 |
| `ql_paridade`, `ql_paridade_eps1`, `ql_paridade_eps1_1m` | paridade |
| `vel_vazio`, `vel_qlearn` | velocidade |
| `ciclo_tabela`, `ciclo_aleatorio`, `ciclo_aleatorio_sempausa` | ciclo honesto |

Para rodar na cópia portátil:
`powershell -ExecutionPolicy Bypass -File ferramentas\roda_xm2.ps1 -Lista <nome>`.
