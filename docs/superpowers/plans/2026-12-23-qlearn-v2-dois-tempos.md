# QLEARN v2 — dois tempos (H1 + M1) no ouro — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Ter o QLEARN v2, que decide a cada barra M1 com estado = regime da última H1 fechada × faixa de RSI da última M1 fechada, e saber, mês a mês e com US$300 no Testador, se ele ganha no ouro em 2025–2026 e em 2023–2024.

**Architecture:** Cópia do v1 em `INTERNACIONAL/QLEARN - v2/`, com DLL própria e `VERSAO_CODIFICACAO = 2`. O núcleo Rust (regime, estado, simulador) não muda de lógica: só a origem dos campos da `Obs` muda no EA e no exportador. Os campos de tendência e volatilidade vêm do H1, o `rsi` e o `fechamento` vêm do M1, e as barras de decisão do CSV passam a ser M1. Treino com `qlearn mensal`, conferência no Testador da cópia `C:\tmp\xm2`.

**Tech Stack:** MQL5 (MetaEditor do XM), Rust (crate do v2, `cargo test`), PowerShell, Python (conferências de CSV).

**Spec:** `docs/superpowers/specs/2026-12-23-qlearn-v2-dois-tempos-design.md`

## Global Constraints

- O QLEARN v1 (`INTERNACIONAL/QLEARN - v1/`), a `qlearn_cerebro.dll` dos terminais e o aprendizado de produção do BTC (magic 20261222) não são alterados.
- Pasta: `INTERNACIONAL/QLEARN - v2/`.
  - DLL `qlearn2_cerebro.dll`; binário do treinador `qlearn2.exe`.
  - Magic padrão `20261224`; chave `GOLD_M1_20261224`.
  - `VERSAO_CODIFICACAO = 2`.
- **Obs**, sem olhar o futuro. Valores lidos na abertura da barra M1 de tempo `t`:
  - `ema_rapida`, `ema_lenta`, `adx`, `atr`, `bb_sup` e `bb_inf` = os da H1 com `tempo + 3600 <= t`;
  - `natr_media` = média de `ATR/fechamento*100` das últimas `janela_vol` H1 fechadas;
  - `rsi` e `fechamento` = os da M1 com `tempo + 60 <= t`.
- **Linha `k` do `_barras.csv`** (barra M1 de abertura `t_k`): leva OHLC e spread da própria M1 e os indicadores disponíveis no fim dela (`t_k + 60`). Portanto H1 com `tempo + 3600 <= t_k + 60`, e RSI da própria M1 `k`. O simulador decide na barra `k+1` com a linha `k`, como no v1.
- Indicadores e limites de regime iguais aos do v1, em barras H1.
- SL/TP = `k × mult_regime × ATR do H1`. Padrões `InpKSl = 0.3`, `InpKTp = 0.6`, `InpRiscoMaxPct = 6.0`. Multiplicadores por regime iguais aos do v1.
- O EA só roda no gráfico M1 (`OnInit` recusa outro período com `INIT_PARAMETERS_INCORRECT`).
- Exportação: aprender = 2022-06-01 a 2024-12-31; avaliar = 2025-01-01 a 2026-12-19. Gráfico GOLD M1, na cópia `C:\tmp\xm2`.
- `qlearn2 mensal`:
  - janela 6 meses, 5 sementes, **com spread**, meses de 2023-01 a 2026-12;
  - cenários = k_sl {0.2, 0.3, 0.5} × razão k_tp/k_sl {1.5, 2, 3} × limiar {−0.025, 0} × teto {2, 5}, total 36;
  - nome `slXX_rY_lZ_tW`.
- Corte de tempo: se a estimativa do `mensal` completo passar de 2 h, rodar só teto 2 (18 cenários) e registrar no relatório.
- **Escolha:** em 2025-01..2026-12 no `mensal`, maior PF com custo entre os cenários com `trades_dia >= 0.3`. **Prova:** 2023-01..2024-12. **Passa** se o PF ≥ 1,10 no Testador mês a mês com US$300 nos **dois** períodos.
- Testador:
  - só na cópia `C:\tmp\xm2`, Model=1, `Deposit=300.00`, Leverage 100;
  - em `.ini` de Testador, todo input escrito `k=v||v||0||v||N` (bool `v||false||0||true||N`);
  - `[Experts] AllowDllImport=1`.
- Não mexer nas configurações do terminal principal do usuário. Não matar processos que não foram iniciados aqui. Avisar antes de fechar uma janela do MT5 que o usuário esteja usando.
- Commits só dos caminhos de cada tarefa, sem `git add -A`. Branch: `qlearn-v2` criada a partir de `qlearn-ouro`.
- Compilar MQL: `Start-Process "C:\Program Files\XM Global MT5\MetaEditor64.exe" -ArgumentList '/compile:"<arq>"','/log:"<log fora do repo>"' -Wait`; esperado 0 errors e 0 warnings.
- Relatórios para o usuário em português, citando parâmetros pelo rótulo que aparece no Testador.

