# QLEARN — dois tempos (H1 + M1) no ouro — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Dar ao QLEARN v1 o modo "Dois tempos (H1 + M1)", em que ele decide a cada barra M1 com estado = regime da última H1 fechada × faixa de RSI da última M1 fechada. Depois, saber mês a mês, com US$300 no Testador, se ele ganha no ouro em 2025–2026 e em 2023–2024.

**Architecture:** O modo é um input novo do v1, desligado por padrão. Desligado, nada muda, e o BTC de produção continua igual. Ligado, valem estas regras:
- o EA exige o gráfico M1;
- a chave da tabela vira `<simbolo>_H1M1_<magic>`, então não se mistura com tabelas M15 ou M1;
- os campos de tendência e volatilidade da `Obs` vêm do H1, e `rsi` e `fechamento` vêm do M1.

O núcleo Rust (regime, estado, simulador, hash) não muda: as barras de decisão do CSV passam a ser M1. Treino com `qlearn mensal`, conferência no Testador da cópia `C:\tmp\xm2`.

**Tech Stack:** MQL5 (MetaEditor do XM), Rust (crate do v1, `cargo test`), PowerShell, Python.

**Spec:** `docs/superpowers/specs/2026-12-23-qlearn-v2-dois-tempos-design.md`, com a revisão do usuário de 23/12: **sem versão nova e sem branch nova**, tudo no QLEARN v1, branch `qlearn-ouro`. O resto do desenho vale.

## Global Constraints

- **Input novo** em `BASE/qlearn.inputs.mqh`, grupo "Dois tempos": `input bool InpDoisTempos = false; // Dois tempos (H1 + M1): regime do H1, RSI e entrada no M1`.
  - Desligado: o comportamento do v1 fica idêntico, byte a byte nas decisões.
  - Ligado: `QlChave()` usa `H1M1` no lugar do timeframe do gráfico, e o EA, o exportador e o EA vazio recusam rodar fora do M1 (`INIT_PARAMETERS_INCORRECT`).
- O núcleo Rust, a DLL, o `VERSAO_CODIFICACAO` e o aprendizado de produção do BTC (magic 20261222, M15) não mudam.
- **Obs no modo ligado**, valores lidos na abertura da barra M1 de tempo `t`:
  - `ema_rapida`, `ema_lenta`, `adx`, `atr`, `bb_sup` e `bb_inf` = os da H1 com `tempo + 3600 <= t`;
  - `natr_media` = média de `ATR/fechamento*100` das últimas `janela_vol` H1 fechadas;
  - `rsi` e `fechamento` = os da M1 com `tempo + 60 <= t`.
- **Linha `k` do `_barras.csv`** no modo ligado (barra M1 de abertura `t_k`):
  - OHLC e spread da própria M1;
  - indicadores disponíveis no fim dela: H1 com `tempo + 3600 <= t_k + 60` e RSI da própria M1 `k`;
  - o `_m1.csv` é a mesma série.
- Indicadores e limites de regime iguais aos do v1, em barras H1. SL/TP = `k × mult_regime × ATR do H1`.
- Presets do ouro em dois tempos (`configs/GOLD/dt_*.set` e `*.ini`): Período M1, magic 20261222, "SL = k x ATR..." 0.3, "TP = k x ATR..." 0.6, "Lote minimo so se o risco nele <= este % do saldo" 6.0. **Os padrões do código não mudam.**
- Exportação no xm2, gráfico GOLD M1, modo ligado: aprender = 2022-06-01 a 2024-12-31; avaliar = 2025-01-01 a 2026-12-19.
- `qlearn mensal` e escolha:
  - janela 6 meses, 5 sementes, com spread, 2023-01..2026-12;
  - cenários: k_sl {0.2, 0.3, 0.5} × razão k_tp/k_sl {1.5, 2, 3} × limiar {−0.025, 0} × teto {2, 5}, total 36, nome `slXX_rY_lZ_tW`;
  - se a estimativa passar de 2 h, só teto 2 (18 cenários), registrado no relatório;
  - **escolha** em 2025-01..2026-12: maior PF com custo entre os cenários com `trades_dia >= 0.3`;
  - **prova** em 2023-01..2024-12;
  - **passa** com PF ≥ 1,10 no Testador mês a mês com US$300 nos **dois** períodos.
- Testador:
  - só na cópia `C:\tmp\xm2`, Model=1, `Deposit=300.00`, Leverage 100, `[Experts] AllowDllImport=1`;
  - todo input escrito `k=v||v||0||v||N` (bool `v||false||0||true||N`).
- Não mexer nas configurações do terminal principal. Não matar processos que não foram iniciados aqui. Avisar antes de fechar uma janela do MT5 que o usuário esteja usando.
- Commits só dos caminhos de cada tarefa, sem `git add -A`, na branch atual `qlearn-ouro`.
- Compilar MQL: `Start-Process "C:\Program Files\XM Global MT5\MetaEditor64.exe" -ArgumentList '/compile:"<arq>"','/log:"<log fora do repo>"' -Wait`; esperado 0 errors e 0 warnings. Copiar os `.ex5` novos para `C:\tmp\xm2\MQL5\Experts\ROBOS\INTERNACIONAL\QLEARN - v1\...`.
- Relatórios em português, citando parâmetros pelo rótulo do Testador.

## Review Focus

