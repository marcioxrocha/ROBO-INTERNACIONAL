"""Dispara um backtest do BRAVO/MEDIDOR pelo MCP do MT5 e imprime o journal.

Uso: python bravo_teste.py <programa.ex5> <simbolo> <modelo> <de> <ate> [filtro]
  modelo: real ticks | every tick | m1 ohlc
  de/ate: AAAA-MM-DD (convertido para ISO com hora, formato que o MCP exige)
"""
import json
import os
import sys
import urllib.request

URI = "http://127.0.0.1:22346/mcp"
TOK = "Gtd6CvKcjFq4Zg32CF1lEqgBnci6axNHxNR2StCuda"
TERM = (r"C:\Users\marci\AppData\Roaming\MetaQuotes\Terminal"
        r"\D0E8209F77C8CF37AD8BF550E51FF075")
TESTER = os.path.join(TERM, "MQL5", "Profiles", "Tester", "bravo")


class Mcp:
    def __init__(self):
        self.h = {"Authorization": "Bearer " + TOK,
                  "Accept": "application/json, text/event-stream",
                  "Content-Type": "application/json"}
        self.sid = None
        self._raw({"jsonrpc": "2.0", "id": 1, "method": "initialize",
                   "params": {"protocolVersion": "2025-03-26", "capabilities": {},
                              "clientInfo": {"name": "bravo", "version": "1"}}})
        self._raw({"jsonrpc": "2.0", "method": "notifications/initialized", "params": {}})
        self._id = 10

    def _raw(self, body):
        h = dict(self.h)
        if self.sid:
            h["Mcp-Session-Id"] = self.sid
        req = urllib.request.Request(URI, json.dumps(body).encode(), h)
        r = urllib.request.urlopen(req, timeout=3000)
        self.sid = r.headers.get("Mcp-Session-Id", self.sid)
        txt = r.read().decode()
        if "data:" in txt:
            txt = "".join(l[5:] for l in txt.splitlines() if l.startswith("data:"))
        return txt

    def call(self, name, args):
        self._id += 1
        txt = self._raw({"jsonrpc": "2.0", "id": self._id, "method": "tools/call",
                         "params": {"name": name, "arguments": args}})
        o = json.loads(txt)
        if "error" in o:
            return "ERRO: " + json.dumps(o["error"])[:300]
        return o["result"]["content"][0]["text"]


def iso(d):
    return d if "T" in d else d + "T00:00:00"


def main():
    programa, simbolo, modelo = sys.argv[1], sys.argv[2], sys.argv[3]
    de, ate = iso(sys.argv[4]), iso(sys.argv[5])
    filtro = sys.argv[6] if len(sys.argv) > 6 else ""

    os.makedirs(TESTER, exist_ok=True)
    tag = (f"bravo_{simbolo.replace('$','S').replace('@','A')}_"
           f"{modelo.replace(' ','')}_{de[:10]}")
    cfg = os.path.join(TESTER, tag + ".ini")
    inp = os.path.join(TESTER, tag + ".set")

    m = Mcp()
    r = m.call("tester_prepare_config", {
        "mql5_program_path": programa, "symbol": simbolo, "model": modelo,
        "timeframe": "M1", "from_date": de, "to_date": ate,
        "deposit": 2600, "deposit_currency": "BRL", "leverage": 100,
        "execution_delay": 0, "optimization": False, "output_path": cfg,
    })
    if not os.path.exists(cfg):
        print("CONFIG FALHOU:", r[:300])
        return 1

    #--- se um .set foi passado, ele manda nos inputs
    if os.path.isfile(filtro) and filtro.lower().endswith(".set"):
        inp = filtro
        filtro = ""
    else:
        r = m.call("tester_prepare_inputs", {
            "mql5_program_path": programa, "parameters": [], "output_path": inp})
        if not os.path.exists(inp):
            print("INPUTS FALHOU:", r[:300])
            return 1

    run = m.call("tester_run_backtest", {
        "config_path": cfg, "inputs_path": inp, "wait": True,
        "timeout_sec": 1800})
    print("RUN:", run[:300])

    hoje = __import__("datetime").datetime.now()
    d0 = hoje.replace(hour=0, minute=0, second=0, microsecond=0).strftime("%Y-%m-%dT%H:%M:%S")
    d1 = hoje.replace(hour=23, minute=59, second=59, microsecond=0).strftime("%Y-%m-%dT%H:%M:%S")

    j = m.call("get_expert_journal", {
        "mql5_program_name": os.path.basename(programa).replace(".ex5", ""),
        "datetime_from": d0, "datetime_to": d1, "limit": 800})
    if j.startswith("ERRO"):
        print("journal:", j[:200])
    else:
        linhas = [l for l in j.splitlines() if not filtro or filtro.lower() in l.lower()]
        print("\n".join(linhas[-40:]))

    try:
        rid = json.loads(run)["run_id"]
        rep = m.call("tester_get_report", {"run_id": rid})
        print("REPORT:", rep)
    except Exception as e:
        print("report:", type(e).__name__, str(e)[:120])
    return 0


if __name__ == "__main__":
    sys.exit(main())