## Review Focus

1. **Fronteira da H1 no CSV.** Linhas de `HH:00` a `HH:58` usam a H1 de `HH-1`; a linha `HH:59` já usa a H1 de `HH` (ela fecha às `HH+1:00`, quando a H1 `HH` também fecha). Teste: `ferramentas/confere_h1.py`.
2. **Buracos de mercado** (fim de semana, pausa diária do ouro). A primeira M1 depois do buraco usa a última H1 fechada antes dele, sem pânico nem valor vazio. O mesmo `confere_h1.py` cobre isso.
3. **Paridade EA × treinador** com as decisões no M1: ≥ 99,9% iguais em um mês (no v1 deu 99,95%). Passo da Task 3.
4. **EA no gráfico errado** (M15 ou H1): recusa no `OnInit` com mensagem clara, em vez de decidir a cada 15 minutos sem avisar.
5. **Regime vazio:** um regime com menos de 1% das barras não pode dar erro. Ele só aparece no relatório.

---

### Task 1: Estrutura do v2

**Files:**
- Create `INTERNACIONAL/QLEARN - v2/`, copiando os arquivos versionados do v1 menos `relatorios/` e `configs/BTCUSD/`: `BASE/*.mqh`, `cerebro/` (sem `target/`), `estrategia/QLEARN.mq5`, `ferramentas/*.mq5` e `*.ps1`, `testes/`, `configs/GOLD/`.
- Modify na cópia:
  - `cerebro/Cargo.toml`: package/lib `qlearn2_cerebro`, bin `qlearn2`;
  - `cerebro/src/config.rs`: `VERSAO_CODIFICACAO = 2`;
  - `BASE/qlearn.cerebro.mqh`: `#import "qlearn2_cerebro.dll"`;
  - `ferramentas/instalar.ps1`: nome da DLL;
  - `BASE/qlearn.inputs.mqh`: Magic 20261224, k_sl 0.3, k_tp 0.6, teto de risco 6.0;
  - cabeçalhos e `#property description` com "QLEARN v2";
  - `configs/GOLD/*.set` e `*.ini` com o Expert do v2, Period=M1, magic 20261224 e esses padrões.

- [ ] **Step 1:** `git checkout -b qlearn-v2` a partir de `qlearn-ouro`, depois copiar os arquivos.
- [ ] **Step 2:** Fazer as mudanças acima. Rodar `cargo test` no `cerebro/` do v2: todos passam, incluindo o teste do hash, que muda de valor. Atualizar só asserts de valor fixo do hash, se houver, com nota no relatório da tarefa.
- [ ] **Step 3:** `cargo build --release`. Copiar `qlearn2_cerebro.dll` para `MQL5\Libraries` do terminal principal e do `C:\tmp\xm2`, sem tocar na `qlearn_cerebro.dll`. Se o arquivo estiver travado por um terminal aberto, avisar e não forçar.
- [ ] **Step 4:** Compilar `estrategia/QLEARN.mq5`, `ferramentas/QLEARN_exportar.mq5` e `testes/QLEARN_vazio.mq5` do v2. Esperado: 0 errors.
- [ ] **Step 5:** Commit de `INTERNACIONAL/QLEARN - v2` (fontes, `.ex5`, configs; sem `target/`).

### Task 2: Leitura H1 + M1 no EA e no exportador; exportação

**Files:**
- Modify `QLEARN - v2/BASE/qlearn.indicadores.mqh`: handles de EMA/ADX/ATR/BB em `PERIOD_H1`, RSI em `PERIOD_M1`. `QlIndLer` segue a regra da Obs nas Global Constraints, com `fechamento` = fechamento M1 shift 1 e `natr_media` sobre as H1.
- Modify `QLEARN - v2/estrategia/QLEARN.mq5`: recusa fora do M1.
- Modify `QLEARN - v2/ferramentas/QLEARN_exportar.mq5`: uma linha por M1, com a regra da "linha k". O `_m1.csv` é a mesma série.
- Create `QLEARN - v2/ferramentas/confere_h1.py`: lê `_barras.csv` e o histórico H1 exportado. Confere:
  - (a) cada linha usa a H1 com `tempo + 3600 <= t_k + 60`, comparando `ema_lenta`/`atr` com uma série H1 independente gravada pelo exportador em `<chave>_h1.csv`;
  - (b) nada vazio;
  - (c) o percentual de barras por regime.
