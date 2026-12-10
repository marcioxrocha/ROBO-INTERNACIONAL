import copy
import json
import zipfile
from datetime import datetime

import pytest

from gerente.pacote import carregar, exportar, importar, montar

ROBO = {"nome": "CCI v24", "set_sha256": "abc", "ex5_bytes": 123, "perda_max_dia": 241.08,
        "classes": {"GERAL": {"n": 50, "media": 10.0, "pct_neg": 40.0, "pior": -241.0, "fontes": {"demo": 9},
                              "fraca": False}}}


def _pacote():
    return montar({3024: copy.deepcopy(ROBO)}, {"periodos": {"WIN$": ["2021-10-28", "2026-10-27"]}},
                  agora=datetime(2026, 10, 28, 18, 40))


def test_montar_tem_formato_e_robos_por_magic_texto():
    p = _pacote()
    assert p["manifest"]["formato"] == 1
    assert p["manifest"]["gerado_em"] == "2026-10-28T18:40:00"
    assert p["robos"]["3024"]["perda_max_dia"] == 241.08


def test_exportar_e_importar_ida_e_volta(tmp_path):
    zip_ = exportar(_pacote(), tmp_path / "saida")
    assert zip_.name == "pacote_20261028_1840.zip"
    importado = importar(zip_, tmp_path / "dados")
    assert importado == _pacote()
    assert carregar(tmp_path / "dados") == _pacote()


def test_carregar_sem_pacote_e_none(tmp_path):
    assert carregar(tmp_path) is None


def test_importar_zip_invalido_nao_apaga_o_atual(tmp_path):
    importar(exportar(_pacote(), tmp_path), tmp_path / "dados")
    ruim = tmp_path / "ruim.zip"
    ruim.write_bytes(b"isto nao e zip")
    with pytest.raises(ValueError, match="pacote"):
        importar(ruim, tmp_path / "dados")
    assert carregar(tmp_path / "dados") == _pacote()


def test_importar_formato_desconhecido_falha(tmp_path):
    z = tmp_path / "x.zip"
    with zipfile.ZipFile(z, "w") as f:
        f.writestr("manifest.json", json.dumps({"formato": 99}))
        f.writestr("estatisticas.json", json.dumps({}))
    with pytest.raises(ValueError, match="formato"):
        importar(z, tmp_path / "dados")


def test_importar_robo_sem_classes_falha(tmp_path):
    p = _pacote()
    del p["robos"]["3024"]["classes"]
    with pytest.raises(ValueError, match="3024"):
        importar(exportar(p, tmp_path), tmp_path / "dados")


# ---- revisão da fase 2 -------------------------------------------------------
@pytest.mark.parametrize("estrago", [
    lambda p: p.__setitem__("manifest", []),
    lambda p: p.__setitem__("robos", []),
    lambda p: p["robos"]["3024"].__setitem__("perda_max_dia", "x"),
    lambda p: p["robos"]["3024"].__setitem__("perda_max_dia", -5),
    lambda p: p["robos"]["3024"]["classes"].__setitem__("NORMAL", {}),
    lambda p: p["robos"]["3024"]["classes"]["GERAL"].__setitem__("media", "muito"),
])
def test_importar_recusa_esquema_errado(tmp_path, estrago):
    p = _pacote()
    estrago(p)
    z = tmp_path / "x.zip"
    with zipfile.ZipFile(z, "w") as f:
        f.writestr("manifest.json", json.dumps(p["manifest"]))
        f.writestr("estatisticas.json", json.dumps(p["robos"]))
    with pytest.raises(ValueError):
        importar(z, tmp_path / "dados")


def test_importar_recusa_zip_que_descompacta_demais(tmp_path):
    z = tmp_path / "bomba.zip"
    with zipfile.ZipFile(z, "w", zipfile.ZIP_DEFLATED) as f:
        f.writestr("manifest.json", json.dumps({"formato": 1, "gerado_em": "2026-10-28T18:40:00"}))
        f.writestr("estatisticas.json", " " * (25 * 1024 * 1024))
    with pytest.raises(ValueError, match="grande"):
        importar(z, tmp_path / "dados")
