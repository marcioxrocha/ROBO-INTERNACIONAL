"""
Q-BOT · reprodução do robô "ESTRATÉGIA 6 - CCI" (estrategia6.mq5 + configs/1.set)
nos 5 anos de M1 do WIN, com custos, para medir de forma independente do Strategy Tester.

Regras (lidas do código + 1.set):
  * Indicadores no tempo gráfico do robô: SMA(28) do fechamento, CCI(49) do preço típico, RSI(9).
  * COMPRAS: nunca acontecem com o 1.set (janela 10:55 -> 09:05 é impossível).
  * VENDA: candle fechado com close > SMA, SMA caindo (SMA[0] < SMA[2]), CCI virou para baixo
    (CCI[2] < CCI[1] > CCI[0]; é o que a "média" mc do código significa na prática) e RSI > 55,
    entre 11:35 e 16:15, no máximo 1 ciclo por dia -> venda limitada em close + 30 (vale 1 candle).
  * Com 1 contrato: alvo em preço - 60, SEM stop; a cada candle o robô envia MAIS uma venda
    limitada em preço + 940 (o código não verifica se já existe -> as ordens se acumulam).
  * Com 2 contratos: precoVenda() SOMA os preços (não faz média) -> o "alvo" fica acima do
    mercado e o robô zera tudo a mercado no candle seguinte.
  * Com 3+ contratos: nenhuma regra -> fica até 16:15. Às 16:15 zera tudo.
  Conta netting (B3): uma posição só, alvo da posição mantido.

Também roda a versão "como o autor provavelmente quis" (sem acúmulo de ordens, preço médio
correto: 2º contrato em +940, depois stop médio+100 e alvo médio-420).

Uso: python estudo_robo_cci.py   -> saida/estudo_robo_cci.txt
"""
from __future__ import annotations

from pathlib import Path

import numpy as np
import pandas as pd

AQUI = Path(__file__).resolve().parent
PONTO, CUSTO, SLIP = 0.20, 2.5, 5.0          # R$/pt, R$ por contrato ida+volta, pts em ordens a mercado
P = dict(sma=28, cci=49, rsi=9, rsi_min=55, ent_off=30, add_off=940, tp1=60, sl2=100, tp2=420,
         ini=11 * 60 + 35, fim=16 * 60 + 15)


def ler_m1():
    f = AQUI / "dados" / "historico_WIN.csv"
    b = f.read_bytes()[:4]
    enc = "utf-16" if b[:2] in (b"\xff\xfe", b"\xfe\xff") or b"\x00" in b else "utf-8"
    df = pd.read_csv(f, sep="\t", encoding=enc)
    df.columns = [c.strip("<>").upper() for c in df.columns]
    t = pd.to_datetime(df.DATE.astype(str).str.replace(".", "-", regex=False) + " " + df.TIME.astype(str))
    return pd.DataFrame({"dia": t.dt.normalize(), "min": t.dt.hour * 60 + t.dt.minute,
                         "o": df.OPEN, "h": df.HIGH, "l": df.LOW, "c": df.CLOSE})


def indicadores(tf: pd.DataFrame):
    c = tf.c
    sma = c.rolling(P["sma"]).mean()
    tp = (tf.h + tf.l + tf.c) / 3
    m = tp.rolling(P["cci"]).mean()
    md = tp.rolling(P["cci"]).apply(lambda v: np.abs(v - v.mean()).mean(), raw=True)
    cci = (tp - m) / (0.015 * md)
    d = c.diff()
    up = d.clip(lower=0).ewm(alpha=1 / P["rsi"], adjust=False).mean()
    dn = (-d.clip(upper=0)).ewm(alpha=1 / P["rsi"], adjust=False).mean()
    rsi = 100 - 100 / (1 + up / dn.replace(0, np.nan))
    return sma.to_numpy(), cci.to_numpy(), rsi.fillna(50).to_numpy()


