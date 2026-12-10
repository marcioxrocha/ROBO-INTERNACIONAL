"""
Q-BOT · varredura de estratégias intradiárias no WIN (sem custo de IA)

Testa ~300 variações de 6 famílias clássicas, minuto a minuto, com custos:
  A) momento: direção do começo do dia -> operar à tarde
  B) gap: seguir ou ir contra o gap de abertura
  C) ORB: rompimento da faixa inicial (15/30/60 min)
  D) VWAP: afastamento grande da VWAP (voltar ou seguir)
  E) última hora: direção do dia -> última hora
  F) referência: agente RL diário (rl_vies.py) — não entra aqui
  G) CCI: cruzamentos em candles de 5 min (tendência e reversão) e CCI diário como viés

Contra overfit: separa DESCOBERTA (out/2021 a jun/2024) e VALIDAÇÃO
(jul/2024 a set/2026). Só conta como candidata a estratégia que ganha nas duas.
Resultados em R$ por MÊS com 1 contrato (custos: R$ 2,50 + 5 pts de
derrapagem na entrada e no stop).

Uso: python estudo_estrategias.py   -> saida/estudo_estrategias.txt / .csv
"""
from __future__ import annotations

from pathlib import Path

import numpy as np
import pandas as pd

AQUI = Path(__file__).resolve().parent
PONTO, CUSTO, SLIP = 0.20, 2.5, 5.0
M0, M1_ = 9 * 60, 17 * 60 + 50            # 09:00 .. 17:50
NM = M1_ - M0 + 1
CORTE = pd.Timestamp("2024-07-01")
T = lambda s: int(s[:2]) * 60 + int(s[3:5]) - M0   # "HH:MM" -> coluna


def carregar():
    f = AQUI / "dados" / "historico_WIN.csv"
    b = f.read_bytes()[:4]
    enc = "utf-16" if b[:2] in (b"\xff\xfe", b"\xfe\xff") or b"\x00" in b else "utf-8"
    df = pd.read_csv(f, sep="\t", encoding=enc)
    df.columns = [c.strip("<>").upper() for c in df.columns]
    t = pd.to_datetime(df.DATE.astype(str).str.replace(".", "-", regex=False) + " " + df.TIME.astype(str))
    df["dia"], df["col"] = t.dt.normalize(), t.dt.hour * 60 + t.dt.minute - M0
    vol = "VOL" if "VOL" in df and df.VOL.sum() > 0 else "TICKVOL"
    # diário completo (para ATR e fechamento de ontem), incluindo depois das 17:50
    g = df.groupby("dia")
    d = pd.DataFrame({"o": g.OPEN.first(), "h": g.HIGH.max(), "l": g.LOW.min(), "c": g.CLOSE.last()})
    tr = pd.concat([d.h - d.l, (d.h - d.c.shift()).abs(), (d.l - d.c.shift()).abs()], axis=1).max(axis=1)
    d["atr"] = tr.ewm(alpha=1 / 14, adjust=False).mean().shift()   # ATR até ONTEM
    d["c_ontem"] = d.c.shift()
    d["ema20"] = d.c.ewm(span=20, adjust=False).mean().shift()
    d = d.dropna().iloc[20:]
    df = df[df.dia.isin(d.index) & (df.col >= 0) & (df.col < NM)]
    idx = {k: i for i, k in enumerate(d.index)}
    r = df.dia.map(idx).to_numpy()
    c = df.col.to_numpy()
    mats = {}
    for nome, col in (("O", "OPEN"), ("H", "HIGH"), ("L", "LOW"), ("C", "CLOSE"), ("V", vol)):
        m = np.full((len(d), NM), np.nan)
        m[r, c] = df[col].to_numpy(float)
        mats[nome] = m
    C = pd.DataFrame(mats["C"]).ffill(axis=1).bfill(axis=1).to_numpy()
    O = np.where(np.isnan(mats["O"]), C, mats["O"])
    H = np.where(np.isnan(mats["H"]), C, mats["H"])
    L = np.where(np.isnan(mats["L"]), C, mats["L"])
    V = np.nan_to_num(mats["V"])
    tp = (H + L + C) / 3
    vwap = np.cumsum(tp * V, axis=1) / np.maximum(np.cumsum(V, axis=1), 1)
    return d, O, H, L, C, vwap


