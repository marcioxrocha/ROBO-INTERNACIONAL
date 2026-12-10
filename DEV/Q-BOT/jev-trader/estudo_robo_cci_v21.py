"""
Q-BOT · reprodução do robô "CCI - v21" (estrategia/CCI.mq5 + configs/2/config.set)
nos 5 anos de M1 do WIN, com custos, de forma independente do Strategy Tester.

Parâmetros do config.set (2):
  tempo gráfico M1 · SMA(10) · CCI(30) · RSI(70) compra / RSI(50) venda · cci_media=4
  COMPRA: close<SMA, CCI cruza p/ cima da "média" (ver nota), SMA subindo, RSI70 < 20,
          09:15-13:20 -> compra limitada em close-20, stop -550, alvo +1550
          reforço: compra limitada em preço-20, stop -550, alvo +350 (da nova ordem)
  VENDA : close>SMA, CCI cruza p/ baixo da "média", SMA caindo, RSI50 > 0 (sempre),
          09:00-13:45 -> venda limitada em close+90, stop +200, alvo -550
          reforço: venda limitada em preço+140, stop +200, alvo -3000 (da nova ordem)
  Zera às 16:00 · perda diária do EA R$ 100 (realizado) · gestor diário da BASE:
  liga "trailing do dia" com +R$50, bloqueia ao devolver R$25, ou em -R$200.
  Trailing stop por tick (ativação 5 ticks, multiplicador 4,4, "profit move" 20 ticks).
  Nota: a "média" do CCI no código soma 3 valores e divide por 4 (cci_media) — reproduzido igual.

Simulação: cada candle M1 vira 4 "ticks" (abertura, extremos na ordem mais provável, fechamento).
Ordens limitadas sem derrapagem; stop, trailing e zeragem com 5 pts; custo R$ 2,50/contrato.
Conta netting (B3): reforço vira uma posição só, com stop/alvo da última ordem.

Uso: python estudo_robo_cci_v21.py  -> saida/estudo_robo_cci_v21.txt
"""
from __future__ import annotations

from pathlib import Path

import numpy as np
import pandas as pd

AQUI = Path(__file__).resolve().parent
PONTO, CUSTO, SLIP, TICK = 0.20, 2.5, 5.0, 5.0
C = dict(sma=10, cci=30, rsi_c=70, rsi_v=50, cci_media=4,
         e1=20, e2=90, e3=20, e4=140, rsi1=20, rsi2=0,
         tp1=1550, sl2=550, tp2=350, tp3=550, sl4=200, tp4=3000,
         perda_ea=100.0, dr_start=50.0, dr_high=50.0, dr_low=-200.0,
         c_ini=9 * 60 + 15, c_fim=13 * 60 + 20, v_ini=9 * 60, v_fim=13 * 60 + 45, termino=16 * 60,
         tr_ativ=5 * TICK, tr_mult=4.4, tr_move=20 * TICK)


def ler_m1(arq: Path):
    b = arq.read_bytes()[:4]
    enc = "utf-16" if b[:2] in (b"\xff\xfe", b"\xfe\xff") or b"\x00" in b else "utf-8"
    df = pd.read_csv(arq, sep="\t", encoding=enc)
    df.columns = [c.strip("<>").upper() for c in df.columns]
    t = pd.to_datetime(df.DATE.astype(str).str.replace(".", "-", regex=False) + " " + df.TIME.astype(str))
    return pd.DataFrame({"dia": t.dt.normalize(), "min": t.dt.hour * 60 + t.dt.minute,
                         "o": df.OPEN.astype(float), "h": df.HIGH.astype(float),
                         "l": df.LOW.astype(float), "c": df.CLOSE.astype(float)})


def rsi(c: pd.Series, n):
    d = c.diff()
    up = d.clip(lower=0).ewm(alpha=1 / n, adjust=False).mean()
    dn = (-d.clip(upper=0)).ewm(alpha=1 / n, adjust=False).mean()
    return (100 - 100 / (1 + up / dn.replace(0, np.nan))).fillna(50)


def sinais(m: pd.DataFrame):
    c = m.c
    sma = c.rolling(C["sma"]).mean().to_numpy()
    tp = (m.h + m.l + m.c) / 3
    mm = tp.rolling(C["cci"]).mean()
    md = tp.rolling(C["cci"]).apply(lambda v: np.abs(v - v.mean()).mean(), raw=True)
    cci = ((tp - mm) / (0.015 * md)).to_numpy()
    r70, r50 = rsi(c, C["rsi_c"]).to_numpy(), rsi(c, C["rsi_v"]).to_numpy()
    n = len(m)
    compra = np.zeros(n, bool)
    venda = np.zeros(n, bool)
    cv = c.to_numpy()
    k = C["cci_media"]
    for j in range(12, n):  # avaliação na abertura do candle j (dados até j-1)
        cc = [cci[j - 1 - i] for i in range(9)]
        mc0, mc1 = sum(cc[0:k - 1]) / k, sum(cc[k - 1:2 * (k - 1)]) / k
        m0, m2, c0 = sma[j - 1], sma[j - 3], cv[j - 1]
        if np.isnan(m2) or np.isnan(cc[8]):
            continue
        compra[j] = c0 < m0 and cc[1] < mc1 and cc[0] > mc0 and m0 > m2 and r70[j - 1] < C["rsi1"]
        venda[j] = c0 > m0 and cc[1] > mc1 and cc[0] < mc0 and m0 < m2 and r50[j - 1] > C["rsi2"]
    return compra, venda


