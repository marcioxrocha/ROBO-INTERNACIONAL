"""Dados da internet para a IA: cotações (Yahoo Finance, sem chave) e notícias (RSS).

Rede só aqui, com timeout; quem chama guarda no cache e, se falhar, usa a última informação
disponível (spec 9.1). Nenhuma função lança por causa de uma fonte: a fonte com problema é pulada.
"""
import html
import json
import re
import urllib.parse
import urllib.request
import xml.etree.ElementTree as ET
import time
from datetime import datetime, timedelta, timezone
from email.utils import parsedate_to_datetime
from typing import Callable

from .rede import contexto_ssl

URL_YAHOO = "https://query1.finance.yahoo.com/v8/finance/chart/{}?range=5d&interval=1d"
AGENTE = "Mozilla/5.0 (gerenciador-robos)"


def http_get(url: str, timeout_s: float = 10.0) -> bytes:
    req = urllib.request.Request(url, headers={"User-Agent": AGENTE})
    with urllib.request.urlopen(req, timeout=timeout_s, context=contexto_ssl()) as r:
        return r.read()


def _dia(ts: float, offset: int):
    return datetime.fromtimestamp(ts + offset, tz=timezone.utc).date()


def cotacao_de_resposta_yahoo(resp: dict, agora_utc: float | None = None) -> dict:
    r = resp["chart"]["result"][0]
    meta = r["meta"]
    ultimo = float(meta["regularMarketPrice"])
    ts = int(meta.get("regularMarketTime") or 0)
    offset = int(meta.get("gmtoffset") or 0)
    if agora_utc is not None and ts and _dia(ts, offset) < _dia(agora_utc, offset):
        # mercado ainda não negociou hoje (pré-abertura): sem variação, não a de ontem
        return {"ultimo": ultimo, "var_pct": 0.0, "ts": ts, "pre_abertura": True}
    fechamentos = [c for c in r.get("indicators", {}).get("quote", [{}])[0].get("close", []) if c is not None]
    stamps = r.get("timestamp") or []
    barra_de_hoje = not stamps or not ts or _dia(stamps[-1], offset) == _dia(ts, offset)
    if len(fechamentos) >= 2:
        anterior = float(fechamentos[-2] if barra_de_hoje else fechamentos[-1])
    else:
        anterior = float(meta.get("previousClose") or ultimo)
    return {"ultimo": ultimo, "var_pct": round((ultimo / anterior - 1) * 100, 3), "ts": ts, "pre_abertura": False}


def buscar_cotacoes(simbolos: list[str], get: Callable[[str], bytes] = http_get) -> dict[str, dict]:
    resultado = {}
    for s in simbolos:
        try:
            resultado[s] = cotacao_de_resposta_yahoo(json.loads(get(URL_YAHOO.format(urllib.parse.quote(s)))),
                                                     time.time())
        except Exception:
            continue
    return resultado


def _limpar(texto: str | None) -> str:
    texto = re.sub(r"<[^>]+>", " ", html.unescape(texto or ""))
    return " ".join(texto.split())


def noticias_de_rss(xml_bytes: bytes, fonte: str, desde: datetime) -> list[dict]:
    raiz = ET.fromstring(xml_bytes)
    noticias = []
    for item in raiz.iter("item"):
        data = item.findtext("pubDate")
        if not data:
            continue
        try:
            quando = parsedate_to_datetime(data)
        except (TypeError, ValueError):
            continue
        if quando.tzinfo is None:  # "-0000" vem sem fuso: tratar como UTC
            quando = quando.replace(tzinfo=timezone.utc)
        quando = quando.astimezone(timezone.utc)
        if quando < desde:
            continue
        noticias.append({"titulo": _limpar(item.findtext("title")), "resumo": _limpar(item.findtext("description"))[:400],
                         "fonte": fonte, "hora": quando.isoformat()})
    return noticias


def buscar_noticias(feeds: list[list[str]], get: Callable[[str], bytes] = http_get, agora: datetime | None = None,
                    horas: int = 18) -> list[dict]:
    agora = agora or datetime.now().astimezone()
    desde = agora - timedelta(hours=horas)
    todas = []
    for fonte, url in feeds:
        try:
            todas += noticias_de_rss(get(url), fonte, desde)
        except Exception:
            continue
    return sorted(todas, key=lambda n: n["hora"], reverse=True)
