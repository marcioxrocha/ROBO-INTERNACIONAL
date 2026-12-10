"""Leitura da conta pelo servidor MCP nativo do MetaTrader 5 (JSON-RPC sobre HTTP).

O gerenciador só lê: qualquer ferramenta fora de FERRAMENTAS_LEITURA é recusada antes
de qualquer requisição (o MCP do terminal também tem ferramentas que enviam ordens).
"""
import json
import urllib.request
from collections import defaultdict
from datetime import datetime

from .estado import Conta

FERRAMENTAS_LEITURA = {
    "get_trading_account_info",
    "get_trading_open_positions",
    "get_trading_history_orders",
    "economic_calendar_list_values",
    "economic_calendar_get_event_by_id",
    "get_chart_history",
}


# Ferramentas do testador de estratégia: rodam backtest, não enviam ordem. Só a geração do pacote (LAB) usa.
FERRAMENTAS_TESTER = {"tester_prepare_config", "tester_run_backtest", "tester_get_status", "tester_get_report"}


class ClienteMcp:
    def __init__(self, url: str, token: str, timeout_s: float = 5.0, permitir_tester: bool = False):
        self.permitidas = FERRAMENTAS_LEITURA | (FERRAMENTAS_TESTER if permitir_tester else set())
        self.url = url
        self.token = token
        self.timeout_s = timeout_s
        self._sessao = None
        self._id = 0

    def _post(self, corpo: dict) -> tuple[dict | None, str | None]:
        cab = {"Authorization": f"Bearer {self.token}", "Accept": "application/json, text/event-stream",
               "Content-Type": "application/json"}
        if self._sessao:
            cab["Mcp-Session-Id"] = self._sessao
        req = urllib.request.Request(self.url, json.dumps(corpo).encode("utf-8"), cab)
        with urllib.request.urlopen(req, timeout=self.timeout_s) as r:
            texto = r.read().decode("utf-8")
            sessao = r.headers.get("Mcp-Session-Id")
        linhas = [l[5:].strip() for l in texto.splitlines() if l.startswith("data:")]
        bruto = "".join(linhas) if linhas else texto
        return (json.loads(bruto) if bruto.strip() else None), sessao

    def _iniciar(self) -> None:
        self._id += 1
        _, sessao = self._post({"jsonrpc": "2.0", "id": self._id, "method": "initialize",
                                "params": {"protocolVersion": "2025-03-26", "capabilities": {},
                                           "clientInfo": {"name": "gerenciador", "version": "1"}}})
        self._sessao = sessao
        self._post({"jsonrpc": "2.0", "method": "notifications/initialized"})

    def chamar(self, nome: str, args: dict) -> dict:
        if nome not in self.permitidas:
            raise ValueError(f"ferramenta {nome!r} nao e de leitura; o gerenciador nao a usa")
        for tentativa in range(2):
            if self._sessao is None:
                self._iniciar()
            self._id += 1
            try:
                resp, _ = self._post({"jsonrpc": "2.0", "id": self._id, "method": "tools/call",
                                      "params": {"name": nome, "arguments": args}})
            except OSError:
                self._sessao = None  # sessão pode ter expirado: reabre uma vez
                if tentativa:
                    raise
                continue
            if resp is None or "error" in resp:
                raise OSError(f"MCP {nome}: {resp and resp.get('error')}")
            resultado = resp["result"]
            if resultado.get("isError"):
                raise OSError(f"MCP {nome}: {resultado.get('content')}")
            return json.loads(resultado["content"][0]["text"])
        raise OSError(f"MCP {nome}: sem resposta")


def conta_de_respostas(info: dict, abertas: dict, historico: dict, ts: float) -> Conta:
    a = info["account"]
    pl = defaultdict(float)
    qtd = defaultdict(int)
    com_deal = set()
    for p in abertas.get("positions", []):
        pl[int(p.get("magic_number", 0))] += float(p.get("profit", 0.0))
        qtd[int(p.get("magic_number", 0))] += 1
    for d in historico.get("deals", []):
        pl[int(d.get("magic_number", 0))] += float(d.get("profit", 0.0))
        com_deal.add(int(d.get("magic_number", 0)))
    return Conta(int(a["login"]), float(a["balance"]), float(a["equity"]), float(a.get("margin", 0.0)),
                 ts, dict(pl), set(qtd), dict(qtd), com_deal)


