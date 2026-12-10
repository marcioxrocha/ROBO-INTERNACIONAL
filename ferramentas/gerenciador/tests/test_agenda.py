from datetime import datetime, time

from gerente.agenda import Evento, consulta_devida, em_janela_de_evento

D = datetime(2026, 10, 29)
FED = Evento(D.replace(hour=15), "Fed")
FIM = time(17, 0)


def _h(hh, mm):
    return D.replace(hour=hh, minute=mm)


def test_antes_das_0840_nada():
    assert consulta_devida(_h(8, 39), [FED], [], 10, FIM) is None


def test_0840_pre_abertura_e_depois_ja_feita():
    assert consulta_devida(_h(8, 40), [FED], [], 10, FIM) == "pre-abertura"
    assert consulta_devida(_h(8, 50), [FED], [_h(8, 40)], 10, FIM) is None


def test_0905_gap():
    assert consulta_devida(_h(9, 6), [FED], [_h(8, 40)], 10, FIM) == "gap"


def test_iniciou_tarde_faz_so_a_mais_recente():
    assert consulta_devida(_h(10, 0), [FED], [], 10, FIM) == "gap"


def test_antes_e_depois_do_evento():
    feitas = [_h(8, 40), _h(9, 5)]
    assert consulta_devida(_h(14, 44), [FED], feitas, 10, FIM) is None
    assert consulta_devida(_h(14, 45), [FED], feitas, 10, FIM) == "antes de Fed"
    feitas.append(_h(14, 45))
    assert consulta_devida(_h(15, 15), [FED], feitas, 10, FIM) == "depois de Fed"


def test_teto_diario():
    feitas = [_h(8, 40)] * 10
    assert consulta_devida(_h(9, 6), [FED], feitas, 10, FIM) is None


def test_depois_do_fim_nao_consulta():
    late = Evento(D.replace(hour=17, minute=30), "tarde")
    assert consulta_devida(_h(17, 15), [late], [_h(8, 40), _h(9, 5)], 10, FIM) is None


def test_janela_de_evento():
    assert em_janela_de_evento(_h(14, 44), [FED]) is None
    assert em_janela_de_evento(_h(14, 45), [FED]) == FED
    assert em_janela_de_evento(_h(15, 15), [FED]) == FED
    assert em_janela_de_evento(_h(15, 16), [FED]) is None
