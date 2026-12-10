import json
from datetime import datetime
from pathlib import Path

import pytest

from gerente.config import Config, Robo
from gerente.estado import Conta
from gerente.nucleo import Gerente

ROBOS = (Robo("CCI v24", 3024, 100), Robo("DELTA v23", 4023, 250), Robo("DELTA v24", 4024, 250),
         Robo("TANGO v3", 2003, 250))
UTC0 = 1_793_260_000.0


class Relogio:
    def __init__(self):
        self.local = datetime(2026, 10, 29, 9, 0, 0)
        self.utc = UTC0

    def agora(self):
        return self.local

    def agora_utc(self):
        return self.utc


def _cfg(tmp_path: Path) -> Config:
    return Config(papel="LAB", login=1, capital=2600.0, risco_max_pct=0.55, max_robos=4, porta=0,
                  pasta_common=tmp_path / "common", pasta_dados=tmp_path / "dados",
                  heartbeat_intervalo_s=5, status_max_idade_s=180, robos=ROBOS)


def _novo(tmp_path, rel):
    return Gerente(_cfg(tmp_path), relogio=rel.agora, relogio_utc=rel.agora_utc)


@pytest.fixture
def rel():
    return Relogio()


@pytest.fixture
def g(tmp_path, rel):
    return _novo(tmp_path, rel)


def _status(g, rel, magic, pl=0.0, stop_atingido=False, caminho=None, dia=None, instancia="1", posicoes=0):
    robo = next(r for r in ROBOS if r.magic == magic)
    d = dict(magic=magic, programa=robo.nome,
             caminho=caminho or rf"C:\MQL5\Experts\ROBOS\GERENCIAVEIS\X\estrategia\X.ex5",
             stop_diario=robo.stop_gerente, pl_realizado=pl, pl_aberto=0.0, posicoes=0, pendentes=0,
             pode_entrar=True, motivo_bloqueio="", stop_atingido=stop_atingido, ts=rel.utc,
             dia=dia or rel.local.date().isoformat(), instancia=instancia)
    d["posicoes"] = posicoes
    g.cfg.pasta_troca.mkdir(parents=True, exist_ok=True)
    (g.cfg.pasta_troca / f"status_{magic}.json").write_text(json.dumps(d))


def _ctl(g, magic) -> dict:
    linhas = (g.cfg.pasta_troca / f"ctl_{magic}.txt").read_text().splitlines()
    return dict(l.split("=", 1) for l in linhas)


def _robo(g, magic) -> dict:
    return next(r for r in g.instantaneo()["robos"] if r["magic"] == magic)


def test_ligar_valido_escreve_ctl_ligado(g, rel):
    _status(g, rel, 3024)
    assert g.pedir_ligar(3024) == (True, "")
    g.ciclo()
    assert _ctl(g, 3024)["estado"] == "LIGADO"
    assert _ctl(g, 3024)["data"] == "2026-10-29"
    assert _robo(g, 3024)["efetivo"] is True


def test_primeiro_ciclo_escreve_ctl_desligado_para_todos(g, rel):
    g.ciclo()
    for r in ROBOS:
        assert _ctl(g, r.magic)["estado"] == "DESLIGADO"


def test_ligar_robo_sem_status_fica_desligado_com_alarme(g, rel):
    assert g.pedir_ligar(3024) == (True, "")
    g.ciclo()
    assert _ctl(g, 3024)["estado"] == "DESLIGADO"
    assert _robo(g, 3024)["efetivo"] is False
    assert any("sem status" in a for a in g.instantaneo()["alarmes"])


def test_robo_fora_de_gerenciaveis_nao_liga(g, rel):
    _status(g, rel, 3024, caminho=r"C:\MQL5\Experts\ROBOS\HOMOLOG\CCI - v24\estrategia\CCI.ex5")
    g.pedir_ligar(3024)
    g.ciclo()
    assert _ctl(g, 3024)["estado"] == "DESLIGADO"
    assert _robo(g, 3024)["motivo"] == "fora de GERENCIAVEIS"


def test_parar_tudo_cria_stop_e_retomar_remove(g, rel):
    g.parar_tudo()
    assert (g.cfg.pasta_troca / "STOP").exists()
    assert g.instantaneo()["parado"] is True
    g.retomar()
    assert not (g.cfg.pasta_troca / "STOP").exists()
    assert g.instantaneo()["parado"] is False


def test_risco_estoura_desliga_mais_recente(g, rel):
    for m in (4023, 4024, 2003):
        _status(g, rel, m)
        assert g.pedir_ligar(m) == (True, "")
    _status(g, rel, 4023, pl=-1000.0)
    g.ciclo()
    assert _ctl(g, 2003)["estado"] == "DESLIGADO"
    assert _robo(g, 2003)["motivo"] == "risco acima de 55%"
    assert _ctl(g, 4023)["estado"] == "LIGADO" and _ctl(g, 4024)["estado"] == "LIGADO"
    assert g.instantaneo()["usado"] <= g.instantaneo()["limite"]


def test_pedir_ligar_recusa_quando_nao_cabe(g, rel):
    for m in (4023, 4024):
        _status(g, rel, m)
        g.pedir_ligar(m)
    _status(g, rel, 4023, pl=-1000.0)
    _status(g, rel, 2003)
    g.ciclo()
    assert g.pedir_ligar(2003) == (False, "risco acima de 55%")


