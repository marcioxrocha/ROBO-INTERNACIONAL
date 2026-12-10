import json
import threading
import urllib.error
import urllib.request
from pathlib import Path

import pytest

from gerente.config import Config, Robo
from gerente.nucleo import Gerente
from gerente.servidor import criar_servidor

ROBOS = tuple(Robo(f"R{i}", m, 100) for i, m in enumerate((3024, 4023, 4024, 16034, 17013, 2003)))


@pytest.fixture
def srv(tmp_path):
    cfg = Config(papel="LAB", login=1, capital=2600.0, risco_max_pct=0.55, max_robos=4, porta=0,
                 pasta_common=tmp_path / "common", pasta_dados=tmp_path / "dados",
                 heartbeat_intervalo_s=5, status_max_idade_s=180, robos=ROBOS)
    g = Gerente(cfg)
    g.ciclo()
    from gerente.config import config_para_dict, dict_para_toml
    caminho_cfg = tmp_path / "config.toml"
    caminho_cfg.write_text(dict_para_toml(config_para_dict(cfg)), encoding="utf-8")
    s = criar_servidor(g, 0, caminho_config=caminho_cfg)
    s.gerente_teste = g
    t = threading.Thread(target=s.serve_forever, daemon=True)
    t.start()
    yield s
    s.shutdown()
    s.server_close()


def _url(s, caminho):
    return f"http://127.0.0.1:{s.server_address[1]}{caminho}"


def get(s, caminho):
    with urllib.request.urlopen(_url(s, caminho)) as r:
        return json.loads(r.read())


def get_text(s, caminho):
    with urllib.request.urlopen(_url(s, caminho)) as r:
        return r.read().decode("utf-8")


def post(s, caminho):
    req = urllib.request.Request(_url(s, caminho), data=b"", method="POST", headers={"X-Gerente": "1"})
    try:
        with urllib.request.urlopen(req) as r:
            return r.status, json.loads(r.read())
    except urllib.error.HTTPError as e:
        return e.code, None


def test_estado_responde_json_com_seis_robos(srv):
    assert len(get(srv, "/api/estado")["robos"]) == 6


def test_ligar_magic_desconhecido_404(srv):
    assert post(srv, "/api/robo/999/ligar")[0] == 404


def test_ligar_retorna_ok_e_motivo(srv):
    status, corpo = post(srv, "/api/robo/3024/ligar")
    assert status == 200 and corpo == {"ok": True, "motivo": ""}


def test_desligar(srv):
    post(srv, "/api/robo/3024/ligar")
    assert post(srv, "/api/robo/3024/desligar")[0] == 200
    r = next(x for x in get(srv, "/api/estado")["robos"] if x["magic"] == 3024)
    assert r["desejado"] is False


def test_parar_e_retomar(srv):
    post(srv, "/api/parar")
    assert get(srv, "/api/estado")["parado"] is True
    post(srv, "/api/retomar")
    assert get(srv, "/api/estado")["parado"] is False


def test_atualizar(srv):
    assert post(srv, "/api/atualizar")[0] == 200


def test_painel_html_tem_botoes(srv):
    html = get_text(srv, "/")
    assert "Parar tudo" in html and "Atualizar" in html and "Pacote" in html


def test_rota_inexistente_404(srv):
    assert post(srv, "/api/nada")[0] == 404


def test_so_escuta_localhost(srv):
    assert srv.server_address[0] == "127.0.0.1"


# ---- fase 2 ------------------------------------------------------------------
from gerente.pacote import exportar, montar, salvar  # noqa: E402


def _post_bytes(s, caminho, corpo):
    req = urllib.request.Request(_url(s, caminho), data=corpo, method="POST",
                                 headers={"Content-Type": "application/zip", "X-Gerente": "1"})
    try:
        with urllib.request.urlopen(req) as r:
            return r.status, json.loads(r.read())
    except urllib.error.HTTPError as e:
        return e.code, json.loads(e.read() or b"{}")


def _pac():
    return montar({3024: {"nome": "R0", "set_sha256": "", "ex5_bytes": 0, "perda_max_dia": 10.0,
                          "classes": {"GERAL": {"n": 50, "media": 5.0, "pct_neg": 1.0, "pior": -1.0,
                                                "fontes": {}, "fraca": False}}}}, {"origem": "LAB"})


def test_modo_do_robo(srv):
    assert post(srv, "/api/robo/3024/modo/desligado")[0] == 200
    r = next(x for x in get(srv, "/api/estado")["robos"] if x["magic"] == 3024)
    assert r["modo"] == "desligado"
    assert post(srv, "/api/robo/3024/modo/talvez")[0] == 400


def test_exportar_sem_pacote_404(srv):
    with pytest.raises(urllib.error.HTTPError) as e:
        urllib.request.urlopen(_url(srv, "/api/pacote/exportar"))
    assert e.value.code == 404


def test_importar_e_exportar_pacote(srv, tmp_path):
    zip_ = exportar(_pac(), tmp_path)
    status, corpo = _post_bytes(srv, "/api/pacote/importar", zip_.read_bytes())
    assert status == 200 and corpo["ok"] is True
    assert get(srv, "/api/estado")["pacote"]["origem"] == "LAB"
    with urllib.request.urlopen(_url(srv, "/api/pacote/exportar")) as r:
        assert r.headers["Content-Type"] == "application/zip"
        assert r.headers["Content-Disposition"].startswith("attachment; filename=pacote_")
        assert r.read()[:2] == b"PK"


