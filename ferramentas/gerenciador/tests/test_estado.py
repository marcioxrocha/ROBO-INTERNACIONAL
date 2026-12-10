import json

import pytest

from gerente.config import Robo
from gerente.estado import StatusRobo, ler_conta, ler_status, validar

CAMINHO_OK = r"C:\MQL5\Experts\ROBOS\GERENCIAVEIS\CCI - v24\estrategia\CCI.ex5"


def _status(**k) -> StatusRobo:
    base = dict(magic=3024, programa="CCI v24", caminho=CAMINHO_OK, stop_diario=0.0,
                pl_realizado=-20.0, pl_aberto=5.0, posicoes=1, pendentes=0, pode_entrar=True,
                motivo_bloqueio="", stop_atingido=False, ts=1000.0)
    base.update(k)
    return StatusRobo(**base)


def test_le_status_completo(tmp_path):
    st = _status()
    (tmp_path / "status_3024.json").write_text(json.dumps(st.__dict__))
    lido = ler_status(tmp_path, 3024)
    assert lido == st
    assert lido.pl_dia == pytest.approx(-15.0)


def test_status_ausente_vira_none(tmp_path):
    assert ler_status(tmp_path, 3024) is None


def test_status_malformado_vira_none(tmp_path):
    (tmp_path / "status_3024.json").write_text('{"magic": 3024, "pl_rea')
    assert ler_status(tmp_path, 3024) is None


def test_conta_soma_pl_por_magic(tmp_path):
    conta = {"login": 1, "servidor": "X", "saldo": 2600, "patrimonio": 2595, "margem": 0, "ts": 1000,
             "posicoes": [{"magic": 3024, "simbolo": "WINZ26", "tipo": "buy", "volume": 1, "lucro": -5.0}],
             "deals_hoje": [{"magic": 3024, "lucro": -30.0, "hora": 1}, {"magic": 3024, "lucro": 10.0, "hora": 2},
                            {"magic": 4023, "lucro": 7.0, "hora": 3}]}
    (tmp_path / "conta.json").write_text(json.dumps(conta))
    c = ler_conta(tmp_path)
    assert c.pl_dia_por_magic[3024] == pytest.approx(-25.0)
    assert c.pl_dia_por_magic[4023] == pytest.approx(7.0)
    assert c.magics_com_posicao == {3024}


def test_conta_malformada_vira_none(tmp_path):
    (tmp_path / "conta.json").write_text("{")
    assert ler_conta(tmp_path) is None


def test_validar_ok():
    st = _status()
    assert validar(Robo("CCI v24", 3024, 100), st, st.ts, 180) == (True, "")


def test_stop_gerente_padrao_e_zero():
    assert Robo("CCI v24", 3024, 100).stop_gerente == 0


def test_validar_sem_status():
    assert validar(Robo("CCI v24", 3024, 100), None, 0, 180) == (False, "sem status")


def test_validar_caminho_fora_de_gerenciaveis():
    st = _status(caminho=r"C:\MQL5\Experts\ROBOS\HOMOLOG\CCI - v24\estrategia\CCI.ex5")
    assert validar(Robo("CCI v24", 3024, 100), st, st.ts, 180) == (False, "fora de GERENCIAVEIS")


def test_validar_stop_divergente():
    st = _status(stop_diario=250)
    assert validar(Robo("CCI v24", 3024, 100), st, st.ts, 180) == (False, "stop diferente do cadastro")


def test_validar_compara_com_stop_gerente_e_nao_com_risco():
    st = _status(stop_diario=0)
    assert validar(Robo("CCI v24", 3024, 100, stop_gerente=0), st, st.ts, 180) == (True, "")


def test_validar_status_velho():
    st = _status(ts=1000)
    assert validar(Robo("CCI v24", 3024, 100), st, 1000 + 181, 180) == (False, "status velho")


def test_status_antigo_sem_dia_e_instancia_ainda_le(tmp_path):
    d = {k: v for k, v in _status().__dict__.items() if k not in ("dia", "instancia")}
    (tmp_path / "status_3024.json").write_text(json.dumps(d))
    st = ler_status(tmp_path, 3024)
    assert st is not None and st.dia == "" and st.instancia == ""


def test_conta_conta_posicoes_por_magic(tmp_path):
    conta = {"login": 1, "servidor": "X", "saldo": 1, "patrimonio": 1, "margem": 0, "ts": 1,
             "posicoes": [{"magic": 3024, "lucro": 1.0}, {"magic": 3024, "lucro": 2.0}], "deals_hoje": []}
    (tmp_path / "conta.json").write_text(json.dumps(conta))
    assert ler_conta(tmp_path).posicoes_por_magic == {3024: 2}