def test_virada_de_dia_regrava_ctl_com_ultima_escolha(g, rel):
    _status(g, rel, 3024)
    g.pedir_ligar(3024)
    rel.local = datetime(2026, 10, 29, 23, 59, 0)
    g.ciclo()
    rel.local = datetime(2026, 10, 30, 0, 0, 0)
    rel.utc += 60
    _status(g, rel, 3024)
    g.ciclo()
    assert _ctl(g, 3024)["data"] == "2026-10-30"
    assert _ctl(g, 3024)["estado"] == "LIGADO"
    assert _ctl(g, 4023)["data"] == "2026-10-30"


def test_escolha_sobrevive_reinicio(tmp_path, rel):
    a = _novo(tmp_path, rel)
    _status(a, rel, 3024)
    a.pedir_ligar(3024)
    b = _novo(tmp_path, rel)
    assert _robo(b, 3024)["desejado"] is True


def test_estado_corrompido_comeca_tudo_desligado(tmp_path, rel):
    (tmp_path / "dados").mkdir()
    (tmp_path / "dados" / "estado_gerente.json").write_text("{lixo")
    g = _novo(tmp_path, rel)
    assert all(r["desejado"] is False for r in g.instantaneo()["robos"])


def test_alarme_magic_sem_status(g, rel):
    g.cfg.pasta_troca.mkdir(parents=True, exist_ok=True)
    conta = {"login": 1, "servidor": "X", "saldo": 2600, "patrimonio": 2600, "margem": 0, "ts": rel.utc,
             "posicoes": [{"magic": 4023, "simbolo": "WINZ26", "tipo": "buy", "volume": 1, "lucro": 0}],
             "deals_hoje": []}
    (g.cfg.pasta_troca / "conta.json").write_text(json.dumps(conta))
    g.ciclo()
    assert "instancia fora do gerenciador: 4023" in g.instantaneo()["alarmes"]


def test_alarme_conta_sem_dados(g, rel):
    g.ciclo()
    assert "conta sem dados recentes" in g.instantaneo()["alarmes"]
    assert g.instantaneo()["conta"] is None


def _conta(saldo, ts, pl=None):
    return Conta(1, saldo, saldo, 0.0, ts, pl or {}, set())


def test_nucleo_usa_mcp_primeiro(tmp_path, rel):
    g = Gerente(_cfg(tmp_path), relogio=rel.agora, relogio_utc=rel.agora_utc,
                fonte_conta=lambda: _conta(111.0, rel.utc))
    g.ciclo()
    c = g.instantaneo()["conta"]
    assert c["saldo"] == 111.0 and c["fonte"] == "mcp"
    assert "conta sem dados recentes" not in g.instantaneo()["alarmes"]


def test_nucleo_cai_para_exportador_quando_mcp_falha(tmp_path, rel):
    def falha():
        raise OSError("mcp fora")
    g = Gerente(_cfg(tmp_path), relogio=rel.agora, relogio_utc=rel.agora_utc, fonte_conta=falha)
    g.cfg.pasta_troca.mkdir(parents=True, exist_ok=True)
    conta = {"login": 1, "servidor": "X", "saldo": 222, "patrimonio": 222, "margem": 0, "ts": rel.utc,
             "posicoes": [], "deals_hoje": []}
    (g.cfg.pasta_troca / "conta.json").write_text(json.dumps(conta))
    g.ciclo()
    assert g.instantaneo()["conta"]["fonte"] == "exportador"
    assert g.instantaneo()["conta"]["saldo"] == 222


def test_nucleo_usa_cache_quando_tudo_falha(tmp_path, rel):
    a = Gerente(_cfg(tmp_path), relogio=rel.agora, relogio_utc=rel.agora_utc,
                fonte_conta=lambda: _conta(333.0, rel.utc, {3024: -50.0}))
    a.ciclo()
    rel.utc += 3600
    b = Gerente(_cfg(tmp_path), relogio=rel.agora, relogio_utc=rel.agora_utc, fonte_conta=lambda: None)
    b.ciclo()
    c = b.instantaneo()["conta"]
    assert c["fonte"] == "cache" and c["saldo"] == 333.0 and c["idade_s"] == pytest.approx(3600)
    assert "conta sem dados recentes" in b.instantaneo()["alarmes"]
    assert _robo(b, 3024)["pl_dia"] is None  # sem status
    assert b.instantaneo()["usado"] == pytest.approx(50.0)  # perda do cache conta no risco


def test_stop_atingido_nao_religa(g, rel):
    _status(g, rel, 3024, stop_atingido=True)
    g.pedir_ligar(3024)
    g.ciclo()
    assert _robo(g, 3024)["efetivo"] is False
    assert _ctl(g, 3024)["estado"] == "DESLIGADO"


def test_heartbeat_escrito(g, rel):
    g.ciclo()
    assert (g.cfg.pasta_troca / "heartbeat.txt").read_text() == str(int(UTC0))


def test_status_de_outro_dia_nao_conta_perda_nem_desliga(g, rel):
    for m in (4023, 4024, 2003):
        _status(g, rel, m)
        g.pedir_ligar(m)
    _status(g, rel, 4023, pl=-1000.0, stop_atingido=True, dia="2026-10-28")  # resto de ontem
    g.ciclo()
    assert _ctl(g, 2003)["estado"] == "LIGADO"
    assert _ctl(g, 4023)["estado"] == "LIGADO"
    assert all(r["desejado"] for r in g.instantaneo()["robos"] if r["magic"] in (4023, 4024, 2003))


