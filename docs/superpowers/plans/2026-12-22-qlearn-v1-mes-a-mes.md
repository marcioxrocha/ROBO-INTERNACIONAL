# QLEARN v1 — teste mês a mês Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Medir, mês a mês em 2025–2026, se treinar o QLEARN com o passado recente (janelas de 3/6/12 meses
ou peso que cai com a idade) dá PF melhor fora da amostra que a tabela fixa de 2021–2024.

**Architecture:** O treinador ganha leitura de várias pastas de CSV como um histórico só, recorte por período,
peso de aprendizado por passo no `Agente` (só treino) e o subcomando `qlearn mensal`, que para cada mês
treina uma tabela nova na janela pedida e avalia no mês seguinte. Um relatório resume por janela × cenário.

**Tech Stack:** Rust 1.98.1 std-only (`INTERNACIONAL/QLEARN - v1/cerebro`).

**Spec:** `docs/superpowers/specs/2026-12-22-qlearn-v1-mes-a-mes-design.md`

## Global Constraints

- Branch `qlearn-mes-a-mes` criada a partir da branch atual (`qlearn-frequencia`) no início.
- Commits só de `INTERNACIONAL/QLEARN - v1/` e `docs/superpowers/`; nunca `.bin`, `.qpack`, CSV de dados,
  `target/`.
- EA, DLL exportada (`ffi.rs`), formato `.bin`/`.qpack` e aprendizado de produção não mudam.
- Peso padrão 1,0: sem peso, o treino é idêntico ao atual (testes existentes inalterados).
- O mês avaliado nunca entra no treino daquele mês.

## Review Focus

1. **Mês sem dados ou janela antes do início do histórico** → a janela usa o que existe (registra quantos
   meses de fato) e mês sem barras é pulado com aviso. Teste na Task 2: `janela_maior_que_historico`.
2. **CSVs com `#config` diferentes** (hash) → erro claro, nada é treinado. Teste na Task 1:
   `carregar_varias_pastas_hash_diferente`.
3. **Barras sobrepostas entre as pastas** (mesmo tempo em duas) → mantém uma, em ordem. Teste na Task 1:
   `carregar_varias_pastas_sem_duplicar`.

---

### Task 1: Dados de várias pastas, recorte por período e peso de aprendizado

**Files:**
- Modify: `INTERNACIONAL/QLEARN - v1/cerebro/src/sim.rs`
- Modify: `INTERNACIONAL/QLEARN - v1/cerebro/src/agente.rs`

**Interfaces:**
- Produces:
  - `pub fn carregar_varias(pastas: &[&Path], chave: &str) -> Result<Dados, String>`: junta barras e M1 em
    ordem de tempo, descarta tempos repetidos, exige o mesmo hash de config em todas.
  - `impl Dados { pub fn recortar(&self, inicio: i64, fim: i64) -> Dados }` (barras e M1 com
    `inicio <= tempo < fim`, mesma config/ponto/stops).
  - `pub fn rodar_epoca_ponderada(ag: &mut Agente, d: &Dados, peso: &dyn Fn(i64) -> f64, log: Option<&mut dyn Write>) -> io::Result<ResumoEpoca>`
    (o peso do passo é pedido pelo tempo da barra de decisão; `rodar_epoca` = peso 1).
  - `Agente::definir_peso_aprendizado(&mut self, w: f64)`: a próxima atualização usa `alfa * w`
    (`w` fora de (0,1] ou não finito → 1).
- [ ] **Step 0:** `git checkout -b qlearn-mes-a-mes`
- [ ] **Step 1: Testes:** `carregar_varias_pastas_junta_em_ordem`, `carregar_varias_pastas_sem_duplicar`,
  `carregar_varias_pastas_hash_diferente`, `recortar_respeita_limites`,
  `peso_um_igual_ao_treino_atual` (mesma tabela final que `rodar_epoca`), `peso_meio_reduz_atualizacao`
  (com w 0,5 o Q anda metade).
