# QLEARN v1 — validação (BTCUSD M15, XM)

Data: 22/12/2026. Tudo rodado na cópia portátil do MT5 (`C:\tmp\xm2`), conta demo hedging, US$ 10.000.

## Termos usados

- **ε (épsilon, exploração):** a fração das decisões tomadas ao acaso para experimentar. ε = 0 segue
  sempre a tabela; ε = 1 é 100% ao acaso (o "aleatório" usado para comparar).
- **PF (fator de lucro):** soma dos ganhos dividida pela soma das perdas. Acima de 1 ganha; abaixo de
  1 perde.
- **ATR:** o tamanho médio de uma barra (aqui, de M15). O stop e o alvo são medidos em ATR.
- **R (múltiplo do risco):** o resultado do trade dividido pelo que ele arriscava até o stop. Perder o
  stop inteiro = −1R; ganhar o dobro do risco = +2R.
- **SL / TP:** stop de perda e alvo de lucro, colocados na corretora junto com a ordem.

## Resumo

- **Segunda rodada (esta):** o treinador foi corrigido (seção 5) e o aprendizado foi refeito só com
  2021–2024. **Resultado: a tabela continua sem operar — 0 trades em 2025–2026.** O aleatório perde
  US$ 839 (PF 0,32) e pausa no primeiro dia; sem a pausa ele perde a conta inteira.
- **A tabela não bate o aleatório de forma útil.** Ela só "perde menos" porque fica parada. Em nenhuma
  situação de mercado que apareceu em 2025–2026 ela viu vantagem em entrar depois dos custos.
- **O robô NÃO vai para conta real.** Ele só deve ir quando bater o aleatório de forma clara, com trades.
- **Funciona tecnicamente:** a exportação tem o mesmo número de barras que o MT5, e o treinador e o
  Testador calculam a mesma situação de mercado em 100% das barras. O robô roda tão rápido quanto um
  EA vazio.

| | Primeira rodada (2017–2024) | **Segunda rodada (2021–2024)** |
|---|---|---|
| Treinador, última passada: trades / soma de R / acerto | 6.968 / −11.556 R / 13,8% | **3.817 / −1.638 R / 22,5%** |
| Perda média por trade no treino | −1,66 R | **−0,43 R** |
| Avaliação 2025–2026, tabela (ε = 0): trades | 0 | **0** |
| Avaliação 2025–2026, aleatório (ε = 1): lucro / PF / trades | −US$ 839 / 0,32 / 20 | −US$ 839 / 0,32 / 20 |

## 1. Histórico disponível na XM

| Trecho | O que tem | Uso |
|---|---|---|
| 2013 a 2016 | ~17 barras por mês (praticamente só uma por dia) | descartado |
| jan a ago/2017 | o Testador **trava** carregando esse trecho (passou de 28 GB de memória sem começar) | descartado |
| set/2017 a dez/2020 | M15 completo, mas o spread era maior que uma barra de M15 inteira (seção 6) | descartado nesta rodada |
| 2021 em diante | M15 completo, com M1; spread entre 20% e 40% do ATR | **usado** |

Até 2021 o BTC na XM só negociava de segunda a sexta. Depois passou a ser 7 dias por semana.

Períodos usados nesta rodada:

- **Aprendizado:** 01/01/2021 a 31/12/2024.
- **Avaliação:** 01/01/2025 a 18/12/2026.

## 2. Exportação (dados para o treinador)

O exportador roda no Testador (OHLC M1) com os mesmos parâmetros do robô e grava as barras de M15
(com os indicadores) e as barras de M1. Agora ele grava também o "stops level" da corretora (a distância
mínima do stop), para o treinador recusar o que a corretora recusaria.

| Conjunto | Período | Barras M15 | Contagem do MT5 | Barras M1 | Contagem do MT5 | Tempo |
|---|---|---|---|---|---|---|
| aprendizado | 01/01/2021 – 31/12/2024 | 128.812 | 128.812 (igual) | 1.927.297 | 1.927.297 (igual) | 16 s |
| avaliação | 01/01/2025 – 18/12/2026 | 68.720 | 68.720 (igual) | 1.029.207 | 1.029.207 (igual) | 8 s |
| paridade (primeira rodada) | 01/01/2025 – 30/06/2025 | 17.347 | 17.347 (igual) | 259.800 | 259.800 (igual) | 3 s |