def simular(m1: pd.DataFrame, tfmin: int, modo: str):
    m1 = m1.copy()
    m1["bar"] = (m1["min"] // tfmin) * tfmin
    g = m1.groupby(["dia", "bar"], sort=True)
    tf = pd.DataFrame({"o": g.o.first(), "h": g.h.max(), "l": g.l.min(), "c": g.c.last()}).reset_index()
    sma, cci, rsi = indicadores(tf)
    tf["sinal"] = False
    i = np.arange(len(tf))
    ok = i >= 3
    s = np.zeros(len(tf), bool)
    # avaliado na abertura do candle j com os 3 candles fechados anteriores (j-1, j-2, j-3)
    j1, j2, j3 = i - 1, i - 2, i - 3
    s[ok] = ((tf.c.to_numpy()[j1[ok]] > sma[j1[ok]]) & (sma[j1[ok]] < sma[j3[ok]]) &
             (cci[j2[ok]] > cci[j3[ok]]) & (cci[j1[ok]] < cci[j2[ok]]) & (rsi[j1[ok]] > P["rsi_min"]))
    tf["sinal"] = s
    tf["close_ant"] = tf.c.shift()
    m1_por_dia = {d: x for d, x in m1.groupby("dia", sort=True)}
    res_dia, n_add, max_ctr = {}, 0, 0
    for dia, bars in tf.groupby("dia", sort=True):
        mm = m1_por_dia[dia]
        mins, H, L, O = mm["min"].to_numpy(), mm.h.to_numpy(), mm.l.to_numpy(), mm.o.to_numpy()
        pend_ent = []          # preços de vendas limitadas de entrada
        pend_add = []          # preços de vendas limitadas de reforço
        vol, avg, tp, sl = 0, 0.0, None, None
        operou, pl, zerado = False, 0.0, False

        def zerar(preco, slip=SLIP):
            nonlocal vol, pl, tp, sl
            pl += (avg - (preco + slip)) * vol * PONTO - CUSTO * vol
            vol, tp, sl = 0, None, None

        for b in bars.itertuples():
            t = b.bar
            if zerado:
                break
            # ---- avaliação na abertura do candle
            if t >= P["fim"]:
                if vol:
                    zerar(b.o)
                pend_ent.clear(); pend_add.clear()
                zerado = True
                break
            cancela = True
            if (not operou) and vol == 0 and b.sinal and P["ini"] <= t:
                pend_ent.append(b.close_ant + P["ent_off"])
                cancela = False
            if vol:
                if modo == "real":
                    if vol == 1:
                        pend_add.append(avg + P["add_off"])       # acumula 1 ordem por candle
                        tp = avg - P["tp1"]
                        cancela = False
                    elif vol == 2:                                # soma de preços -> alvo acima do mercado -> zera
                        zerar(b.o)
                        cancela = True
                else:  # "intencao"
                    if vol == 1:
                        if not pend_add:
                            pend_add.append(avg + P["add_off"])
                        tp = avg - P["tp1"]
                        cancela = False
                    elif vol == 2:
                        tp, sl = avg - P["tp2"], avg + P["sl2"]
                        cancela = False
            if cancela:
                pend_ent.clear(); pend_add.clear()
            # ---- minutos do candle: execuções
            if not pend_ent and not pend_add and not vol:
                continue
            a0, a1 = np.searchsorted(mins, t), np.searchsorted(mins, t + tfmin)
            for o_, h_, l_ in zip(O[a0:a1], H[a0:a1], L[a0:a1]):
                if pend_ent and vol == 0:
                    alvo_ent = min(pend_ent)
                    if h_ >= alvo_ent:
                        preco = max(o_, alvo_ent)
                        n = sum(1 for p in pend_ent if h_ >= p)
                        vol, avg, operou = n, preco, True
                        pend_ent.clear()
                        continue       # conservador: não usa o resto do minuto da entrada
                if vol:
                    if sl is not None and h_ >= sl:
                        zerar(sl); continue
                    if tp is not None and l_ <= tp:
                        zerar(tp, 0.0); continue
                    if pend_add and h_ >= pend_add[0]:
                        n = len(pend_add)
                        avg = (avg * vol + pend_add[0] * n) / (vol + n)
                        vol += n
                        n_add += 1
                        max_ctr = max(max_ctr, vol)
                        pend_add.clear()
        if vol:  # segurança (não deveria acontecer)
            zerar(bars.c.iloc[-1])
        if operou:
            res_dia[dia] = pl
    return pd.Series(res_dia).sort_index(), n_add, max_ctr


def resumo(nome, r: pd.Series, n_dias_total: int, extra=""):
    if r.empty:
        return f"{nome}: nenhuma operação"
    g, p = r[r > 0].sum(), -r[r < 0].sum()
    eq = r.cumsum()
    meses = n_dias_total / 21
    anos = " ".join(f"{k}:{v:+.0f}" for k, v in r.groupby(r.index.year).sum().items())
    return (f"{nome:30s} {len(r):4d} dias  R$/mês {r.sum() / meses:+7.0f}  PF {g / p if p else 9.99:4.2f}  "
            f"acerto {100 * (r > 0).mean():3.0f}%  pior dia R$ {r.min():+6.0f}  pior seq R$ {(eq - eq.cummax()).min():+7.0f}"
            f"{extra}\n{'':32s}por ano: {anos}")


def main():
    import sys
    tfs = [int(x) for x in sys.argv[1:]] or [1, 2, 3, 5, 10, 15]
    print("lendo M1…", flush=True)
    m1 = ler_m1()
    n_dias = m1.dia.nunique()
    out = [f"Robô ESTRATÉGIA 6 - CCI (1.set) · WIN {m1.dia.min().date()} a {m1.dia.max().date()} · "
           f"custos R$ {CUSTO}/contrato + {SLIP:.0f} pts em ordens a mercado\n"
           "O 1.set usa o tempo gráfico do gráfico (intervalo=0); por isso testo vários.\n"]
    for tfm in tfs:
        for modo, rot in (("real", "como está no código"), ("intencao", "corrigido (intenção)")):
            r, nadd, mx = simular(m1, tfm, modo)
            out.append(resumo(f"M{tfm} · {rot}", r, n_dias, f"  reforços executados: {nadd} (máx {mx} contratos)"))
        print(f"M{tfm} pronto", flush=True)
    txt = "\n".join(out)
    print(txt)
    with open(AQUI / "saida" / "estudo_robo_cci.txt", "a", encoding="utf-8") as f:
        f.write(txt + "\n\n")


if __name__ == "__main__":
    main()
