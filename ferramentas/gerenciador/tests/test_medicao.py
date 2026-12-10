from datetime import date, datetime

import pytest

from gerente.diario import Diario, exportar_zip, importar_zip
from gerente.medicao import carregar_diarios, medir, resumo, vetos_do_diario


def _linha(motivo_3024, motivo_4023="", vetos=()):
    return {"tipo": "decisao", "hora": "2026-10-29T09:05:00",
            "analise": {"hora": "09:05", "vetos": [{"magic": m, "motivo": "x"} for m in vetos]},
            "robos": {"3024": {"efetivo": False, "motivo": motivo_3024},
                      "4023": {"efetivo": not motivo_4023, "motivo": motivo_4023}}}


def test_vetos_do_diario_pega_so_os_que_tiraram_o_robo():
    diarios = {"2026-10-29": [_linha("vetado pela analise: evento", vetos=[3024]),
                              _linha("vetado pela analise: evento", vetos=[3024]),     # repetido
                              _linha("risco acima de 55%")]}
    assert vetos_do_diario(diarios) == {("2026-10-29", 3024): "vetado pela analise: evento"}


def test_medir_e_resumo_separa_salvou_custou_e_sem_medida():
    vetos = {("2026-10-27", 3024): "v", ("2026-10-28", 3024): "v", ("2026-10-29", 4023): "v"}
    pl = {3024: {date(2026, 10, 27): -120.0, date(2026, 10, 28): 50.0}}
    m = medir(vetos, pl)
    assert [x["pl"] for x in m] == [-120.0, 50.0, None]
    r = resumo(m)
    assert r == {"vetos": 3, "medidos": 2, "sem_medida": 1, "salvou": 120.0, "custou": 50.0, "saldo": 70.0}


def test_carregar_diarios_junta_proprio_e_importados_sem_duplicar(tmp_path):
    prod = tmp_path / "prod"
    d = Diario(prod)
    robos = {"3024": {"modo": "auto", "score": 1.0, "efetivo": False, "motivo": "vetado pela analise: x", "pl_dia": 0}}
    d.registrar(datetime(2026, 10, 29, 9, 5), "ciclo", [], {"hora": "09:05", "vetos": [{"magic": 3024, "motivo": "x"}]},
                robos)
    lab = tmp_path / "lab"
    _, dados = exportar_zip(prod, "PROD", 1, datetime(2026, 10, 29, 18, 0))
    importar_zip(dados, lab)
    importar_zip(dados, lab)
    diarios = carregar_diarios(lab)
    assert vetos_do_diario(diarios) == {("2026-10-29", 3024): "vetado pela analise: x"}


def test_resumo_vazio():
    assert resumo([]) == {"vetos": 0, "medidos": 0, "sem_medida": 0, "salvou": 0.0, "custou": 0.0, "saldo": 0.0}


def test_pl_winr_por_magic_le_relatorio_e_tira_dia_podre(tmp_path):
    import json as _json
    from types import SimpleNamespace

    import openpyxl

    from gerente.config import Robo
    from gerente.medicao import pl_winr_por_magic

    wb = openpyxl.Workbook()
    ws = wb.active
    ws.append(["Transações"])
    ws.append(["Horário", "Oferta", "Ativo", "Tipo", "Direção", "Volume", "Preço", "Ordem", "Comissão", "Swap", "Lucro"])
    ws.append(["2026.10.28 10:00:00", 1, "WIN@R", "buy", "in", "1", 1, 1, 0, 0, 0.0])
    ws.append(["2026.10.28 10:30:00", 2, "WIN@R", "sell", "out", "1", 1, 2, 0, 0, -40.0])
    ws.append(["2026.10.05 10:14:44", 3, "WIN@R", "sell", "out", "1", 1, 3, 0, 0, 346.0])  # book podre
    wb.save(tmp_path / "CCIv24_GER_STOP0_rt.xlsx")
    (tmp_path / "CCIv24_GER_STOP0_rt.json").write_text(_json.dumps({"symbol": "WIN@R"}))
    cfg = SimpleNamespace(relatorios_winr=tmp_path, robos=(Robo("CCI v24", 3024, 100, tag="CCIv24"),
                                                           Robo("X", 1, 100, tag="")))
    pl = pl_winr_por_magic(cfg)
    assert pl == {3024: {date(2026, 10, 28): pytest.approx(-40.0 - 2 * 0.51)}}
