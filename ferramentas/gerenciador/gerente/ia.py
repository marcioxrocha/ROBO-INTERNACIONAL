"""Consulta ao DeepSeek (API compatível com OpenAI) para classificar o dia e vetar robôs.

A IA nunca liga robô (spec decisão 10): devolve probabilidades das classes ex-post, se o evento
surpreendeu, uma justificativa curta e vetos de robôs em modo Auto. Tudo validado aqui.
"""
import json
import urllib.error
import urllib.parse
import urllib.request
from typing import Callable

from .rede import contexto_ssl

CHARS_POR_TOKEN = 3.5
CLASSES_IA = ("QUEDA_CONTINUA", "ALTA_CONTINUA", "LATERAL")

INSTRUCOES = """Você é um analista do mercado brasileiro de mini-índice (WIN). Classifique o pregão de HOJE.
Responda SOMENTE um objeto JSON com:
- "probabilidades": {"QUEDA_CONTINUA": p, "ALTA_CONTINUA": p, "LATERAL": p} (somam 1; QUEDA_CONTINUA = fechar
  2% ou mais abaixo de ontem, ALTA_CONTINUA = 2% ou mais acima, LATERAL = o resto);
- "surpresa_evento": true se um evento de hoje saiu diferente do esperado, senão false;
- "justificativa": no máximo 3 frases em português;
- "vetos": lista de {"magic": número, "motivo": texto} SOMENTE dos robôs da lista "candidatos" que você
  desaconselha hoje. Você não pode ligar robôs. Lista vazia se não vetar nenhum."""


def montar_contexto(fixos: list[str], noticias: list[str], max_tokens: int) -> tuple[str, int]:
    """Junta os blocos fixos (nunca cortados) e o máximo de notícias, na ordem dada, que couber."""
    texto = "\n\n".join(fixos)
    limite = int(max_tokens * CHARS_POR_TOKEN)
    incluidas = 0
    for n in noticias:
        candidato = f"{texto}\n- {n}" if incluidas else f"{texto}\n\nNOTICIAS:\n- {n}"
        if len(candidato) > limite:
            break
        texto, incluidas = candidato, incluidas + 1
    return texto, incluidas


def validar_resposta(texto: str, magics_auto: set[int]) -> dict:
    try:
        d = json.loads(texto)
        probs = {c: float(d["probabilidades"][c]) for c in CLASSES_IA}
    except (ValueError, KeyError, TypeError) as e:
        raise ValueError(f"resposta da IA invalida: {e}") from e
    if any(p < 0 for p in probs.values()) or sum(probs.values()) <= 0:
        raise ValueError("resposta da IA invalida: probabilidades negativas ou zeradas")
    total = sum(probs.values())
    probs = {c: p / total for c, p in probs.items()}
    vetos = []
    for v in d.get("vetos") or []:
        try:
            magic = int(v["magic"])
        except (KeyError, TypeError, ValueError):
            continue
        if magic in magics_auto:
            vetos.append({"magic": magic, "motivo": str(v.get("motivo", ""))[:200]})
    return {"probabilidades": probs, "surpresa_evento": bool(d.get("surpresa_evento", False)),
            "justificativa": str(d.get("justificativa", ""))[:500], "vetos": vetos}


def _erro_http(e: urllib.error.HTTPError) -> OSError:
    """Erro da API com a mensagem que ela mandou (nunca com cabeçalhos ou a chave)."""
    try:
        msg = json.loads(e.read()).get("error", {}).get("message", "")
    except (ValueError, AttributeError, OSError):
        msg = ""
    return OSError(f"API respondeu {e.code}: {msg or e.reason}"[:300])


def post_json(url: str, cabecalhos: dict, corpo: dict, timeout_s: float = 120.0) -> dict:
    req = urllib.request.Request(url, json.dumps(corpo).encode("utf-8"),
                                 {"Content-Type": "application/json", **cabecalhos})
    try:
        with urllib.request.urlopen(req, timeout=timeout_s, context=contexto_ssl()) as r:
            return json.loads(r.read())
    except urllib.error.HTTPError as e:
        raise _erro_http(e) from None


def modelos_disponiveis(url_chat: str, chave: str, timeout_s: float = 20.0) -> list[str]:
    """Modelos que a chave aceita (GET /models no mesmo servidor da API)."""
    partes = urllib.parse.urlsplit(url_chat)
    url = f"{partes.scheme}://{partes.netloc}/models"
    req = urllib.request.Request(url, headers={"Authorization": f"Bearer {chave}"})
    try:
        with urllib.request.urlopen(req, timeout=timeout_s, context=contexto_ssl()) as r:
            return [m["id"] for m in json.loads(r.read()).get("data", [])]
    except urllib.error.HTTPError as e:
        raise _erro_http(e) from None


def consultar(post: Callable[[str, dict, dict], dict], url: str, chave: str, modelo: str, contexto: str,
              magics_auto: set[int], tentativas: int = 2) -> dict:
    if not chave:
        raise ValueError("sem chave da API externa (variavel de ambiente GERENTE_CHAVE_EXTERNA)")
    corpo = {"model": modelo, "response_format": {"type": "json_object"}, "temperature": 0.2,
             "messages": [{"role": "system", "content": INSTRUCOES}, {"role": "user", "content": contexto}]}
    erro = None
    for _ in range(tentativas):
        resp = post(url, {"Authorization": f"Bearer {chave}"}, corpo)
        try:
            r = validar_resposta(resp["choices"][0]["message"]["content"], magics_auto)
            r["modelo"] = modelo
            return r
        except (ValueError, KeyError, IndexError, TypeError) as e:
            erro = e
    raise ValueError(f"IA respondeu invalido {tentativas} vezes: {erro}")


def montar_fixos(agora, motivo: str, classes: set[str], cotacoes: dict[str, dict], eventos: list,
                 candidatos: list[dict]) -> list[str]:
    """Blocos que nunca são cortados do contexto (spec 8.3): momento, classes, números, eventos e candidatos."""
    cot = "; ".join(f"{s} {c['ultimo']:g} (" + ("sem negocio hoje ainda" if c.get("pre_abertura")
                                                     else f"{c['var_pct']:+.2f}%") + ")"
                    for s, c in cotacoes.items()) or "indisponivel"
    ev = "; ".join(f"{nome} {quando:%H:%M}" for nome, quando in eventos) or "nenhum evento forte hoje"
    cand = "\n".join(f"- magic {c['magic']} | {c['nome']} | score {c['score']:.0f} | por {c['classes']}"
                     for c in candidatos) or "- nenhum"
    return [f"MOMENTO: {agora:%Y-%m-%d %H:%M} (consulta: {motivo})",
            f"CLASSES DO DIA (calculadas): {', '.join(sorted(classes)) or 'sem dados'}",
            f"COTACOES (variacao contra o dia anterior): {cot}",
            f"EVENTOS DE HOJE (horario de Brasilia): {ev}",
            f"CANDIDATOS (robos em Auto que a regra quer ligar; voce so pode vetar estes):\n{cand}"]
