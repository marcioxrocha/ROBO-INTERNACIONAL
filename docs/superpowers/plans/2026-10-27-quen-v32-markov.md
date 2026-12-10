# QUEN v32 Markov: plano de implementação

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Objetivo:** criar o QUEN v32, um clone do QUEN v23 que define o lote do dia (0, 1 ou 2) pelo estado de volatilidade de ontem, com teto de contratos parametrizável.

**Arquitetura:** a lógica de Markov fica num include próprio (`markov.mqh`). Ele tem funções puras (razão, classificação, lote), testadas por um script MQL5, e um gancho de estado diário chamado no `OnTick` do QUEN. Um modo de auditoria grava o estado de cada dia em CSV para conferir a paridade com o oráculo Python.

**Stack:** MQL5 (MetaEditor 64, CLI `/compile`), MT5 MCP (`c:\tmp\mt5mcp\mcp_call.ps1`, `run_generic.ps1`), Python 3.13 + openpyxl.

**Spec:** `docs/superpowers/specs/2026-10-27-quen-v32-markov-design.md`

## Restrições globais

- Pasta: `DEV\QUEN - v32\{configs\1\config.set, estrategia\QUEN.mq5, estrategia\markov.mqh}`. Nada em `VERIFICADOS\QUEN - v23` é alterado.
- Magic **16032**. `#property version "32.2026.10.27"`.
- Defaults: `InpMarkovAtivo=true`, `InpMultCalmo=0`, `InpMultNormal=1`, `InpMultVolatil=1`, `InpMarkovMaxContratos=2`, `InpLimiarCalmo=0.8`, `InpLimiarVolatil=1.3`, `InpJanelaDias=20`, `InpSimboloEstado="WIN$"`.
- Razão = `range(D-1) / mediana(range(D-21..D-2))`, com `range(d) = (high-low)/close(d-1)`. `< 0,8` CALMO, `> 1,3` VOLÁTIL, o resto NORMAL.
- Os limiares não são otimizados. O OnTester da casa não muda.
- Backtest longo = WIN$ "m1 ohlc". Tick real = só WIN@R, 18/06–26/10/2026. Conferir o campo `symbol` no JSON.
- Capital: R$2.600. Custo: R$0,51 por contrato por lado, descontado na análise.
- **Commits:** só com autorização do usuário. A branch atual (`bravo-v1`) tem mudanças alheias.
- Cache de binário: o caminho novo `DEV\QUEN - v32` só funciona no tester depois de reiniciar o terminal (pedir ao usuário). Provar com um log que só existe no binário novo (`[MARKOV]`).

## Pontos de atenção da revisão

1. **Falta de barras D1** (início do histórico, símbolo novo): o estado deve ser NORMAL, com log `sem dados`, sem travar. Teste em `TesteMarkov`: um array curto dá `MK_SEM_DADOS` e lote = qtd×MultNormal.
2. **`InpSimboloEstado` inexistente na corretora**: deve cair para o símbolo do gráfico e avisar no log. Teste no Task 3, passo 4: rodar com `InpSimboloEstado="XXX"` e procurar `fallback` no journal.
3. **Dia "fora" (lote 0)**: nenhuma ordem nova, mas o fechamento das 17h, o trailing e o BreakMaxLoss continuam. Teste no Task 4: nenhum deal de entrada em dia CALMO-ontem no relatório.
4. **Reinício do EA no meio do pregão**: o estado é recalculado com as mesmas barras fechadas e dá o mesmo lote. É coberto pela função ser pura sobre D1 fechado (sem estado persistido). Teste em `TesteMarkov`: chamar duas vezes com o mesmo array dá o mesmo resultado.
5. **Teto inválido ou lote acima do teto**: `InpMarkovMaxContratos < 1` faz o OnInit falhar com mensagem. Lote acima do teto é cortado. Teste em `TesteMarkov`: qtd=1, mult=3, teto=2 dá 2.

