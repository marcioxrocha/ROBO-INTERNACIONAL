"""Perda máxima do dia de cada robô, calculada dos dados gerados (backtests e conta demo).

É o valor que a regra dos 55% usa no lugar do número do cadastro. Critério: o pior dia
líquido (custo de R$0,51 por contrato por lado) entre todas as fontes — conservador,
porque o objetivo da regra é nunca levar stop da corretora.

Uso (LAB):
    python -m gerente.risco_dados --config config.toml --fonte 3024 "WIN$ OHLC" rel.xlsx ... [--demo-desde 2026-06-18]
Grava pasta_dados/risco_robos.json, lido pelo gerenciador a cada ciclo.
"""
import argparse
import json
import os
import time
import warnings
from collections import defaultdict
from dataclasses import dataclass
from datetime import date, datetime
from pathlib import Path

import openpyxl

CUSTO_POR_CONTRATO_LADO = 0.51

# relatórios do MT5 não têm estilo padrão; o openpyxl avisa e segue normalmente
warnings.filterwarnings("ignore", message="Workbook contains no default style")


@dataclass(frozen=True)
class Deal:
    hora: datetime
    lucro: float     # lucro + comissão + swap do negócio
    volume: float    # contratos


def perdas_diarias(deals: list[Deal]) -> dict[date, float]:
    dia = defaultdict(float)
    for d in deals:
        dia[d.hora.date()] += d.lucro - CUSTO_POR_CONTRATO_LADO * d.volume
    return dict(dia)


def perda_max_dia(diarias: dict[date, float]) -> float:
    return max([0.0] + [-v for v in diarias.values()])


def deals_do_xlsx(caminho: Path) -> list[Deal]:
    ws = openpyxl.load_workbook(caminho, read_only=True).worksheets[0]
    linhas = ws.iter_rows(values_only=True)
    for r in linhas:
        if r and isinstance(r[0], str) and r[0].strip().startswith("Transa"):
            next(linhas)  # cabeçalho
            break
    deals = []
    for r in linhas:
        if not r or not isinstance(r[0], str) or len(r) < 11:
            break
        if r[3] not in ("buy", "sell"):
            continue
        hora = datetime.strptime(r[0], "%Y.%m.%d %H:%M:%S")
        lucro = float(r[10] or 0) + float(r[8] or 0) + float(r[9] or 0)
        deals.append(Deal(hora, lucro, float(r[5] or 0)))
    return deals


def deals_de_resposta_mcp(historico: dict, magic: int) -> list[Deal]:
    deals = []
    for d in historico.get("deals", []):
        if int(d.get("magic_number", 0)) != magic:
            continue
        lucro = float(d.get("profit", 0.0)) + float(d.get("commission", 0.0)) + float(d.get("swap", 0.0))
        deals.append(Deal(datetime.fromisoformat(d["open_time"]), lucro, float(d.get("volume", 0))))
    return deals


def calcular(fontes: dict[str, list[Deal]]) -> dict:
    resumo, pior = {}, 0.0
    for nome, deals in fontes.items():
        diarias = perdas_diarias(deals)
        p = perda_max_dia(diarias)
        data_pior = min(diarias, key=diarias.get).isoformat() if diarias and p > 0 else None
        resumo[nome] = {"dias": len(diarias), "pior_dia": round(p, 2), "data_pior": data_pior}
        pior = max(pior, p)
    return {"perda_max_dia": round(pior, 2), "fontes": resumo}


def main() -> None:
    from .config import carregar_config
    from .controle import escrever_atomico
    from .fonte_mcp import ClienteMcp

    ap = argparse.ArgumentParser(prog="gerente.risco_dados")
    ap.add_argument("--config", required=True, type=Path)
    ap.add_argument("--fonte", nargs=3, action="append", default=[], metavar=("MAGIC", "NOME", "XLSX"))
    ap.add_argument("--demo-desde", default=None, help="AAAA-MM-DD: inclui os deals da conta pelo MCP")
    args = ap.parse_args()
    cfg = carregar_config(args.config)

    fontes: dict[int, dict[str, list[Deal]]] = {r.magic: {} for r in cfg.robos}
    for magic, nome, xlsx in args.fonte:
        fontes.setdefault(int(magic), {})[nome] = deals_do_xlsx(Path(xlsx))
    if args.demo_desde:
        token = os.environ.get(cfg.mcp_token_env, "")
        hist = ClienteMcp(cfg.mcp_url, token, timeout_s=60).chamar("get_trading_history_orders", {
            "datetime_from": f"{args.demo_desde}T00:00:00",
            "datetime_to": datetime.now().isoformat(timespec="seconds"),
            "include_orders": False, "include_deals": True, "limit": 100000})
        for m in fontes:
            fontes[m]["demo"] = deals_de_resposta_mcp(hist, m)

    saida = {"gerado_em": time.time(), "robos": {str(m): calcular(f) for m, f in fontes.items() if f}}
    escrever_atomico(cfg.pasta_dados / "risco_robos.json", json.dumps(saida, indent=1, ensure_ascii=True))
    for m, r in saida["robos"].items():
        print(m, r["perda_max_dia"], {k: (v["pior_dia"], v["dias"]) for k, v in r["fontes"].items()})


if __name__ == "__main__":
    main()