def test_importar_lixo_400(srv):
    status, corpo = _post_bytes(srv, "/api/pacote/importar", b"lixo")
    assert status == 400 and "pacote" in corpo["erro"]


def test_gerar_pacote_sem_gerador_400(srv):
    assert post(srv, "/api/pacote/gerar")[0] == 400


def test_painel_tem_modo_classes_e_pacote(srv):
    html = get_text(srv, "/")
    for trecho in ('id="sel-modo"', 'id="classes"', 'id="btn-gerar"', 'id="btn-exportar"', 'id="arq-pacote"', "Score"):
        assert trecho in html, trecho



# ---- revisão da fase 2: só a própria tela pode mandar comandos -------------------
def _status_de(req):
    try:
        with urllib.request.urlopen(req) as r:
            return r.status
    except urllib.error.HTTPError as e:
        return e.code


def test_post_sem_cabecalho_da_tela_e_recusado(srv):
    req = urllib.request.Request(_url(srv, "/api/robo/3024/modo/ligado"), data=b"", method="POST")
    assert _status_de(req) == 403


def test_post_com_origem_estranha_e_recusado(srv):
    req = urllib.request.Request(_url(srv, "/api/parar"), data=b"", method="POST",
                                 headers={"X-Gerente": "1", "Origin": "http://site-malicioso.com"})
    assert _status_de(req) == 403


def test_host_estranho_e_recusado_ate_no_get(srv):
    req = urllib.request.Request(_url(srv, "/api/estado"), headers={"Host": "malicioso.com"})
    assert _status_de(req) == 403


def _post_json(s, caminho, corpo):
    req = urllib.request.Request(_url(s, caminho), data=json.dumps(corpo).encode(), method="POST",
                                 headers={"Content-Type": "application/json", "X-Gerente": "1"})
    try:
        with urllib.request.urlopen(req) as r:
            return r.status, json.loads(r.read())
    except urllib.error.HTTPError as e:
        return e.code, json.loads(e.read() or b"{}")


def test_salvar_nome_do_modelo_pela_tela(srv):
    assert _post_json(srv, "/api/analise/modelo", {"modelo": "deepseek-reasoner"})[0] == 200
    assert get(srv, "/api/estado")["analise"]["modelo"] == "deepseek-reasoner"
    assert _post_json(srv, "/api/analise/modelo", {"modelo": ""})[0] == 400


def test_painel_tem_bloco_da_analise(srv):
    html = get_text(srv, "/")
    for trecho in ('id="analise"', 'id="inp-modelo"', 'id="btn-modelo"', 'id="eventos"'):
        assert trecho in html, trecho


def test_exportar_e_importar_diario(srv, tmp_path):
    from gerente.diario import Diario
    from datetime import datetime as _dt
    Diario(srv.gerente_teste.cfg.pasta_dados).registrar(_dt(2026, 10, 29, 9, 0), "ciclo", [], None,
                                                        {"3024": {"efetivo": True, "motivo": ""}})
    req = urllib.request.Request(_url(srv, "/api/diario/exportar"))
    with urllib.request.urlopen(req) as r:
        assert r.headers["Content-Type"] == "application/zip"
        dados = r.read()
    status, corpo = _post_bytes(srv, "/api/diario/importar", dados)
    assert status == 200 and corpo["dias"] >= 1   # o ciclo do servidor tambem grava o dia de hoje
    assert _post_bytes(srv, "/api/diario/importar", b"lixo")[0] == 400


def test_vetos_medidos_responde(srv):
    r = get(srv, "/api/vetos")
    assert r["resumo"]["vetos"] == 0


def test_painel_tem_bloco_do_diario(srv):
    html = get_text(srv, "/")
    for trecho in ('id="btn-exp-diario"', 'id="arq-diario"', 'id="vetos"'):
        assert trecho in html, trecho


def test_liberar_vetos_pela_tela(srv):
    assert post(srv, "/api/analise/liberar-vetos")[0] == 200
    assert 'id="btn-liberar"' in get_text(srv, "/")



# ---- configuração pela tela ----------------------------------------------------------
def test_ler_e_salvar_config_pela_tela(srv):
    d = get(srv, "/api/config")["config"]
    assert d["max_robos"] == 4 and len(d["robo"]) == 6
    d["max_robos"] = 2
    d["porta"] = 9999
    status, corpo = _post_json(srv, "/api/config", d)
    assert status == 200 and corpo["reiniciar"] == ["porta"]
    assert get(srv, "/api/estado")["max_robos"] == 2


def test_salvar_config_invalida_400(srv):
    d = get(srv, "/api/config")["config"]
    d["robo"][1]["magic"] = d["robo"][0]["magic"]
    status, corpo = _post_json(srv, "/api/config", d)
    assert status == 400 and "magic duplicado" in corpo["erro"]


def test_painel_tem_tela_de_configuracoes(srv):
    html = get_text(srv, "/")
    for trecho in ('id="config"', 'id="btn-salvar-config"', 'id="btn-add-robo"'):
        assert trecho in html, trecho


def test_painel_escapa_texto_dinamico():
    from pathlib import Path
    html = (Path(__file__).resolve().parents[1] / "gerente" / "web" / "painel.html").read_text(encoding="utf-8")
    assert "function esc(" in html
    for cru in ("${a.erro}", "${a.resultado.justificativa}", "${r.motivo}", "${a}</li>", "<td>${r.nome}"):  # aviso() usa textContent
        assert cru not in html, cru
