"""Geração do pacote de estatística no LAB (spec 7.3).

Fontes por robô: demo (deals pelo MCP), WIN@R tick real e WIN$ m1 ohlc 5 anos (relatórios .xlsx
dos backtests dos robôs GERENCIAVEIS). Classes de cada dia vêm do D1 do WIN$/WDO$ e do
calendário econômico (MCP). Uso:
    python -m gerente.gerar_pacote --config config.toml [--rodar-backtests]
"""
import argparse
import hashlib
import json
import os
import time
from datetime import date, datetime, timedelta
from datetime import time as hora
from pathlib import Path

from .classes import Barra, LimiaresClasses, classes_do_dia, rotulo_ex_post
from .estatistica import estatisticas
from .pacote import exportar, montar, salvar
from .risco_dados import Deal, deals_de_resposta_mcp, deals_do_xlsx, perda_max_dia, perdas_diarias


# Janelas conhecidas de book podre no WIN@R (memória do projeto): diária 18:20-18:30 e datas
# específicas. Dia com fill nelas, ou antes das 09:00 (quotes do leilão são lixo), sai da estatística.
JANELA_DIARIA_PODRE = (hora(18, 20), hora(18, 30))
JANELAS_PODRES = [
    (date(2026, 7, 10), hora(9, 55), hora(9, 56)),
    (date(2026, 7, 31), hora(12, 34), hora(12, 35)),
    (date(2026, 9, 30), hora(9, 30), hora(9, 31)),
    (date(2026, 10, 5), hora(9, 5), hora(10, 29)),
    (date(2026, 10, 15), hora(9, 5), hora(9, 6)),
]


def dias_podres(deals: list[Deal]) -> set[date]:
    podres = set()
    for d in deals:
        h = d.hora.time()
        if h < hora(9, 0) or JANELA_DIARIA_PODRE[0] <= h <= JANELA_DIARIA_PODRE[1] or any(
                d.hora.date() == dia and ini <= h <= fim for dia, ini, fim in JANELAS_PODRES):
            podres.add(d.hora.date())
    return podres


def simbolo_do_relatorio(xlsx: Path) -> str | None:
    """Símbolo que o tester realmente usou, lido do .json que acompanha o .xlsx."""
    try:
        return json.loads(Path(xlsx).with_suffix(".json").read_text(encoding="utf-8-sig")).get("symbol")
    except (OSError, ValueError, AttributeError):
        return None


def barras_de_resposta(resp: dict) -> list[Barra]:
    return [Barra(datetime.fromisoformat(h["time"]).date(), float(h["open"]), float(h["high"]),
                  float(h["low"]), float(h["close"])) for h in resp.get("history", [])]


def datas_de_eventos(resp: dict) -> set[date]:
    return {datetime.fromisoformat(v["time"]).date() for v in resp.get("values", [])}


def classes_historicas(win: list[Barra], wdo: list[Barra], eventos: set[date],
                       L: LimiaresClasses) -> dict[date, set[str]]:
    resultado = {}
    for b in win:
        c = classes_do_dia(win, wdo, b.data, eventos, L)
        ex_post = rotulo_ex_post(win, b.data, L)
        if ex_post:
            c.add(ex_post)
        resultado[b.data] = c
    return resultado


def estatistica_do_robo(pl_por_fonte: dict[str, dict[date, float]], classes_por_dia: dict[date, set[str]]) -> dict:
    risco_fontes = {}
    for fonte, dias in pl_por_fonte.items():
        p = perda_max_dia(dias)
        risco_fontes[fonte] = {"dias": len(dias), "pior_dia": round(p, 2),
                               "data_pior": min(dias, key=dias.get).isoformat() if dias and p > 0 else None}
    return {"classes": estatisticas(pl_por_fonte, classes_por_dia),
            "perda_max_dia": round(max([0.0] + [r["pior_dia"] for r in risco_fontes.values()]), 2),
            "risco_fontes": risco_fontes}


