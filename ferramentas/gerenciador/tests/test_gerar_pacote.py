from datetime import date, timedelta

import pytest

from gerente.classes import Barra, LimiaresClasses
from gerente.gerar_pacote import barras_de_resposta, classes_historicas, datas_de_eventos, estatistica_do_robo

D0 = date(2026, 1, 1)


def _serie(n, preco):
    return [Barra(D0 + timedelta(days=i), preco, preco * 1.005, preco * 0.995, preco) for i in range(n)]


def test_barras_de_resposta_mcp():
    resp = {"history": [{"time": "2026-10-23T00:00:00", "open": 207190, "high": 209485, "low": 206685, "close": 208240}]}
    assert barras_de_resposta(resp) == [Barra(date(2026, 10, 23), 207190, 209485, 206685, 208240)]


def test_datas_de_eventos():
    resp = {"values": [{"time": "2025-01-29T16:00:00"}, {"time": "2025-03-19T15:00:00"}]}
    assert datas_de_eventos(resp) == {date(2025, 1, 29), date(2025, 3, 19)}


def test_classes_historicas_inclui_ex_post_e_evento():
    win, wdo = _serie(25, 100000.0), _serie(25, 5000.0)
    win[24] = Barra(win[24].data, 100000.0, 100100.0, 97000.0, 97500.0)  # dia 24 fecha -2,5%
    c = classes_historicas(win, wdo, {win[24].data}, LimiaresClasses())
    assert {"QUEDA_CONTINUA", "EVENTO", "SEM_GAP"} <= c[win[24].data]
    assert "LATERAL" in c[win[10].data]


def test_estatistica_do_robo_junta_fontes_e_pior_dia():
    dias = [D0 + timedelta(days=i) for i in range(12)]
    pl = {"demo": {d: -10.0 for d in dias}, "WIN$": {dias[0]: -500.0}}
    r = estatistica_do_robo(pl, {d: {"CALMO"} for d in dias})
    assert r["perda_max_dia"] == pytest.approx(500.0)
    assert r["risco_fontes"]["WIN$"]["pior_dia"] == pytest.approx(500.0)
    assert r["classes"]["CALMO"]["fontes"] == {"demo": 12}


# ---- revisão da fase 2: book podre do WIN@R e símbolo do relatório ---------------
import json  # noqa: E402
from datetime import datetime  # noqa: E402

from gerente.gerar_pacote import dias_podres, simbolo_do_relatorio  # noqa: E402
from gerente.risco_dados import Deal  # noqa: E402


def test_dias_podres_por_janela_e_antes_das_9h():
    deals = [Deal(datetime(2026, 10, 5, 10, 14, 44), 346.0, 1),   # janela de 05/10 09:05-10:29
             Deal(datetime(2026, 10, 6, 18, 25, 0), 10.0, 1),     # janela diária 18:20-18:30
             Deal(datetime(2026, 10, 7, 8, 56, 0), 10.0, 1),      # antes das 9h
             Deal(datetime(2026, 10, 8, 10, 0, 0), 10.0, 1)]      # normal
    assert dias_podres(deals) == {date(2026, 10, 5), date(2026, 10, 6), date(2026, 10, 7)}


def test_simbolo_do_relatorio_le_o_json_irmao(tmp_path):
    (tmp_path / "X_rt.json").write_text(json.dumps({"symbol": "WIN@R"}))
    assert simbolo_do_relatorio(tmp_path / "X_rt.xlsx") == "WIN@R"
    assert simbolo_do_relatorio(tmp_path / "Y.xlsx") is None


def test_progresso_grava_etapa_e_horario(tmp_path):
    from gerente.gerar_pacote import _progresso
    _progresso(tmp_path, "historico", 1, 9)
    p = json.loads((tmp_path / "progresso_pacote.json").read_text(encoding="utf-8"))
    assert p["etapa"] == "historico" and p["feito"] == 1 and p["total"] == 9 and p["ts"] > 0


def test_avisos_de_robo_sem_estatistica():
    from gerente.gerar_pacote import avisos_de_estatistica
    robos = {3024: {"nome": "CCI v24", "risco_fontes": {"demo": {}, "WIN@R": {}}, "classes": {"GERAL": {}}},
             2003: {"nome": "TANGO v3", "risco_fontes": {}, "classes": {}},
             4024: {"nome": "DELTA v24", "risco_fontes": {"demo": {}}, "classes": {"GERAL": {}}}}
    a = avisos_de_estatistica(robos)
    assert any("TANGO v3" in x and "nao liga" in x for x in a)
    assert any("DELTA v24" in x and "so demo" in x for x in a)
    assert not any("CCI" in x for x in a)
