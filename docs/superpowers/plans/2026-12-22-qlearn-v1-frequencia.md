# QLEARN v1 — frequência e conta pequena (etapa 1) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Fazer o QLEARN operar um número razoável de vezes numa conta de US$ 300 no BTCUSD M15,
achando por varredura os cenários (stop/alvo × limiar de entrada × teto diário) de melhor fator de lucro
em cada faixa de frequência, treinando sem spread (etapa 1).

**Architecture:** Limiar de entrada e teto diário entram no cérebro Rust (mesma regra para EA e
treinador), como campos da `Config` fora do hash; a `Obs` ganha o dia. O treinador ganha `--sem-spread`
e o subcomando `varrer`, que treina por combinação de stop/alvo e avalia a grade de limiar × teto. A EA
aceita o lote mínimo até um teto de risco. Os finalistas rodam no Testador com US$ 300 em chaves
separadas (magic próprio), sem tocar no aprendizado de produção.

**Tech Stack:** Rust 1.98.1 std-only (crate `INTERNACIONAL/QLEARN - v1/cerebro`), MQL5 (XM MT5),
PowerShell; Testador na cópia portátil `C:\tmp\xm2`.

**Spec:** `docs/superpowers/specs/2026-12-22-qlearn-v1-frequencia-design.md` (e o desenho original
`docs/superpowers/specs/2026-12-22-qlearn-v1-design.md`).

## Global Constraints

- Branch `qlearn-frequencia` criada de `master` no início; commits só de caminhos em
  `INTERNACIONAL/QLEARN - v1/` e `docs/superpowers/` (nunca `git add -A`/`.`; nunca CSV de dados, `.bin`,
  `.qpack`, `target/`).
- Campos novos da `Config` ficam **fora do hash**: `limiar_entrada` (índice 67, padrão 0.0) e
  `max_trades_dia` (índice 68, padrão 0.0 = sem teto). `N_CAMPOS = 69`.
- **Com os padrões (limiar 0, teto 0) o comportamento é idêntico ao atual**: todos os testes existentes
  continuam passando sem mudar as expectativas.
- `#config=` com 67 valores (CSV antigo) continua carregando, com os dois campos novos no padrão.
- Structs da fronteira DLL só com `f64`; `Obs` passa a ter 10 campos (o 10º é `dia`).
- Aprendizado de produção (`%APPDATA%\MetaQuotes\Terminal\Common\Files\QLEARN\BTCUSD_M15_20261222_*`)
  **não é alterado** neste plano; finalistas usam magics `20261301`, `20261302`, `20261303`.
- Faixas de frequência (trades por dia): 0,3–0,5 / 0,5–1 / 1–2 / 2–3. Abaixo de 0,3/dia não é razoável.
- Escolha dos cenários **só** pelo período de aprendizado 2021-01-01..2024-12-31; 2025-01-01..2026-12-18
  só confirma.
- Relatório para o usuário em português, sem jargão de programação, deixando claro o que é **sem custo**
  (sem spread) e o que é **com custo**.

## Review Focus

1. **EA reiniciada no meio do dia** → o teto diário continua valendo (a EA conta as entradas do dia no
   histórico e informa a DLL). Teste na Task 1: `definir_trades_hoje_respeita_teto`; conferência manual
   na Task 3 (passo do reinício).
2. **Limiar muito negativo** (entra em toda barra) → nunca passa do teto. Teste na Task 2:
   `limiar_baixo_respeita_teto_no_simulador`.
3. **CSV antigo de 67 valores** → carrega com padrões. Teste na Task 1: `config_67_valores_usa_padroes`.
4. **Lote mínimo com risco acima do teto** (US$ 300, stop grande) → não opera e registra o motivo.
   Teste manual na Task 3 (Testador com depósito US$ 300 e `InpRiscoMaxPct` baixo).
5. **`Obs.dia` inválido** (NaN/negativo) → obs inválida, sem panic. Teste na Task 1:
   `obs_dia_invalido_e_invalida`.

---

### Task 1: Cérebro — limiar de entrada, teto diário, `dia` na Obs

**Files:**
- Modify: `INTERNACIONAL/QLEARN - v1/cerebro/src/config.rs`
- Modify: `INTERNACIONAL/QLEARN - v1/cerebro/src/regime.rs`
- Modify: `INTERNACIONAL/QLEARN - v1/cerebro/src/politica.rs`
- Modify: `INTERNACIONAL/QLEARN - v1/cerebro/src/agente.rs`
- Modify: callers that build `Obs`/`Config` in tests (`sim.rs`, `ffi.rs`, `tests/cli.rs`) só no necessário