1. **Fronteira da H1 no CSV.** As linhas `HH:00`–`HH:58` usam a H1 de `HH-1`; a linha `HH:59` já usa a H1 de `HH`. Teste: `ferramentas/confere_h1.py`.
2. **Buracos de mercado** (fim de semana, pausa diária): a 1ª M1 depois usa a última H1 fechada antes do buraco, sem vazio. Também coberto pelo `confere_h1.py`.
3. **Modo desligado idêntico ao de antes:** paridade do v1 em M15 BTC ou GOLD, com as decisões iguais às do binário anterior. Passo da Task 1.
4. **EA no gráfico errado com o modo ligado:** recusa clara no `OnInit`.
5. **Paridade EA × treinador no M1:** ≥ 99,9% das decisões iguais. Passo da Task 2.

---

### Task 1: Modo "Dois tempos" no EA, no exportador e no EA vazio; exportação

**Files:**
- Modify `INTERNACIONAL/QLEARN - v1/`:
  - `BASE/qlearn.inputs.mqh` (input, `QlChave`);
  - `BASE/qlearn.indicadores.mqh` (handles H1/M1 e `QlIndLer` quando ligado);
  - `estrategia/QLEARN.mq5`, `ferramentas/QLEARN_exportar.mq5`, `testes/QLEARN_vazio.mq5` (checagem do M1; no exportador, a regra da "linha k" e um `<chave>_h1.csv` com a série H1 para conferência).
- Create:
  - `ferramentas/confere_h1.py`: confere a regra da linha k contra o `_h1.csv`, nenhum vazio, e a ocupação dos 10 regimes, usando as fórmulas de `cerebro/src/regime.rs` e o `#config` do CSV;
  - `configs/GOLD/dt_exp_aprender.ini`, `dt_exp_avaliar.ini`, `dt_avaliar.set`.

- [ ] **Step 1:** Implementar e compilar os 3 `.mq5` (0 errors).
- [ ] **Step 2: Modo desligado igual.** Rodar o `ql_paridade` existente (BTC M15, `configs/BTCUSD/ql_paridade.ini`) com o `.ex5` novo e com o do commit anterior (`git show HEAD:...QLEARN.ex5`), os dois na cópia xm2. As linhas QLDEC precisam ser idênticas (`compara_decisoes.ps1` entre os dois logs, ou diff). Se a tabela BTC de produção estiver em uso, usar uma cópia em `C:\tmp`, sem tocar em `Common\Files\QLEARN\BTCUSD_M15_20261222_backtest.bin`.
- [ ] **Step 3:** Exportar aprender e avaliar no xm2 com o modo ligado.
- [ ] **Step 4:** `python -I ferramentas/confere_h1.py <pasta dados> GOLD_H1M1_20261222`.
  - Esperado: 0 violações de fronteira e 0 vazios.
  - Mostrar a ocupação dos regimes e as contagens.
- [ ] **Step 5:** Commit dos fontes, `.ex5`, `confere_h1.py` e configs. Os CSVs não entram.

### Task 2: Paridade EA × treinador no M1

- [ ] **Step 1:** Treinar com `qlearn treinar` sobre aprender, 2 épocas, k_sl 0.3 / k_tp 0.6, numa pasta em `C:\tmp\qlearn_dt_paridade\`. Instalar como `Common\Files\QLEARN\GOLD_H1M1_20261222_backtest.bin`.
- [ ] **Step 2:** Rodar `configs/GOLD/dt_paridade.ini` (AVALIAR, jan/2025, log por barra ligado, pausa e trailing desligados) no xm2 com `-Despejo`, e `qlearn avaliar --log-decisoes` no mesmo mês.
- [ ] **Step 3:** `compara_decisoes.ps1`. Esperado: ≥ 99,9% iguais. Se ficar abaixo, parar e investigar antes da Task 3.
- [ ] **Step 4:** Mover a tabela de teste para `C:\tmp\qlearn_dt_paridade\` e fazer commit do `.ini`.

### Task 3: Treino mês a mês e escolha

**Files:**
- Create `relatorios/cenarios_dois_tempos.csv` (36 linhas `nome;ksl;ktp;limiar;teto`).
- Create `relatorios/mensal_dois_tempos_2026-12-23.csv`.

- [ ] **Step 1:** Medir 1 mês × 1 cenário × 5 sementes e estimar o total; aplicar o corte se passar de 2 h. Rodar em segundo plano, com o progresso num arquivo.
- [ ] **Step 2:** `qlearn mensal --csv <aprender>,<avaliar> --chave GOLD_H1M1_20261222 --inicio 2023-01 --fim 2026-12 --janelas 6 --epocas 20 --sementes 5 --cenarios relatorios/cenarios_dois_tempos.csv`, com spread e as tabelas mês a mês em `C:\tmp\qlearn_dt_mensal\`.
- [ ] **Step 3:** Escolha por script curto. Mostrar o escolhido e os 5 seguintes, com PF, trades por dia e % de meses positivos nos dois períodos.
- [ ] **Step 4:** Commit dos dois CSVs.

### Task 4: Testador mês a mês com US$300 e relatório

**Files:**
- Create `ferramentas/roda_mes_a_mes.ps1`, generalizando o roteiro já usado no M15 (`C:\Users\marci\AppData\Local\Temp\claude\s\158502083096\scratchpad\qlt_ouro_mes.ps1`). Parâmetros: chave, pasta das tabelas, período, preset, início, fim e depósito.
  - Para cada mês: copia a tabela do mês para `Common\Files\QLEARN\<chave>_backtest.bin`, escreve o `.ini` com todo input travado, roda o Testador, encadeia o saldo e grava `mes;deposito;saldo_final;lucro;trades;lucro_bruto;perda_bruta;max_queda` com `.` decimal.
  - No `finally`: move a tabela para fora de `Common\Files\QLEARN` e apaga o `.ini` temporário.
- Create `relatorios/dois_tempos.md`.

- [ ] **Step 1:** Rodar o escolhido em 2025-01..2026-12 e em 2023-01..2024-12, cada período começando com US$300.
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