class Dia:
    """Estado de um pregão (posição netting, ordens, gestores de risco)."""

    def __init__(s):
        s.ordens = []            # dicts: lado(+1/-1), preco, sl, tp
        s.lado, s.vol, s.avg, s.sl, s.tp, s.ultm = 0, 0, 0.0, 0.0, 0.0, None
        s.realizado = 0.0        # R$ bruto
        s.custos = 0.0
        s.ea_bloq = False
        s.dr_fase, s.dr_ref, s.dr_bloq = 0, 0.0, False
        s.trades = 0
        s.forcado = False

    # ---- gestor diário da BASE (por negócio fechado)
    def dr(s, pl_negocio):
        pl = s.realizado
        if s.dr_bloq:
            return
        if s.dr_fase == 0:
            if pl <= C["dr_low"]:
                s.dr_bloq = True
            elif pl >= C["dr_start"]:
                s.dr_fase, s.dr_ref = 1, pl
        else:
            if pl - s.dr_ref <= -C["dr_high"] / 2 and pl > 0:
                s.dr_bloq = True
            elif pl - s.dr_ref >= C["dr_high"]:
                s.dr_ref = pl
            elif pl <= C["dr_low"]:
                s.dr_bloq = True

    def fechar(s, preco, slip=True):
        s._sair(preco, slip)

    def executar_ordens(s, a, b):
        """Ordens limitadas no trecho de preço a->b (b = ponto atual)."""
        hi, lo = max(a, b), min(a, b)
        for o in list(s.ordens):
            if o["lado"] < 0 and hi >= o["preco"]:
                px = max(o["preco"], a) if a >= o["preco"] else o["preco"]
            elif o["lado"] > 0 and lo <= o["preco"]:
                px = min(o["preco"], a) if a <= o["preco"] else o["preco"]
            else:
                continue
            s.ordens.remove(o)
            if s.vol == 0:
                s.lado, s.vol, s.avg, s.ultm = o["lado"], 1, px, None
            elif s.lado == o["lado"]:
                s.avg = (s.avg * s.vol + px) / (s.vol + 1)
                s.vol += 1
            else:  # ordem contrária (não deveria acontecer): reduz/zera
                s.fechar(px, slip=False)
                continue
            s.sl, s.tp = o["sl"], o["tp"]

    def checar_saidas(s, a, b):
        if not s.vol:
            return
        hi, lo = max(a, b), min(a, b)
        if s.lado > 0:
            if s.sl and lo <= s.sl:
                s._sair(s.sl, True)
            elif s.tp and hi >= s.tp:
                s._sair(s.tp, False)
        else:
            if s.sl and hi >= s.sl:
                s._sair(s.sl, True)
            elif s.tp and lo <= s.tp:
                s._sair(s.tp, False)

    def _sair(s, preco, slip):
        # derrapagem sempre contra a posição
        lado = s.lado
        px = preco - SLIP * lado if slip else preco
        pl = (px - s.avg) * lado * s.vol * PONTO
        s.realizado += pl
        s.custos += CUSTO * s.vol
        s.trades += 1
        s.lado, s.vol, s.sl, s.tp, s.ultm = 0, 0, 0.0, 0.0, None
        s.dr(pl)

    def trailing(s, p):
        if not s.vol or not s.tp:
            return
        if s.lado < 0:
            d = (s.ultm - p) if s.ultm is not None else (s.avg - p)
            lucro = s.avg - p
            novo = s.sl - C["tr_mult"] * d
            if d < C["tr_ativ"]:
                if lucro >= C["tr_move"]:
                    novo = min(p + 0.5 * C["tr_move"], novo)
                    novo = min(s.sl, novo)
                else:
                    return
            if novo <= p:
                if abs(novo - p) > 40:
                    novo = min(s.sl, p + abs(s.sl - p) / 2)
                else:
                    return
        else:
            d = (p - s.ultm) if s.ultm is not None else (p - s.avg)
            lucro = p - s.avg
            novo = s.sl + C["tr_mult"] * d
            if d < C["tr_ativ"]:
                if lucro >= C["tr_move"]:
                    novo = max(p - 0.5 * C["tr_move"], novo)
                    novo = max(s.sl, novo)
                else:
                    return
            if novo >= p:
                if abs(novo - p) > 40:
                    novo = max(s.sl, p - abs(s.sl - p) / 2)
                else:
                    return
        if abs(novo - s.sl) <= 10 or abs(novo - p) <= 10:
            return
        novo = round(novo / TICK) * TICK
        invalido = (s.lado < 0 and novo <= p) or (s.lado > 0 and novo >= p)
        if invalido:            # PositionModify falha -> o EA fecha a posição
            s._sair(p, True)
            return
        s.sl, s.ultm = novo, p


