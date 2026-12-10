from pathlib import Path

import pytest

from gerente.config import carregar_config

RAIZ = Path(__file__).resolve().parents[1]


def _toml(pasta: Path, papel="LAB", pasta_common="x", robos=(("CCI v24", 3024, 100),)) -> Path:
    linhas = [
        f'papel = "{papel}"',
        "login = 123",
        "capital = 2600.0",
        "risco_max_pct = 0.55",
        "max_robos = 4",
        "porta = 8765",
        f'pasta_common = "{pasta_common}"',
        'pasta_dados = "dados"',
        "heartbeat_intervalo_s = 5",
        "status_max_idade_s = 180",
    ]
    for nome, magic, stop in robos:
        linhas += ["[[robo]]", f'nome = "{nome}"', f"magic = {magic}", f"stop_diario = {stop}"]
    caminho = pasta / "cfg.toml"
    caminho.write_text("\n".join(linhas), encoding="utf-8")
    return caminho


def test_carrega_exemplo_com_seis_robos():
    cfg = carregar_config(RAIZ / "config.exemplo.toml")
    assert [r.magic for r in cfg.robos] == [3024, 4023, 4024, 16034, 17013, 2003]
    assert {r.magic: r.stop_diario for r in cfg.robos}[17013] == 109
    assert cfg.limite_risco == pytest.approx(1430.0)
    assert cfg.max_robos == 4 and cfg.papel == "LAB"


def test_pasta_common_vazia_usa_appdata(tmp_path, monkeypatch):
    monkeypatch.setenv("APPDATA", str(tmp_path))
    cfg = carregar_config(_toml(tmp_path, pasta_common=""))
    assert cfg.pasta_troca == tmp_path / "MetaQuotes/Terminal/Common/Files/GERENCIADOR" / str(cfg.login)


def test_pasta_dados_relativa_ao_arquivo(tmp_path):
    cfg = carregar_config(_toml(tmp_path))
    assert cfg.pasta_dados == tmp_path / "dados"


def test_magic_duplicado_falha(tmp_path):
    with pytest.raises(ValueError, match="magic duplicado"):
        carregar_config(_toml(tmp_path, robos=[("A", 1, 100), ("B", 1, 100)]))


def test_papel_invalido_falha(tmp_path):
    with pytest.raises(ValueError, match="papel"):
        carregar_config(_toml(tmp_path, papel="XYZ"))


def test_mcp_padrao(tmp_path):
    cfg = carregar_config(_toml(tmp_path))
    assert cfg.mcp_url == "http://127.0.0.1:22346/mcp"
    assert cfg.mcp_token_env == "MT5_MCP_TOKEN"


def test_exemplo_tem_mcp():
    assert carregar_config(RAIZ / "config.exemplo.toml").mcp_url.endswith("/mcp")


def test_stop_gerente_lido_do_toml(tmp_path):
    caminho = _toml(tmp_path)
    caminho.write_text(caminho.read_text(encoding="utf-8") + "\nstop_gerente = 500\n", encoding="utf-8")
    assert carregar_config(caminho).robos[0].stop_gerente == 500


def test_exemplo_sem_stop_do_gerenciador():
    cfg = carregar_config(RAIZ / "config.exemplo.toml")
    assert all(r.stop_gerente == 0 for r in cfg.robos)
    assert {r.magic: r.stop_diario for r in cfg.robos}[3024] == 100


def test_campos_da_fase2_no_exemplo():
    cfg = carregar_config(RAIZ / "config.exemplo.toml")
    cci = cfg.robos[0]
    assert (cci.tag, cci.pasta) == ("CCIv24", "CCI - v24")
    assert cfg.eventos == (840050014, 840030016, 840030035, 76020002)
    assert cfg.simbolo_win == "WIN$" and cfg.simbolo_wdo == "WDO$"
    assert cfg.pacote_desde == "2021-10-28" and cfg.demo_desde == "2026-06-18"
    assert (cfg.raiz_robos / "GERENCIAVEIS").is_dir()
    assert cfg.relatorios_win.name == "pacote_5a" and cfg.relatorios_winr.name == "gerenciaveis_rt"


