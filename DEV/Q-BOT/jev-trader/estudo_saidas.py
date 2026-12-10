"""
Q-BOT · estudo de entradas e saídas (sem custo de IA; só histórico M1 do MT5)

Pergunta: com o mesmo sinal de direção, o que muda o resultado?
  ENTRADAS: 09:30 a mercado  |  ORB (rompimento da faixa 09:00-09:30, até 12:00)
  SAÍDAS  : stop fixo + fechamento, alvo (RR 2 e 3), trailing stop (vários),
            breakeven, breakeven + trailing, saída por tempo (13:00)
  SINAIS  : sempre comprado, sempre vendido, ORB puro (1º rompimento),
            agente RL online (mediana de 3 configurações) e viés do TradingAgents

Simulação conservadora minuto a minuto: se o stop e o alvo cabem no mesmo
candle, conta o stop; trailing só usa máximas/mínimas de candles ANTERIORES.
Slippage de 5 pts na entrada e no stop; custo R$ 2,50 por contrato.

Uso: python estudo_saidas.py        -> saida/estudo_saidas.txt
"""
from __future__ import annotations

from pathlib import Path

import numpy as np
import pandas as pd

import rl_vies as rv

AQUI = Path(__file__).resolve().parent
SLIP = rv.SLIP_PTS
HM = lambda s: int(s[:2]) * 60 + int(s[3:5])

# nome: (stop k×ATR, alvo t×ATR ou None, trailing ×ATR ou None, breakeven em R ou None, saída)
SAIDAS = {
    "stop 0,4 · fech.":          (0.4, None, None, None, "17:50"),
    "stop 0,6 · fech.":          (0.6, None, None, None, "17:50"),
    "stop 1,0 · fech.":          (1.0, None, None, None, "17:50"),
    "stop 0,6 · alvo RR2":       (0.6, 1.2, None, None, "17:50"),
    "stop 0,6 · alvo RR3":       (0.6, 1.8, None, None, "17:50"),
    "trailing 0,4":              (0.6, None, 0.4, None, "17:50"),
    "trailing 0,6":              (0.6, None, 0.6, None, "17:50"),
    "trailing 1,0":              (0.6, None, 1.0, None, "17:50"),
    "breakeven 1R":              (0.6, None, None, 1.0, "17:50"),
    "breakeven 1R + trail 0,6":  (0.6, None, 0.6, 1.0, "17:50"),
    "stop 0,6 · sai 13:00":      (0.6, None, None, None, "13:00"),
}


def sim_compra(h, l, c, px, atr, k, t, tr, be):
    """Resultado em pontos de uma compra a partir do candle 0 (px = preço de entrada)."""
    n = len(h)
    if n == 0:
        return 0.0
    R = k * atr
    melhor_ant = np.maximum.accumulate(np.concatenate(([px], h[:-1])))
    nivel = np.full(n, px - R)
    if be:
        nivel = np.where(melhor_ant >= px + be * R, np.maximum(nivel, px), nivel)
    if tr:
        nivel = np.maximum(nivel, melhor_ant - tr * atr)
    bate = np.flatnonzero(l <= nivel)
    i_s = bate[0] if len(bate) else n
    i_t = n
    if t:
        alvo = np.flatnonzero(h >= px + t * atr)
        i_t = alvo[0] if len(alvo) else n
    if i_s < n and i_s <= i_t:
        saida = nivel[i_s] - SLIP
    elif i_t < n:
        saida = px + t * atr
    else:
        saida = c[-1]
    return saida - px - SLIP


def simular(h, l, c, px, atr, direcao, regra):
    k, t, tr, be, _ = regra
    if direcao > 0:
        return sim_compra(h, l, c, px, atr, k, t, tr, be)
    return sim_compra(-l, -h, -c, -px, atr, k, t, tr, be)


