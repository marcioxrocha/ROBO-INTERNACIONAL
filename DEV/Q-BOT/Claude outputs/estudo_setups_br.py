"""
Q-BOT · setups BRASILEIROS de day trade testados no histórico do WIN (sem custo de IA)

Fontes (pesquisa):
  1) Gap Trap (QuantBrasil, testado lá no WDO 15 min): 1º candle de 15 min abre
     abaixo da mínima de ontem e fecha positivo; o candle seguinte rompe a máxima
     do 1º -> compra 1 tick acima; sai no fechamento, sem stop. Venda: espelho.
  2) Rompimento do 1º candle de 5 min (Trader Brasil): candle de 5 min FECHA além
     da máxima/mínima do 1º candle; stop no outro extremo do 1º candle; alvo 1:2;
     evita gaps > 300 pts.
  3) IFR-2 com tendência de 15 min (Trader Brasil): IFR(2) do 5 min < 5 com
     preço acima da MME20 do 15 min -> compra (espelho na venda); stop curto; alvo 1:2.
  4) MME20 no 5 min (estudo UDESC 2022): preço cruza a MME20 do 5 min a favor da
     MME20 do 15 min; 1 operação/dia.
Mesmas regras do resto: minuto a minuto, custos R$ 2,50 + 5 pts, stop antes do alvo
no mesmo candle, descoberta até jun/2024 e validação depois.

Uso: python estudo_setups_br.py  -> saida/estudo_setups_br.txt
"""
from __future__ import annotations

import numpy as np
import pandas as pd

import estudo_estrategias as ee

NM, T, SLIP, PONTO, CUSTO = ee.NM, ee.T, ee.SLIP, ee.PONTO, ee.CUSTO


def operar(O, H, L, C, e, x, s, st, alvo=None, preco=None):
    """Como ee.operar, com alvo opcional (pontos a favor, por dia)."""
    n = len(e)
    e = np.asarray(e)
    s = np.asarray(s, float)
    st = np.broadcast_to(np.asarray(st, float), (n,))
    ok = (e >= 0) & (s != 0) & (e <= x) & np.isfinite(st) & (st > 0)
    ee_ = np.clip(e, 0, NM - 1)
    rows = np.arange(n)
    px = O[rows, ee_] if preco is None else np.asarray(preco, float)
    cols = np.arange(NM)[None, :]
    ativo = (cols >= ee_[:, None]) & (cols <= x)
    nivel = px - s * st
    stop = ativo & np.where(s[:, None] > 0, L <= nivel[:, None], H >= nivel[:, None])
    i_s = np.where(stop.any(1), stop.argmax(1), 10**6)
    i_a = np.full(n, 10**6)
    if alvo is not None:
        alvo = np.broadcast_to(np.asarray(alvo, float), (n,))
        na = px + s * alvo
        hit = ativo & np.where(s[:, None] > 0, H >= na[:, None], L <= na[:, None])
        i_a = np.where(hit.any(1), hit.argmax(1), 10**6)
    saida = np.where((i_s < 10**6) & (i_s <= i_a), nivel - s * SLIP,
                     np.where(i_a < 10**6, px + s * (alvo if alvo is not None else 0), C[rows, x]))
    pts = (saida - px) * s - SLIP
    return np.where(ok, pts * PONTO - CUSTO, 0.0)


def barras(M, k, fn):
    n, nb = M.shape[0], NM // k
    return fn(M[:, :nb * k].reshape(n, nb, k), axis=2)


def ema_flat(M, span):
    v = pd.Series(M.ravel()).ewm(span=span, adjust=False).mean().to_numpy()
    return v.reshape(M.shape)


def rsi_flat(M, per=2):
    s = pd.Series(M.ravel())
    dlt = s.diff()
    up = dlt.clip(lower=0).ewm(alpha=1 / per, adjust=False).mean()
    dn = (-dlt.clip(upper=0)).ewm(alpha=1 / per, adjust=False).mean()
    return (100 - 100 / (1 + up / dn.replace(0, np.nan))).fillna(50).to_numpy().reshape(M.shape)


def primeiro(mask):
    return np.where(mask.any(1), mask.argmax(1), 10**6)


