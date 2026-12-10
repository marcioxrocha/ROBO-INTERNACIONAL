from datetime import date, datetime

import openpyxl
import pytest

from gerente.risco_dados import (Deal, calcular, deals_de_resposta_mcp, deals_do_xlsx, perda_max_dia,
                                 perdas_diarias)


def test_perdas_diarias_desconta_custo_por_contrato_e_lado():
    deals = [Deal(datetime(2026, 10, 1, 10), 0.0, 1), Deal(datetime(2026, 10, 1, 11), -100.0, 1),
             Deal(datetime(2026, 10, 2, 10), 0.0, 2), Deal(datetime(2026, 10, 2, 12), 50.0, 2)]
    d = perdas_diarias(deals)
    assert d[date(2026, 10, 1)] == pytest.approx(-100.0 - 2 * 0.51)
    assert d[date(2026, 10, 2)] == pytest.approx(50.0 - 4 * 0.51)


def test_perda_max_dia_e_o_pior_dia():
    assert perda_max_dia({date(2026, 1, 1): -80.0, date(2026, 1, 2): 300.0, date(2026, 1, 3): -250.5}) == 250.5


def test_perda_max_dia_sem_perda_e_zero():
    assert perda_max_dia({date(2026, 1, 1): 10.0}) == 0.0
    assert perda_max_dia({}) == 0.0


def _xlsx(caminho):
    wb = openpyxl.Workbook()
    ws = wb.active
    ws.append(["Relatório do Testador de Estratégia"])
    ws.append(["Transações"])
    ws.append(["Horário", "Oferta", "Ativo", "Tipo", "Direção", "Volume", "Preço", "Ordem", "Comissão", "Swap",
               "Lucro", "Saldo", "Comentário"])
    ws.append(["2026.01.02 00:00:00", 1, None, "balance", None, None, None, None, 0, 0, 2600.0, 2600.0, None])
    ws.append(["2026.01.02 09:57:40", 2, "WIN$", "sell", "in", "1", 182410, 2, 0.0, 0.0, 0.0, 2600.0, "VENDA"])
    ws.append(["2026.01.02 10:30:40", 3, "WIN$", "buy", "out", "1", 182570, 3, -1.0, 0.0, -32.0, 2567.0, "sl"])
    ws.append([None])
    wb.save(caminho)


def test_le_deals_do_xlsx_do_tester(tmp_path):
    _xlsx(tmp_path / "r.xlsx")
    deals = deals_do_xlsx(tmp_path / "r.xlsx")
    assert deals == [Deal(datetime(2026, 1, 2, 9, 57, 40), 0.0, 1.0), Deal(datetime(2026, 1, 2, 10, 30, 40), -33.0, 1.0)]


def test_deals_de_resposta_mcp_filtra_magic():
    hist = {"deals": [
        {"open_time": "2026-10-28T09:02:23", "volume": 1, "profit": 0.0, "magic_number": 3024},
        {"open_time": "2026-10-28T09:05:00", "volume": 1, "profit": -40.0, "magic_number": 3024},
        {"open_time": "2026-10-28T09:06:00", "volume": 1, "profit": -999.0, "magic_number": 4023},
        {"deal_id": "7", "action": "balance", "profit": 1000.0},
    ]}
    assert deals_de_resposta_mcp(hist, 3024) == [Deal(datetime(2026, 10, 28, 9, 2, 23), 0.0, 1.0),
                                                 Deal(datetime(2026, 10, 28, 9, 5), -40.0, 1.0)]


def test_calcular_usa_o_pior_dia_entre_as_fontes():
    fontes = {
        "WIN$ OHLC": [Deal(datetime(2026, 3, 1, 10), -200.0, 1)],
        "demo": [Deal(datetime(2026, 10, 1, 10), -350.0, 1)],
        "WIN@R": [],
    }
    r = calcular(fontes)
    assert r["perda_max_dia"] == pytest.approx(350.51)
    assert r["fontes"]["demo"]["dias"] == 1
    assert r["fontes"]["demo"]["data_pior"] == "2026-10-01"
    assert r["fontes"]["WIN@R"]["dias"] == 0
