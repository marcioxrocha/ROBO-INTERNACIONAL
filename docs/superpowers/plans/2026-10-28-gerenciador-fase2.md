# Gerenciador de robôs — Fase 2 (pacote + decisão automática) — Plano de implementação

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans. Steps use checkbox (`- [ ]`) syntax.

**Goal:** O LAB gera um pacote de estatística (cada robô × tipo de dia, a partir da demo, do WIN@R tick real e do WIN$ 5 anos), exporta/importa num arquivo único, e o gerenciador passa a decidir sozinho quais robôs ligar pelo tipo de dia, respeitando máximo de robôs e a regra dos 55%.

**Architecture:** Funções puras novas no pacote `gerente/` (`classes`, `estatistica`, `pacote`, `decisao`), um orquestrador de geração no LAB (`gerar_pacote`) que reaproveita o MCP do MT5 e o executor de backtest existente, e a integração no `Gerente` (modo por robô AUTO/LIGADO/DESLIGADO). Tudo com cache permanente: sempre vale a última informação disponível (spec 9.1).

**Tech Stack:** Python 3.13 stdlib + openpyxl (já instalado), pytest; MCP nativo do MT5.

**Spec:** `docs/superpowers/specs/2026-10-28-gerenciador-robos-design.md` (seções 6, 7, 9, 9.1, 9.2, 12). Fase 1 pronta (commits 3e3d1c6, f734515).

## Global Constraints

- Classes de dia (spec 6), limiares em `config.toml`: CHOQUE_D1 (ontem WIN ≤ −2% e WDO ≥ +1%, ou |ret WIN| ≥ 3%, ou range ≥ 4%), CHOQUE_D2, EVENTO (ids do calendário em config: 840050014 Fed, 840030016 Payroll, 840030035 CPI EUA, 76020002 Selic), CALMO/NORMAL/VOLATIL (range ontem / mediana 20 dias anteriores < 0,8 / > 1,3), GAP_BAIXA/GAP_ALTA/SEM_GAP (abertura vs fechamento anterior, ±1%), ex-post QUEDA_CONTINUA (fechou ≤ −2%), ALTA_CONTINUA (≥ +2%), LATERAL (resto); GERAL = todos os dias.
- Líquido = R$0,51 por contrato por lado. Fontes e pesos: demo 3, WIN@R 2, WIN$ 1; WIN$ só entra numa classe quando demo+WIN@R < 10 dias nela; célula com < 10 dias somando tudo = "amostra fraca" (peso × 0,5).
- Sem IA na fase 2: classes ex-post não entram no score (as probabilidades virão na fase 3).
- Score do robô = média ponderada das médias líquidas/dia das classes ativas com estatística (peso 1, × 0,5 se fraca); sem nenhuma classe ativa com estatística → GERAL. Liga quem tem score > 0, do maior para o menor, enquanto couber em `max_robos` e na regra dos 55%.
- Modo por robô (decisão minha, ver spec 12): AUTO (padrão, a regra decide), LIGADO (forçado: entra primeiro na fila, ainda sujeito a máximo e 55%), DESLIGADO (forçado). Corte por risco no pregão não muda o modo salvo.
- Perda máxima do dia (regra B) vem do pacote (`perda_max_dia`, spec 9.2); sem pacote, `risco_robos.json`; sem nenhum, cadastro.
- Pacote: `pacote_AAAAMMDD_HHMM.zip` com `manifest.json` (formato 1, gerado_em, períodos, fontes) e `estatisticas.json` (por magic: versão, set_sha256, ex5_bytes, perda_max_dia, classes). Idade nunca bloqueia; versão/set divergente = aviso amarelo.
- Decide automaticamente: na virada do dia, 08:40, 09:05 e no botão Atualizar.
- Commits: o usuário autorizou ("faça o commit"); um commit ao fim de cada tarefa verde. Push só quando pedir.

## Review Focus

