from datetime import date, timedelta

from gerente.classes import Barra, LimiaresClasses, classes_do_dia, rotulo_ex_post

L = LimiaresClasses()
D0 = date(2026, 9, 1)


def _serie(n=25, preco=100000.0, rng_pct=1.0):
    """n barras planas: abre=fecha=preco, range = rng_pct% do preco."""
    r = preco * rng_pct / 100
    return [Barra(D0 + timedelta(days=i), preco, preco + r / 2, preco - r / 2, preco) for i in range(n)]


def _troca(barras, i, **k):
    b = barras[i]
    barras[i] = Barra(b.data, k.get("abertura", b.abertura), k.get("maxima", b.maxima),
                      k.get("minima", b.minima), k.get("fechamento", b.fechamento))


def test_choque_d1_por_queda_do_win_e_alta_do_dolar():
    win, wdo = _serie(), _serie(preco=5000.0)
    _troca(win, 23, fechamento=97900.0, minima=97800.0)      # ontem -2,1%
    _troca(wdo, 23, fechamento=5060.0, maxima=5070.0)        # ontem +1,2%
    c = classes_do_dia(win, wdo, win[24].data, set(), L)
    assert "CHOQUE_D1" in c


def test_choque_d1_por_range_de_4pct():
    win, wdo = _serie(), _serie(preco=5000.0)
    _troca(win, 23, maxima=102100.0, minima=97900.0)         # range 4,2%
    assert "CHOQUE_D1" in classes_do_dia(win, wdo, win[24].data, set(), L)


def test_choque_d2():
    win, wdo = _serie(), _serie(preco=5000.0)
    _troca(win, 22, fechamento=96500.0, minima=96000.0)      # anteontem -3,5%
    _troca(win, 23, abertura=96500.0, fechamento=96500.0, maxima=97000.0, minima=96000.0)  # ontem parado
    c = classes_do_dia(win, wdo, win[24].data, set(), L)
    assert "CHOQUE_D2" in c and "CHOQUE_D1" not in c


def test_calmo_normal_volatil_pela_mediana_de_20_dias():
    win, wdo = _serie(rng_pct=1.0), _serie(preco=5000.0)
    _troca(win, 23, maxima=100350.0, minima=99650.0)         # range 0,7 da mediana
    assert "CALMO" in classes_do_dia(win, wdo, win[24].data, set(), L)
    _troca(win, 23, maxima=100700.0, minima=99300.0)         # 1,4x
    assert "VOLATIL" in classes_do_dia(win, wdo, win[24].data, set(), L)
    _troca(win, 23, maxima=100500.0, minima=99500.0)         # 1,0x
    assert "NORMAL" in classes_do_dia(win, wdo, win[24].data, set(), L)


def test_gap_baixa_alta_e_sem_gap():
    win, wdo = _serie(), _serie(preco=5000.0)
    _troca(win, 24, abertura=98800.0)
    assert "GAP_BAIXA" in classes_do_dia(win, wdo, win[24].data, set(), L)
    _troca(win, 24, abertura=101200.0)
    assert "GAP_ALTA" in classes_do_dia(win, wdo, win[24].data, set(), L)
    _troca(win, 24, abertura=100100.0)
    assert "SEM_GAP" in classes_do_dia(win, wdo, win[24].data, set(), L)


def test_sem_barra_de_hoje_nao_tem_classe_de_gap():
    win, wdo = _serie(), _serie(preco=5000.0)
    hoje = win[-1].data + timedelta(days=1)
    c = classes_do_dia(win, wdo, hoje, set(), L)
    assert not c & {"GAP_BAIXA", "GAP_ALTA", "SEM_GAP"}
    assert "NORMAL" in c  # usa a última barra fechada como "ontem"


def test_evento_do_calendario():
    win, wdo = _serie(), _serie(preco=5000.0)
    assert "EVENTO" in classes_do_dia(win, wdo, win[24].data, {win[24].data}, L)
    assert "EVENTO" not in classes_do_dia(win, wdo, win[24].data, set(), L)


def test_historico_curto_nao_classifica_volatilidade():
    win, wdo = _serie(n=5), _serie(n=5, preco=5000.0)
    c = classes_do_dia(win, wdo, win[4].data, set(), L)
    assert not c & {"CALMO", "NORMAL", "VOLATIL"}


def test_rotulo_ex_post():
    win = _serie()
    _troca(win, 24, fechamento=97900.0)
    assert rotulo_ex_post(win, win[24].data) == "QUEDA_CONTINUA"
    _troca(win, 24, fechamento=102100.0)
    assert rotulo_ex_post(win, win[24].data) == "ALTA_CONTINUA"
    _troca(win, 24, fechamento=100500.0)
    assert rotulo_ex_post(win, win[24].data) == "LATERAL"
    assert rotulo_ex_post(win, D0 - timedelta(days=1)) is None