def avisos_de_estatistica(robos: dict[int, dict]) -> list[str]:
    """Avisos por robô: sem estatística (no Auto nunca liga) ou só com dias da demo."""
    avisos = []
    for r in robos.values():
        fontes = set(r.get("risco_fontes", {}))
        if not r.get("classes"):
            avisos.append(f"{r['nome']}: sem estatistica - no modo Auto este robo nao liga (so em Ligado)")
        elif not fontes & {"WIN@R", "WIN$"}:
            avisos.append(f"{r['nome']}: estatistica so demo (sem backtest) - amostra pequena")
    return avisos


def rodar_backtests_do_pacote(cfg, cliente, progresso) -> list[str]:
    """Roda (só quando preciso) WIN@R tick real e WIN$ 5 anos de cada robô cadastrado. Devolve avisos."""
    from .backtests import Pedido, gravar_set_tester, precisa_rodar, rodar_backtest

    ontem = date.today() - timedelta(days=1)
    tester = cfg.raiz_robos.parent.parent / "Profiles" / "Tester" / "robos_wf" / "gerenciaveis"
    avisos = []
    pedidos = []
    for r in cfg.robos:
        if not (r.tag and r.pasta):
            avisos.append(f"{r.nome}: sem prefixo de relatorio ou pasta no cadastro - backtest nao roda")
            continue
        pasta = cfg.raiz_robos / "GERENCIAVEIS" / r.pasta
        ex5 = next((pasta / "estrategia").glob("*.ex5"), None)
        set_origem = pasta / "configs" / "1" / "config.set"
        if ex5 is None or not set_origem.exists():
            avisos.append(f"{r.nome}: .ex5 ou config.set nao encontrado em {pasta} - backtest nao roda")
            continue
        for simbolo, modelo, de, destino in (
                ("WIN@R", "real ticks", date.fromisoformat(cfg.demo_desde), Path(cfg.relatorios_winr) / f"{r.tag}_GER_STOP0_rt.xlsx"),
                ("WIN$", "m1 ohlc", date.fromisoformat(cfg.pacote_desde), Path(cfg.relatorios_win) / f"{r.tag}_5a.xlsx")):
            if precisa_rodar(destino, ex5, set_origem, ontem):
                sufixo = "rt" if simbolo == "WIN@R" else "5a"
                pedidos.append((r, Pedido(ex5=ex5, set_tester=tester / f"{r.tag}_PACOTE.set", simbolo=simbolo,
                                          modelo=modelo, de=de, ate=ontem, ini=tester / f"{r.tag}_PACOTE_{sufixo}.ini",
                                          saida=destino, set_origem=set_origem)))
    for k, (r, ped) in enumerate(pedidos):
        progresso(f"backtest {r.nome} {ped.simbolo} ({k + 1}/{len(pedidos)})")
        try:
            gravar_set_tester(ped.set_origem, ped.set_tester, r.stop_gerente)
            rodar_backtest(cliente, ped)
        except Exception as e:
            avisos.append(f"{r.nome}: backtest {ped.simbolo} falhou - {str(e)[:200]}")
    return avisos


def _progresso(pasta: Path, etapa: str, feito: int, total: int) -> None:
    pasta.mkdir(parents=True, exist_ok=True)
    (pasta / "progresso_pacote.json").write_text(json.dumps(
        {"etapa": etapa, "feito": feito, "total": total, "ts": time.time()}), encoding="utf-8")