---

### Task 1: Clonar o v23 como v32 e provar que o clone é idêntico

**Arquivos:**
- Criar: `DEV/QUEN - v32/estrategia/QUEN.mq5` (cópia de `VERIFICADOS/QUEN - v23/estrategia/QUEN.mq5`)
- Criar: `DEV/QUEN - v32/configs/1/config.set` (cópia do set do v23 com `magic_number=16032`)
- Criar: `Profiles/Tester/robos_wf/Q32_OFF.set` (cópia do config.set; o tester exige sets sob Profiles\Tester)

**Interfaces:**
- Produz: o caminho do ex5 `...\Experts\ROBOS\DEV\QUEN - v32\estrategia\QUEN.ex5`, usado nos Tasks 3–4.

- [ ] **Passo 1:** copiar o fonte e o set. Trocar só `#property version` para `"32.2026.10.27"` e o default de `magic_number` para `16032`. Conferir que `DEV\BASE` e `DEV\INCLUDES` são idênticas às do VERIFICADOS (`diff -rq VERIFICADOS/BASE DEV/BASE` sem saída).
- [ ] **Passo 2:** compilar com `metaeditor64.exe /compile:"<QUEN.mq5>" /log:"<log>"`, antes conferindo que o MetaEditor GUI está fechado (`tasklist | grep -i metaeditor`). Esperado: `0 errors`.
- [ ] **Passo 3:** pedir ao usuário para reiniciar o terminal (caminho novo).
- [ ] **Passo 4:** rodar `run_generic.ps1` com `Q32_CLONE|<ex5 v32>|Q32_OFF.set|2021-10-11|2026-10-26` e `Q23_REF|<ex5 v23 VERIFICADOS>|<set v23>|2021-10-11|2026-10-26` em WIN$ "m1 ohlc", R$2.600.
  Esperado: mesmo número de trades e mesmo lucro final (+-R$0). Se divergir, parar e investigar a BASE ou o cache.

### Task 2: `markov.mqh` com funções puras e script de teste

**Arquivos:**
- Criar: `DEV/QUEN - v32/estrategia/markov.mqh`
- Criar: `Scripts/ROBOS_testes/TesteMarkov.mq5` (inclui `../../Experts/ROBOS/DEV/QUEN - v32/estrategia/markov.mqh`)

**Interfaces (produz):**
```mql5
enum ENUM_MARKOV_ESTADO { MK_SEM_DADOS = -1, MK_CALMO = 0, MK_NORMAL = 1, MK_VOLATIL = 2 };
// d1 em ordem cronologica (antigo -> recente), ultimo elemento = ONTEM (fechado).
// Precisa de janela+2 barras (janela p/ mediana + ontem + o dia anterior ao mais antigo p/ o close de referencia).
double MarkovRazao(const MqlRates &d1[], int janela);            // <0 => dados insuficientes/invalidos
ENUM_MARKOV_ESTADO MarkovClassifica(double razao, double limCalmo, double limVolatil);
int MarkovLote(int qtd, ENUM_MARKOV_ESTADO e, int multCalmo, int multNormal, int multVolatil, int teto); // SEM_DADOS usa multNormal; resultado em [0, teto]
string MarkovNome(ENUM_MARKOV_ESTADO e);                          // "CALMO","NORMAL","VOLATIL","SEM_DADOS"
```

