from pathlib import Path

import pytest

from gerente.__main__ import achar_config


def test_config_explicito_vence(tmp_path):
    (tmp_path / "x.toml").write_text("")
    assert achar_config(tmp_path / "x.toml", tmp_path) == tmp_path / "x.toml"


def test_sem_argumento_usa_config_toml_ao_lado_do_exe(tmp_path):
    (tmp_path / "config.toml").write_text("")
    assert achar_config(None, tmp_path) == tmp_path / "config.toml"


def test_sem_config_cria_um_padrao_ao_lado_do_exe(tmp_path):
    caminho = achar_config(None, tmp_path)
    assert caminho == tmp_path / "config.toml" and caminho.exists()
    from gerente.config import carregar_config
    assert carregar_config(caminho).max_robos >= 1


def test_config_padrao_embutido_igual_ao_exemplo():
    raiz = Path(__file__).resolve().parents[1]
    assert (raiz / "gerente" / "config_padrao.toml").read_text(encoding="utf-8") == \
        (raiz / "config.exemplo.toml").read_text(encoding="utf-8")


def test_config_explicito_inexistente_explica(tmp_path):
    with pytest.raises(SystemExit, match="nao existe"):
        achar_config(tmp_path / "nao_existe.toml", tmp_path)
