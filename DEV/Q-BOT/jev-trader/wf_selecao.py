"""
Q-BOT · walk-forward honesto da ESCOLHA de estratégias (faixas móveis)

Problema: escolher "as melhores" olhando o período inteiro é overfit.
Aqui a escolha é feita como seria na vida real:
  a cada 3 meses, olha só os últimos N meses (treino), escolhe as k melhores
  estratégias entre ~340 variações, opera os 3 meses seguintes (teste) e anda.
  O resultado junta SÓ os trechos de teste.

Uso:
  python wf_selecao.py --gerar    # calcula e salva os resultados diários de todas (≈2 min)
  python wf_selecao.py            # roda o walk-forward da escolha
"""
from __future__ import annotations

import argparse
from pathlib import Path

import numpy as np
import pandas as pd

AQUI = Path(__file__).resolve().parent
ARQ = AQUI / "saida" / "todas_estrategias_diario.csv.gz"


def gerar():
    import estudo_estrategias as ee
    import estudo_setups_br as br
    d, O, H, L, C, vwap = ee.carregar()
    res = ee.estrategias(d, O, H, L, C, vwap)
    res.update(br.setups(d, O, H, L, C))
    df = pd.DataFrame(res, index=d.index)
    rl = AQUI / "saida" / "rl_vies_dias.csv"
    if rl.exists():  # o RL já é fora da amostra; entra como mais uma candidata
        r = pd.read_csv(rl, sep=";", index_col=0, parse_dates=True)["resultado_rl"]
        df["RL diário (online)"] = r.reindex(df.index).fillna(0.0)
    df.round(2).to_csv(ARQ, sep=";")
    print(f"salvo {ARQ.name}: {df.shape[1]} estratégias × {df.shape[0]} pregões")


def mes_add(t, m):
    y, mm = t.year + (t.month - 1 + m) // 12, (t.month - 1 + m) % 12 + 1
    return pd.Timestamp(y, mm, 1)


def walk(df, treino, k, criterio):
    ini = mes_add(pd.Timestamp(df.index[0].year, df.index[0].month, 1), treino)
    partes, escolhas = [], []
    while ini <= df.index[-1]:
        tr = df[(df.index >= mes_add(ini, -treino)) & (df.index < ini)]
        te = df[(df.index >= ini) & (df.index < mes_add(ini, 3))]
        if len(te) == 0:
            break
        if criterio == "lucro":
            nota = tr.sum()
        else:  # "sharpe" diário
            nota = tr.mean() / tr.std().replace(0, np.nan) * np.sqrt(252)
        melhores = nota[nota > 0].sort_values(ascending=False).head(k).index
        r = te[melhores].sum(axis=1) if len(melhores) else pd.Series(0.0, te.index)
        partes.append(r)
        escolhas.append((ini.date(), list(melhores)))
        ini = mes_add(ini, 3)
    return pd.concat(partes), escolhas


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--gerar", action="store_true")
    a = ap.parse_args()
    if a.gerar or not ARQ.exists():
        gerar()
        if a.gerar:
            return
    df = pd.read_csv(ARQ, sep=";", index_col=0, parse_dates=True)
    out = [f"Walk-forward da escolha · {df.shape[1]} candidatas · teste de 3 em 3 meses · só resultados fora da amostra",
           "(k = quantas estratégias opera ao mesmo tempo, 1 contrato cada)\n",
           f"{'treino':>7} {'k':>2} {'critério':>8} | {'R$/mês total':>12} {'R$/mês por contrato':>19} {'meses +':>7} {'pior seq R$':>11} período"]
    melhor_txt = None
    for treino in (6, 12, 24):
        for k in (1, 3, 5):
            for crit in ("lucro", "sharpe"):
                r, esc = walk(df, treino, k, crit)
                meses = r.groupby([r.index.year, r.index.month]).sum()
                eq = r.cumsum()
                out.append(f"{treino:>5}m {k:>2} {crit:>8} | {meses.mean():>12.0f} {meses.mean() / k:>19.0f} "
                           f"{100 * (meses > 0).mean():>6.0f}% {(eq - eq.cummax()).min():>11.0f} {r.index[0].date()}..{r.index[-1].date()}")
                if treino == 12 and k == 3 and crit == "sharpe":
                    melhor_txt = esc
    out.append("\nExemplo de escolhas (treino 12m, k=3, sharpe) — muda a cada trimestre?")
    for dt, e in (melhor_txt or [])[-6:]:
        out.append(f"  {dt}: " + " | ".join(x[:55] for x in e))
    txt = "\n".join(out)
    print(txt)
    (AQUI / "saida" / "wf_selecao.txt").write_text(txt, encoding="utf-8")


if __name__ == "__main__":
    main()
