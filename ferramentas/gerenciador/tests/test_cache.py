from gerente.cache import Cache


def test_cache_grava_e_le_sem_expirar(tmp_path):
    c = Cache(tmp_path)
    c.gravar("conta", {"saldo": 2600.0}, 1000.0)
    assert Cache(tmp_path).ler("conta") == ({"saldo": 2600.0}, 1000.0)


def test_cache_vazio_vira_none(tmp_path):
    assert Cache(tmp_path).ler("conta") is None


def test_cache_corrompido_vira_none(tmp_path):
    (tmp_path / "cache_conta.json").write_text("{")
    assert Cache(tmp_path).ler("conta") is None