**O que essa conferência prova:** o **número** de barras exportadas é igual ao que o MT5 tem no
período, sem barra faltando nem repetida. Ela não compara os valores um a um. Quem mostra que os
valores (preços e indicadores) batem é a paridade da seção 4: o treinador calcula a mesma situação de
mercado que o robô em 100% das barras.

Os arquivos ficam em `...\Common\Files\QLEARN\dados\<conjunto>\` e não vão para o git.
No Testador a data final é exclusiva: para incluir o dia 31/12/2024, a config usa 01/01/2025.

## 3. Velocidade (robô × EA vazio)

O EA vazio tem os mesmos indicadores e a mesma leitura por barra, mas não usa a DLL e não envia
ordens. Teste com 2025 inteiro, ticks reais (20,9 milhões de ticks, 34.985 barras), primeira rodada.

| Run | Tempo do Testador |
|---|---|
| EA vazio (1ª vez, aquecendo) | 4,80 s |
| QLEARN (avaliar) | 4,69 s |
| EA vazio | 4,68 s |
| QLEARN (avaliar) | 4,88 s |

**Diferença: de +0,1% a +4,3% (meta: menos de 10%).** Ressalva: a tabela não abriu trades nesse ano,
então o teste mede o custo das decisões, não o de enviar ordens.

## 4. Paridade: treinador × Testador (primeira rodada)

O mesmo período (01/01 a 30/06/2025, 17.346 barras), a mesma tabela e a pausa desligada nos dois lados.
Depois compara a decisão de cada barra.

| Teste | Mesma situação de mercado | Mesma posição | Mesma ação |
|---|---|---|---|
| Tabela treinada, ε = 0 (como no real), semestre | **100,00%** | 100,00% | 100,00% |
| Ações ao acaso (ε = 1), depósito US$ 1 milhão, 01/01 a 07/02/2025 (3.643 barras, ~1.400 trades) | 100,00% | 99,95% | **99,95%** |
| Ações ao acaso (ε = 1), depósito US$ 1 milhão, semestre inteiro | 100,00% | 75,09% | 79,30% |
| Ações ao acaso (ε = 1), depósito US$ 10 mil, semestre inteiro | 100,00% | 65,33% | 71,07% |

- **Com a tabela (ε = 0), 100% de ações iguais não diz muito:** a ação foi "manter" em todas as barras.
  O que isso prova é que a situação de mercado (regime + faixa de RSI) do treinador é **idêntica** à do
  robô em 100% das barras, ou seja, os indicadores exportados são os mesmos do gráfico.
- **Com ações ao acaso** (para forçar muitos trades): **99,95% iguais** enquanto a conta do Testador
  tinha dinheiro para o lote mínimo. Só 2 barras divergiram, as duas por saída no primeiro tick da
  barra (preço abrindo além do stop; buraco de histórico da XM aos sábados das 10:05 às 10:34).
- No semestre inteiro a taxa cai porque o treinador não simula dinheiro: operando ao acaso a conta
  encolhe, o lote calculado fica abaixo de 0,01 e o Testador não abre; o treinador abre.
- Também houve cerca de 97 recusas "invalid stops" (stop mais perto que o spread). **Isso foi corrigido
  nesta rodada:** o treinador agora também não abre nesse caso (seção 5).

## 5. A falha corrigida nesta rodada

**O problema (primeira rodada):** quando o stop ficava **mais perto que o spread** (ou que a distância
mínima da corretora), o treinador abria o trade mesmo assim e registrava uma perda imediata, pior que
1R. Na corretora (e no Testador) essa ordem é recusada e o robô simplesmente fica de fora. Ou seja, o
treinador aprendia com perdas que nunca aconteceriam de verdade, e isso empurrava a tabela para "não
entre". Em 2017–2024, com stop de 0,8 ATR, isso acontecia em **40% das barras**; em 2021–2024, em
**13%**.

**A correção:** o treinador e o robô usam a mesma regra. Não abre se o stop estiver dentro do spread
ou abaixo da distância mínima da corretora (alvo também). A decisão vira "manter", sem trade e sem
perda.

## 6. Ciclo honesto: aprende num período, avalia em outro

**Treino (01/01/2021 a 31/12/2024):**

1. Treinador, 50 passadas (8 segundos):

   | Passada | Trades | Soma de R | Acerto |
   |---|---|---|---|
   | 1ª | 3.957 | −1.708 | 22,8% |
   | 50ª | 3.817 | −1.638 | 22,5% |

   A tabela pouco muda entre a 1ª e a 50ª passada. Quase todos esses trades são de exploração (5%
   das decisões ao acaso): a tabela em si prefere "manter".

2. Testador APRENDER no mesmo período (OHLC M1), continuando a mesma tabela: 1.429 trades, acerto
   19,7%, PF 0,17. A conta foi de US$ 10.000 a **US$ 34,63** (−99,7%), de novo pelas entradas de
   exploração.

**Avaliação** de 01/01/2025 a 18/12/2026 (ticks reais, US$ 10.000, pausa ligada como no real):

| | Tabela (ε = 0) | Aleatório (ε = 1) | Aleatório sem pausa (complemento) |
|---|---|---|---|
| Lucro líquido | US$ 0,00 | −US$ 839,31 | −US$ 9.959,50 |
| Fator de lucro (PF) | — | 0,32 | 0,30 |
| Drawdown máximo | 0,00% | 9,14% | 99,60% |
| **Nº de trades** | **0** | **20** | 1.396 |
| Acerto | — | 25,0% | 24,4% |

- **A tabela não operou nenhuma vez em quase dois anos.** Das 100 situações de mercado sem posição,
  66 apareceram no treino. Em média o valor aprendido para "entrar" é **−0,64** (era −0,93 na primeira
  rodada) contra cerca de 0 para "manter".
- Só 3 situações mostram "entrar" acima de "manter", e por muito pouco: baixa calma com RSI 60–70
  (comprar, valor 0,029, 94 visitas), lateral volátil com RSI 70–80 (comprar, 0,041, 22 visitas) e caos
  com RSI 10–20 (vender, 0,004, 1 visita). **Isso é ruído, não vantagem:** valores quase zero, com poucas
  visitas. Nenhuma delas apareceu em 2025–2026.
- **O aleatório pausou no primeiro dia** (01/01/2025 12:00, acerto abaixo de 30% depois de 20 trades)
  e ficou parado. A pausa automática funcionou como previsto. Os números do aleatório são iguais aos da
  primeira rodada, como esperado: ele não usa a tabela.
- **Conclusão: a correção melhorou o treino (a perda média por trade caiu de −1,66 R para −0,43 R), mas
  não criou vantagem. Com estes indicadores, este stop/alvo e o custo de spread do BTCUSD M15 na XM, a
  tabela continua sem achar onde entrar. Ela não bate o aleatório de forma clara, então o robô não vai
  para conta real.**

### Primeira rodada (treinador com falha de stop menor que o spread)

Aprendizado de 01/09/2017 a 31/12/2024, mesma avaliação de 2025–2026:

| | Resultado |
|---|---|
| Treinador, 50ª passada | 6.968 trades, −11.556 R, acerto 13,8% |
| Testador APRENDER 2017–2024 | lucro −US$ 9.967, PF 0,12, drawdown 99,7%, 1.243 trades, acerto 15,2% |
| Avaliação, tabela (ε = 0) | US$ 0,00, **0 trades** |
| Avaliação, aleatório (ε = 1) | −US$ 839,31, PF 0,32, drawdown 9,14%, 20 trades, acerto 25,0% |
| Avaliação, aleatório sem pausa | −US$ 9.959,50, PF 0,30, drawdown 99,6%, 1.396 trades, acerto 24,4% |

A falha (seção 5) fazia o treinador contar perdas de trades que a corretora nunca aceitaria. Somada aos
anos 2018–2020, quando o spread era maior que uma barra de M15 inteira, ela ensinou "não entre" com muita
força. Na primeira rodada só uma situação tinha "entrar" acima de "manter" (transição, RSI 0–10, vender),
e ela também não apareceu em 2025–2026.

## 7. Spread × tamanho da barra

O SL padrão é de 0,8 a 1,5 × o ATR de M15, e a entrada paga o spread. Média por ano nos dados exportados:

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

- **2018–2020:** na média o spread era maior que o ATR. Não era todo trade que já nascia perdendo
  mais de 1R (o spread varia de barra para barra), mas a maioria sim. Por isso esses anos saíram do
  aprendizado.
- **2021–2026:** o spread fica entre 20% e 40% do ATR. Mesmo assim, um trade com stop de 1 ATR já
  começa em −0,2R a −0,4R.

Caminhos possíveis (a decidir com você; nada disso foi mudado):

- Usar um tempo gráfico maior (H1), onde o ATR é bem maior que o spread.
- Usar SL/TP maiores (`InpKSl`/`InpKTp`).
- Rever a exploração. O ε cai a cada trade fechado: com o decaimento de 0,995 ele chega ao mínimo de
  0,05 depois de cerca de 460 trades, ainda na primeira passada. Na prática o treino todo explorou só 5%
  das vezes. Mesmo assim, "entrar" foi testado cerca de 191 mil vezes no total (até 12 mil vezes numa
  mesma situação), e a média ficou negativa.

## 8. Onde está o aprendizado

- **Treino atual (2021–2024)** na chave de produção `BTCUSD_M15_20261222`:
  `C:\Users\marci\AppData\Roaming\MetaQuotes\Terminal\Common\Files\QLEARN\BTCUSD_M15_20261222_backtest.bin`.
  São 191.082 episódios de backtest (treinador + Testador APRENDER).
- **Pacote:** `...\Common\Files\QLEARN\QLEARN_BTCUSD_M15_20261222.qpack`.
- **Tabela legível** (por situação de mercado, ação, valor e nº de visitas):
  `relatorios/tabela_BTCUSD_M15_20261222_2026-12-22.csv` (abre no Excel, separador `;`).
- **Primeira rodada (2017–2024), guardada, não apagada:** `C:\tmp\qlearn_v1_treino_2017_backup\`
  (o `.bin`, o `.qpack` e os CSVs de aprendizado 2017–2024).
- Cópias de segurança desta rodada: `C:\tmp\qlearn_val\final\bak_treinar50\` (só o treinador) e
  `C:\tmp\qlearn_val\final\bak_pos_aprender\` (treinador + Testador).

**Configuração do treinador:** α (velocidade de aprendizado), γ (peso do futuro) e ε (exploração) que
o treinador usa vêm da linha `#config` do CSV exportado, ou seja, dos parâmetros do exportador no
momento da exportação. Para treinar com outros valores é preciso **exportar de novo** com os novos
parâmetros (mudar só o robô não muda o treinador).