**Interfaces:**
- Produces:
  - `Config` com `pub limiar_entrada: f64` (67) e `pub max_trades_dia: f64` (68); `N_CAMPOS = 69`;
    `de_slice` aceita 69 valores ou 67 (os dois novos no padrão); `para_vec` devolve 69.
  - `Obs` com `pub dia: f64` como 10º campo (dias desde 1970-01-01 no horário do servidor:
    `floor(tempo_unix / 86400)`); `valida()` exige `dia` finito e `>= 0`.
  - `pub fn escolher(t: &Tabela, lado: u8, s: u8, eps: f64, limiar: f64, pode_entrar: bool, rng: &mut Rng) -> (u8, bool)`
    — consumo de RNG igual ao atual (sempre 1 `uniforme`; na exploração 1 `proximo_u64`).
    Exploração: válidas = `acoes_validas(lado)`, mas com `lado == SEM_POSICAO && !pode_entrar` → só
    `[MANTER]`. Explotação em `SEM_POSICAO`: `e` = COMPRAR se `Q(COMPRAR) >= Q(VENDER)` senão VENDER;
    entra se `pode_entrar && Q(e) - Q(MANTER) > limiar`, senão MANTER. Com posição: igual ao atual.
  - O agente passa `limiar = if regime == REGIME_CAOS { c.limiar_entrada.max(c.margem_caos) } else { c.limiar_entrada }`.
  - `Agente`: contagem diária em memória (`dia_atual: i64`, `entradas_hoje: u32`); vira o dia quando
    `obs.dia` muda; `pode_entrar = max_trades_dia < 0.5 || entradas_hoje < max_trades_dia as u32`;
    escolher COMPRAR/VENDER incrementa; `acao_nao_executada` desfaz o incremento se a ação pendente era
    de entrada.
  - `pub fn definir_trades_hoje(&mut self, dia: i64, n: u32)` (a EA chama no `OnInit`).

- [ ] **Step 0:** `git checkout master && git checkout -b qlearn-frequencia`
- [ ] **Step 1: Testes**
  - `config_69_campos` (`size_of::<Config>() == 69*8`), `config_67_valores_usa_padroes`
    (`de_slice` de 67 → `limiar_entrada == 0.0`, `max_trades_dia == 0.0`), `hash_ignora_limiar_e_teto`.
  - `obs_dia_invalido_e_invalida` (NaN e −1 → `valida() == false`).
  - `escolher`: `limiar_negativo_entra_abaixo_de_manter` (Q(manter)=0, Q(comprar)=−0.2, limiar −0.3 →
    COMPRAR); `limiar_positivo_exige_folga` (Q(comprar)=0.1, limiar 0.2 → MANTER);
    `sem_pode_entrar_so_manter` (eps 1, lado 0, pode_entrar false → sempre MANTER em 1000 sorteios);
    `padrao_igual_ao_anterior` (limiar 0, pode_entrar true reproduz os casos atuais de `escolher`).
  - Agente: `teto_diario_limita_entradas` (limiar −1e9, teto 2: 10 decisões no mesmo dia → 2 entradas,
    alternando lado para simular fechamento); `teto_reinicia_no_dia_seguinte`;
    `acao_nao_executada_devolve_vaga`; `definir_trades_hoje_respeita_teto` (definir 2 com teto 2 → nenhuma
    entrada naquele dia).
- [ ] **Step 2–4:** FAIL → implementar → PASS (`cargo test --manifest-path "INTERNACIONAL/QLEARN - v1/cerebro/Cargo.toml"`, sem avisos do rustc).
- [ ] **Step 5:** Commit `qlearn: limiar de entrada e teto diario no cerebro`.

### Task 2: Treinador — `--sem-spread`, métricas e `qlearn varrer`

**Files:**
- Modify: `INTERNACIONAL/QLEARN - v1/cerebro/src/sim.rs`
- Modify: `INTERNACIONAL/QLEARN - v1/cerebro/src/bin/qlearn.rs`
- Modify: `INTERNACIONAL/QLEARN - v1/cerebro/tests/cli.rs`

