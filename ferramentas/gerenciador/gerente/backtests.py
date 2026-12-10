"""Backtests dos robôs cadastrados pelo testador do MT5 (MCP), para o pacote de estatística (LAB).

Só roda o que precisa: relatório ausente, período que andou, .ex5 recompilado ou set alterado.
Confere o símbolo que o testador realmente usou (pedir WIN@R pode cair em WIN$ em silêncio).
"""
import json
import time
from dataclasses import dataclass
from datetime import date, timedelta
from pathlib import Path


@dataclass
class Pedido:
    ex5: Path
    set_tester: Path        # .set em MQL5\Profiles\Tester (exigência do testador)
    simbolo: str
    modelo: str             # "real ticks" ou "m1 ohlc"
    de: date
    ate: date
    ini: Path               # .ini em MQL5\Profiles\Tester
    saida: Path             # relatório .xlsx; .json e .meta.json ao lado
    set_origem: Path | None = None


def gravar_set_tester(origem: Path, destino: Path, stop_gerente: float = 0) -> None:
    """Copia o set do robô para o formato do testador (UTF-16) com o stop do gerenciador fixado."""
    bruto = Path(origem).read_bytes()
    texto = bruto.decode("utf-16") if bruto[:2] in (b"\xff\xfe", b"\xfe\xff") else bruto.decode("utf-8-sig")
    linhas = [l for l in texto.splitlines() if not l.startswith("InpStopDiarioGerente=")]
    linhas.append(f"InpStopDiarioGerente={int(stop_gerente) if float(stop_gerente).is_integer() else stop_gerente}")
    destino = Path(destino)
    destino.parent.mkdir(parents=True, exist_ok=True)
    destino.write_bytes(b"\xff\xfe" + ("\r\n".join(linhas) + "\r\n").encode("utf-16-le"))


def _meta(saida: Path) -> Path:
    return Path(saida).with_suffix(".meta.json")


def precisa_rodar(saida: Path, ex5: Path, set_origem: Path, ate: date) -> bool:
    try:
        meta = json.loads(_meta(saida).read_text(encoding="utf-8"))
        return (not Path(saida).exists() or meta["ate"] < ate.isoformat()
                or meta["ex5_bytes"] != Path(ex5).stat().st_size
                or Path(set_origem).stat().st_mtime > meta["set_mtime"] + 1e-6)
    except (OSError, ValueError, KeyError, TypeError):
        return True


def rodar_backtest(cliente, p: Pedido, espera_s: float = 10, timeout_min: float = 60) -> dict:
    p.saida.parent.mkdir(parents=True, exist_ok=True)
    cliente.chamar("tester_prepare_config", {
        "mql5_program_path": str(p.ex5), "symbol": p.simbolo, "model": p.modelo, "timeframe": "M1",
        "optimization": False, "from_date": f"{p.de.isoformat()}T00:00:00",
        "to_date": f"{(p.ate + timedelta(days=1)).isoformat()}T00:00:00",
        "deposit": 2600, "leverage": 100, "execution_delay": 0, "output_path": str(p.ini)})
    try:  # o MCP herda o "visual" do terminal; teste visual é lento
        texto = p.ini.read_bytes().decode("utf-16")
        if "Visual=1" in texto:
            p.ini.write_bytes(b"\xff\xfe" + texto.replace("Visual=1", "Visual=0").encode("utf-16-le"))
    except (OSError, UnicodeDecodeError):
        pass
    run = cliente.chamar("tester_run_backtest", {"config_path": str(p.ini), "inputs_path": str(p.set_tester),
                                                 "wait": False})
    run_id = run.get("run_id")
    if not run_id:
        raise ValueError(f"testador recusou {p.ex5.name}: {run}")
    limite = time.time() + timeout_min * 60
    while cliente.chamar("tester_get_status", {"run_id": run_id}).get("tester_status") != "stopped":
        if time.time() > limite:
            raise ValueError(f"backtest de {p.ex5.name} passou de {timeout_min} min")
        time.sleep(espera_s)
    js = p.saida.with_suffix(".json")
    cliente.chamar("tester_get_report", {"run_id": run_id, "file_format": "json", "path": str(js)})
    cliente.chamar("tester_get_report", {"run_id": run_id, "file_format": "xml", "path": str(p.saida)})
    relatorio = json.loads(js.read_text(encoding="utf-8-sig"))
    if relatorio.get("symbol") != p.simbolo:
        raise ValueError(f"{p.ex5.name}: o testador usou {relatorio.get('symbol')!r} em vez de {p.simbolo} - relatorio descartado")
    _meta(p.saida).write_text(json.dumps({
        "ate": p.ate.isoformat(), "ex5_bytes": p.ex5.stat().st_size,
        "set_mtime": Path(p.set_origem or p.set_tester).stat().st_mtime}), encoding="utf-8")
    return relatorio