def operar(O, H, L, C, e, x, s, st, preco=None):
    """e: coluna de entrada por dia (-1 = não opera); x: coluna de saída (escalar ou por dia);
    s: direção (+1/-1/0); st: distância do stop em pontos (por dia). Devolve R$ por dia."""
    n = len(e)
    e = np.asarray(e)
    x = np.broadcast_to(np.asarray(x), (n,))
    s = np.asarray(s, float)
    ok = (e >= 0) & (s != 0) & (e <= x)
    ee = np.clip(e, 0, NM - 1)
    rows = np.arange(n)
    px = O[rows, ee] if preco is None else np.asarray(preco, float)
    cols = np.arange(NM)[None, :]
    ativo = (cols >= ee[:, None]) & (cols <= x[:, None])
    nivel = px - s * st
    bate = ativo & np.where(s[:, None] > 0, L <= nivel[:, None], H >= nivel[:, None])
    tem = bate.any(axis=1)
    saida = np.where(tem, nivel - s * SLIP, C[rows, x])
    pts = (saida - px) * s - SLIP
    return np.where(ok, pts * PONTO - CUSTO, 0.0)


def estrategias(d, O, H, L, C, vwap):
    n = len(d)
    atr = d.atr.to_numpy()
    gap = (O[:, 0] - d.c_ontem.to_numpy()) / atr
    tend = np.sign(d.c_ontem.to_numpy() - d.ema20.to_numpy())
    todos = np.zeros(n, int)
    out = {}

    # A) momento: 09:00->T1 define a direção; entra em T1/16:00/17:00, sai 17:50
    for t1 in ("09:30", "10:00", "10:30", "11:00", "12:00"):
        ret = (C[:, T(t1) - 1] - O[:, 0]) / atr
        for ent in sorted({t1, "16:00", "17:00"}):
            if T(ent) < T(t1):
                continue
            for q in (0.0, 0.2):
                for k in (0.5, 1.0):
                    for lado, nome in ((1, "segue"), (-1, "contra")):
                        s = lado * np.sign(ret) * (np.abs(ret) > q)
                        out[f"A momento {nome} 09:00-{t1} entra {ent} |ret|>{q} stop {k}"] = operar(
                            O, H, L, C, todos + T(ent), T("17:50"), s, k * atr)
    # B) gap
    for g in (0.1, 0.3, 0.5):
        for lado, nome in ((1, "segue"), (-1, "contra")):
            s = lado * np.sign(gap) * (np.abs(gap) > g)
            for sai in ("09:30", "10:00", "11:00", "12:00", "17:50"):
                for k in (0.5, 1.0):
                    out[f"B gap {nome} |gap|>{g} sai {sai} stop {k}"] = operar(O, H, L, C, todos, T(sai), s, k * atr)
    # C) ORB
    for fim in ("09:15", "09:30", "10:00"):
        f = T(fim)
        hi, lo = H[:, :f].max(axis=1), L[:, :f].min(axis=1)
        jan = np.arange(NM)[None, :]
        jan = (jan >= f) & (jan <= T("12:00"))
        up = jan & (H > hi[:, None])
        dn = jan & (L < lo[:, None])
        iu = np.where(up.any(1), up.argmax(1), 10**6)
        idn = np.where(dn.any(1), dn.argmax(1), 10**6)
        e = np.where(np.minimum(iu, idn) < 10**6, np.minimum(iu, idn), -1)
        s0 = np.where(iu < idn, 1, np.where(idn < iu, -1, 0))
        for filtro, s in (("", s0), (" só a favor da tendência", np.where(s0 == tend, s0, 0))):
            for k in (0.4, 0.6, 1.0):
                for sai in ("13:00", "17:50"):
                    # ordem stop: entra no nível rompido (+/- 1 tick), não na abertura do candle
                    preco = np.where(s0 > 0, hi + 5, lo - 5)
                    out[f"C ORB {fim}{filtro} stop {k} sai {sai}"] = operar(O, H, L, C, e, T(sai), s, k * atr, preco)
    # D) VWAP: 1º afastamento > k×ATR depois das 10:00
    desvio = (C - vwap) / atr[:, None]
    jan = np.arange(NM)[None, :] >= T("10:00")
    for kv in (0.5, 0.8, 1.2):
        ev = jan & (np.abs(desvio) > kv)
        e = np.where(ev.any(1), ev.argmax(1), -1)
        sd = np.sign(desvio[np.arange(n), np.clip(e, 0, NM - 1)])
        for lado, nome in ((-1, "volta"), (1, "segue")):
            for dur in (30, 60, None):
                x = np.minimum(np.clip(e, 0, None) + dur, T("17:50")) if dur else T("17:50")
                for k in (0.3, 0.5):
                    out[f"D VWAP {nome} desvio>{kv} por {dur or 'até 17:50'} min stop {k}"] = operar(
                        O, H, L, C, np.where(e >= 0, e + 1, -1).clip(-1, NM - 1), x, lado * sd, k * atr)
    # G) CCI em candles de 5 min (1ª ocorrência do dia entre 09:30 e 16:00)
    nb = NM // 5
    H5 = H[:, :nb * 5].reshape(n, nb, 5).max(2)
    L5 = L[:, :nb * 5].reshape(n, nb, 5).min(2)
    C5 = C[:, 4:nb * 5:5]
    tp5 = pd.Series(((H5 + L5 + C5) / 3).ravel())
    for per in (14, 20):
        media = tp5.rolling(per).mean()
        mad = tp5.rolling(per).apply(lambda v: np.abs(v - v.mean()).mean(), raw=True)
        cci = ((tp5 - media) / (0.015 * mad)).to_numpy().reshape(n, nb)
        ant = np.concatenate([np.full((n, 1), np.nan), cci[:, :-1]], axis=1)
        janela = (np.arange(nb)[None, :] >= T("09:30") // 5) & (np.arange(nb)[None, :] <= T("16:00") // 5)
        for nivel in (100, 200):
            for modo in ("tendência", "reversão"):
                if modo == "tendência":   # cruza +nível p/ cima = compra; -nível p/ baixo = venda
                    compra = (ant <= nivel) & (cci > nivel)
                    venda = (ant >= -nivel) & (cci < -nivel)
                else:                     # volta de baixo de -nível = compra; volta de cima de +nível = venda
                    compra = (ant <= -nivel) & (cci > -nivel)
                    venda = (ant >= nivel) & (cci < nivel)
                compra &= janela
                venda &= janela
                ic = np.where(compra.any(1), compra.argmax(1), 10**6)
                iv = np.where(venda.any(1), venda.argmax(1), 10**6)
                b = np.minimum(ic, iv)
                e = np.where(b < 10**6, np.minimum((b + 1) * 5, NM - 1), -1)
                s = np.where(ic < iv, 1, np.where(iv < ic, -1, 0))
                for k in (0.4, 0.6):
                    for sai in ("13:00", "17:50"):
                        out[f"G CCI({per}) M5 {modo} ±{nivel} stop {k} sai {sai}"] = operar(O, H, L, C, e, T(sai), s, k * atr)
    # CCI diário como viés: CCI(20) de ontem > +100 compra / < -100 vende, na abertura (09:00 ou 09:30)
    tpd = (d.h + d.l + d.c) / 3
    ccid = ((tpd - tpd.rolling(20).mean()) / (0.015 * tpd.rolling(20).apply(lambda v: np.abs(v - v.mean()).mean(), raw=True))).shift().to_numpy()
    for nivel in (0, 100):
        for lado, nome in ((1, "segue"), (-1, "contra")):
            s = lado * np.where(ccid > nivel, 1, np.where(ccid < -nivel, -1, 0))
            for ent in ("09:00", "09:30"):
                for k in (0.6, 1.0):
                    out[f"G CCI diário {nome} ±{nivel} entra {ent} stop {k}"] = operar(O, H, L, C, todos + T(ent), T("17:50"), s, k * atr)
    # E) última hora
    for t1 in ("16:00", "16:50"):
        ret = (C[:, T(t1) - 1] - O[:, 0]) / atr
        for lado, nome in ((1, "segue"), (-1, "contra")):
            for q in (0.0, 0.5):
                for k in (0.3, 0.5):
                    s = lado * np.sign(ret) * (np.abs(ret) > q)
                    out[f"E última hora {nome} dia até {t1} |ret|>{q} stop {k}"] = operar(
                        O, H, L, C, todos + T(t1), T("17:50"), s, k * atr)
    return out


def main():
    print("carregando M1 (5 anos)…", flush=True)
    d, O, H, L, C, vwap = carregar()
    print(f"{len(d)} pregões; testando estratégias…", flush=True)
    res = estrategias(d, O, H, L, C, vwap)
    idx = d.index
    desc, val = idx < CORTE, idx >= CORTE
    meses_d = desc.sum() / 21
    meses_v = val.sum() / 21
    linhas = []
    for nome, r in res.items():
        r = pd.Series(r, idx)
        op = r[r != 0]
        g, p = op[op > 0].sum(), -op[op < 0].sum()
        eq = r.cumsum()
        linhas.append({
            "estrategia": nome,
            "R$/mes descoberta": r[desc].sum() / meses_d,
            "R$/mes validacao": r[val].sum() / meses_v,
            "R$/mes 5 anos": r.sum() / (len(r) / 21),
            "PF": g / p if p > 0 else 9.99,
            "trades/mes": len(op) / (len(r) / 21),
            "pior seq R$": (eq - eq.cummax()).min(),
            "meses positivos %": 100 * (r.groupby([r.index.year, r.index.month]).sum() > 0).mean(),
        })
    t = pd.DataFrame(linhas)
    t["min(desc,val)"] = t[["R$/mes descoberta", "R$/mes validacao"]].min(axis=1)
    t = t.sort_values("min(desc,val)", ascending=False)
    passam = t[t["min(desc,val)"] > 0]
    pd.set_option("display.width", 260, "display.max_colwidth", 70)
    txt = (f"Varredura de estratégias · WIN · 1 contrato · custos incluídos\n"
           f"{len(t)} variações testadas; descoberta {idx[0].date()}..{(CORTE - pd.Timedelta(days=1)).date()} "
           f"| validação {CORTE.date()}..{idx[-1].date()}\n"
           f"Ganham nas duas metades: {len(passam)} de {len(t)} (por acaso, esperaríamos ~{len(t) // 4})\n\n"
           f"TOP 25 (ordenado pelo pior dos dois períodos):\n"
           + t.head(25).round(1).to_string(index=False)
           + "\n\nMelhor de cada família:\n"
           + t.groupby(t.estrategia.str[0]).head(1).round(1).to_string(index=False))
    print(txt)
    (AQUI / "saida").mkdir(exist_ok=True)
    (AQUI / "saida" / "estudo_estrategias.txt").write_text(txt, encoding="utf-8")
    t.to_csv(AQUI / "saida" / "estudo_estrategias.csv", sep=";", index=False)
    # guarda os resultados diários das 10 melhores para montar carteira depois
    pd.DataFrame({n: res[n] for n in t.estrategia.head(10)}, index=idx).to_csv(
        AQUI / "saida" / "estudo_estrategias_top10_diario.csv", sep=";")


if __name__ == "__main__":
    main()