def test_cache_de_outro_dia_nao_traz_perda(tmp_path, rel):
    a = Gerente(_cfg(tmp_path), relogio=rel.agora, relogio_utc=rel.agora_utc,
                fonte_conta=lambda: _conta(333.0, rel.utc, {3024: -900.0}))
    a.ciclo()
    rel.local = datetime(2026, 10, 30, 8, 40, 0)
    rel.utc += 86400
    b = Gerente(_cfg(tmp_path), relogio=rel.agora, relogio_utc=rel.agora_utc, fonte_conta=lambda: None)
    b.ciclo()
    assert b.instantaneo()["conta"]["fonte"] == "cache"
    assert b.instantaneo()["usado"] == pytest.approx(0.0)


def test_alarme_duas_instancias_do_mesmo_magic(g, rel):
    _status(g, rel, 3024, instancia="111")
    g.ciclo()
    _status(g, rel, 3024, instancia="222")
    g.ciclo()
    assert "duas instancias do magic 3024" in g.instantaneo()["alarmes"]


def test_alarme_posicao_fora_do_gerenciador(g, rel):
    _status(g, rel, 3024, posicoes=0)
    conta = {"login": 1, "servidor": "X", "saldo": 2600, "patrimonio": 2600, "margem": 0, "ts": rel.utc,
             "posicoes": [{"magic": 3024, "simbolo": "WINZ26", "tipo": "buy", "volume": 1, "lucro": 0}],
             "deals_hoje": []}
    (g.cfg.pasta_troca / "conta.json").write_text(json.dumps(conta))
    g.ciclo()
    assert "posicao do magic 3024 fora do gerenciador" not in g.instantaneo()["alarmes"]  # status pode estar atrasado
    rel.utc += 31
    conta["ts"] = rel.utc
    (g.cfg.pasta_troca / "conta.json").write_text(json.dumps(conta))
    _status(g, rel, 3024, posicoes=0)
    g.ciclo()
    assert "posicao do magic 3024 fora do gerenciador" in g.instantaneo()["alarmes"]


def test_alarme_deal_de_magic_sem_status(g, rel):
    g.cfg.pasta_troca.mkdir(parents=True, exist_ok=True)
    conta = {"login": 1, "servidor": "X", "saldo": 2600, "patrimonio": 2600, "margem": 0, "ts": rel.utc,
             "posicoes": [], "deals_hoje": [{"magic": 4024, "lucro": -10.0, "hora": 1}]}
    (g.cfg.pasta_troca / "conta.json").write_text(json.dumps(conta))
    g.ciclo()
    assert "instancia fora do gerenciador: 4024" in g.instantaneo()["alarmes"]


def _risco_dados(g, valores):
    g.cfg.pasta_dados.mkdir(parents=True, exist_ok=True)
    d = {"gerado_em": 1.0, "robos": {str(m): {"perda_max_dia": v, "fontes": {}} for m, v in valores.items()}}
    (g.cfg.pasta_dados / "risco_robos.json").write_text(json.dumps(d))


def test_risco_vem_dos_dados_gerados(g, rel):
    _risco_dados(g, {4023: 700.0, 4024: 700.0, 2003: 100.0})
    for m in (4023, 4024):
        _status(g, rel, m)
        assert g.pedir_ligar(m) == (True, "")
    _status(g, rel, 2003)
    g.ciclo()
    assert g.pedir_ligar(2003) == (False, "risco acima de 55%")  # 700 + 700 + 100 > 1430
    r = _robo(g, 4023)
    assert r["risco"] == 700.0 and r["risco_fonte"] == "dados"


def test_sem_dados_usa_cadastro_com_alarme(g, rel):
    g.ciclo()
    r = _robo(g, 4023)
    assert r["risco"] == 250 and r["risco_fonte"] == "cadastro"
    assert "risco sem dados gerados: usando cadastro (DELTA v23, DELTA v24, CCI v24, TANGO v3)" in g.instantaneo()["alarmes"] \
        or any(a.startswith("risco sem dados gerados") for a in g.instantaneo()["alarmes"])


def test_dados_corrompidos_usam_cadastro(g, rel):
    g.cfg.pasta_dados.mkdir(parents=True, exist_ok=True)
    (g.cfg.pasta_dados / "risco_robos.json").write_text("{")
    g.ciclo()
    assert _robo(g, 3024)["risco_fonte"] == "cadastro"


# ---- fase 2: pacote, modos e decisão automática ---------------------------
from datetime import date, timedelta  # noqa: E402

from gerente.classes import Barra  # noqa: E402
from gerente.pacote import montar, salvar  # noqa: E402


def _cel(media, n=50):
    return {"n": n, "media": media, "pct_neg": 40.0, "pior": -100.0, "fontes": {"demo": n}, "fraca": n < 10}


def _pacote(g, robos):
    salvar(montar({m: {"nome": str(m), "set_sha256": "", "ex5_bytes": 0, "perda_max_dia": risco,
                       "classes": classes, "risco_fontes": {}} for m, (risco, classes) in robos.items()},
                  {"origem": "LAB"}), g.cfg.pasta_dados)


def _mercado_calmo():
    d0 = date(2026, 10, 29) - timedelta(days=25)
    win = [Barra(d0 + timedelta(days=i), 100000, 100500, 99500, 100000) for i in range(25)]
    win[-1] = Barra(win[-1].data, 100000, 100300, 99700, 100000)  # ontem com range 0,6 da mediana
    wdo = [Barra(b.data, 5000, 5025, 4975, 5000) for b in win]
    return win, wdo, set()


