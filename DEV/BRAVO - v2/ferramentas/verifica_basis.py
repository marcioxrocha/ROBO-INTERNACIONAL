"""Teste de aceitacao da serie de basis IBOV x futuro (Task 6).

Criterios:
  cobertura WIN$N x IBOV        > 90% dos dias do IBOV
  dias sem DI1 na data          < 10%
  desvio do z                   entre 1.0 e 2.5
  |media do z|                  < 0.6

O desvio nao e 1.0 de proposito: o z e calculado em janelas moveis
sobrepostas, entao os valores sao autocorrelacionados e o desvio
agregado sai acima de 1 por construcao. Exigir ~1,0 aqui reprovaria
uma serie sadia.
"""
import datetime as dt
import math
import sys

import MetaTrader5 as mt5

JANELA = 20


def serie(simbolo):
    r = mt5.copy_rates_range(simbolo, mt5.TIMEFRAME_D1,
                             dt.datetime(2021, 1, 1), dt.datetime(2026, 10, 17))
    return {} if r is None else {int(x["time"]): float(x["close"]) for x in r}


def main():
    mt5.initialize()
    win = serie("WIN$N")
    ibov = serie("IBOV")
    di = serie("DI1F27")
    print(f"barras: WIN$N={len(win)} IBOV={len(ibov)} DI1F27={len(di)}")

    comum = sorted(set(win) & set(ibov))
    cobertura = 100.0 * len(comum) / max(len(ibov), 1)
    sem_di = [d for d in comum if d not in di]
    pct_sem_di = 100.0 * len(sem_di) / max(len(comum), 1)

    zs = []
    for i, d in enumerate(comum):
        if i < JANELA:
            continue
        jan = [math.log(win[x] / ibov[x]) for x in comum[i - JANELA:i]]
        m = sum(jan) / len(jan)
        sd = (sum((j - m) ** 2 for j in jan) / len(jan)) ** 0.5
        if sd > 0:
            zs.append((math.log(win[d] / ibov[d]) - m) / sd)

    media = sum(zs) / len(zs)
    desvio = (sum((z - media) ** 2 for z in zs) / len(zs)) ** 0.5

    print(f"cobertura={cobertura:.1f}%  sem DI={pct_sem_di:.1f}%  "
          f"n={len(zs)}  media={media:.2f}  desvio={desvio:.2f}")

    ok = (cobertura > 90 and pct_sem_di < 10
          and 1.0 <= desvio <= 2.5 and abs(media) < 0.6)
    print("OK" if ok else "FALHA")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