**Interfaces:**
- Consumes: Task 1 (`Obs.dia`, `Config` 69).
- Produces:
  - `sim.rs`: `Obs` montada com `dia = floor(tempo da barra k / 86400)` (k = barra em que se decide, não
    a fechada). `impl Dados { pub fn zerar_spread(&mut self) }` (zera `spread_pts` de barras e M1).
  - `ResumoEpoca` ganha `pub trades_r: Vec<(i64, f64)>` (tempo do fechamento, r_mult).
  - `pub struct Metricas { pub trades: u32, pub dias: u32, pub trades_por_dia: f64, pub pct_dias_com_trade: f64, pub soma_r: f64, pub pf: f64, pub acerto: f64, pub max_perdas_seguidas: u32 }`
    e `pub fn metricas(r: &ResumoEpoca, d: &Dados) -> Metricas` (`dias` = dias distintos das barras;
    `pf` = soma R>0 / |soma R<0|, `f64::INFINITY` sem perdas, 0 sem trades).
  - CLI: `--sem-spread` em `treinar` e `avaliar`.
  - CLI `qlearn varrer --csv <pasta> [--csv-aval <pasta>] --chave <k> --epocas <N> --ksl <lista> --ktp <lista> --limiares <lista> --tetos <lista> [--sem-spread] --saida <arq.csv> [--trabalho <pasta>]`:
    para cada (ksl, ktp): config do CSV com `k_sl`/`k_tp` trocados, `pausa_ativa = 0`, `pausa_aprender = 0`;
    treina N épocas (`Ambiente::Treino`) em `<trabalho>/<ksl>_<ktp>/` (padrão: pasta temporária, apagada no
    fim); depois, para cada (limiar, teto), avalia (`Ambiente::Avaliar`, ε 0) no CSV de aprendizado — com o
    spread conforme `--sem-spread` — e, se `--csv-aval`, no CSV de avaliação **sem e com** spread.
    Uma linha por cenário e período:
    `ksl;ktp;limiar;teto;periodo;custo;trades;dias;trades_dia;pct_dias;soma_r;pf;acerto;max_perdas`
    (`periodo` = aprendizado|avaliacao; `custo` = sem|com). Imprime progresso por combinação.
- [ ] **Step 1: Testes** — `sem_spread_entra_no_preco_de_abertura`; `dia_e_da_barra_de_decisao`;
  `metricas_pf_e_dias` (trades R [+2, −1, −1, +1] em 2 dias → pf 1.5, trades_dia 2.0, max_perdas 2);
  `limiar_baixo_respeita_teto_no_simulador` (limiar −1e9, teto 1 → no máximo 1 entrada por dia);
  `tests/cli.rs::varrer_gera_linhas` (2 ksl × 1 ktp × 2 limiares × 1 teto, com `--csv-aval` →
  2×1×2×1×(1+2) = 12 linhas + cabeçalho).
- [ ] **Step 2–4:** FAIL → implementar → PASS.
- [ ] **Step 5:** Commit `qlearn: treinador sem spread e varredura de cenarios`.

### Task 3: MQL5 — structs, inputs, dia, lote mínimo, teto no reinício

**Files:**
- Modify: `INTERNACIONAL/QLEARN - v1/BASE/qlearn.tipos.mqh` (`QlConfig` 69, `QlObs` 10, `QlTamanhosOk`)
- Modify: `INTERNACIONAL/QLEARN - v1/BASE/qlearn.inputs.mqh` (`InpLimiarEntrada` 0.0, `InpMaxTradesDia` 0,
  `InpRiscoMaxPct` 3.0 — este último só da EA, fora da `Config`; `QlPreencherConfig` e o vetor do `#config`)
- Modify: `INTERNACIONAL/QLEARN - v1/BASE/qlearn.indicadores.mqh` (`o.dia`)
- Modify: `INTERNACIONAL/QLEARN - v1/BASE/qlearn.cerebro.mqh` + `cerebro/src/ffi.rs` (`ql_definir_trades_hoje`)
- Modify: `INTERNACIONAL/QLEARN - v1/estrategia/QLEARN.mq5`, `ferramentas/QLEARN_exportar.mq5`
- Modify: `INTERNACIONAL/QLEARN - v1/configs/BTCUSD/*.set` (os inputs novos, nos padrões)

**Interfaces:**
- Consumes: Task 1 (`Agente::definir_trades_hoje`, `Obs.dia`, `Config` 69).
- Produces: `#[no_mangle] extern "C" fn ql_definir_trades_hoje(h: i32, dia: i64, n: i32) -> i32` (−1
  para handle inválido ou `n < 0`); import MQL5 `int ql_definir_trades_hoje(int, long, int);`.
  - `o.dia = MathFloor((double)iTime(_Symbol,_Period,0) / 86400.0)` (dia da barra em que se decide).
  - `OnInit` (fora da otimização): conta no histórico do dia (desde 00:00 do servidor) os deals
    `DEAL_ENTRY_IN` do magic+símbolo e chama `ql_definir_trades_hoje`.
  - Lote: se o lote pelo risco ficar abaixo do mínimo, usa o mínimo **se**
    `risco_no_minimo <= saldo * InpRiscoMaxPct / 100`; senão não abre e registra
    `QLEARN nao abre: risco no lote minimo X > teto Y`.
