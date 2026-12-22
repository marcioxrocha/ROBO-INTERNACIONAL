# QLEARN v1 — treino estável Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Tornar o treino do QLEARN estável (mínimo de visitas para entrar; tabela média de várias sementes),
medir o ruído do treino e refazer o teste mês a mês com o treino estável.

**Architecture:** `min_visitas` entra na `Config` (fora do hash) e é aplicado no `Agente` (vale para EA e
treinador). A média de tabelas fica em `tabela.rs`. O treinador ganha um único caminho de treino com K sementes
usado por `treinar`, `varrer`, `mensal` e o novo `ruido`. A EA ganha o input `InpMinVisitas`.

**Tech Stack:** Rust 1.98.1 std-only (`INTERNACIONAL/QLEARN - v1/cerebro`), MQL5 (XM MT5), PowerShell.

**Spec:** `docs/superpowers/specs/2026-12-22-qlearn-v1-estabilidade-design.md`

## Global Constraints

- Branch `qlearn-estabilidade` criada a partir de `qlearn-mes-a-mes`.
- `min_visitas` = índice 69 da `Config`, padrão 0.0, **fora do hash**; `N_CAMPOS = 70`; `#config=` aceita 67, 69
  ou 70 valores. Com `min_visitas = 0` e K = 1 o comportamento é idêntico ao atual (testes existentes inalterados).
- Structs da DLL só `f64`; `QlConfig` MQL5 repete a ordem do Rust (70 doubles).
- Formatos `.bin`/`.qpack` não mudam. Aprendizado de produção (magic 20261222) intocado; smoke no magic 20261309.
- Commits só de `INTERNACIONAL/QLEARN - v1/` e `docs/superpowers/`; nunca `.bin`, `.qpack`, CSV de dados, `target/`.
- Relatório para o usuário (trader) em português, sem jargão de programação, sem recomendar conta real.

## Review Focus

1. **Célula nunca visitada com limiar negativo** → com `min_visitas ≥ 1` o robô não entra. Teste na Task 1:
   `min_visitas_bloqueia_estado_nunca_visto`.
2. **Tabela média com células só visitadas por algumas sementes** → média ponderada pelas visitas, sem dividir
   por zero. Teste na Task 1: `media_ponderada_celulas_parciais`.
3. **`treinar --sementes` sobre uma chave que já tem aprendizado** → recusa sem `--substituir`. Teste na Task 2:
   `treinar_sementes_recusa_existente`.
4. **K = 1** → idêntico ao treino atual. Teste na Task 2: `uma_semente_igual_ao_treino_atual`.

---

### Task 1: Cérebro — `min_visitas` e média de tabelas

**Files:** Modify `cerebro/src/config.rs`, `cerebro/src/agente.rs`, `cerebro/src/tabela.rs` (e chamadas que montam
`Config` nos testes/`ffi.rs`/`sim.rs` só no necessário).

**Interfaces:**
- `Config.min_visitas: f64` (índice 69); `N_CAMPOS = 70`; `de_slice` aceita 67/69/70.
- No `Agente::decidir`: depois de `escolher`, se **não** foi exploração, a ação é COMPRAR/VENDER e
  `tabela_que_decide.n[SEM_POSICAO][s][a] < min_visitas as u32` → MANTER (e não conta no teto diário).
- `pub fn media_ponderada(tabelas: &[&Tabela]) -> Tabela` em `tabela.rs` (`Q = ΣNᵢQᵢ/ΣNᵢ`, 0 se ΣNᵢ = 0;
  `N = ΣNᵢ` saturando).
- [ ] **Step 0:** `git checkout -b qlearn-estabilidade`
- [ ] **Step 1: Testes:** `config_70_campos`, `config_69_valores_usa_padrao_min_visitas`,
  `hash_ignora_min_visitas`, `min_visitas_bloqueia_estado_nunca_visto` (Q(comprar)=0, limiar −0,5,
  min_visitas 1 → MANTER), `min_visitas_libera_com_visitas_suficientes`, `min_visitas_nao_afeta_exploracao`
  (ε 1 → continua sorteando entradas), `min_visitas_nao_conta_no_teto`, `media_ponderada_celulas_parciais`
  (célula com N=(3,0,1), Q=(1,9,−1) → Q=0,5, N=4), `media_ponderada_uma_tabela_igual`.
- [ ] **Step 2–4:** FAIL → implementar → PASS (`cargo test`).
- [ ] **Step 5:** Commit `qlearn: minimo de visitas e media de tabelas no cerebro`.

### Task 2: Treinador — sementes, `--min-visitas` e `qlearn ruido`

