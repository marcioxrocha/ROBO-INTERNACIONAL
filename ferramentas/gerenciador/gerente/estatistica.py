"""Estatística de um robô por tipo de dia, combinando as fontes (spec 7.2).

Pesos: demo 3, WIN@R 2, WIN$ 1. WIN$ (5 anos, OHLC) só entra numa classe quando demo + WIN@R
têm menos de MIN_DIAS dias nela. Célula com menos de MIN_DIAS dias é "amostra fraca".
"""
from collections import defaultdict
from datetime import date

PESOS = {"demo": 3.0, "WIN@R": 2.0, "WIN$": 1.0}
MIN_DIAS = 10


def _celula(por_fonte: dict[str, list[tuple[date, float]]]) -> dict:
    # amostra = dias distintos (demo e WIN@R cobrem as mesmas datas desde 18/06; não somar os dois)
    principais = len({d for f, v in por_fonte.items() if f != "WIN$" for d, _ in v})
    usadas = {f: v for f, v in por_fonte.items() if v and (f != "WIN$" or principais < MIN_DIAS)}
    valores = [x for v in usadas.values() for _, x in v]
    dias = len({d for v in usadas.values() for d, _ in v})
    peso_total = sum(PESOS.get(f, 1.0) * len(v) for f, v in usadas.items())
    media = sum(PESOS.get(f, 1.0) * sum(x for _, x in v) for f, v in usadas.items()) / peso_total
    return {
        "n": dias,
        "media": round(media, 2),
        "pct_neg": round(100.0 * sum(1 for x in valores if x < 0) / len(valores), 1),
        "pior": round(min(valores), 2),
        "fontes": {f: len(v) for f, v in usadas.items()},
        "fraca": dias < MIN_DIAS,
    }


def estatisticas(pl_por_fonte: dict[str, dict[date, float]],
                 classes_por_dia: dict[date, set[str]]) -> dict[str, dict]:
    celulas: dict[str, dict[str, list[tuple[date, float]]]] = defaultdict(lambda: defaultdict(list))
    for fonte, dias in pl_por_fonte.items():
        for dia, pl in dias.items():
            for classe in ("GERAL", *classes_por_dia.get(dia, ())):
                celulas[classe][fonte].append((dia, pl))
    return {classe: _celula(por_fonte) for classe, por_fonte in celulas.items()}
