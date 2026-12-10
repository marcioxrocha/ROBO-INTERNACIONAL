from pathlib import Path

import pytest

from gerente.config import Config
from gerente.risco import ItemRisco, orcamento_usado, pode_ligar, quem_desligar

STOPS = [(3024, 100), (4023, 250), (4024, 250), (16034, 130), (17013, 109), (2003, 250)]


@pytest.fixture
def cfg():
    return Config(papel="LAB", login=1, capital=2600.0, risco_max_pct=0.55, max_robos=4, porta=0,
                  pasta_common=Path("."), pasta_dados=Path("."), heartbeat_intervalo_s=5,
                  status_max_idade_s=180, robos=())


def test_seis_ligados_sem_perda_soma_stops():
    itens = [ItemRisco(m, True, s, 0) for m, s in STOPS]
    assert orcamento_usado(itens) == pytest.approx(1089.0)


def test_desligado_com_posicao_ainda_conta_perda():
    itens = [ItemRisco(1, False, 250, -300.0), ItemRisco(2, True, 250, 0)]
    assert orcamento_usado(itens) == pytest.approx(550.0)


def test_ligado_perdendo_mais_que_o_stop_conta_a_perda():
    assert orcamento_usado([ItemRisco(1, True, 100, -180.0)]) == pytest.approx(180.0)


def test_lucro_de_um_nao_compensa_perda_de_outro():
    itens = [ItemRisco(1, True, 100, +500.0), ItemRisco(2, True, 100, -150.0)]
    assert orcamento_usado(itens) == pytest.approx(250.0)


def test_pode_ligar_dentro_do_limite(cfg):
    itens = [ItemRisco(1, True, 250, 0), ItemRisco(2, False, 250, 0)]
    assert pode_ligar(itens, 2, cfg) == (True, "")


def test_pode_ligar_recusa_quinto_com_max_4(cfg):
    itens = [ItemRisco(m, True, 100, 0) for m in (1, 2, 3, 4)] + [ItemRisco(5, False, 100, 0)]
    assert pode_ligar(itens, 5, cfg) == (False, "maximo de robos")


def test_pode_ligar_recusa_acima_de_1430(cfg):
    itens = [ItemRisco(1, True, 250, -1200.0), ItemRisco(2, False, 250, 0)]
    assert pode_ligar(itens, 2, cfg) == (False, "risco acima de 55%")


def test_quem_desligar_tira_o_mais_recente_ate_caber(cfg):
    itens = [ItemRisco(1, True, 250, -1000.0), ItemRisco(2, True, 250, 0), ItemRisco(3, True, 250, 0)]
    assert quem_desligar(itens, [1, 2, 3], cfg) == [3]


def test_quem_desligar_nada_quando_cabe(cfg):
    itens = [ItemRisco(m, True, s, 0) for m, s in STOPS]
    assert quem_desligar(itens, [m for m, _ in STOPS], cfg) == []
