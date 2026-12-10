from pathlib import Path

import pytest

from gerente.config import Config
from gerente.decisao import decidir, score


def _cel(media, fraca=False):
    return {"n": 5 if fraca else 50, "media": media, "pct_neg": 40.0, "pior": -100.0, "fontes": {}, "fraca": fraca}


@pytest.fixture
def cfg():
    return Config(papel="LAB", login=1, capital=2600.0, risco_max_pct=0.55, max_robos=2, porta=0,
                  pasta_common=Path("."), pasta_dados=Path("."), heartbeat_intervalo_s=5,
                  status_max_idade_s=180, robos=())


def test_score_media_das_classes_ativas():
    stats = {"GERAL": _cel(10.0), "CALMO": _cel(30.0), "EVENTO": _cel(-10.0)}
    assert score(stats, {"CALMO", "EVENTO"}) == (pytest.approx(10.0), "CALMO, EVENTO")


def test_score_classe_fraca_pesa_metade():
    stats = {"GERAL": _cel(0.0), "CALMO": _cel(30.0), "EVENTO": _cel(-30.0, fraca=True)}
    s, _ = score(stats, {"CALMO", "EVENTO"})
    assert s == pytest.approx((30.0 - 0.5 * 30.0) / 1.5)


def test_score_sem_classe_ativa_com_estatistica_usa_geral():
    assert score({"GERAL": _cel(7.0)}, {"CHOQUE_D1"}) == (7.0, "GERAL")


def test_score_sem_estatistica_e_none():
    assert score({}, {"CALMO"}) == (None, "sem estatistica")


def test_decidir_liga_por_score_ate_o_maximo(cfg):
    modos = {1: "auto", 2: "auto", 3: "auto"}
    scores = {1: 5.0, 2: 20.0, 3: 10.0}
    d = decidir(modos, scores, riscos={1: 100, 2: 100, 3: 100}, pl_dia={}, cfg=cfg)
    assert d[2] == (True, "") and d[3] == (True, "")
    assert d[1] == (False, "maximo de robos")


def test_decidir_respeita_55pct(cfg):
    modos = {1: "auto", 2: "auto"}
    d = decidir(modos, {1: 20.0, 2: 10.0}, riscos={1: 1000, 2: 500}, pl_dia={}, cfg=cfg)
    assert d[1] == (True, "") and d[2] == (False, "risco acima de 55%")


def test_decidir_score_negativo_ou_sem_estatistica_fica_fora(cfg):
    d = decidir({1: "auto", 2: "auto"}, {1: -3.0, 2: None}, riscos={1: 10, 2: 10}, pl_dia={}, cfg=cfg)
    assert d[1] == (False, "score negativo no tipo de dia")
    assert d[2] == (False, "sem estatistica")


def test_decidir_forcados_tem_prioridade(cfg):
    modos = {1: "auto", 2: "ligado", 3: "desligado"}
    d = decidir(modos, {1: 50.0, 2: -5.0, 3: 99.0}, riscos={1: 100, 2: 100, 3: 100}, pl_dia={}, cfg=cfg)
    assert d[2] == (True, "")
    assert d[3] == (False, "desligado")
    assert d[1] == (True, "")


def test_decidir_forcado_ainda_respeita_55pct(cfg):
    d = decidir({1: "ligado"}, {1: None}, riscos={1: 1500}, pl_dia={}, cfg=cfg)
    assert d[1] == (False, "risco acima de 55%")


def test_score_usa_probabilidades_da_analise_nas_classes_ex_post():
    stats = {"GERAL": _cel(0.0), "CALMO": _cel(10.0), "QUEDA_CONTINUA": _cel(-100.0), "LATERAL": _cel(40.0)}
    probs = {"QUEDA_CONTINUA": 0.25, "ALTA_CONTINUA": 0.0, "LATERAL": 0.75}
    s, classes = score(stats, {"CALMO"}, probs)
    # CALMO peso 1 (10), QUEDA 0,25 (-100), LATERAL 0,75 (40): (10 - 25 + 30) / 2 = 7,5
    assert s == pytest.approx(7.5) and classes == "CALMO, LATERAL, QUEDA_CONTINUA"


def test_score_sem_probabilidades_ignora_ex_post():
    stats = {"GERAL": _cel(0.0), "CALMO": _cel(10.0), "QUEDA_CONTINUA": _cel(-100.0)}
    assert score(stats, {"CALMO"}) == (10.0, "CALMO")