- Create `QLEARN - v2/configs/GOLD/exp_aprender.ini` e `exp_avaliar.ini` (Period=M1, datas das Global Constraints).

- [ ] **Step 1:** Implementar e compilar (0 errors).
- [ ] **Step 2:** Exportar aprender e avaliar no xm2 (`roda_xm2.ps1` do v2, `-Ativo GOLD`).
- [ ] **Step 3:** `python -I confere_h1.py <pasta> GOLD_M1_20261224`.
  - Esperado: 0 violações de fronteira e 0 vazios.
  - Mostrar a tabela de ocupação dos 10 regimes e a contagem de linhas.
- [ ] **Step 4:** Commit dos fontes, `.ex5`, `.ini` e `confere_h1.py`. Os CSVs não entram no commit.

### Task 3: Paridade EA × treinador no M1

**Files:**
- Create `QLEARN - v2/configs/GOLD/ql_paridade.ini`: AVALIAR, jan/2025, log de decisão por barra ligado, pausa desligada e trailing desligado.

- [ ] **Step 1:** Treinar uma tabela curta com o `qlearn2 treinar`: aprender, 2 épocas, cenário k_sl 0.3 / k_tp 0.6. Instalar a tabela em `Common\Files\QLEARN\GOLD_M1_20261224_backtest.bin`.
- [ ] **Step 2:** Rodar o `ql_paridade` no xm2 com `-Despejo`, e o `qlearn2 avaliar --log-decisoes` no mesmo mês.
- [ ] **Step 3:** `compara_decisoes.ps1`. Esperado: ≥ 99,9% das decisões iguais. Se ficar abaixo, parar e investigar (é a regra da Obs) antes da Task 4.
- [ ] **Step 4:** Commit do `.ini`. Retirar a tabela de teste de `Common\Files\QLEARN` (mover para `C:\tmp\qlearn2_paridade\`).

### Task 4: Treino mês a mês e escolha

**Files:**
- Create `QLEARN - v2/relatorios/cenarios_dois_tempos.csv` (36 linhas: `nome;ksl;ktp;limiar;teto`).
- Create `QLEARN - v2/relatorios/mensal_dois_tempos_<data>.csv` (saída do `mensal`).

- [ ] **Step 1:** Medir o tempo de 1 mês × 1 cenário × 5 sementes e estimar o total.
  - Acima de 2 h: aplicar o corte para 18 cenários.
  - Rodar em segundo plano, com saída em arquivo que mostra o progresso, e dizer ao usuário onde acompanhar.
- [ ] **Step 2:** Rodar `qlearn2 mensal --csv <aprender>,<avaliar> --chave GOLD_M1_20261224 --inicio 2023-01 --fim 2026-12 --janelas 6 --epocas 20 --sementes 5 --cenarios relatorios/cenarios_dois_tempos.csv`, com spread e salvando as tabelas mês a mês em `C:\tmp\qlearn2_mensal\`.
- [ ] **Step 3:** Fazer a escolha com um script curto que lê o CSV. Mostrar PF, trades por dia e % de meses positivos do escolhido e dos 5 seguintes nos dois períodos.
- [ ] **Step 4:** Commit dos dois CSVs.

### Task 5: Testador mês a mês com US$300 e relatório

**Files:**
- Create `QLEARN - v2/ferramentas/roda_mes_a_mes.ps1`, generalizando o roteiro já usado no M15 (`C:\Users\marci\AppData\Local\Temp\claude\s\158502083096\scratchpad\qlt_ouro_mes.ps1`). Para cada mês:
  - copia a tabela do mês para `Common\Files\QLEARN\GOLD_M1_20261224_backtest.bin`;
  - escreve o `.ini` com todo input travado;
  - roda o Testador;
  - encadeia o saldo;
  - grava `mes;deposito;saldo_final;lucro;trades;lucro_bruto;perda_bruta;max_queda`.

  No `finally`, move a tabela para fora de `Common\Files\QLEARN` e apaga o `.ini` temporário.
- Create `QLEARN - v2/relatorios/dois_tempos.md`.

- [ ] **Step 1:** Rodar o cenário escolhido em 2025-01..2026-12 e em 2023-01..2024-12, cada período começando com US$300.
- [ ] **Step 2:** Escrever o relatório:
  - a ideia;
  - a ocupação dos regimes;
  - a paridade;
  - a grade (e o corte, se houve);
  - a escolha;
  - as duas tabelas mês a mês do Testador;
  - fator de lucro, trades por dia, maior queda;
  - o veredito pela regra.
- [ ] **Step 3:** Commit do script, do relatório e dos CSVs do Testador copiados para `relatorios/`.