- [ ] **Step 1:** Rust: teste `ffi::definir_trades_hoje_handle_invalido` (−1) e tamanho `Obs` 10×8 → FAIL → implementar → PASS.
- [ ] **Step 2:** Editar MQL5; compilar os 3 `.mq5` com MetaEditor → `0 errors, 0 warnings`;
  `ferramentas/instalar.ps1`.
- [ ] **Step 3: Testador (cópia portátil), depósito US$ 300, magic 20261301, `Model=1`, 1 mês:**
  APRENDER com `InpLimiarEntrada=-1`, `InpMaxTradesDia=2` → nenhum dia com mais de 2 entradas (conferir
  contando deals por dia no relatório/log); um run com `InpRiscoMaxPct=0.1` → log com
  `risco no lote minimo` e sem trades. Mover os `.bin`/`.lock` de teste do magic 20261301 para
  `C:\tmp\qlearn_smoke_backup\freq\`.
- [ ] **Step 4:** Commit `qlearn: ea - limiar, teto diario, lote minimo com teto de risco` (com `.ex5`).

### Task 4: Varredura, finalistas e relatório

**Files:**
- Create: `INTERNACIONAL/QLEARN - v1/relatorios/frequencia.md`
- Create: `INTERNACIONAL/QLEARN - v1/relatorios/varredura_2026-12-22.csv` (saída do `varrer`, só métricas)
- Create: `INTERNACIONAL/QLEARN - v1/configs/BTCUSD/freq_<n>.ini` (runs dos finalistas)

**Interfaces:**
- Consumes: Tasks 1–3. CSVs já exportados em `%APPDATA%\MetaQuotes\Terminal\Common\Files\QLEARN\dados\`
  (aprendizado 2021–2024 e avaliação 2025–2026; o `#config` de 67 valores serve). Se faltar algum,
  exportar com o `QLEARN_exportar` como na validação anterior.

- [ ] **Step 1:** `qlearn varrer` com `--sem-spread`, `--epocas 50`, `--ksl 0.8,1.0,1.5`,
  `--ktp 1.0,1.5,2.0,3.0`, `--limiares -0.5,-0.4,-0.3,-0.2,-0.1,0,0.1,0.2,0.3`, `--tetos 0,1,2,3`,
  `--csv` aprendizado, `--csv-aval` avaliação. Guardar a saída em `relatorios/varredura_2026-12-22.csv`.
- [ ] **Step 2:** Para cada faixa (0,3–0,5 / 0,5–1 / 1–2 / 2–3 trades/dia), escolher **pelo período de
  aprendizado sem custo** o cenário de maior PF com pelo menos 100 trades; registrar os números dele no
  aprendizado e na avaliação (sem e com custo).
- [ ] **Step 3:** Finalistas: os 2–3 melhores das faixas (preferindo PF de avaliação sem custo ≥ 1,2).
  Para cada um, `qlearn treinar --sem-spread` com o ksl/ktp dele numa chave com magic próprio
  (20261301..03) em `Common\Files\QLEARN`, e Testador AVALIAR 2025-01-01..2026-12-18, `Model=4`,
  **US$ 300**, `InpLimiarEntrada`/`InpMaxTradesDia`/`InpKSl`/`InpKTp` do cenário, `InpRiscoMaxPct=3`,
  pausa ligada. Registrar lucro, PF, DD %, trades, trades por dia, acerto, quantas entradas foram
  recusadas por risco no lote mínimo.
- [ ] **Step 4:** `relatorios/frequencia.md`: tabela por faixa (aprendizado sem custo → avaliação sem
  custo → avaliação com custo → Testador US$ 300), explicação de cada coluna em uma linha, conclusão
  honesta (qual faixa vale a pena **sem custo**, quanto o spread tira, o que a etapa 2 precisa resolver).
  Não recomendar conta real.
- [ ] **Step 5:** Commit `qlearn: varredura de frequencia e relatorio` (sem `.bin`/`.qpack`/CSV de dados;
  o CSV da varredura é só métricas e vai).
