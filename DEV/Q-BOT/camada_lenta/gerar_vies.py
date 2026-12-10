"""
Camada lenta do Q-BOT: roda a mesa multiagente do TradingAgents (Tauric Research)
uma vez por dia e grava o viés diário para o motor jev-trader.

    analistas (mercado, notícias, social)
        -> debate touro x urso -> gestor de pesquisa
        -> trader -> time de risco -> gestor de portfólio
        -> nota: Buy / Overweight / Hold / Underweight / Sell

A nota vira "alta", "baixa" ou "neutro" em jev-trader/dados/vies.json, junto
com o resumo e as teses touro/urso, que entram no `state` da Jev e no filtro
"alinhado" do decisor.

Uso:
    python gerar_vies.py              # roda de verdade (usa a API do OpenRouter)
    python gerar_vies.py --teste      # não chama LLM: grava um viés de exemplo
    python gerar_vies.py --data 2026-09-25
"""
from __future__ import annotations

import argparse
import datetime as dt
import json
import os
import sys
import tomllib
from pathlib import Path

AQUI = Path(__file__).resolve().parent

MAPA_NOTA = {
    "BUY": ("alta", "forte"),
    "OVERWEIGHT": ("alta", "moderado"),
    "HOLD": ("neutro", ""),
    "UNDERWEIGHT": ("baixa", "moderado"),
    "SELL": ("baixa", "forte"),
}


def carregar_config() -> dict:
    with open(AQUI / "config_vies.toml", "rb") as f:
        return tomllib.load(f)


def nota_para_vies(nota: str) -> tuple[str, str]:
    """Converte a nota do TradingAgents em (vies, forca). REVIEW/desconhecida = neutro."""
    n = (nota or "").strip().upper()
    for chave, v in MAPA_NOTA.items():
        if n.startswith(chave):
            return v
    return ("neutro", "")


def cortar(txt: str, n: int) -> str:
    txt = " ".join((txt or "").split())
    if len(txt) <= n:
        return txt
    # mantém o final, onde fica a conclusão de cada lado do debate
    return "…" + txt[-(n - 1):]


def caminho_calendario(cfg: dict) -> Path:
    c = (cfg.get("calendario_json") or "").strip()
    if c:
        return Path(c)
    return Path(os.environ.get("APPDATA", ".")) / "MetaQuotes" / "Terminal" / "Common" / "Files" / "jevbridge" / "calendario.json"


def agenda_do_dia(cfg: dict, data: str) -> str:
    """Eventos de importância >= 2 do dia, lidos do calendario.json exportado pelo EA."""
    p = caminho_calendario(cfg)
    try:
        eventos = json.loads(p.read_text(encoding="utf-8", errors="replace"))
    except (OSError, ValueError):
        return ""
    itens = []
    for e in sorted(eventos, key=lambda x: x.get("t", 0)):
        # horário do servidor tratado como horário de parede (igual aos candles)
        quando = dt.datetime.fromtimestamp(int(e.get("t", 0)), dt.timezone.utc).replace(tzinfo=None)
        if quando.date().isoformat() != data or int(e.get("importancia", 0)) < 2:
            continue
        s = f"{quando:%H:%M} {e.get('pais', '')} {e.get('evento', '')} (imp. {e.get('importancia')})"
        if e.get("previsto") is not None:
            s += f" previsto {e['previsto']}"
        if e.get("anterior") is not None:
            s += f" anterior {e['anterior']}"
        itens.append(s)
    return "; ".join(itens)


def contrato_do_dia(cfg: dict, data: str) -> str:
    if cfg["ticker"].upper().startswith("WIN"):
        import fonte_win
        fonte_win.configurar(cfg)
        return fonte_win.contrato_win(data)[0]
    return cfg["ticker"]


def montar_vies(state: dict, nota: str, data: str, cfg: dict) -> dict:
    vies, forca = nota_para_vies(nota)
    deb = state.get("investment_debate_state") or {}
    n = int(cfg.get("max_chars_tese", 1500))
    resumo_fonte = state.get("final_trade_decision") or deb.get("judge_decision") or ""
    return {
        "data": data,
        "vies": vies,
        "forca": forca,
        "nota_tradingagents": nota,
        "ticker": contrato_do_dia(cfg, data),
        "resumo": cortar(resumo_fonte, 600),
        "tese_touro": cortar(deb.get("bull_history", ""), n),
        "tese_urso": cortar(deb.get("bear_history", ""), n),
        "agenda_dia": agenda_do_dia(cfg, data),
        "modelos": {"deep": cfg["modelo_deep"], "quick": cfg["modelo_quick"]},
        "gerado_em": dt.datetime.now().isoformat(timespec="seconds"),
    }