## 9. Roteiro manual: demo e pacote (não executado; depende do seu gráfico)

**Instalar (na máquina com Rust)**

1. Feche os gráficos e o Testador que usam o QLEARN.
2. Rode `ferramentas\instalar.ps1`. Ele compila a DLL, copia para `MQL5\Libraries` e compila o robô, o
   exportador e o EA vazio. **Ele exige o Rust instalado** (`cargo`).
3. No MT5, marque "Permitir importação de DLL".

**Proteções do robô (o que você verá no log e no painel)**

- **Dois gráficos na mesma chave** (mesmo ativo, tempo gráfico e magic) na demo ou no real: só o
  primeiro opera. O segundo mostra um alerta e o painel diz "SEM TRAVA - nao opera"; ele só lê e
  decide, nunca envia ordem. Feche o segundo.
- Antes de abrir, o robô confere se já existe posição do mesmo magic no ativo que não seja a dele. Se
  existir, não abre e avisa no log.
- Não abre se o stop ficar dentro do spread (a corretora recusaria).
- **Pausa liberada:** com `InpLiberarPausa=true` o robô solta a pausa ao iniciar e avisa. Volte o
  parâmetro para `false` depois; senão, toda reinicialização solta a pausa de novo.
- **Demo sem o aprendizado do backtest** nesta máquina: alerta no início ("use desempacotar"). Sem
  ele, a demo começa com a tabela vazia.