**Files:** Modify `cerebro/src/bin/qlearn.rs`, `cerebro/tests/cli.rs` (e `sim.rs` se precisar de helper).

**Interfaces:**
- Um só helper de treino com K sementes (usado por `treinar`, `varrer`, `mensal`, `ruido`): treina K tabelas
  em subpastas (`semente = cfg.semente + i`), cada uma do zero, e grava a `media_ponderada` como a tabela da
  pasta pedida; K = 1 → exatamente o treino atual (sem subpasta).
- Flags novas `--sementes K` (padrão 1) e `--min-visitas X` (padrão 0; vale na avaliação e é gravado na config
  da tabela) em `treinar`, `avaliar`, `varrer`, `mensal`.
- `treinar --sementes K` com arquivo backtest existente → exit 1 salvo `--substituir` (antigo → `.bak`).
- `qlearn ruido --csv <pastas> --csv-aval <pastas> --chave <k> --epocas N --sementes K --cenarios <arq>
  [--min-visitas <lista>] [--sem-spread] --saida <arq.csv> [--trabalho <pasta>]`:
  por cenário: treina K sementes (uma vez; `min_visitas` não muda o treino) e avalia cada semente e a tabela
  média, para cada `min_visitas` da lista, sem e com custo. Saída
  `cenario;min_visitas;tabela;custo;trades;trades_dia;soma_r;pf;acerto` (`tabela` = `s<i>` ou `media`) e linhas
  `tabela=resumo` com média, desvio, mínimo e máximo de PF e de trades/dia das sementes
  (colunas extras `pf_media;pf_desvio;pf_min;pf_max;td_media;td_desvio`).
- [ ] **Step 1: Testes:** `uma_semente_igual_ao_treino_atual`, `sementes_diferentes_dao_tabelas_diferentes`,
  `media_das_sementes_gravada`, `treinar_sementes_recusa_existente`, `ruido_gera_linhas_e_resumo`,
  `min_visitas_na_avaliacao_reduz_trades`.
- [ ] **Step 2–4:** FAIL → implementar → PASS; `cargo build --release`; cronometrar 1 cenário × 3 sementes × 10 épocas
  nos CSVs reais.
- [ ] **Step 5:** Commit `qlearn: varias sementes, min-visitas e medicao de ruido no treinador`.

### Task 3: MQL5 — `InpMinVisitas`

**Files:** `BASE/qlearn.tipos.mqh` (`QlConfig` 70, `QlTamanhosOk`), `BASE/qlearn.inputs.mqh`
(`input int InpMinVisitas = 0;` validado ≥ 0; `QlPreencherConfig`; vetor do `#config`), presets `.set`
(UTF-16 LE com BOM), `estrategia/QLEARN.mq5` (log no `OnInit`), `ferramentas/QLEARN_exportar.mq5`.
- [ ] **Step 1:** Editar; compilar os 3 `.mq5` (0 erros, 0 avisos); `instalar.ps1`.
- [ ] **Step 2:** Smoke no Testador (cópia portátil, magic 20261309, US$ 300, 1 mês, AVALIAR com uma tabela
  treinada pelo `qlearn treinar` nessa chave): com `InpMinVisitas=0` e `=100000` — o segundo não opera.
  Mover os arquivos do magic 20261309 para `C:\tmp\qlearn_smoke_backup\estab\`.
- [ ] **Step 3:** Commit `qlearn: ea - InpMinVisitas` (com `.ex5`).

### Task 4: Medições e relatório

**Files:** Create `relatorios/estabilidade.md`, `relatorios/ruido_2026-12-22.csv`,
`relatorios/mes_a_mes_estavel_2026-12-22.csv`.
- [ ] **Step 1:** `qlearn ruido` com os 5 cenários de `relatorios/cenarios_mes_a_mes.csv`, `--sementes 10`,
  `--min-visitas 0,30`, `--epocas 50`, `--sem-spread`, treino `dados\aprender`, avaliação `dados\avaliar`.
- [ ] **Step 2:** `qlearn mensal` igual ao do `mes_a_mes.md` §7, com `--sementes 5 --min-visitas 30`.
- [ ] **Step 3:** `estabilidade.md` (termos definidos em uma linha; tabelas): (a) quanto o resultado varia de uma
  semente para outra (desvio de PF e de trades/dia), com e sem mínimo de visitas; (b) a tabela média contra a
  média das sementes; (c) mês a mês estável contra o anterior, por janela, sem e com custo; (d) conclusão honesta:
  o treino ficou estável? sobrou alguma vantagem sem custo? o custo ainda come tudo? o que a etapa 2 precisa.
- [ ] **Step 4:** Commit `qlearn: medicao de ruido, mes a mes estavel e relatorio`.
