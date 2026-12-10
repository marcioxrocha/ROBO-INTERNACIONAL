import json

import pytest

from gerente.ia import consultar, montar_contexto, validar_resposta

BOA = {"probabilidades": {"QUEDA_CONTINUA": 0.2, "ALTA_CONTINUA": 0.1, "LATERAL": 0.7},
       "surpresa_evento": False, "justificativa": "Fed como esperado.",
       "vetos": [{"magic": 3024, "motivo": "evento"}, {"magic": 999, "motivo": "nao existe"}]}


def test_contexto_corta_noticias_antigas_e_nunca_os_fixos():
    fixos = ["INSTRUCOES " * 10, "NUMEROS " * 10]
    noticias = [f"noticia {i} " + "x" * 100 for i in range(50)]
    texto, n = montar_contexto(fixos, noticias, max_tokens=200)
    assert texto.startswith("INSTRUCOES") and "NUMEROS" in texto
    assert 0 < n < 50 and "noticia 0 " in texto and "noticia 49 " not in texto
    assert len(texto) / 3.5 <= 200 + 1


def test_contexto_fixos_maiores_que_o_teto_vao_inteiros_sem_noticias():
    texto, n = montar_contexto(["A" * 2000], ["noticia"], max_tokens=10)
    assert n == 0 and texto == "A" * 2000


def test_validar_resposta_boa_filtra_vetos_de_robos_auto():
    r = validar_resposta(json.dumps(BOA), {3024, 4023})
    assert r["probabilidades"]["LATERAL"] == pytest.approx(0.7)
    assert r["vetos"] == [{"magic": 3024, "motivo": "evento"}]


def test_validar_resposta_normaliza_probabilidades():
    ruim = dict(BOA, probabilidades={"QUEDA_CONTINUA": 20, "ALTA_CONTINUA": 10, "LATERAL": 70})
    r = validar_resposta(json.dumps(ruim), set())
    assert sum(r["probabilidades"].values()) == pytest.approx(1.0)


@pytest.mark.parametrize("texto", ["nao e json", json.dumps({"vetos": []}),
                                   json.dumps(dict(BOA, probabilidades={"LATERAL": -1, "QUEDA_CONTINUA": 0,
                                                                        "ALTA_CONTINUA": 0}))])
def test_validar_resposta_invalida(texto):
    with pytest.raises(ValueError):
        validar_resposta(texto, set())


def test_consultar_repete_uma_vez_e_devolve_modelo():
    respostas = ["lixo", json.dumps(BOA)]
    chamadas = []

    def post(url, cabecalhos, corpo):
        chamadas.append(corpo)
        return {"choices": [{"message": {"content": respostas[len(chamadas) - 1]}}]}

    r = consultar(post, "http://x", "chave", "deepseek-chat", "contexto", {3024})
    assert len(chamadas) == 2 and r["modelo"] == "deepseek-chat"
    assert chamadas[0]["model"] == "deepseek-chat" and chamadas[0]["response_format"] == {"type": "json_object"}
    assert r["vetos"] == [{"magic": 3024, "motivo": "evento"}]


def test_consultar_desiste_apos_duas_invalidas():
    def post(url, cabecalhos, corpo):
        return {"choices": [{"message": {"content": "lixo"}}]}
    with pytest.raises(ValueError):
        consultar(post, "http://x", "chave", "m", "c", set())


def test_consultar_sem_chave_falha_sem_chamar():
    def post(*a):
        pytest.fail("nao deveria chamar")
    with pytest.raises(ValueError, match="chave"):
        consultar(post, "http://x", "", "m", "c", set())


def test_montar_fixos_tem_classes_cotacoes_eventos_e_candidatos():
    from datetime import datetime

    from gerente.ia import montar_fixos

    blocos = montar_fixos(
        agora=datetime(2026, 10, 29, 9, 5), motivo="gap", classes={"CHOQUE_D2", "EVENTO"},
        cotacoes={"ES=F": {"ultimo": 7760.75, "var_pct": 1.319}},
        eventos=[("Fed", datetime(2026, 10, 29, 15, 0))],
        candidatos=[{"magic": 3024, "nome": "CCI v24", "score": 34.5, "classes": "CHOQUE_D2, EVENTO"}])
    texto = "\n".join(blocos)
    assert "2026-10-29 09:05" in texto and "gap" in texto
    assert "CHOQUE_D2" in texto and "EVENTO" in texto
    assert "ES=F" in texto and "+1.32%" in texto
    assert "Fed 15:00" in texto
    assert "3024" in texto and "CCI v24" in texto and "candidatos" in texto.lower()


def test_post_json_mostra_a_mensagem_de_erro_da_api(monkeypatch):
    import io
    import urllib.error

    from gerente import ia

    def falha(req, timeout=0, context=None):
        corpo = b'{"error":{"message":"The supported API model names are deepseek-flash, deepseek-v4-pro"}}'
        raise urllib.error.HTTPError(req.full_url, 400, "Bad Request", {}, io.BytesIO(corpo))
    monkeypatch.setattr(ia.urllib.request, "urlopen", falha)
    with pytest.raises(OSError, match="400.*deepseek-flash, deepseek-v4-pro"):
        ia.post_json("http://x", {"Authorization": "Bearer segredo"}, {})


def test_modelos_disponiveis(monkeypatch):
    import io

    from gerente import ia

    class Resp(io.BytesIO):
        def __enter__(self):
            return self

        def __exit__(self, *a):
            return False

    pedidos = []

    def ok(req, timeout=0, context=None):
        pedidos.append(req.full_url)
        return Resp(b'{"data":[{"id":"deepseek-flash"},{"id":"deepseek-v4-pro"}]}')
    monkeypatch.setattr(ia.urllib.request, "urlopen", ok)
    assert ia.modelos_disponiveis("https://api.deepseek.com/chat/completions", "k") == ["deepseek-flash", "deepseek-v4-pro"]
    assert pedidos == ["https://api.deepseek.com/models"]


def test_https_usa_certificados_embutidos_alem_dos_do_windows(monkeypatch):
    import io
    import ssl

    from gerente import ia, internet
    from gerente.rede import contexto_ssl

    ctx = contexto_ssl()
    assert isinstance(ctx, ssl.SSLContext) and ctx.verify_mode == ssl.CERT_REQUIRED and ctx.check_hostname
    assert ctx.cert_store_stats()["x509_ca"] > 100        # inclui o pacote certifi

    usados = []

    class Resp(io.BytesIO):
        def __enter__(self):
            return self

        def __exit__(self, *a):
            return False

    def urlopen(req, timeout=0, context=None):
        usados.append(context)
        return Resp(b'{"data": [], "choices": [{"message": {"content": "{}"}}]}')
    monkeypatch.setattr(ia.urllib.request, "urlopen", urlopen)
    monkeypatch.setattr(internet.urllib.request, "urlopen", urlopen)
    ia.post_json("https://x", {}, {})
    ia.modelos_disponiveis("https://x/chat/completions", "k")
    internet.http_get("https://x")
    assert len(usados) == 3 and all(isinstance(c, ssl.SSLContext) for c in usados)