- [ ] **Passo 1: escrever o teste.** `TesteMarkov.mq5` (OnStart) monta arrays sintéticos e verifica com um `Checa(bool ok, string nome)` que imprime `PASS`/`FAIL` e conta falhas. Ao final imprime `TESTE_MARKOV falhas=N`. Casos:
  - 22 barras com range constante 1% e ontem 0,5% → razão 0,5 → `MK_CALMO`.
  - Ontem 2% → razão 2,0 → `MK_VOLATIL`. Ontem 1% → 1,0 → `MK_NORMAL`.
  - Fronteiras: razão exatamente 0,8 → NORMAL. Exatamente 1,3 → NORMAL.
  - Array com 10 barras e janela 20 → `MarkovRazao < 0` → `MarkovClassifica(-1, ...)` = `MK_SEM_DADOS`.
  - Barra com `close<=0` ou `high<low` na janela → ignorada. Se sobrarem menos de `janela/2` barras válidas → razão < 0.
  - `MarkovLote(1, MK_CALMO, 0,1,1, 2) == 0`; `(1, MK_VOLATIL, 0,1,2, 2) == 2`; `(1, MK_VOLATIL, 0,1,3, 2) == 2`; `(1, MK_SEM_DADOS, 0,1,2, 2) == 1`.
  - Determinismo: duas chamadas de `MarkovRazao` com o mesmo array dão o mesmo valor.
  - Paridade numérica com o Python: usar as 22 barras D1 reais do WIN$ terminando em 2026-10-23 (cole OHLC do `get_chart_history`) e conferir a razão contra `markov_lote.py` com tolerância de 1e-9.
- [ ] **Passo 2:** compilar o script e rodar via MCP `chart_add_script` num gráfico WIN$. Ler com `get_expert_journal` (filter `TESTE_MARKOV`). Esperado: FAIL ou erro de compilação, porque as funções ainda não existem.
- [ ] **Passo 3:** implementar as quatro funções em `markov.mqh`. A mediana pode ser por cópia + `ArraySort`.
- [ ] **Passo 4:** recompilar e rodar. Esperado: `TESTE_MARKOV falhas=0`.

### Task 3: Ligar o Markov no QUEN v32 (lote do dia + auditoria CSV)

**Arquivos:**
- Modificar: `DEV/QUEN - v32/estrategia/QUEN.mq5`: include, grupo de inputs, OnInit (~linha 189 e 285), OnTick (logo depois do bloco `termino`, ~linha 380)
- Modificar: `DEV/QUEN - v32/configs/1/config.set` e `robos_wf/Q32_OFF.set`, `Q32_011.set`, `Q32_012.set`

**Interfaces:**
- Consome: Task 2 (`MarkovRazao`, `MarkovClassifica`, `MarkovLote`, `MarkovNome`).
- Produz: CSV `Common\Files\quen32\markov_<InpMarkovTag>.csv`, com linhas `data;razao;estado;lote` (data `YYYY-MM-DD`, razão com 6 casas). Consumido pelo Task 4.

- [ ] **Passo 1:** inputs no grupo `"Markov"`, com os defaults das Restrições globais, mais `InpMarkovCsv=false` e `InpMarkovTag="q32"`. No OnInit: `InpMarkovMaxContratos < 1` → `Print` com motivo e `INIT_FAILED`. `SymbolSelect(InpSimboloEstado,true)` falhando → usar `m_bot.m_nomeAtivo` e logar `[16032] - [MARKOV] simbolo X indisponivel - fallback <ativo>`.
- [ ] **Passo 2:** função `int MarkovLoteDoDia(datetime agora)` no QUEN.mq5. Uma vez por data (guarda `g_mkDia`), faz `CopyRates(simbolo, PERIOD_D1, 1, InpJanelaDias+2, d1)` em ordem cronológica, calcula estado e lote, e loga `[16032] - [MARKOV] ontem=CALMO (0.72) -> lote 0 (fora hoje)`. Com `InpMarkovCsv`, grava a linha do CSV (`FILE_COMMON`). Com `InpMarkovAtivo=false`, devolve `qtd` sem logar estado.
- [ ] **Passo 3:** no OnTick, logo depois do `if(time > retornaData(termino)) {...}`:
  - `int lote = MarkovLoteDoDia(time); if(lote == 0) return;`
  - Se `lote != m_bot.m_qtd_contratos`, chamar `m_bot.configuraContratos(lote)`.

  O trailing e o BreakMaxLoss ficam antes desse ponto, então continuam ativos.
