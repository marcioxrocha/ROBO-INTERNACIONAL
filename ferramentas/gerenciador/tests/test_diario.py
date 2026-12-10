import json
import zipfile
from datetime import datetime

import pytest

from gerente.diario import Diario, exportar_zip, importar_zip, ler_dia


def _robos(efetivo=True, motivo=""):
    return {"3024": {"modo": "auto", "score": 10.0, "efetivo": efetivo, "motivo": motivo, "pl_dia": -5.0}}


def test_registra_so_quando_a_decisao_muda(tmp_path):
    d = Diario(tmp_path)
    agora = datetime(2026, 10, 29, 9, 0)
    assert d.registrar(agora, "ciclo", ["CALMO"], None, _robos()) is True
    assert d.registrar(agora.replace(second=2), "ciclo", ["CALMO"], None, _robos()) is False
    assert d.registrar(agora.replace(minute=1), "ciclo", ["CALMO"], None, _robos(False, "risco acima de 55%")) is True
    linhas = ler_dia(tmp_path, "2026-10-29")
    assert len(linhas) == 2 and linhas[1]["robos"]["3024"]["motivo"] == "risco acima de 55%"


def test_mudanca_so_de_pl_nao_gera_linha(tmp_path):
    d = Diario(tmp_path)
    r = _robos()
    d.registrar(datetime(2026, 10, 29, 9, 0), "ciclo", [], None, r)
    r["3024"]["pl_dia"] = -50.0
    assert d.registrar(datetime(2026, 10, 29, 9, 1), "ciclo", [], None, r) is False


def test_analise_vai_resumida_e_sem_segredos(tmp_path):
    d = Diario(tmp_path)
    analise = {"hora": "08:40", "motivo": "pre-abertura", "modelo": "m", "probabilidades": {"LATERAL": 1.0},
               "vetos": [{"magic": 3024, "motivo": "x"}], "justificativa": "j", "surpresa_evento": False,
               "Authorization": "Bearer segredo"}
    d.registrar(datetime(2026, 10, 29, 9, 0), "ciclo", [], analise, _robos())
    linha = ler_dia(tmp_path, "2026-10-29")[0]
    assert linha["analise"]["vetos"] == [{"magic": 3024, "motivo": "x"}]
    assert "segredo" not in json.dumps(linha)


def test_fechamento_uma_vez_por_dia_mesmo_reiniciando(tmp_path):
    Diario(tmp_path).fechar_dia("2026-10-29", {3024: -12.5})
    Diario(tmp_path).fechar_dia("2026-10-29", {3024: -99.0})   # outro processo, mesmo dia
    fech = [l for l in ler_dia(tmp_path, "2026-10-29") if l["tipo"] == "fechamento"]
    assert len(fech) == 1 and fech[0]["pl_por_magic"] == {"3024": -12.5}


def test_reinicio_continua_no_mesmo_arquivo(tmp_path):
    Diario(tmp_path).registrar(datetime(2026, 10, 29, 9, 0), "ciclo", [], None, _robos())
    Diario(tmp_path).registrar(datetime(2026, 10, 29, 9, 5), "ciclo", [], None, _robos(False, "x"))
    assert len(ler_dia(tmp_path, "2026-10-29")) == 2


def test_linha_quebrada_e_pulada(tmp_path):
    d = Diario(tmp_path)
    d.registrar(datetime(2026, 10, 29, 9, 0), "ciclo", [], None, _robos())
    with open(tmp_path / "diario" / "2026-10-29.jsonl", "a", encoding="utf-8") as f:
        f.write('{"tipo": "decisao", "quebr\n')
    assert len(ler_dia(tmp_path, "2026-10-29")) == 1


def test_exportar_e_importar_idempotente(tmp_path):
    origem = tmp_path / "prod"
    Diario(origem).registrar(datetime(2026, 10, 29, 9, 0), "ciclo", [], None, _robos())
    nome, dados = exportar_zip(origem, "PROD", 123, datetime(2026, 10, 29, 18, 0))
    assert nome == "diario_PROD_123_20261029_1800.zip"
    lab = tmp_path / "lab"
    assert importar_zip(dados, lab) == ("PROD_123", 1)
    assert importar_zip(dados, lab) == ("PROD_123", 1)
    assert len(ler_dia(lab / "diarios_importados" / "PROD_123", "2026-10-29", raiz_diario=False)) == 1


def test_importar_zip_invalido(tmp_path):
    with pytest.raises(ValueError):
        importar_zip(b"lixo", tmp_path)
    ruim = tmp_path / "r.zip"
    with zipfile.ZipFile(ruim, "w") as z:
        z.writestr("../../fora.jsonl", "{}")
    with pytest.raises(ValueError):
        importar_zip(ruim.read_bytes(), tmp_path)