- **Demo:** o aprendizado é gravado quando um trade fecha e de novo na barra seguinte, quando o
  resultado entra na tabela. Uma queda de energia não perde esse passo.
- **Real:** o log mostra a geração e a data do pacote em uso no início e sempre que um pacote novo é
  carregado.

**Demo (aprende e grava só a tabela demo)**

1. Abra um gráfico BTCUSD M15 na conta demo hedging. Ligue o QLEARN com o preset
   `configs\BTCUSD\real.set`, que usa os valores padrão.
2. No log (aba Experts) deve aparecer `QLEARN init: ambiente=DEMO chave=BTCUSD_M15_20261222 ...` com
   `episodios backtest=191082`.
3. Depois de alguns trades (linhas `QLEARN trade ...`), confira em `...\Common\Files\QLEARN\` que só o
   `BTCUSD_M15_20261222_demo.bin` muda de data.
4. Com a tabela atual a demo também tende a quase não operar; na demo o ε começa em 0,2, então haverá
   algumas entradas de exploração.

**Conta real**

**Não verificável sem uma conta real, e o robô não deve ir para conta real** enquanto a avaliação
(seção 6) não mostrar vantagem clara sobre o aleatório. Hoje ela mostra **zero trades**.

O comportamento do modo real está coberto por testes automáticos do cérebro (`cargo test`, na pasta
`cerebro`): sem pacote o robô recusa iniciar (`real_sem_pacote_falha`); pacote inválido ou de outra
configuração é recusado (`real_pacote_invalido_ou_hash_diferente_falha`); pacote novo pela metade mantém
o anterior (`real_mantem_pacote_anterior_se_novo_truncado`); pacote novo válido é relido
(`real_rele_pacote_novo`); no real ε = 0 e a tabela nunca muda (`real_eps_zero_e_nao_muda_tabela`).

**Levar o treino para outra máquina**

1. Na máquina de treino:
   `qlearn empacotar --dados "%APPDATA%\MetaQuotes\Terminal\Common\Files\QLEARN" --chave BTCUSD_M15_20261222 --destino <pasta>`.
2. Copie para a outra máquina:
   - o pacote `QLEARN_BTCUSD_M15_20261222.qpack` (um arquivo só; o checksum pega cópia pela metade);
   - a DLL `qlearn_cerebro.dll` para `MQL5\Libraries\` do MT5 de lá;
   - o robô `estrategia\QLEARN.ex5` para `MQL5\Experts\ROBOS\INTERNACIONAL\QLEARN - v1\estrategia\`;
   - o `qlearn.exe` (em `cerebro\target\release\`), para desempacotar e treinar.
   Se a outra máquina não tiver Rust, **não rode o `instalar.ps1` lá**: ele precisa do Rust para
   compilar. Basta copiar esses arquivos.
3. Para **usar** na conta (só quando a avaliação mostrar vantagem), coloque o `.qpack` em
   `...\Common\Files\QLEARN\` (ou na pasta de `InpPastaPacote`).
4. Para **continuar treinando** lá:
   `qlearn desempacotar --pacote <arquivo.qpack> --dados "%APPDATA%\MetaQuotes\Terminal\Common\Files\QLEARN"`.
   Se já houver aprendizado dessa chave lá, ele recusa; com `--substituir`, guarda o atual como `.bak`.
5. Os CSVs de histórico não vão no pacote: na máquina nova, copie também o `QLEARN_exportar.ex5`
   (`ferramentas\`) e rode o exportador (`configs\BTCUSD\exp_aprender.ini`).

## 10. Presets

Os presets estão em `configs\BTCUSD\` e carregam pelo botão "Carregar" da janela de parâmetros. Todos
usam os valores padrão do robô.

| Arquivo | Uso | Diferença |
|---|---|---|
| `aprender.set` | Testador, aprender | modo Aprender |
| `avaliar.set` | Testador, avaliar | modo Avaliar, ε = 0, pausa ligada |
| `real.set` | gráfico de demo/real | o robô detecta a conta sozinho; ε = 0 no real, pausa ligada |

## 11. Configs do Testador usadas (`configs\BTCUSD\*.ini`)

| Config | O que faz |
|---|---|
| `exp_aprender` (2021–2024), `exp_paridade`, `exp_avaliar` | exportação |
| `ql_confere` | uma semana em Avaliar, para conferir que a tabela carrega |
| `ql_aprender_hist` | Testador APRENDER 2021–2024 |
| `ql_paridade`, `ql_paridade_eps1`, `ql_paridade_eps1_1m` | paridade |
| `vel_vazio`, `vel_qlearn` | velocidade |
| `ciclo_tabela`, `ciclo_aleatorio`, `ciclo_aleatorio_sempausa` | ciclo honesto |

Para rodar na cópia portátil:
`powershell -ExecutionPolicy Bypass -File ferramentas\roda_xm2.ps1 -Lista <nome>`.