def test_auto_liga_pelo_score_do_pacote(g, rel):
    _pacote(g, {3024: (100, {"GERAL": _cel(10.0)}), 4023: (100, {"GERAL": _cel(-5.0)})})
    _status(g, rel, 3024)
    _status(g, rel, 4023)
    g.ciclo()
    assert _ctl(g, 3024)["estado"] == "LIGADO"
    assert _robo(g, 4023)["motivo"] == "score negativo no tipo de dia"
    assert _robo(g, 3024)["modo"] == "auto" and _robo(g, 3024)["score"] == 10.0


def test_sem_pacote_auto_fica_desligado_e_forcado_liga(g, rel):
    _status(g, rel, 3024)
    _status(g, rel, 4023)
    g.definir_modo(4023, "ligado")
    g.ciclo()
    assert _robo(g, 3024)["motivo"] == "sem estatistica"
    assert _ctl(g, 4023)["estado"] == "LIGADO"
    assert g.instantaneo()["pacote"] is None


def test_forcado_desligado_vence_score_bom(g, rel):
    _pacote(g, {3024: (100, {"GERAL": _cel(99.0)})})
    _status(g, rel, 3024)
    g.definir_modo(3024, "desligado")
    g.ciclo()
    assert _ctl(g, 3024)["estado"] == "DESLIGADO" and _robo(g, 3024)["motivo"] == "desligado"


def test_classes_do_dia_vem_do_mercado_e_mudam_o_score(tmp_path, rel):
    g = Gerente(_cfg(tmp_path), relogio=rel.agora, relogio_utc=rel.agora_utc, fonte_mercado=_mercado_calmo)
    _pacote(g, {3024: (100, {"GERAL": _cel(-1.0), "CALMO": _cel(50.0)})})
    _status(g, rel, 3024)
    g.ciclo()
    assert "CALMO" in g.instantaneo()["classes_hoje"]
    assert _ctl(g, 3024)["estado"] == "LIGADO" and _robo(g, 3024)["score"] == 50.0


def test_mercado_cai_usa_cache(tmp_path, rel):
    a = Gerente(_cfg(tmp_path), relogio=rel.agora, relogio_utc=rel.agora_utc, fonte_mercado=_mercado_calmo)
    a.ciclo()
    b = Gerente(_cfg(tmp_path), relogio=rel.agora, relogio_utc=rel.agora_utc, fonte_mercado=lambda: None)
    b.ciclo()
    assert "CALMO" in b.instantaneo()["classes_hoje"]


def test_risco_vem_do_pacote(g, rel):
    _pacote(g, {3024: (777.0, {"GERAL": _cel(1.0)})})
    g.ciclo()
    r = _robo(g, 3024)
    assert r["risco"] == 777.0 and r["risco_fonte"] == "pacote"


def test_modo_persiste_e_migra_desejado(tmp_path, rel):
    (tmp_path / "dados").mkdir()
    (tmp_path / "dados" / "estado_gerente.json").write_text(
        json.dumps({"desejado": {"3024": True, "4023": False}, "ordem": [3024], "seq": 3}))
    g = Gerente(_cfg(tmp_path), relogio=rel.agora, relogio_utc=rel.agora_utc)
    assert _robo(g, 3024)["modo"] == "ligado" and _robo(g, 4023)["modo"] == "auto"
    g.definir_modo(4023, "desligado")
    g2 = Gerente(_cfg(tmp_path), relogio=rel.agora, relogio_utc=rel.agora_utc)
    assert _robo(g2, 4023)["modo"] == "desligado"


def test_modo_invalido_falha(g):
    with pytest.raises(ValueError):
        g.definir_modo(3024, "talvez")


def test_instantaneo_informa_papel(g):
    assert g.instantaneo()["papel"] == "LAB"


def test_risco_zero_no_pacote_nao_anula_a_regra(g, rel):
    _pacote(g, {3024: (0.0, {"GERAL": _cel(10.0)})})
    g.ciclo()
    r = _robo(g, 3024)
    assert r["risco"] == 100 and r["risco_fonte"] == "cadastro"
    assert any(a.startswith("risco sem dados gerados") for a in g.instantaneo()["alarmes"])


def _exportador_com_eventos(g, eventos):
    win, wdo, _ = _mercado_calmo()
    conv = lambda bs: [{"data": b.data.strftime("%Y.%m.%d"), "abertura": b.abertura, "maxima": b.maxima,  # noqa: E731
                        "minima": b.minima, "fechamento": b.fechamento} for b in bs]
    g.cfg.pasta_troca.mkdir(parents=True, exist_ok=True)
    (g.cfg.pasta_troca / "d1.json").write_text(json.dumps({"ts": rel_utc(), "WIN": conv(win), "WDO": conv(wdo)}))
    (g.cfg.pasta_troca / "calendario.json").write_text(json.dumps({"ts": rel_utc(), "eventos": eventos}))


def rel_utc():
    return UTC0


def _cfg_eventos(tmp_path):
    from dataclasses import replace
    return replace(_cfg(tmp_path), eventos=(840050014,))


def test_evento_do_exportador_so_conta_os_eventos_da_estatistica(tmp_path, rel):
    g = Gerente(_cfg_eventos(tmp_path), relogio=rel.agora, relogio_utc=rel.agora_utc)
    _exportador_com_eventos(g, [{"id": 840030999, "hora_local": "2026.10.29 11:30", "moeda": "USD",
                                 "importancia": "alta", "nome": "EIA Estoques de Petroleo"}])
    g.atualizar()
    assert "EVENTO" not in g.instantaneo()["classes_hoje"]
    _exportador_com_eventos(g, [{"id": 840050014, "hora_local": "2026.10.29 15:00", "moeda": "USD",
                                 "importancia": "alta", "nome": "Fed"}])
    g.atualizar()
    assert "EVENTO" in g.instantaneo()["classes_hoje"]


