"""Decisão automática (spec seção 9): score pelo tipo de dia + máximo de robôs + regra dos 55%.

Modos por robô: "auto" (a regra decide), "ligado" (forçado: entra primeiro, ainda sujeito ao
máximo e aos 55%) e "desligado" (forçado).
"""
from .config import Config
from .risco import ItemRisco, pode_ligar

PESO_FRACA = 0.5


def score(stats: dict[str, dict], ativas: set[str],
          probs: dict[str, float] | None = None) -> tuple[float | None, str]:
    """Média ponderada das classes do dia: ex-ante ativas com peso 1; ex-post (fechamento) com peso =
    probabilidade dada pela análise. Amostra fraca pesa metade. Sem nada: GERAL."""
    pesos: dict[str, float] = {c: 1.0 for c in ativas if c in stats and c != "GERAL"}
    for c, p in (probs or {}).items():
        if c in stats and p > 0:
            pesos[c] = pesos.get(c, 0.0) + p
    pesos = {c: p * (PESO_FRACA if stats[c]["fraca"] else 1.0) for c, p in pesos.items()}
    if pesos:
        media = sum(p * stats[c]["media"] for c, p in pesos.items()) / sum(pesos.values())
        return media, ", ".join(sorted(pesos))
    if "GERAL" in stats:
        return stats["GERAL"]["media"], "GERAL"
    return None, "sem estatistica"


def decidir(modos: dict[int, str], scores: dict[int, float | None], riscos: dict[int, float],
            pl_dia: dict[int, float], cfg: Config) -> dict[int, tuple[bool, str]]:
    resultado: dict[int, tuple[bool, str]] = {}
    fila = [m for m, modo in modos.items() if modo == "ligado"]
    for m, modo in modos.items():
        if modo == "desligado":
            resultado[m] = (False, "desligado")
        elif modo == "auto":
            s = scores.get(m)
            if s is None:
                resultado[m] = (False, "sem estatistica")
            elif s <= 0:
                resultado[m] = (False, "score negativo no tipo de dia")
    fila += sorted((m for m, modo in modos.items() if modo == "auto" and m not in resultado),
                   key=lambda m: scores[m], reverse=True)

    ligados: set[int] = set()
    for m in fila:
        itens = [ItemRisco(x, x in ligados, riscos.get(x, 0.0), pl_dia.get(x, 0.0)) for x in modos]
        ok, motivo = pode_ligar(itens, m, cfg)
        resultado[m] = (ok, motivo)
        if ok:
            ligados.add(m)
    return resultado
