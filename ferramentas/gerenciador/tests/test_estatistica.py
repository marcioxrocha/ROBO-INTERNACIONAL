from datetime import date, timedelta

import pytest

from gerente.estatistica import MIN_DIAS, estatisticas

D = [date(2026, 1, 1) + timedelta(days=i) for i in range(40)]


def _pl(dias, valor):
    return {d: valor for d in dias}


def test_geral_e_classe_com_media_ponderada_por_fonte():
    classes = {d: {"CALMO"} for d in D}
    pl = {"demo": _pl(D[:10], -10.0), "WIN@R": _pl(D[10:20], 20.0)}
    s = estatisticas(pl, classes)
    calmo = s["CALMO"]
    # demo peso 3 (10 dias), WIN@R peso 2 (10 dias): (3*10*-10 + 2*10*20) / (3*10 + 2*10) = 2
    assert calmo["media"] == pytest.approx(2.0)
    assert calmo["n"] == 20 and calmo["fontes"] == {"demo": 10, "WIN@R": 10}
    assert calmo["pct_neg"] == pytest.approx(50.0)
    assert calmo["pior"] == pytest.approx(-10.0)
    assert calmo["fraca"] is False
    assert s["GERAL"]["n"] == 20


def test_win_dollar_so_entra_quando_demo_e_winr_tem_poucos_dias():
    classes = {d: {"CHOQUE_D1"} for d in D}
    pl = {"demo": _pl(D[:3], -50.0), "WIN$": _pl(D[3:40], 30.0)}
    s = estatisticas(pl, classes)
    assert s["CHOQUE_D1"]["fontes"] == {"demo": 3, "WIN$": 37}
    pl2 = {"demo": _pl(D[:10], -50.0), "WIN$": _pl(D[10:40], 30.0)}
    s2 = estatisticas(pl2, classes)
    assert s2["CHOQUE_D1"]["fontes"] == {"demo": 10}
    assert s2["CHOQUE_D1"]["media"] == pytest.approx(-50.0)


def test_amostra_fraca_abaixo_de_10_dias():
    classes = {d: {"EVENTO"} for d in D[:4]}
    s = estatisticas({"WIN$": _pl(D[:4], 5.0)}, classes)
    assert s["EVENTO"]["fraca"] is True and MIN_DIAS == 10


def test_dia_sem_classe_conta_so_no_geral():
    s = estatisticas({"demo": _pl(D[:12], 1.0)}, {})
    assert set(s) == {"GERAL"} and s["GERAL"]["n"] == 12


def test_sem_dados_vazio():
    assert estatisticas({}, {}) == {}


def test_amostra_conta_dias_distintos_e_nao_observacoes():
    # demo e WIN@R cobrem os mesmos 7 dias: são 7 dias, não 14 -> WIN$ entra e a célula ainda é "fraca"
    classes = {d: {"EVENTO"} for d in D}
    pl = {"demo": _pl(D[:7], 1.0), "WIN@R": _pl(D[:7], 2.0), "WIN$": _pl(D[7:9], 3.0)}
    s = estatisticas(pl, classes)["EVENTO"]
    assert s["fontes"] == {"demo": 7, "WIN@R": 7, "WIN$": 2}
    assert s["n"] == 9 and s["fraca"] is True