def setups(d, O, H, L, C):
    n = len(d)
    atr = d.atr.to_numpy()
    pdh, pdl = d.h.shift().to_numpy(), d.l.shift().to_numpy()
    c_ontem = d.c_ontem.to_numpy()
    fim = T("17:50")
    out = {}

    # 1) Gap Trap (15 min)
    o1, c1 = O[:, 0], C[:, 14]
    h1, l1 = H[:, :15].max(1), L[:, :15].min(1)
    seg = np.zeros((n, NM), bool); seg[:, 15:30] = True
    comp = (o1 < pdl) & (c1 > o1)
    vend = (o1 > pdh) & (c1 < o1)
    iu = primeiro(seg & (H > h1[:, None]))
    idn = primeiro(seg & (L < l1[:, None]))
    s = np.where(comp & (iu < 10**6), 1, np.where(vend & (idn < 10**6), -1, 0))
    e = np.where(s > 0, iu, np.where(s < 0, idn, -1))
    preco = np.where(s > 0, np.maximum(O[np.arange(n), np.clip(e, 0, NM - 1)], h1 + 5),
                     np.minimum(O[np.arange(n), np.clip(e, 0, NM - 1)], l1 - 5))
    out["1 Gap Trap 15min · sem stop · fech."] = operar(O, H, L, C, e, fim, s, 50 * atr, None, preco)
    out["1 Gap Trap 15min · stop no outro extremo · fech."] = operar(O, H, L, C, e, fim, s, np.abs(preco - np.where(s > 0, l1, h1)), None, preco)
    out["1 Gap Trap 15min · stop 0,5 ATR · fech."] = operar(O, H, L, C, e, fim, s, 0.5 * atr, None, preco)

    # 2) Rompimento do 1º candle de 5 min, com fechamento além
    h5, l5 = H[:, :5].max(1), L[:, :5].min(1)
    C5 = C[:, 4:(NM // 5) * 5:5]
    jan = (np.arange(C5.shape[1])[None, :] >= 1) & (np.arange(C5.shape[1])[None, :] <= T("12:00") // 5)
    bu = primeiro(jan & (C5 > h5[:, None]))
    bd = primeiro(jan & (C5 < l5[:, None]))
    b = np.minimum(bu, bd)
    s = np.where(bu < bd, 1, np.where(bd < bu, -1, 0))
    e = np.where(b < 10**6, np.minimum((b + 1) * 5, NM - 1), -1)
    px = O[np.arange(n), np.clip(e, 0, NM - 1)]
    risco = np.where(s > 0, px - l5, h5 - px)
    gap_ok = np.abs(O[:, 0] - c_ontem) <= 300
    for nome, filtro in (("", np.ones(n, bool)), (" · gap ≤ 300", gap_ok)):
        sf = np.where(filtro, s, 0)
        for rr in (1.0, 2.0, 3.0):
            out[f"2 1º candle 5min{nome} · alvo 1:{rr:g}"] = operar(O, H, L, C, e, fim, sf, risco, rr * risco)
        out[f"2 1º candle 5min{nome} · sem alvo · fech."] = operar(O, H, L, C, e, fim, sf, risco)

    # 3) IFR-2 no 5 min com tendência do 15 min (1ª ocorrência 09:30-16:00)
    rsi5 = rsi_flat(C5, 2)
    C15 = C[:, 14:(NM // 15) * 15:15]
    e15 = ema_flat(C15, 20)
    tend15 = np.repeat(np.sign(C15 - e15), 3, axis=1)
    faltam = C5.shape[1] - tend15.shape[1]
    if faltam > 0:
        tend15 = np.hstack([tend15, np.repeat(tend15[:, -1:], faltam, axis=1)])
    tend15 = tend15[:, :C5.shape[1]]
    tend15 = np.concatenate([np.zeros((n, 3)), tend15[:, :-3]], axis=1)  # só 15 min já FECHADO
    jb = np.arange(C5.shape[1])[None, :]
    jan = (jb >= T("09:30") // 5) & (jb <= T("16:00") // 5)
    for lim in (5, 10):
        bu = primeiro(jan & (rsi5 < lim) & (tend15 > 0))
        bd = primeiro(jan & (rsi5 > 100 - lim) & (tend15 < 0))
        b = np.minimum(bu, bd)
        s = np.where(bu < bd, 1, np.where(bd < bu, -1, 0))
        e = np.where(b < 10**6, np.minimum((b + 1) * 5, NM - 1), -1)
        for k in (0.2, 0.3):
            for rr in (1.0, 2.0):
                out[f"3 IFR2<{lim} + tendência 15min · stop {k} ATR · alvo 1:{rr:g}"] = operar(
                    O, H, L, C, e, fim, s, k * atr, rr * k * atr)

    # 4) MME20 no 5 min a favor da MME20 do 15 min (1 operação/dia)
    e5 = ema_flat(C5, 20)
    ant = np.concatenate([np.full((n, 1), np.nan), (C5 - e5)[:, :-1]], axis=1)
    cruza_up = (ant <= 0) & (C5 - e5 > 0)
    cruza_dn = (ant >= 0) & (C5 - e5 < 0)
    bu = primeiro(jan & cruza_up & (tend15 > 0))
    bd = primeiro(jan & cruza_dn & (tend15 < 0))
    b = np.minimum(bu, bd)
    s = np.where(bu < bd, 1, np.where(bd < bu, -1, 0))
    e = np.where(b < 10**6, np.minimum((b + 1) * 5, NM - 1), -1)
    for k in (0.3, 0.5):
        for rr, nm in ((None, "fech."), (2.0, "alvo 1:2")):
            out[f"4 MME20 5min + 15min · stop {k} ATR · {nm}"] = operar(
                O, H, L, C, e, fim, s, k * atr, None if rr is None else rr * k * atr)
    return out


def main():
    print("carregando M1…", flush=True)
    d, O, H, L, C, _ = ee.carregar()
    res = setups(d, O, H, L, C)
    idx = d.index
    desc, val = idx < ee.CORTE, idx >= ee.CORTE
    linhas = []
    for nome, r in res.items():
        r = pd.Series(r, idx)
        op = r[r != 0]
        g, p = op[op > 0].sum(), -op[op < 0].sum()
        eq = r.cumsum()
        linhas.append({"setup": nome,
                       "R$/mes desc.": r[desc].sum() / (desc.sum() / 21),
                       "R$/mes valid.": r[val].sum() / (val.sum() / 21),
                       "R$/mes 5 anos": r.sum() / (len(r) / 21),
                       "PF": g / p if p > 0 else 9.99,
                       "acerto %": 100 * (op > 0).mean() if len(op) else 0,
                       "trades/mes": len(op) / (len(r) / 21),
                       "pior seq R$": (eq - eq.cummax()).min()})
    t = pd.DataFrame(linhas)
    pd.set_option("display.width", 250, "display.max_colwidth", 60)
    txt = ("Setups brasileiros no WIN · 1 contrato · custos incluídos · "
           f"{idx[0].date()} a {idx[-1].date()} (validação desde {ee.CORTE.date()})\n\n" + t.round(1).to_string(index=False))
    print(txt)
    (ee.AQUI / "saida" / "estudo_setups_br.txt").write_text(txt, encoding="utf-8")


if __name__ == "__main__":
    main()