1. Sem pacote nenhum → robôs AUTO ficam desligados, LIGADO forçado funciona; tela diz "sem pacote". (Task 6)
2. Dia sem D1 de hoje antes das 09:00 → GAP desconhecido, não pesa; classes de ontem usam a última barra fechada. (Task 1)
3. Pacote de robô com set diferente do rodando → usa a estatística com aviso, não desliga. (Task 5)
4. Robô com score ≤ 0 em todas as classes ativas → não liga no AUTO, mas LIGADO forçado liga. (Task 4)
5. Importar arquivo corrompido/zip de outra coisa → erro claro, pacote atual intacto. (Task 3)

---

### Task 1: `classes.py` — classificação de dias (puro)
- `@dataclass Barra(data: date, abertura, maxima, minima, fechamento)`
- `classes_do_dia(win: list[Barra], wdo: list[Barra], dia: date, eventos: set[date], cfg_classes) -> set[str]` — ex-ante usa só barras < dia; GAP só se houver barra de `dia`.
- `rotulo_ex_post(win, dia) -> str` (QUEDA_CONTINUA/ALTA_CONTINUA/LATERAL).
- Testes: choque_d1 por queda+dólar, choque por range, choque_d2, calmo/volátil pela mediana, gap baixa/alta/sem gap, sem barra de hoje → sem classe GAP, evento, ex-post.

### Task 2: `estatistica.py` — estatística por robô × classe (puro)
- `estatisticas(pl_por_fonte: dict[str, dict[date, float]], classes_por_dia: dict[date, set[str]]) -> dict[str, dict]` — por classe: n, media, pct_neg, pior, fontes usadas, fraca.
- Testes: pesos 3/2/1, WIN$ só com <10 dias de demo+WIN@R, amostra fraca, GERAL.

### Task 3: `pacote.py` — montar, exportar, importar, validar
- `montar(robos_stats, manifest) -> dict`; `exportar(pacote, pasta) -> Path` (zip); `importar(caminho, pasta_dados) -> dict` (valida formato, grava `pacote_atual.json`, mantém o anterior se inválido); `carregar(pasta_dados) -> dict | None`.
- Testes: ida e volta, zip inválido não apaga o atual, formato errado.

### Task 4: `decisao.py` — escolher robôs (puro)
- `score(stats_robo, classes_ativas) -> tuple[float | None, str]`; `decidir(robos, modos, scores, riscos, pl_dia, cfg) -> dict[magic, (bool, motivo)]`.
- Testes: ordem por score, máximo, 55%, forçados, score ≤ 0, sem estatística.

### Task 5: `gerar_pacote.py` — orquestração no LAB
- Histórico D1 WIN$/WDO$ e eventos pelo MCP (cache em pasta_dados); backtests WIN$ m1 ohlc 5 anos dos 6 robôs GERENCIAVEIS (stop 0) pelo executor existente; WIN@R tick real dos relatórios mais recentes; demo pelo MCP; P/L diário por fonte → `estatisticas` + `perda_max_dia` → `pacote`. Progresso em `pasta_dados/progresso_pacote.json`. Versão do robô: sha256 do set + tamanho do ex5.
- Teste: montagem com dados sintéticos (sem MT5). Execução real no fim (Task 7).

### Task 6: integração no `Gerente` + servidor + painel
- Modos persistidos (`estado_gerente.json`: `modo` por magic; migração: desejado True → LIGADO). Classes de hoje a partir do `d1.json`/MCP + calendário (cache). Decisão automática nos horários. API: `POST /api/robo/<m>/modo/<auto|ligado|desligado>`, `POST /api/pacote/gerar` (LAB), `GET /api/pacote/exportar`, `POST /api/pacote/importar` (corpo = zip). Painel: bloco Pacote ativo, quadro do dia (classes), coluna score/motivo e seletor de modo.
- Testes de núcleo e servidor para cada caminho.

### Task 7: verificação real
- Gerar o pacote no LAB, exportar, importar numa config PROD de teste (pasta separada), conferir decisão do dia e tela. Commit.