- [ ] **Passo 4:** compilar (0 erros). Rodar um smoke de 1 mês (2024-03) com `Q32_011.set` e `InpMarkovCsv=true`, depois um com `InpSimboloEstado=XXX`. Esperado no `get_tester_journal`:
  - linhas `[MARKOV] ontem=` (prova o binário novo);
  - no segundo run, `fallback`.
- [ ] **Passo 5: teste de paridade.** Script `ferramentas/paridade_markov.py` (em `DEV/QUEN - v32/ferramentas/`) lê o CSV e recalcula, com a mesma regra do `markov_lote.py` sobre o D1 do WIN$ via MCP, o estado de cada data. Esperado: 100% das datas com o mesmo estado e |razão| igual até 1e-6. Imprime `PARIDADE ok N/N`.

### Task 4: Validação e veredito

**Arquivos:**
- Criar: `DEV/QUEN - v32/ferramentas/veredito_q32.py`
- Saída: `robos_wf/reports/q32/` (xlsx e json do tester + `veredito.txt`)

**Interfaces:**
- Consome: ex5 do Task 3, CSV do Task 3, os sets `Q32_OFF/Q32_011/Q32_012`.

- [ ] **Passo 1: regressão.** `Q32_OFF` (`InpMarkovAtivo=false`), WIN$ OHLC 2021-10-11..2026-10-26, contra o `Q23_REF` do Task 1. Esperado: trades e lucro idênticos.
- [ ] **Passo 2: runs.** `Q32_011` e `Q32_012`, WIN$ OHLC no mesmo período, com `InpMarkovCsv=true`. Depois `Q23_RT` e `Q32_011_RT` no WIN@R "real ticks", 2026-06-18..2026-10-26 (conferir `"symbol": "WIN@R"`).
- [ ] **Passo 3:** `veredito_q32.py` lê os xlsx (seção com coluna `Direção`, só deals de saída, custo 2×0,51×volume) e imprime, por run e por período (treino < 2024-01-01, teste >= 2024-01-01, RT): lucro líquido, fator de lucro, drawdown em reais (pico-vale do equity líquido por trade) e trades. Também verifica: nenhum deal `in` nas datas com `lote=0` do CSV (atenção 3). Escreve `APROVADO` só se o `Q32_011` tiver, em treino **e** teste, DD ≤ DD do v23 e PF > PF do v23. O RT é reportado à parte. Se piorar DD ou PF no RT, marcar `ALERTA RT`.
- [ ] **Passo 4:** rodar o veredito. Esperado: tabela + `APROVADO`/`REPROVADO`. A referência offline era PF 1,42→1,55 e DD 937→618 no teste. Desvio grande → investigar antes de concluir.
- [ ] **Passo 5:** atualizar a memória (`robos-dia-de-fed-e-pos-choque.md` ou uma nota nova `quen-v32-markov.md`) com o veredito, e o índice `MEMORY.md`.

### Task 5: Entrega (só se APROVADO)

**Arquivos:**
- Criar: `VERIFICADOS/QUEN - v32/` (estrategia + configs + `relatorios/{dados_reais,2021-2026}`)

- [ ] **Passo 1:** copiar o v32 aprovado para VERIFICADOS (sem mover o DEV). Gerar `ANALISE_QUEN32.pdf` com o pipeline existente (`montar_verificado.py`, `graficos_robo.py`, prints do `shot_mt5.ps1`): dados reais (WIN@R RT) e 2021-2026 (WIN$ OHLC), lado a lado com o v23.
- [ ] **Passo 2:** abrir o PDF e conferir que traz as duas bases, os prints do MT5 e os gráficos. Esperado: PDF legível com a tabela v23 × v32 (lucro, PF, DD por período).
- [ ] **Passo 3:** entregar ao usuário o resumo e o caminho do PDF, e perguntar se faz commit.