def test_campos_da_fase2_tem_padrao(tmp_path):
    cfg = carregar_config(_toml(tmp_path))
    assert cfg.robos[0].tag == "" and cfg.eventos == ()
    assert cfg.raiz_robos == next((p for p in [tmp_path.resolve(), *tmp_path.resolve().parents]
                                   if (p / "GERENCIAVEIS").is_dir()), tmp_path.resolve())


def test_nome_fixo_da_variavel_da_chave_externa():
    from gerente.config import VARIAVEL_CHAVE
    assert VARIAVEL_CHAVE == "GERENTE_CHAVE_EXTERNA"
    assert "deepseek" not in VARIAVEL_CHAVE.lower() and "ai" not in VARIAVEL_CHAVE.lower().replace("chave", "")


# ---- configuração pela tela ----------------------------------------------------------
from gerente.config import CAMPOS_REINICIO, config_para_dict, salvar_config  # noqa: E402


def test_dict_e_toml_ida_e_volta(tmp_path):
    destino = tmp_path / "config.toml"
    destino.write_text((RAIZ / "config.exemplo.toml").read_text(encoding="utf-8"), encoding="utf-8")
    d = config_para_dict(carregar_config(destino))
    d["max_robos"] = 3
    d["robo"][0]["stop_diario"] = 150.0
    d["feeds_rss"] = [["A", "http://a"]]
    cfg = salvar_config(d, destino)
    assert cfg.max_robos == 3 and cfg.robos[0].stop_diario == 150.0
    assert carregar_config(destino).feeds_rss == (("A", "http://a"),)
    assert config_para_dict(carregar_config(destino)) == config_para_dict(cfg)


def test_salvar_invalido_nao_estraga_o_arquivo(tmp_path):
    destino = tmp_path / "config.toml"
    destino.write_text((RAIZ / "config.exemplo.toml").read_text(encoding="utf-8"), encoding="utf-8")
    antes = destino.read_text(encoding="utf-8")
    d = config_para_dict(carregar_config(destino))
    d["robo"][1]["magic"] = d["robo"][0]["magic"]
    with pytest.raises(ValueError, match="magic duplicado"):
        salvar_config(d, destino)
    assert destino.read_text(encoding="utf-8") == antes


def test_texto_com_aspas_e_barra_sobrevive(tmp_path):
    destino = tmp_path / "config.toml"
    destino.write_text((RAIZ / "config.exemplo.toml").read_text(encoding="utf-8"), encoding="utf-8")
    d = config_para_dict(carregar_config(destino))
    d["robo"][0]["nome"] = 'CCI "v24" \ teste'
    assert salvar_config(d, destino).robos[0].nome == 'CCI "v24" \ teste'


def test_campos_que_pedem_reinicio():
    assert {"porta", "login", "papel", "pasta_common", "pasta_dados"} <= CAMPOS_REINICIO


def test_pasta_robos_descoberta_subindo_ate_achar_gerenciaveis(tmp_path):
    (tmp_path / "ROBOS" / "GERENCIAVEIS").mkdir(parents=True)
    pasta_exe = tmp_path / "ROBOS" / "ferramentas" / "gerenciador" / "dist"
    pasta_exe.mkdir(parents=True)
    caminho = _toml(pasta_exe)
    cfg = carregar_config(caminho)
    assert cfg.raiz_robos == (tmp_path / "ROBOS").resolve()
    assert cfg.relatorios_winr == (tmp_path / "Profiles" / "Tester" / "robos_wf" / "reports" / "gerenciaveis_rt").resolve() \
        or cfg.relatorios_winr.name == "gerenciaveis_rt"