def simular(m: pd.DataFrame):
    compra, venda = sinais(m)
    O, H, L, Cc, MIN = (m[x].to_numpy() for x in ("o", "h", "l", "c", "min"))
    dias = m.dia.to_numpy()
    inicio = np.flatnonzero(np.r_[True, dias[1:] != dias[:-1]])
    fim = np.r_[inicio[1:], len(m)]
    linhas = []
    for a0, a1 in zip(inicio, fim):
        s = Dia()
        for j in range(a0, a1):
            t = MIN[j]
            # 1º tick do candle: trailing, depois a lógica do candle novo
            s.trailing(O[j])
            if not s.dr_bloq:
                if s.realizado <= -C["perda_ea"]:
                    s.ea_bloq = True
                    s.ordens.clear()
                if not s.ea_bloq and j > a0 - 1:
                    if t >= C["termino"]:
                        s.ordens.clear()
                        if s.vol:
                            s._sair(O[j], True)
                    else:
                        c0 = Cc[j - 1] if j > 0 else O[j]
                        if compra[j] and s.vol == 0 and C["c_ini"] <= t < C["c_fim"]:
                            s.ordens = [dict(lado=1, preco=c0 - C["e1"], sl=c0 - C["e1"] - C["sl2"], tp=c0 - C["e1"] + C["tp1"])]
                        if venda[j] and s.vol == 0 and C["v_ini"] <= t < C["v_fim"]:
                            s.ordens = [dict(lado=-1, preco=c0 + C["e2"], sl=c0 + C["e2"] + C["sl4"], tp=c0 + C["e2"] - C["tp3"])]
                        if s.lado > 0 and s.vol == 1:
                            p = s.avg - C["e3"]
                            s.ordens = [dict(lado=1, preco=p, sl=p - C["sl2"], tp=p + C["tp2"])]
                        if s.lado < 0 and s.vol == 1:
                            p = s.avg + C["e4"]
                            s.ordens = [dict(lado=-1, preco=p, sl=p + C["sl4"], tp=p - C["tp4"])]
            # ticks do candle: O -> extremos -> C
            pts = [O[j], L[j], H[j], Cc[j]] if Cc[j] >= O[j] else [O[j], H[j], L[j], Cc[j]]
            ant = pts[0]
            for p in pts:
                s.executar_ordens(ant, p)
                s.checar_saidas(ant, p)
                s.trailing(p)
                ant = p
        if s.vol:                      # ficou aberta (bloqueio antes das 16h) -> fecha no fim do dia
            s._sair(Cc[a1 - 1], True)
            s.forcado = True
        if s.trades:
            linhas.append((dias[a0], s.realizado - s.custos, s.trades, s.forcado))
    r = pd.DataFrame(linhas, columns=["dia", "rs", "trades", "forcado"]).set_index("dia")
    return r


def main():
    arq = AQUI / "dados" / "historico_WIN.csv"
    print("lendo M1…", flush=True)
    m = ler_m1(arq)
    n_dias = m.dia.nunique()
    r = simular(m)
    s = r.rs
    g, p = s[s > 0].sum(), -s[s < 0].sum()
    eq = s.cumsum()
    meses = n_dias / 21
    anos = s.groupby(s.index.year).agg(["sum", "count"])
    corte = pd.Timestamp("2024-07-01")
    txt = (f"Robô CCI - v21 (config 2) · WIN {m.dia.min().date()} a {m.dia.max().date()} · 1 contrato · "
           f"custos R$ {CUSTO}/contrato + {SLIP:.0f} pts em stops/zeragens\n\n"
           f"dias com operação: {len(s)} de {n_dias} · operações: {r.trades.sum()} · "
           f"dias fechados à força no fim do dia: {int(r.forcado.sum())}\n"
           f"resultado: R$ {s.sum():+.0f} · R$/mês {s.sum() / meses:+.0f} · PF (por dia) {g / p if p else 9.99:.2f} · "
           f"dias positivos {100 * (s > 0).mean():.0f}%\n"
           f"melhor dia R$ {s.max():+.0f} · pior dia R$ {s.min():+.0f} · pior sequência R$ {(eq - eq.cummax()).min():+.0f}\n"
           f"1ª metade (até jun/2024): R$/mês {s[s.index < corte].sum() / (m[m.dia < corte].dia.nunique() / 21):+.0f} · "
           f"2ª metade: R$/mês {s[s.index >= corte].sum() / (m[m.dia >= corte].dia.nunique() / 21):+.0f}\n\n"
           "por ano (R$, dias com operação):\n" + "\n".join(f"  {a}: {v['sum']:+8.0f}  ({int(v['count'])} dias)" for a, v in anos.iterrows()))
    print(txt)
    (AQUI / "saida").mkdir(exist_ok=True)
    (AQUI / "saida" / "estudo_robo_cci_v21.txt").write_text(txt, encoding="utf-8")
    r.to_csv(AQUI / "saida" / "estudo_robo_cci_v21_dias.csv", sep=";")


if __name__ == "__main__":
    main()