def test_exportador_antigo_sem_id_nao_marca_evento(tmp_path, rel):
    g = Gerente(_cfg_eventos(tmp_path), relogio=rel.agora, relogio_utc=rel.agora_utc)
    _exportador_com_eventos(g, [{"hora_local": "2026.10.29 15:00", "moeda": "USD", "importancia": "alta", "nome": "Fed"}])
    g.atualizar()
    assert "EVENTO" not in g.instantaneo()["classes_hoje"]


# ---- revisão da fase 2 (I5): decisão do Auto congela depois das 09:05 ----------------
def test_depois_das_0905_auto_nao_liga_quem_estava_fora(g, rel):
    _pacote(g, {3024: (100, {"GERAL": _cel(10.0)}), 4023: (100, {"GERAL": _cel(5.0)})})
    rel.local = datetime(2026, 10, 29, 9, 0)
    _status(g, rel, 3024)                      # 4023 sem status: fica fora
    g.ciclo()
    assert _robo(g, 3024)["efetivo"] and not _robo(g, 4023)["efetivo"]
    rel.local = datetime(2026, 10, 29, 10, 0)
    rel.utc += 3600
    _status(g, rel, 4023)                      # 3024 some (status velho), 4023 aparece
    g.ciclo()
    assert not _robo(g, 3024)["efetivo"]
    assert not _robo(g, 4023)["efetivo"] and _robo(g, 4023)["motivo"] == "decisao do dia congelada"


def test_botao_atualizar_refaz_a_decisao_congelada(g, rel):
    _pacote(g, {3024: (100, {"GERAL": _cel(10.0)}), 4023: (100, {"GERAL": _cel(5.0)})})
    rel.local = datetime(2026, 10, 29, 9, 0)
    _status(g, rel, 3024)
    g.ciclo()
    rel.local = datetime(2026, 10, 29, 10, 0)
    _status(g, rel, 3024)
    _status(g, rel, 4023)
    g.atualizar()
    assert _robo(g, 4023)["efetivo"]


def test_iniciou_depois_das_0905_decide_uma_vez(g, rel):
    _pacote(g, {3024: (100, {"GERAL": _cel(10.0)})})
    rel.local = datetime(2026, 10, 29, 11, 0)
    _status(g, rel, 3024)
    g.ciclo()
    assert _robo(g, 3024)["efetivo"]


def test_modo_ligado_manual_ignora_o_congelamento(g, rel):
    _pacote(g, {3024: (100, {"GERAL": _cel(10.0)})})
    rel.local = datetime(2026, 10, 29, 9, 0)
    g.ciclo()                                  # decisão do dia sem nenhum robô
    rel.local = datetime(2026, 10, 29, 10, 0)
    _status(g, rel, 4023)
    g.definir_modo(4023, "ligado")
    g.ciclo()
    assert _robo(g, 4023)["efetivo"]


def test_cache_de_mercado_de_ontem_nao_traz_gap_de_ontem(tmp_path, rel):
    def com_gap():
        win, wdo, ev = _mercado_calmo()
        hoje = rel.local.date()
        win.append(Barra(hoje, 98000, 98500, 97900, 98200))   # hoje (29/10) abriu com gap de baixa
        return win, wdo, ev
    a = Gerente(_cfg(tmp_path), relogio=rel.agora, relogio_utc=rel.agora_utc, fonte_mercado=com_gap)
    a.ciclo()
    assert "GAP_BAIXA" in a.instantaneo()["classes_hoje"]
    rel.local = datetime(2026, 10, 30, 9, 30)
    rel.utc += 86400
    b = Gerente(_cfg(tmp_path), relogio=rel.agora, relogio_utc=rel.agora_utc, fonte_mercado=lambda: None)
    b.ciclo()
    assert not {"GAP_BAIXA", "GAP_ALTA", "SEM_GAP"} & set(b.instantaneo()["classes_hoje"])


# ---- fase 3: análise externa, vetos, janela de evento -----------------------------
from gerente.agenda import Evento  # noqa: E402

PROBS = {"QUEDA_CONTINUA": 0.1, "ALTA_CONTINUA": 0.1, "LATERAL": 0.8}


def _analista(vetos=(), chamadas=None, falhar=False):
    def f(contexto, magics_auto, modelo):
        if chamadas is not None:
            chamadas.append((contexto, set(magics_auto), modelo))
        if falhar:
            raise OSError("api fora")
        return {"probabilidades": PROBS, "surpresa_evento": False, "justificativa": "teste",
                "vetos": [{"magic": m, "motivo": "teste"} for m in vetos if m in magics_auto], "modelo": modelo}
    return f


def _g3(tmp_path, rel, **k):
    return Gerente(_cfg(tmp_path), relogio=rel.agora, relogio_utc=rel.agora_utc, executar=lambda f: f(),
                   buscar_internet=lambda: ({"ES=F": {"ultimo": 1.0, "var_pct": 0.5, "ts": 0}}, []), **k)


def test_analise_na_agenda_veta_robo_auto(tmp_path, rel):
    chamadas = []
    g = _g3(tmp_path, rel, analista=_analista(vetos=[3024], chamadas=chamadas))
    _pacote(g, {3024: (100, {"GERAL": _cel(10.0)})})
    rel.local = datetime(2026, 10, 29, 8, 40)
    _status(g, rel, 3024)
    g.ciclo()      # consulta "pre-abertura"
    g.ciclo()      # aplica o veto
    assert len(chamadas) == 1 and 3024 in chamadas[0][1]
    assert not _robo(g, 3024)["efetivo"] and _robo(g, 3024)["motivo"].startswith("vetado pela analise")
    assert g.instantaneo()["analise"]["consultas_hoje"] == 1


