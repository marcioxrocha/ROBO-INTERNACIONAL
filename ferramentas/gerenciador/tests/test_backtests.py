import json
import os
import time
from datetime import date
from pathlib import Path

import pytest

from gerente.backtests import Pedido, gravar_set_tester, precisa_rodar, rodar_backtest


def test_gravar_set_tester_utf16_com_stop_zero(tmp_path):
    origem = tmp_path / "config.set"
    origem.write_text("magic_number=3024\r\nInpStopDiarioGerente=500\r\n", encoding="utf-8")
    destino = tmp_path / "t" / "x.set"
    gravar_set_tester(origem, destino)
    texto = destino.read_bytes().decode("utf-16")
    assert "magic_number=3024" in texto and "InpStopDiarioGerente=0" in texto and "=500" not in texto


def _meta(caminho, **k):
    caminho.write_text(json.dumps(k), encoding="utf-8")


def test_precisa_rodar(tmp_path):
    ex5, setf, rel = tmp_path / "r.ex5", tmp_path / "c.set", tmp_path / "r.xlsx"
    ex5.write_bytes(b"x" * 10)
    setf.write_text("a")
    assert precisa_rodar(rel, ex5, setf, date(2026, 10, 28)) is True           # sem relatório
    rel.write_text("x")
    _meta(rel.with_suffix(".meta.json"), ate="2026-10-28", ex5_bytes=10, set_mtime=setf.stat().st_mtime)
    assert precisa_rodar(rel, ex5, setf, date(2026, 10, 28)) is False          # em dia
    assert precisa_rodar(rel, ex5, setf, date(2026, 10, 29)) is True           # período andou
    ex5.write_bytes(b"x" * 11)
    assert precisa_rodar(rel, ex5, setf, date(2026, 10, 28)) is True           # robô recompilado


class TesterFalso:
    def __init__(self, simbolo="WIN@R", status_ate_parar=2):
        self.simbolo, self.n, self.chamadas = simbolo, status_ate_parar, []

    def chamar(self, nome, args):
        self.chamadas.append((nome, args))
        if nome == "tester_prepare_config":
            Path(args["output_path"]).write_text("[Tester]\r\nVisual=1\r\n", encoding="utf-16")
            return {"ok": True}
        if nome == "tester_run_backtest":
            return {"ok": True, "run_id": "r1"}
        if nome == "tester_get_status":
            self.n -= 1
            return {"tester_status": "stopped" if self.n <= 0 else "running"}
        if nome == "tester_get_report":
            caminho = Path(args["path"])
            if args["file_format"] == "json":
                caminho.write_text(json.dumps({"symbol": self.simbolo, "trades": 5}), encoding="utf-8")
            else:
                caminho.write_bytes(b"PK")
            return {"ok": True}
        raise AssertionError(nome)


def _pedido(tmp_path):
    (tmp_path / "Tester").mkdir()
    ex5 = tmp_path / "r.ex5"
    ex5.write_bytes(b"x")
    setf = tmp_path / "Tester" / "x.set"
    setf.write_text("a")
    return Pedido(ex5=ex5, set_tester=setf, simbolo="WIN@R", modelo="real ticks", de=date(2026, 6, 18),
                  ate=date(2026, 10, 28), ini=tmp_path / "Tester" / "x.ini", saida=tmp_path / "rel" / "X_rt.xlsx")


def test_rodar_backtest_salva_relatorios_meta_e_forca_visual_0(tmp_path):
    t = TesterFalso()
    p = _pedido(tmp_path)
    rodar_backtest(t, p, espera_s=0)
    assert p.saida.exists() and p.saida.with_suffix(".json").exists()
    meta = json.loads(p.saida.with_suffix(".meta.json").read_text(encoding="utf-8"))
    assert meta["ate"] == "2026-10-28"
    assert "Visual=0" in p.ini.read_bytes().decode("utf-16")
    prep = next(a for n, a in t.chamadas if n == "tester_prepare_config")
    assert prep["symbol"] == "WIN@R" and prep["model"] == "real ticks" and prep["to_date"] == "2026-10-29T00:00:00"


def test_rodar_backtest_recusa_simbolo_trocado(tmp_path):
    p = _pedido(tmp_path)
    with pytest.raises(ValueError, match="WIN\\$"):
        rodar_backtest(TesterFalso(simbolo="WIN$"), p, espera_s=0)
    assert not p.saida.with_suffix(".meta.json").exists()