- [ ] **Step 2–4:** FAIL → implementar → PASS (`cargo test`, sem avisos).
- [ ] **Step 5:** Commit `qlearn: varias pastas, recorte e peso de aprendizado no treinador`.

### Task 2: Subcomando `qlearn mensal`

**Files:**
- Modify: `INTERNACIONAL/QLEARN - v1/cerebro/src/bin/qlearn.rs`, `tests/cli.rs`

**Interfaces:**
- Consumes: Task 1.
- `qlearn mensal --csv <pasta>[,<pasta>...] --chave <k> --inicio AAAA-MM --fim AAAA-MM --janelas <lista> --epocas <N> --cenarios <arq> [--meia-vida <meses>] [--fixa-ate AAAA-MM] [--sem-spread] --saida <arq.csv> [--trabalho <pasta>]`
  - `--janelas`: lista de meses (ex.: `3,6,12`), mais `peso` (todo o histórico antes do mês, peso por idade
    com `--meia-vida`, padrão 6) e `fixa` (uma tabela treinada uma vez em `[início do histórico, --fixa-ate)`,
    padrão `2025-01`, reaproveitada em todos os meses).
  - `--cenarios`: CSV `nome;ksl;ktp;limiar;teto`.
  - Para cada mês M e janela: treina tabela nova (`Ambiente::Treino`, `pausa_*=0`, limiar/teto 0 no treino)
    com `--epocas`, em `<trabalho>/<janela>/<ksl>_<ktp>/<M>/`; avalia no mês M (`Ambiente::Avaliar`, ε 0,
    limiar/teto do cenário) sem e com custo.
  - Saída por linha: `janela;cenario;mes;custo;trades;dias;trades_dia;soma_r;pf;acerto;max_perdas;meses_janela`
    e, no fim, linhas `mes=TOTAL` com o agregado de 2025-01..2026-12 por janela × cenário × custo (PF e métricas
    sobre todos os trades juntos) e `pct_meses_positivos`.
  - Mês = mês de calendário do servidor (`dia` das barras); limites em segundos Unix do 1º dia às 00:00.
- [ ] **Step 1: Testes** (`tests/cli.rs`, CSV sintético de ~6 meses): `mensal_gera_linhas`,
  `mensal_nao_treina_no_mes_avaliado` (o treino do mês M só vê barras < início de M — conferir pelo log do
  treino ou pela contagem de barras), `janela_maior_que_historico` (registra `meses_janela` real),
  `mensal_fixa_reaproveita_tabela`.
- [ ] **Step 2–4:** FAIL → implementar → PASS; `cargo build --release`; cronometrar um mês × 1 janela × 1
  cenário no CSV real.
- [ ] **Step 5:** Commit `qlearn: teste mes a mes (qlearn mensal)`.

### Task 3: Rodar e relatar

**Files:**
- Create: `INTERNACIONAL/QLEARN - v1/relatorios/mes_a_mes.md`, `relatorios/mes_a_mes_2026-12-22.csv`,
  `relatorios/cenarios_mes_a_mes.csv`

- [ ] **Step 1:** `cenarios_mes_a_mes.csv` com os 5 cenários (os 4 vencedores de faixa de `frequencia.md` e
  kSL 0,8 / kTP 3,0 / teto 2 com o limiar indicado lá).
- [ ] **Step 2:** `qlearn mensal --csv <dados\aprender>,<dados\avaliar> --inicio 2025-01 --fim 2026-12 --janelas 3,6,12,peso,fixa --epocas 20 --sem-spread ...`
  em segundo plano; guardar a saída.
- [ ] **Step 3:** `mes_a_mes.md` (português, para o usuário, sem jargão; definir janela, meia-vida, PF, R, sem/
  com custo em uma linha cada): tabela janela × cenário com PF sem custo, PF com custo, trades/dia,
  % meses positivos; gráfico simples em texto ou tabela do PF mês a mês da melhor janela vs fixa; conclusão
  honesta — o recente ajuda ou não, e quanto o custo ainda tira. Não recomendar conta real.
- [ ] **Step 4:** Commit `qlearn: teste mes a mes e relatorio`.