def recompensas(m1: pd.DataFrame, d: pd.DataFrame, dias: pd.Index) -> dict:
    """{(entrada, saida): DataFrame[rc, rv, orb]} em R$ por contrato, já com custos."""
    ontem_atr = d.atr.shift()
    e930, fim_orb = HM("09:30"), HM("12:00")
    res = {(e, s): {"rc": [], "rv": [], "orb": []} for e in ("09:30", "ORB") for s in SAIDAS}
    grupos = dict(tuple(m1.groupby("dia", sort=True)))
    for dia in dias:
        g = grupos[dia]
        atr = ontem_atr[dia]
        mins = g["min"].to_numpy()
        H, L, C, O = (g[x].to_numpy(float) for x in ("high", "low", "close", "open"))
        faixa = mins < e930
        orh, orl = (H[faixa].max(), L[faixa].min()) if faixa.any() else (np.nan, np.nan)
        i930 = np.searchsorted(mins, e930)
        # ORB: primeiro candle (09:30-12:00) que rompe a faixa
        janela = (mins >= e930) & (mins <= fim_orb)
        up = np.flatnonzero(janela & (H > orh)) if faixa.any() else []
        dn = np.flatnonzero(janela & (L < orl)) if faixa.any() else []
        for nome, regra in SAIDAS.items():
            ate = np.searchsorted(mins, HM(regra[4]), side="right")
            # 09:30 a mercado
            px = O[i930]
            s = slice(i930, ate)
            rcv = [simular(H[s], L[s], C[s], px, atr, dd, regra) * rv.PONTO - rv.CUSTO for dd in (1, -1)]
            r = res[("09:30", nome)]
            r["rc"].append(rcv[0]); r["rv"].append(rcv[1]); r["orb"].append(0.0)
            # ORB
            vals = []
            for dd, idx, nivel in ((1, up, orh + 5), (-1, dn, orl - 5)):
                if len(idx) and idx[0] < ate:
                    s2 = slice(idx[0], ate)
                    vals.append(simular(H[s2], L[s2], C[s2], nivel, atr, dd, regra) * rv.PONTO - rv.CUSTO)
                else:
                    vals.append(0.0)
            primeiro = 0.0
            if len(up) or len(dn):
                iu = up[0] if len(up) else 10**9
                idn = dn[0] if len(dn) else 10**9
                primeiro = vals[0] if iu < idn else vals[1] if idn < iu else 0.0
            r = res[("ORB", nome)]
            r["rc"].append(vals[0]); r["rv"].append(vals[1]); r["orb"].append(primeiro)
    return {k: pd.DataFrame(v, index=dias) for k, v in res.items()}


def metricas(r: pd.Series, n_op: int):
    op = r[r != 0]
    g, p = op[op > 0].sum(), -op[op < 0].sum()
    eq = r.cumsum()
    return r.sum(), (g / p if p > 0 else 9.99), (eq - eq.cummax()).min(), n_op


def main():
    print("lendo M1 e montando estados…", flush=True)
    m1 = rv.ler_m1(AQUI / "dados" / "historico_WIN.csv")
    d = rv.diario(m1)
    feats = rv.montar(m1, d, HM("09:30"), HM("17:50"), 1.0).iloc[20:]
    dias = feats.index
    print(f"{len(dias)} pregões; simulando {2 * len(SAIDAS)} combinações de entrada × saída…", flush=True)
    R = recompensas(m1, d, dias)
    ta = feats[feats.ta_ok > 0]
    aquec = dias[250]
    linhas = []
    for (ent, sai), df in R.items():
        base = df.assign(**feats[rv.FEATS])
        fora = df.index >= aquec  # mesma janela do RL para comparar
        sc, _, ddc, _ = metricas(df.rc[fora], fora.sum())
        sv, _, ddv, _ = metricas(df.rv[fora], fora.sum())
        so, pfo, ddo, _ = metricas(df.orb[fora], int((df.orb[fora] != 0).sum())) if ent == "ORB" else (np.nan,) * 4
        rl = []
        for esq in (1.0, 0.998, 0.995):
            acoes, r = rv.rodar_agente(base.rename(columns={}), esq, 10.0)
            rl.append(metricas(r[fora], int((acoes[fora] != 0).sum())))
        rl = np.array(rl)
        tas = ta.ta
        rta = np.where(tas > 0, df.rc[ta.index], np.where(tas < 0, df.rv[ta.index], 0.0)).sum() if len(ta) else np.nan
        linhas.append({
            "entrada": ent, "saída": sai,
            "sempre compra": sc, "sempre venda": sv, "ORB puro": so,
            "RL mediana R$": np.median(rl[:, 0]), "RL pior R$": rl[:, 0].min(),
            "RL PF": np.median(rl[:, 1]), "RL pior seq.": np.median(rl[:, 2]), "RL trades": int(np.median(rl[:, 3])),
            "TA 63 dias": rta,
        })
    t = pd.DataFrame(linhas).sort_values("RL mediana R$", ascending=False)
    pd.set_option("display.width", 250)
    txt = (f"Estudo de entradas × saídas · WIN · 1 contrato · custos incluídos · fora da amostra "
           f"{aquec.date()} a {dias[-1].date()}\n(RL = agente online, mediana de 3 configurações; "
           f"'pior seq.' = maior sequência de perdas em R$)\n\n" + t.round(2).to_string(index=False))
    print(txt)
    (AQUI / "saida").mkdir(exist_ok=True)
    (AQUI / "saida" / "estudo_saidas.txt").write_text(txt, encoding="utf-8")
    t.to_csv(AQUI / "saida" / "estudo_saidas.csv", sep=";", index=False)


if __name__ == "__main__":
    main()