def test_veto_nao_vale_para_robo_ligado_manual(tmp_path, rel):
    g = _g3(tmp_path, rel, analista=_analista(vetos=[3024]))
    _pacote(g, {3024: (100, {"GERAL": _cel(10.0)})})
    rel.local = datetime(2026, 10, 29, 8, 40)
    _status(g, rel, 3024)
    g.definir_modo(3024, "ligado")
    g.ciclo()
    g.ciclo()
    assert _robo(g, 3024)["efetivo"]


def test_analise_fora_usa_a_ultima_resposta(tmp_path, rel):
    a = _g3(tmp_path, rel, analista=_analista(vetos=[3024]))
    _pacote(a, {3024: (100, {"GERAL": _cel(10.0)})})
    rel.local = datetime(2026, 10, 29, 8, 40)
    _status(a, rel, 3024)
    a.ciclo()
    rel.local = datetime(2026, 10, 29, 9, 6)
    _status(a, rel, 3024)
    b = _g3(tmp_path, rel, analista=_analista(falhar=True))
    b.ciclo()      # consulta "gap" falha
    b.ciclo()
    an = b.instantaneo()["analise"]
    assert an["erro"] and an["hora"] == "08:40"
    assert not _robo(b, 3024)["efetivo"]          # o veto das 08:40 continua valendo


def test_sem_analista_decide_so_pela_regra(g, rel):
    _pacote(g, {3024: (100, {"GERAL": _cel(10.0)})})
    rel.local = datetime(2026, 10, 29, 8, 40)
    _status(g, rel, 3024)
    g.ciclo()
    assert _robo(g, 3024)["efetivo"] and g.instantaneo()["analise"]["resultado"] is None


def test_teto_diario_de_consultas(tmp_path, rel):
    chamadas = []
    g = _g3(tmp_path, rel, analista=_analista(chamadas=chamadas))
    rel.local = datetime(2026, 10, 29, 10, 0)
    for _ in range(15):
        g.atualizar()
    assert len(chamadas) == 10


def test_janela_de_evento_bloqueia_ate_robo_ligado(tmp_path, rel):
    fed = Evento(datetime(2026, 10, 29, 15, 0), "Fed")
    g = _g3(tmp_path, rel, eventos_hoje=lambda: [fed])
    _status(g, rel, 3024)
    g.definir_modo(3024, "ligado")
    rel.local = datetime(2026, 10, 29, 14, 50)
    g.atualizar()
    assert not _robo(g, 3024)["efetivo"] and _robo(g, 3024)["motivo"] == "janela de evento: Fed"
    assert _ctl(g, 3024)["estado"] == "DESLIGADO"
    rel.local = datetime(2026, 10, 29, 15, 16)
    g.atualizar()
    assert _robo(g, 3024)["efetivo"]


def test_modelo_editavel_persiste_e_vai_para_a_consulta(tmp_path, rel):
    chamadas = []
    g = _g3(tmp_path, rel, analista=_analista(chamadas=chamadas))
    g.definir_modelo("deepseek-reasoner")
    rel.local = datetime(2026, 10, 29, 10, 0)
    g.atualizar()
    assert chamadas[-1][2] == "deepseek-reasoner"
    g2 = _g3(tmp_path, rel)
    assert g2.instantaneo()["analise"]["modelo"] == "deepseek-reasoner"


def test_probabilidades_da_analise_entram_no_score(tmp_path, rel):
    g = _g3(tmp_path, rel, analista=_analista())
    _pacote(g, {3024: (100, {"GERAL": _cel(5.0), "LATERAL": _cel(-50.0)})})
    rel.local = datetime(2026, 10, 29, 8, 40)
    _status(g, rel, 3024)
    g.ciclo()
    g.ciclo()
    assert _robo(g, 3024)["score"] == pytest.approx(-50.0)
    assert not _robo(g, 3024)["efetivo"]


# ---- revisão da fase 3 -------------------------------------------------------------
def _analista_seq(respostas, chamadas=None):
    """Cada chamada devolve a próxima lista de vetos."""
    fila = list(respostas)

    def f(contexto, magics_auto, modelo):
        if chamadas is not None:
            chamadas.append(set(magics_auto))
        vetos = fila.pop(0) if fila else []
        return {"probabilidades": PROBS, "surpresa_evento": False, "justificativa": "t",
                "vetos": [{"magic": m, "motivo": "t"} for m in vetos if m in magics_auto], "modelo": modelo}
    return f


def test_veto_acumula_no_dia_e_nao_se_desfaz(tmp_path, rel):
    chamadas = []
    g = _g3(tmp_path, rel, analista=_analista_seq([[3024], []], chamadas))
    _pacote(g, {3024: (100, {"GERAL": _cel(10.0)})})
    rel.local = datetime(2026, 10, 29, 8, 40)
    _status(g, rel, 3024)
    g.ciclo()
    g.ciclo()
    assert not _robo(g, 3024)["efetivo"]
    rel.local = datetime(2026, 10, 29, 9, 6)
    _status(g, rel, 3024)
    g.ciclo()                                   # consulta do gap não traz veto
    g.ciclo()
    assert 3024 in chamadas[1]                  # o vetado continua sendo mostrado como candidato
    assert not _robo(g, 3024)["efetivo"] and _robo(g, 3024)["motivo"].startswith("vetado pela analise")