def conta_via_mcp(cliente: ClienteMcp, agora_local: datetime, agora_utc: float) -> Conta:
    inicio = agora_local.replace(hour=0, minute=0, second=0, microsecond=0)
    info = cliente.chamar("get_trading_account_info", {})
    abertas = cliente.chamar("get_trading_open_positions", {"include_orders": False})
    historico = cliente.chamar("get_trading_history_orders", {
        "datetime_from": inicio.isoformat(timespec="seconds"),
        "datetime_to": agora_local.isoformat(timespec="seconds"),
        "include_orders": False, "include_deals": True, "limit": 5000})
    return conta_de_respostas(info, abertas, historico, agora_utc)


def mercado_via_mcp(cliente: ClienteMcp, cfg, agora_local: datetime):
    """D1 do WIN e do WDO (últimos ~45 dias, suficiente para a mediana de 20) e eventos de hoje."""
    from datetime import timedelta

    from .gerar_pacote import barras_de_resposta, datas_de_eventos

    hoje = agora_local.replace(hour=0, minute=0, second=0, microsecond=0)
    de = (hoje - timedelta(days=45)).isoformat(timespec="seconds")
    ate = (hoje + timedelta(days=1)).isoformat(timespec="seconds")
    win = barras_de_resposta(cliente.chamar("get_chart_history", {"symbol": cfg.simbolo_win, "period": "D1",
                                                                  "datetime_from": de, "datetime_to": ate, "limit": 100}))
    wdo = barras_de_resposta(cliente.chamar("get_chart_history", {"symbol": cfg.simbolo_wdo, "period": "D1",
                                                                  "datetime_from": de, "datetime_to": ate, "limit": 100}))
    eventos = set()
    for ev in cfg.eventos:
        eventos |= datas_de_eventos(cliente.chamar("economic_calendar_list_values", {
            "event_id": str(ev), "datetime_from": hoje.isoformat(timespec="seconds"), "datetime_to": ate, "limit": 20}))
    return win, wdo, eventos


def eventos_hoje_via_mcp(cliente: ClienteMcp, cfg, agora_local: datetime):
    """Eventos fortes de hoje (ids de cfg.eventos) com horário, para a agenda e a janela de bloqueio."""
    from datetime import timedelta

    from .agenda import Evento
    from .nucleo import NOMES_EVENTOS

    hoje = agora_local.replace(hour=0, minute=0, second=0, microsecond=0)
    eventos = []
    for ev in cfg.eventos:
        resp = cliente.chamar("economic_calendar_list_values", {
            "event_id": str(ev), "datetime_from": hoje.isoformat(timespec="seconds"),
            "datetime_to": (hoje + timedelta(days=1)).isoformat(timespec="seconds"), "limit": 20})
        for v in resp.get("values", []):
            eventos.append(Evento(datetime.fromisoformat(v["time"]), NOMES_EVENTOS.get(int(ev), str(ev))))
    return sorted(eventos, key=lambda e: e.hora)


def movimento_via_mcp(cliente: ClienteMcp, cfg, agora_local: datetime) -> dict[str, float]:
    """Variação (%) de WIN e WDO nos últimos cfg.choque_janela_min minutos, pelas barras de 5 min."""
    from datetime import timedelta

    de = (agora_local - timedelta(hours=2)).isoformat(timespec="seconds")
    ate = (agora_local + timedelta(minutes=1)).isoformat(timespec="seconds")
    ref = agora_local - timedelta(minutes=cfg.choque_janela_min)
    resultado = {}
    for nome, simbolo in (("WIN", cfg.simbolo_win), ("WDO", cfg.simbolo_wdo)):
        barras = cliente.chamar("get_chart_history", {"symbol": simbolo, "period": "M5", "datetime_from": de,
                                                      "datetime_to": ate, "limit": 50}).get("history", [])
        antes = [b for b in barras if datetime.fromisoformat(b["time"]) <= ref]
        if barras and antes:
            resultado[nome] = (float(barras[-1]["close"]) / float(antes[-1]["close"]) - 1) * 100
    return resultado