def gravar_atomico(caminho: Path, conteudo: str) -> None:
    caminho.parent.mkdir(parents=True, exist_ok=True)
    tmp = caminho.with_suffix(caminho.suffix + ".tmp")
    tmp.write_text(conteudo, encoding="utf-8")
    os.replace(tmp, caminho)


def salvar_relatorio(state: dict, nota: str, data: str, cfg: dict) -> Path:
    pasta = AQUI / cfg.get("pasta_relatorios", "relatorios")
    pasta.mkdir(parents=True, exist_ok=True)
    deb = state.get("investment_debate_state") or {}
    risco = state.get("risk_debate_state") or {}
    partes = [
        f"# Viés diário {data} — {cfg['ticker']}\n\n**Nota final:** {nota}\n",
        "## Relatório de mercado (técnico)\n" + (state.get("market_report") or "—"),
        "## Notícias\n" + (state.get("news_report") or "—"),
        "## Sentimento\n" + (state.get("sentiment_report") or "—"),
        "## Tese touro\n" + (deb.get("bull_history") or "—"),
        "## Tese urso\n" + (deb.get("bear_history") or "—"),
        "## Decisão do gestor de pesquisa\n" + (deb.get("judge_decision") or "—"),
        "## Plano do trader\n" + (state.get("trader_investment_plan") or "—"),
        "## Decisão do time de risco / gestor de portfólio\n" + (risco.get("judge_decision") or state.get("final_trade_decision") or "—"),
    ]
    p = pasta / f"vies_{data}.md"
    p.write_text("\n\n".join(partes), encoding="utf-8")
    return p


CHAVES_ESTADO = ("market_report", "news_report", "sentiment_report", "investment_debate_state",
                 "trader_investment_plan", "risk_debate_state", "final_trade_decision")


def caminho_cache(cfg: dict, data: str) -> Path:
    base = AQUI / "tradingagents_dados" / "cache_vies"
    nome = f"{cfg['ticker']}_{data}_{cfg['modelo_deep']}_{cfg['modelo_quick']}".replace("/", "-").replace(":", "-")
    return base / f"{nome}.json"


def ler_cache(cfg: dict, data: str):
    p = caminho_cache(cfg, data)
    if p.exists():
        d = json.loads(p.read_text(encoding="utf-8"))
        return d["state"], d["nota"]
    return None


def gravar_cache(cfg: dict, data: str, state: dict, nota: str) -> None:
    p = caminho_cache(cfg, data)
    p.parent.mkdir(parents=True, exist_ok=True)
    enxuto = {k: state.get(k) for k in CHAVES_ESTADO}
    for k in ("investment_debate_state", "risk_debate_state"):
        if isinstance(enxuto.get(k), dict):
            enxuto[k] = {kk: vv for kk, vv in enxuto[k].items() if isinstance(vv, (str, int, float))}
    p.write_text(json.dumps({"state": enxuto, "nota": nota}, ensure_ascii=False), encoding="utf-8")


def silenciar_avisos() -> None:
    """Esconde avisos que não são erro (FRED sem chave, fallback de structured output etc.)."""
    import logging
    import warnings
    warnings.filterwarnings("ignore")
    logging.basicConfig(level=logging.ERROR)
    logging.getLogger().setLevel(logging.ERROR)
    for nome in list(logging.root.manager.loggerDict):
        logging.getLogger(nome).setLevel(logging.ERROR)


def _worker(args):
    """Processa um bloco de datas em ordem cronológica (cada processo com sua memória)."""
    import time
    silenciar_avisos()
    cfg, datas, k = args
    feitos = 0
    for j, d in enumerate(datas, 1):
        if ler_cache(cfg, d):
            continue
        t0 = time.time()
        print(f"  [processo {k}] {d}: analisando ({j}/{len(datas)} do bloco)…", flush=True)
        try:
            state, nota = rodar_tradingagents(cfg, d, sufixo_memoria=f"_{k}")
            gravar_cache(cfg, d, state, nota)
            feitos += 1
            print(f"  [processo {k}] {d}: OK -> {nota} ({(time.time() - t0) / 60:.1f} min)", flush=True)
        except Exception as e:  # um dia com erro não derruba o lote
            print(f"  [processo {k}] ERRO em {d}: {type(e).__name__}: {e}", flush=True)
    return feitos


