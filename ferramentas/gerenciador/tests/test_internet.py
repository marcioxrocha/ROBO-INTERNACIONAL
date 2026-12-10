import json
from datetime import datetime, timezone

import pytest

from gerente.internet import buscar_cotacoes, buscar_noticias, cotacao_de_resposta_yahoo, noticias_de_rss

YAHOO = {"chart": {"result": [{"meta": {"symbol": "ES=F", "regularMarketPrice": 5050.0,
                                        "chartPreviousClose": 4000.0, "regularMarketTime": 1793260000},
                               "indicators": {"quote": [{"close": [4100.0, 4900.0, 5000.0, None, 5050.0]}]}}]}}

RSS = b"""<?xml version="1.0" encoding="UTF-8"?>
<rss version="2.0"><channel><title>X</title>
<item><title>Fed mant\xc3\xa9m juros</title><description><![CDATA[<p>Decis\xc3\xa3o veio como esperado.</p>]]></description>
<pubDate>Wed, 28 Oct 2026 18:05:00 GMT</pubDate></item>
<item><title>Noticia velha</title><description>antiga</description><pubDate>Mon, 26 Oct 2026 08:00:00 GMT</pubDate></item>
<item><title>Sem data</title></item>
</channel></rss>"""


def test_cotacao_de_resposta_yahoo_varia_contra_o_dia_anterior():
    c = cotacao_de_resposta_yahoo(YAHOO)
    assert c["ultimo"] == 5050.0 and c["var_pct"] == pytest.approx(1.0) and c["ts"] == 1793260000


def test_buscar_cotacoes_ignora_simbolo_que_falha():
    def http_get(url):
        if "EWZ" in url:
            raise OSError("fora")
        return json.dumps(YAHOO).encode()
    r = buscar_cotacoes(["ES=F", "EWZ"], http_get)
    assert set(r) == {"ES=F"}


def test_noticias_de_rss_filtra_por_data_e_limpa_html():
    desde = datetime(2026, 10, 28, 0, 0, tzinfo=timezone.utc)
    n = noticias_de_rss(RSS, "InfoMoney", desde)
    assert len(n) == 1
    assert n[0]["titulo"] == "Fed mantém juros" and n[0]["resumo"] == "Decisão veio como esperado."
    assert n[0]["fonte"] == "InfoMoney" and n[0]["hora"] == "2026-10-28T18:05:00+00:00"


def test_buscar_noticias_junta_feeds_mais_recentes_primeiro_e_ignora_feed_quebrado():
    def http_get(url):
        if "quebrado" in url:
            return b"<html>nao e rss"
        return RSS
    agora = datetime(2026, 10, 29, 8, 0, tzinfo=timezone.utc)
    n = buscar_noticias([["A", "http://a"], ["Q", "http://quebrado"]], http_get, agora, horas=18)
    assert [x["titulo"] for x in n] == ["Fed mantém juros"]


def test_antes_da_abertura_sem_barra_de_hoje_variacao_e_zero():
    # último negócio ontem (28/10); agora 29/10 08:40 de Brasília = 07:40 em Nova York (gmtoffset -14400)
    resp = {"chart": {"result": [{"meta": {"regularMarketPrice": 33.62, "regularMarketTime": 1793217600,
                                           "gmtoffset": -14400},
                                  "timestamp": [1793044800, 1793131200, 1793217600],
                                  "indicators": {"quote": [{"close": [34.9, 34.3, 33.62]}]}}]}}
    agora_utc = datetime(2026, 10, 29, 11, 40, tzinfo=timezone.utc).timestamp()
    c = cotacao_de_resposta_yahoo(resp, agora_utc)
    assert c["var_pct"] == 0.0 and c["pre_abertura"] is True


def test_rss_com_data_sem_fuso_e_tratado_como_utc():
    rss = b"""<rss><channel><item><title>A</title><pubDate>Wed, 28 Oct 2026 18:05:00 -0000</pubDate></item>
    </channel></rss>"""
    n = noticias_de_rss(rss, "X", datetime(2026, 10, 28, 0, 0, tzinfo=timezone.utc))
    assert len(n) == 1