def gerar(cfg, cliente, rodar_backtests: bool = True) -> Path:
    """Roda os backtests que estiverem velhos (cliente com permissão do testador), gera e salva o pacote
    atual e exporta o .zip. Devolve o caminho do .zip."""
    dados = Path(cfg.pasta_dados)
    total = len(cfg.robos) + 3
    avisos: list[str] = []
    if rodar_backtests:
        avisos += rodar_backtests_do_pacote(cfg, cliente, lambda etapa: _progresso(dados, etapa, 0, total))

    _progresso(dados, "historico D1 e calendario", 1, total)
    hoje = datetime.now()
    de = f"{cfg.pacote_desde}T00:00:00"
    ate = hoje.isoformat(timespec="seconds")
    win = barras_de_resposta(cliente.chamar("get_chart_history", {"symbol": cfg.simbolo_win, "period": "D1",
                                                                  "datetime_from": de, "datetime_to": ate, "limit": 5000}))
    wdo = barras_de_resposta(cliente.chamar("get_chart_history", {"symbol": cfg.simbolo_wdo, "period": "D1",
                                                                  "datetime_from": de, "datetime_to": ate, "limit": 5000}))
    eventos: set[date] = set()
    for ev in cfg.eventos:
        eventos |= datas_de_eventos(cliente.chamar("economic_calendar_list_values", {
            "event_id": str(ev), "datetime_from": de, "datetime_to": ate, "limit": 1000}))
    classes = classes_historicas(win, wdo, eventos, LimiaresClasses())

    _progresso(dados, "deals da demo", 2, total)
    hist = cliente.chamar("get_trading_history_orders", {"datetime_from": f"{cfg.demo_desde}T00:00:00",
                                                         "datetime_to": ate, "include_orders": False,
                                                         "include_deals": True, "limit": 100000})
    robos = {}
    for k, r in enumerate(cfg.robos):
        _progresso(dados, f"estatistica {r.nome}", 3 + k, total)
        pl = {"demo": perdas_diarias(deals_de_resposta_mcp(hist, r.magic))}
        for fonte, pasta, sufixo in (("WIN$", cfg.relatorios_win, "_5a.xlsx"),
                                     ("WIN@R", cfg.relatorios_winr, "_GER_STOP0_rt.xlsx")):
            xlsx = Path(pasta) / f"{r.tag}{sufixo}"
            if not (r.tag and xlsx.exists()):
                avisos.append(f"{r.nome}: relatorio {fonte} nao encontrado ({xlsx})")
                continue
            simbolo = simbolo_do_relatorio(xlsx)
            if simbolo != fonte:
                avisos.append(f"{r.nome}: relatorio {xlsx.name} com simbolo {simbolo!r}, esperado {fonte} - ignorado")
                continue
            deals = deals_do_xlsx(xlsx)
            diarias = perdas_diarias(deals)
            if fonte == "WIN@R":
                podres = dias_podres(deals)
                diarias = {d: v for d, v in diarias.items() if d not in podres}
                if podres:
                    avisos.append(f"{r.nome}: {len(podres)} dia(s) do WIN@R descartados por book podre")
            pl[fonte] = diarias
        pl = {f: d for f, d in pl.items() if d}
        info = estatistica_do_robo(pl, classes)
        setf = cfg.raiz_robos / "GERENCIAVEIS" / r.pasta / "configs" / "1" / "config.set"
        ex5 = next((cfg.raiz_robos / "GERENCIAVEIS" / r.pasta / "estrategia").glob("*.ex5"), None) if r.pasta else None
        info.update({"nome": r.nome,
                     "set_sha256": hashlib.sha256(setf.read_bytes()).hexdigest() if setf.exists() else "",
                     "ex5_bytes": ex5.stat().st_size if ex5 else 0})
        robos[r.magic] = info

    avisos += avisos_de_estatistica(robos)
    manifest = {"origem": cfg.papel, "periodos": {"classes": [cfg.pacote_desde, hoje.date().isoformat()],
                                                  "demo_desde": cfg.demo_desde},
                "eventos": list(cfg.eventos), "avisos": avisos}
    pacote = montar(robos, manifest)
    salvar(pacote, dados)
    destino = exportar(pacote, dados / "pacotes")
    _progresso(dados, f"pronto: {destino.name}", total, total)
    return destino


def main() -> None:
    from .config import carregar_config
    from .fonte_mcp import ClienteMcp

    ap = argparse.ArgumentParser(prog="gerente.gerar_pacote")
    ap.add_argument("--config", required=True, type=Path)
    ap.add_argument("--sem-backtests", action="store_true", help="so le os relatorios que ja existem")
    args = ap.parse_args()
    cfg = carregar_config(args.config)
    cliente = ClienteMcp(cfg.mcp_url, os.environ.get(cfg.mcp_token_env, ""), timeout_s=120, permitir_tester=True)
    print(gerar(cfg, cliente, not args.sem_backtests))


if __name__ == "__main__":
    main()