def rodar_tradingagents(cfg: dict, data: str, sufixo_memoria: str = "") -> tuple[dict, str]:
    if not os.environ.get("OPENROUTER_API_KEY") and cfg.get("provedor") == "openrouter":
        sys.exit("Defina OPENROUTER_API_KEY (setx OPENROUTER_API_KEY sua_chave e abra um terminal novo).")
    from tradingagents.default_config import DEFAULT_CONFIG
    from tradingagents.graph.trading_graph import TradingAgentsGraph
    silenciar_avisos()  # de novo: os loggers do TradingAgents só existem depois do import

    config = DEFAULT_CONFIG.copy()
    config["data_vendors"] = dict(DEFAULT_CONFIG["data_vendors"])
    config["llm_provider"] = cfg.get("provedor", "openrouter")
    config["deep_think_llm"] = cfg["modelo_deep"]
    config["quick_think_llm"] = cfg["modelo_quick"]
    config["max_debate_rounds"] = int(cfg.get("rodadas_debate", 1))
    config["max_risk_discuss_rounds"] = int(cfg.get("rodadas_risco", 1))
    config["output_language"] = cfg.get("idioma", "Portuguese")
    config["temperature"] = 0.0
    # guarda memória, cache e logs do TradingAgents dentro desta pasta
    base = AQUI / "tradingagents_dados"
    config["results_dir"] = str(base / "logs")
    config["data_cache_dir"] = str(base / "cache")
    config["memory_log_path"] = str(base / "memoria" / f"trading_memory{sufixo_memoria}.md")

    simbolo = cfg["ticker"]
    if simbolo.upper().startswith("WIN"):
        # WIN: contrato vigente na data + dados do MT5 no lugar do Yahoo
        import fonte_win
        fonte_win.instalar(cfg, data)
        simbolo, venc = fonte_win.contrato_win(data)
        config["data_vendors"]["core_stock_apis"] = "mt5_win"
        config["data_vendors"]["technical_indicators"] = "mt5_win"
        # só a busca de notícias do ativo muda; notícias globais e insider seguem no Yahoo
        config["tool_vendors"] = dict(config.get("tool_vendors") or {}, get_news="win_noticias")
        config["benchmark_ticker"] = "^BVSP"
        contexto = fonte_win.contexto_instrumento(simbolo, venc, data)
        TradingAgentsGraph.resolve_instrument_context = lambda self, *a, **k: contexto

    ta = TradingAgentsGraph(selected_analysts=tuple(cfg.get("analistas", ["market", "news"])), config=config)
    state, nota = ta.propagate(simbolo, data)
    return state, str(nota)


def estado_de_teste() -> tuple[dict, str]:
    return (
        {
            "market_report": "Teste: preço acima da média de 20 dias.",
            "news_report": "Teste: agenda sem eventos relevantes.",
            "sentiment_report": "Teste: sentimento neutro.",
            "investment_debate_state": {
                "bull_history": "Touro (teste): tendência de alta de curto prazo e fluxo estrangeiro positivo.",
                "bear_history": "Urso (teste): juros futuros subindo podem pressionar o índice.",
                "judge_decision": "Teste: leve vantagem compradora.",
            },
            "trader_investment_plan": "Teste.",
            "risk_debate_state": {"judge_decision": "Teste: Overweight."},
            "final_trade_decision": "Teste: manter viés comprador moderado. Rating: Overweight",
        },
        "Overweight",
    )


def main() -> None:
    ap = argparse.ArgumentParser(description="Gera o viés diário do WIN com o TradingAgents")
    ap.add_argument("--data", default=dt.date.today().isoformat(), help="AAAA-MM-DD (padrão: hoje)")
    ap.add_argument("--teste", action="store_true", help="não chama LLM; grava um viés de exemplo")
    ap.add_argument("--forcar", action="store_true", help="ignora o cache e roda os agentes de novo (gasta API)")
    ap.add_argument("--de", help="modo histórico: primeira data AAAA-MM-DD (dias úteis)")
    ap.add_argument("--ate", help="modo histórico: última data AAAA-MM-DD")
    ap.add_argument("--sim", action="store_true", help="modo histórico: não pede confirmação de custo")
    ap.add_argument("--paralelo", type=int, default=1, help="modo histórico: quantos dias rodar ao mesmo tempo")
    a = ap.parse_args()

    cfg = carregar_config()
    silenciar_avisos()
    if a.de:
        return historico(cfg, a)
    print(f"TradingAgents · {contrato_do_dia(cfg, a.data)} · {a.data} · deep={cfg['modelo_deep']} quick={cfg['modelo_quick']}")
    if a.teste:
        state, nota = estado_de_teste()
    else:
        cache = None if a.forcar else ler_cache(cfg, a.data)
        if cache:
            state, nota = cache
            print(f"Usando cache de {a.data} (custo zero). Use --forcar para rodar de novo.")
        else:
            print("Rodando a mesa de agentes (pode levar alguns minutos)…")
            state, nota = rodar_tradingagents(cfg, a.data)
            gravar_cache(cfg, a.data, state, nota)

    vies = montar_vies(state, nota, a.data, cfg)
    destino = (AQUI / cfg.get("saida_vies", "../jev-trader/dados/vies.json")).resolve()
    gravar_atomico(destino, json.dumps(vies, ensure_ascii=False, indent=2))
    rel = salvar_relatorio(state, nota, a.data, cfg)
    print(f"Nota: {nota} -> viés {vies['vies']} {vies['forca']}".rstrip())
    print(f"Agenda do dia (MT5): {vies['agenda_dia'] or 'calendario.json não encontrado ou sem eventos'}")
    print(f"Gravado: {destino}")
    print(f"Relatório completo: {rel}")