def test_congelamento_espera_a_consulta_do_gap(tmp_path, rel):
    g = _g3(tmp_path, rel, analista=_analista_seq([[], []]))
    _pacote(g, {3024: (100, {"GERAL": _cel(10.0)}), 4023: (100, {"GERAL": _cel(5.0)})})
    rel.local = datetime(2026, 10, 29, 8, 40)
    _status(g, rel, 3024)
    g.ciclo()
    rel.local = datetime(2026, 10, 29, 9, 5, 30)     # depois das 09:05, mas antes do gap responder
    g._executar = lambda f: None                     # consulta do gap ainda "no ar"
    _status(g, rel, 3024)
    _status(g, rel, 4023)
    g.ciclo()
    assert _robo(g, 4023)["efetivo"]                 # ainda não congelou: a resposta do gap não chegou


def test_congelamento_tem_limite_mesmo_sem_resposta(tmp_path, rel):
    g = _g3(tmp_path, rel, analista=_analista_seq([[]]))
    _pacote(g, {3024: (100, {"GERAL": _cel(10.0)}), 4023: (100, {"GERAL": _cel(5.0)})})
    rel.local = datetime(2026, 10, 29, 8, 40)
    _status(g, rel, 3024)
    g.ciclo()
    g._executar = lambda f: None
    rel.local = datetime(2026, 10, 29, 9, 11)
    _status(g, rel, 3024)
    _status(g, rel, 4023)
    g.ciclo()
    assert not _robo(g, 4023)["efetivo"] and _robo(g, 4023)["motivo"] == "decisao do dia congelada"


def test_probabilidades_nao_ligam_robo_que_a_regra_deixa_fora(tmp_path, rel):
    g = _g3(tmp_path, rel, analista=_analista())
    _pacote(g, {3024: (100, {"GERAL": _cel(-5.0), "LATERAL": _cel(50.0)})})
    rel.local = datetime(2026, 10, 29, 8, 40)
    _status(g, rel, 3024)
    g.ciclo()
    g.ciclo()
    assert not _robo(g, 3024)["efetivo"]


def test_internet_vazia_nao_apaga_o_cache(tmp_path, rel):
    contextos = []

    def analista(contexto, magics, modelo):
        contextos.append(contexto)
        return {"probabilidades": PROBS, "surpresa_evento": False, "justificativa": "", "vetos": [], "modelo": modelo}
    respostas = [({"ES=F": {"ultimo": 7000.0, "var_pct": 1.0, "ts": 0}}, [{"titulo": "boa", "resumo": "", "fonte": "x"}]),
                 ({}, [])]
    g = Gerente(_cfg(tmp_path), relogio=rel.agora, relogio_utc=rel.agora_utc, executar=lambda f: f(),
                buscar_internet=lambda: respostas.pop(0), analista=analista)
    rel.local = datetime(2026, 10, 29, 10, 0)
    g.atualizar()
    g.atualizar()
    assert "ES=F" in contextos[1] and "boa" in contextos[1]


def test_refazer_decisao_nao_gasta_consulta(tmp_path, rel):
    chamadas = []
    g = _g3(tmp_path, rel, analista=_analista(chamadas=chamadas))
    rel.local = datetime(2026, 10, 29, 8, 30)      # antes de qualquer horário da agenda
    g.refazer()
    assert chamadas == []
    g.atualizar()                                   # o botão Atualizar, este sim, consulta
    assert len(chamadas) == 1


# ---- fase 4: diário e medição -------------------------------------------------------
from gerente.diario import ler_dia  # noqa: E402


def test_ciclo_grava_no_diario_so_quando_muda(g, rel):
    _status(g, rel, 3024)
    g.definir_modo(3024, "ligado")
    g.ciclo()
    g.ciclo()
    linhas = [l for l in ler_dia(g.cfg.pasta_dados, "2026-10-29") if l["tipo"] == "decisao"]
    assert len(linhas) == 1 and linhas[0]["robos"]["3024"]["efetivo"] is True


def test_fechamento_do_dia_depois_do_pregao(tmp_path, rel):
    g = Gerente(_cfg(tmp_path), relogio=rel.agora, relogio_utc=rel.agora_utc,
                fonte_conta=lambda: _conta(2600.0, rel.utc, {3024: -30.0}))
    rel.local = datetime(2026, 10, 29, 18, 40)
    g.ciclo()
    g.ciclo()
    fech = [l for l in ler_dia(g.cfg.pasta_dados, "2026-10-29") if l["tipo"] == "fechamento"]
    assert len(fech) == 1 and fech[0]["pl_por_magic"]["3024"] == -30.0


def test_medir_vetos_pelo_gerente(tmp_path, rel):
    g = Gerente(_cfg(tmp_path), relogio=rel.agora, relogio_utc=rel.agora_utc,
                pl_vetos=lambda: {3024: {date(2026, 10, 29): -80.0}})
    g.cfg.pasta_dados.mkdir(parents=True, exist_ok=True)
    (g.cfg.pasta_dados / "diario").mkdir()
    (g.cfg.pasta_dados / "diario" / "2026-10-29.jsonl").write_text(json.dumps(
        {"tipo": "decisao", "robos": {"3024": {"efetivo": False, "motivo": "vetado pela analise: x"}}}) + "\n")
    r = g.vetos_medidos()
    assert r["resumo"]["salvou"] == 80.0 and r["medidas"][0]["magic"] == 3024