def historico(cfg: dict, a) -> None:
    """Gera vies_AAAA-MM-DD.json para cada dia útil do período (para o backtest)."""
    d0 = dt.date.fromisoformat(a.de)
    d1 = dt.date.fromisoformat(a.ate or dt.date.today().isoformat())
    dias = [d0 + dt.timedelta(n) for n in range((d1 - d0).days + 1)]
    dias = [d.isoformat() for d in dias if d.weekday() < 5]
    novos = [d for d in dias if a.forcar or not ler_cache(cfg, d)]
    pasta = (AQUI / "../jev-trader/dados/vies_historico").resolve()
    custo_dia = float(cfg.get("custo_estimado_usd_dia", 0.45))
    print(f"{len(dias)} dias úteis; {len(dias) - len(novos)} já em cache; {len(novos)} a rodar")
    print(f"Custo estimado: ~US$ {custo_dia * len(novos):.2f} (~US$ {custo_dia:.2f}/dia com os modelos do config)")
    if novos and not a.sim and a.teste is False:
        if input("Continuar? (s/n) ").strip().lower() != "s":
            return
    pasta.mkdir(parents=True, exist_ok=True)
    if novos and not a.teste and a.paralelo > 1:
        from multiprocessing import Pool
        n = min(a.paralelo, len(novos))
        tam = -(-len(novos) // n)
        blocos = [(cfg, novos[i * tam:(i + 1) * tam], i + 1) for i in range(n)]
        print(f"Rodando em {n} processos paralelos (blocos cronológicos)…")
        import time
        inicio = time.time()
        with Pool(n) as pool:
            tarefa = pool.map_async(_worker, blocos)
            while not tarefa.ready():
                tarefa.wait(30)
                if tarefa.ready():
                    break
                feitos = sum(1 for d in novos if caminho_cache(cfg, d).exists())
                seg = time.time() - inicio
                resta = f" · faltam ~{seg / feitos * (len(novos) - feitos) / 60:.0f} min" if feitos else ""
                print(f"  == progresso: {feitos}/{len(novos)} dias ({feitos / len(novos) * 100:.0f}%) · "
                      f"{seg / 60:.1f} min · gasto estimado ~US$ {feitos * custo_dia:.2f}{resta} (cada dia leva alguns minutos; {n} dias em andamento)", flush=True)
            tarefa.get()
    for i, d in enumerate(dias, 1):
        cache = None if a.forcar else ler_cache(cfg, d)
        if a.teste:
            state, nota = estado_de_teste()
        elif cache:
            state, nota = cache
        else:
            print(f"[{i}/{len(dias)}] {d}: rodando agentes… ({i / len(dias) * 100:.0f}% do período)", flush=True)
            try:
                state, nota = rodar_tradingagents(cfg, d)
            except Exception as e:  # um dia com erro não derruba o lote
                print(f"  erro em {d}: {e}")
                continue
            gravar_cache(cfg, d, state, nota)
        vies = montar_vies(state, nota, d, cfg)
        vies["agenda_dia"] = ""  # o calendário do MT5 só cobre dias atuais
        gravar_atomico(pasta / f"vies_{d}.json", json.dumps(vies, ensure_ascii=False, indent=2))
        print(f"[{i}/{len(dias)}] {d}: {nota} -> {vies['vies']}")
    print(f"Pronto: {pasta}")


if __name__ == "__main__":
    main()