# ---- movimento brusco e liberação de vetos ---------------------------------------
def test_movimento_brusco_dispara_consulta_extra_com_intervalo(tmp_path, rel):
    chamadas = []
    mov = {"WIN": -1.5, "WDO": 0.2}
    g = _g3(tmp_path, rel, analista=_analista(chamadas=chamadas), fonte_movimento=lambda: dict(mov))
    g._registrar_consulta(datetime(2026, 10, 29, 8, 40))
    g._registrar_consulta(datetime(2026, 10, 29, 9, 5))
    rel.local = datetime(2026, 10, 29, 11, 0)
    g.ciclo()
    assert len(chamadas) == 1
    assert g.instantaneo()["analise"]["resultado"]["motivo"].startswith("movimento brusco")
    rel.local = datetime(2026, 10, 29, 11, 10)
    rel.utc += 600
    g.ciclo()
    assert len(chamadas) == 1                         # dentro do intervalo de 30 min
    rel.local = datetime(2026, 10, 29, 11, 31)
    rel.utc += 1260
    g.ciclo()
    assert len(chamadas) == 2


def test_movimento_pequeno_nao_dispara(tmp_path, rel):
    chamadas = []
    g = _g3(tmp_path, rel, analista=_analista(chamadas=chamadas), fonte_movimento=lambda: {"WIN": -0.4, "WDO": 0.3})
    g._registrar_consulta(datetime(2026, 10, 29, 8, 40))
    g._registrar_consulta(datetime(2026, 10, 29, 9, 5))
    rel.local = datetime(2026, 10, 29, 11, 0)
    g.ciclo()
    assert chamadas == []


def test_liberar_vetos_religa_mesmo_depois_do_congelamento(tmp_path, rel):
    g = _g3(tmp_path, rel, analista=_analista(vetos=[3024]))
    _pacote(g, {3024: (100, {"GERAL": _cel(10.0)})})
    rel.local = datetime(2026, 10, 29, 8, 40)
    _status(g, rel, 3024)
    g.ciclo()
    g.ciclo()
    assert not _robo(g, 3024)["efetivo"]
    rel.local = datetime(2026, 10, 29, 11, 0)
    _status(g, rel, 3024)
    g._registrar_consulta(datetime(2026, 10, 29, 9, 5))
    g.liberar_vetos()
    assert _robo(g, 3024)["efetivo"]
    assert g.instantaneo()["analise"]["resultado"]["vetos"] == []


def test_movimento_brusco_sem_mcp_usa_m5_do_exportador(tmp_path, rel):
    chamadas = []
    g = _g3(tmp_path, rel, analista=_analista(chamadas=chamadas))       # sem fonte_movimento (sem MCP)
    g._registrar_consulta(datetime(2026, 10, 29, 8, 40))
    g._registrar_consulta(datetime(2026, 10, 29, 9, 5))
    g.cfg.pasta_troca.mkdir(parents=True, exist_ok=True)
    barras = lambda ini, fim: [{"hora": "2026.10.29 10:40", "fechamento": ini},  # noqa: E731
                               {"hora": "2026.10.29 10:45", "fechamento": ini},
                               {"hora": "2026.10.29 10:55", "fechamento": fim}]
    (g.cfg.pasta_troca / "m5.json").write_text(json.dumps(
        {"ts": rel.utc, "WIN": barras(100000, 98500), "WDO": barras(5000, 5000)}))
    rel.local = datetime(2026, 10, 29, 11, 0)
    g.ciclo()
    assert len(chamadas) == 1
    assert g.instantaneo()["analise"]["resultado"]["motivo"].startswith("movimento brusco: WIN -1.5%")


def test_m5_velho_do_exportador_e_ignorado(tmp_path, rel):
    chamadas = []
    g = _g3(tmp_path, rel, analista=_analista(chamadas=chamadas))
    g._registrar_consulta(datetime(2026, 10, 29, 8, 40))
    g._registrar_consulta(datetime(2026, 10, 29, 9, 5))
    g.cfg.pasta_troca.mkdir(parents=True, exist_ok=True)
    (g.cfg.pasta_troca / "m5.json").write_text(json.dumps({"ts": rel.utc - 3600, "WIN": [
        {"hora": "2026.10.29 10:45", "fechamento": 100000}, {"hora": "2026.10.29 10:55", "fechamento": 98000}], "WDO": []}))
    rel.local = datetime(2026, 10, 29, 11, 0)
    g.ciclo()
    assert chamadas == []


# ---- falha da análise não gasta o teto; nova tentativa em 5 min ---------------------
def test_consulta_que_falha_nao_conta_no_teto_e_tenta_de_novo_em_5_min(tmp_path, rel):
    chamadas = []
    g = _g3(tmp_path, rel, analista=_analista(chamadas=chamadas, falhar=True))
    rel.local = datetime(2026, 10, 29, 8, 40)
    g.ciclo()
    assert len(chamadas) == 1 and g.instantaneo()["analise"]["consultas_hoje"] == 0
    assert "api fora" in g.instantaneo()["analise"]["erro"]
    rel.local = datetime(2026, 10, 29, 8, 43)
    g.ciclo()
    assert len(chamadas) == 1                       # dentro dos 5 min, não insiste
    rel.local = datetime(2026, 10, 29, 8, 45, 30)
    g.ciclo()
    assert len(chamadas) == 2                       # tenta de novo


def test_botao_atualizar_tenta_mesmo_logo_apos_falha(tmp_path, rel):
    chamadas = []
    g = _g3(tmp_path, rel, analista=_analista(chamadas=chamadas, falhar=True))
    rel.local = datetime(2026, 10, 29, 10, 0)
    g.atualizar()
    g.atualizar()
    assert len(chamadas) >= 2 and g.instantaneo()["analise"]["consultas_hoje"] == 0
