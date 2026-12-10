"""
Q-BOT · viés diário com aprendizado por reforço (online, sem olhar o futuro)

Modo "viés diário": uma decisão por pregão, tomada no horário de entrada
(09:30 padrão, depois dos primeiros 30 min): COMPRAR, VENDER ou FICAR DE FORA.
Stop de k × ATR diário (checado minuto a minuto no M1) e saída às 17:50.

Aprendizado por reforço (Q-learning de um passo, contextual):
  estado  = o que se sabe no horário da entrada (gap, primeiros 30 min, tendência,
            ADX, volatilidade, posição vs máxima/mínima de ontem, viés do
            TradingAgents quando existir)
  ações   = comprar / vender / fora (fora = recompensa 0)
  recompensa = resultado do dia em R$ por contrato, já com custos
  Q(estado, ação) é uma regressão ridge ONLINE com esquecimento: a cada fim de
  pregão o agente aprende com o resultado de hoje e só usa isso a partir de
  amanhã. Toda decisão usa apenas o passado, então os 5 anos inteiros são
  fora da amostra (walk-forward dia a dia).

Para evitar overfit, o script roda uma grade de parâmetros e mostra TODAS as
combinações (e a mediana), em vez de escolher a melhor.

Uso:
    python rl_vies.py                      # entrada 09:30
    python rl_vies.py --entrada 09:00      # decide antes da abertura
    python rl_vies.py --stop-atr 0.7
Saídas: saida/rl_vies_resumo.txt, saida/rl_vies_dias.csv
"""
from __future__ import annotations

import argparse
import glob
import json
from pathlib import Path

import numpy as np
import pandas as pd

AQUI = Path(__file__).resolve().parent
PONTO = 0.20          # R$ por ponto por contrato
CUSTO = 2.5           # R$ por contrato ida+volta (corretagem/emolumentos + slippage aprox.)
SLIP_PTS = 5          # pontos de slippage na entrada e no stop


# ----------------------------------------------------------------- dados
def ler_m1(caminho: Path) -> pd.DataFrame:
    bruto = caminho.read_bytes()[:4]
    enc = "utf-16" if bruto[:2] in (b"\xff\xfe", b"\xfe\xff") or b"\x00" in bruto else "utf-8"
    df = pd.read_csv(caminho, sep="\t", encoding=enc)
    df.columns = [c.strip("<>").upper() for c in df.columns]
    df["t"] = pd.to_datetime(df["DATE"].astype(str).str.replace(".", "-", regex=False) + " " + df["TIME"].astype(str))
    df["dia"] = df["t"].dt.normalize()
    df["min"] = df["t"].dt.hour * 60 + df["t"].dt.minute
    return df[["dia", "min", "OPEN", "HIGH", "LOW", "CLOSE"]].rename(columns=str.lower)


def diario(m1: pd.DataFrame) -> pd.DataFrame:
    g = m1.groupby("dia")
    d = pd.DataFrame({"o": g.open.first(), "h": g.high.max(), "l": g.low.min(), "c": g.close.last()})
    tr = pd.concat([d.h - d.l, (d.h - d.c.shift()).abs(), (d.l - d.c.shift()).abs()], axis=1).max(axis=1)
    d["atr"] = tr.ewm(alpha=1 / 14, adjust=False).mean()
    up, dn = d.h.diff(), -d.l.diff()
    pdm = pd.Series(np.where((up > dn) & (up > 0), up, 0.0), d.index).ewm(alpha=1 / 14, adjust=False).mean()
    ndm = pd.Series(np.where((dn > up) & (dn > 0), dn, 0.0), d.index).ewm(alpha=1 / 14, adjust=False).mean()
    pdi, ndi = 100 * pdm / d.atr, 100 * ndm / d.atr
    d["adx"] = (100 * (pdi - ndi).abs() / (pdi + ndi)).ewm(alpha=1 / 14, adjust=False).mean()
    d["ema20"] = d.c.ewm(span=20, adjust=False).mean()
    return d


def vies_ta() -> dict:
    out = {}
    for f in glob.glob(str(AQUI / "dados" / "vies_historico" / "vies_*.json")):
        try:
            v = json.load(open(f, encoding="utf-8"))
            out[pd.Timestamp(v["data"])] = {"alta": 1.0, "baixa": -1.0}.get(v.get("vies"), 0.0)
        except Exception:
            pass
    return out


def montar(m1: pd.DataFrame, d: pd.DataFrame, entrada_min: int, saida_min: int, stop_atr: float) -> pd.DataFrame:
    """Uma linha por pregão: estado (só passado) + recompensa de comprar e de vender."""
    ta = vies_ta()
    ontem = d.shift()  # tudo que vem do diário é de ONTEM
    linhas = []
    for dia, g in m1.groupby("dia", sort=True):
        if dia not in d.index or pd.isna(ontem.loc[dia, "atr"]):
            continue
        g = g[g["min"] <= saida_min]
        antes = g[g["min"] < entrada_min]
        depois = g[g["min"] >= entrada_min]
        if len(depois) < 30:
            continue
        o = g.open.iloc[0]
        px = depois.open.iloc[0] if entrada_min > g["min"].iloc[0] else o
        fim = depois.close.iloc[-1]
        atr = ontem.loc[dia, "atr"]
        st = stop_atr * atr
        # stop checado minuto a minuto (a partir da entrada)
        pior_c = px - depois.low.min()
        pior_v = depois.high.max() - px
        r_c = (-st - SLIP_PTS) if pior_c >= st else (fim - px - SLIP_PTS)
        r_v = (-st - SLIP_PTS) if pior_v >= st else (px - fim - SLIP_PTS)
        oc = ontem.loc[dia]
        c5 = d.c.shift(6).get(dia, np.nan)
        linhas.append({
            "dia": dia,
            "gap": (o - oc.c) / atr,
            "or_ret": (px - o) / atr,
            "or_rng": ((antes.high.max() - antes.low.min()) / atr) if len(antes) else 0.0,
            "ret1": (oc.c - oc.o) / atr,
            "ret5": (oc.c - c5) / atr if pd.notna(c5) else 0.0,
            "tend": (oc.c - oc.ema20) / atr,
            "adx": oc.adx / 100,
            "vol": atr / oc.c * 100,
            "pdh": (px - oc.h) / atr,
            "pdl": (px - oc.l) / atr,
            "ta": ta.get(dia, 0.0),
            "ta_ok": 1.0 if dia in ta else 0.0,
            "rc": r_c * PONTO - CUSTO,
            "rv": r_v * PONTO - CUSTO,
        })
    return pd.DataFrame(linhas).set_index("dia")


FEATS = ["gap", "or_ret", "or_rng", "ret1", "ret5", "tend", "adx", "vol", "pdh", "pdl", "ta"]


# ----------------------------------------------------------------- agente
class QOnline:
    """Q(s,a) linear por ação, ridge recursivo com esquecimento (atualização diária)."""

    def __init__(self, n: int, lam: float, esquecer: float):
        self.P = {a: np.eye(n) / lam for a in (1, -1)}
        self.w = {a: np.zeros(n) for a in (1, -1)}
        self.f = esquecer

    def q(self, x):
        return {a: float(self.w[a] @ x) for a in (1, -1)}

    def aprender(self, x, recompensas: dict):
        for a, r in recompensas.items():  # informação completa: o mercado mostra as duas ações
            P = self.P[a] / self.f
            Px = P @ x
            k = Px / (1.0 + x @ Px)
            self.w[a] = self.w[a] + k * (r - self.w[a] @ x)
            self.P[a] = P - np.outer(k, Px)


def rodar_agente(df: pd.DataFrame, esquecer: float, margem: float, aquec: int = 250, lam: float = 10.0):
    X = df[FEATS].to_numpy(float)
    X = np.clip(X, -5, 5)
    X = np.hstack([X, np.ones((len(X), 1))])
    ag = QOnline(X.shape[1], lam, esquecer)
    acoes, res = [], []
    for i, x in enumerate(X):
        a = 0
        if i >= aquec:
            q = ag.q(x)
            melhor = max(q, key=q.get)
            if q[melhor] > margem:
                a = melhor
        r = df.rc.iloc[i] if a == 1 else df.rv.iloc[i] if a == -1 else 0.0
        acoes.append(a)
        res.append(r)
        ag.aprender(x, {1: df.rc.iloc[i], -1: df.rv.iloc[i]})  # só depois do fechamento
    return pd.Series(acoes, df.index), pd.Series(res, df.index)


# ----------------------------------------------------------------- relatório
def resumo(nome: str, r: pd.Series, a: pd.Series | None = None) -> str:
    op = r[r != 0] if a is None else r[a != 0]
    eq = r.cumsum()
    dd = (eq - eq.cummax()).min()
    ganhos, perdas = op[op > 0].sum(), -op[op < 0].sum()
    pf = ganhos / perdas if perdas > 0 else float("inf")
    anos = " ".join(f"{k}:{v:+.0f}" for k, v in r.groupby(r.index.year).sum().items())
    return (f"{nome:34s} {len(op):5d} dias  R$ {r.sum():+8.0f}  PF {pf:4.2f}  acerto {100 * (op > 0).mean():3.0f}%  "
            f"pior seq. R$ {dd:+7.0f} | {anos}")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--historico", default=str(AQUI / "dados" / "historico_WIN.csv"))
    ap.add_argument("--entrada", default="09:30")
    ap.add_argument("--saida", default="17:50")
    ap.add_argument("--stop-atr", type=float, default=1.0)
    a = ap.parse_args()
    hm = lambda s: int(s[:2]) * 60 + int(s[3:5])

    print("lendo M1…", flush=True)
    m1 = ler_m1(Path(a.historico))
    d = diario(m1)
    df = montar(m1, d, hm(a.entrada), hm(a.saida), a.stop_atr)
    df = df.iloc[20:]  # indicadores aquecidos
    out = [f"Viés diário · entrada {a.entrada} · saída {a.saida} · stop {a.stop_atr}×ATR · 1 contrato · custos incluídos",
           f"Pregões: {len(df)} ({df.index[0].date()} a {df.index[-1].date()}); resultados só fora da amostra\n",
           "--- referências (regras fixas) ---"]
    base = {
        "sempre comprado": pd.Series(1, df.index),
        "sempre vendido": pd.Series(-1, df.index),
        "tendência 20d": np.sign(df.tend),
        "segue os 1os 30 min": np.sign(df.or_ret),
        "contra os 1os 30 min": -np.sign(df.or_ret),
    }
    for nome, s in base.items():
        r = pd.Series(np.where(s > 0, df.rc, np.where(s < 0, df.rv, 0.0)), df.index)
        out.append(resumo(nome, r, s))
    ta_dias = df[df.ta_ok > 0]
    if len(ta_dias):
        s = ta_dias.ta
        r = pd.Series(np.where(s > 0, ta_dias.rc, np.where(s < 0, ta_dias.rv, 0.0)), ta_dias.index)
        out.append(resumo(f"viés TradingAgents ({len(ta_dias)} dias)", r, s))

    out.append("\n--- aprendizado por reforço (Q online), grade completa ---")
    todos, guardar = [], None
    for esq in (1.0, 0.998, 0.995):
        for marg in (0.0, 10.0, 25.0):
            acoes, r = rodar_agente(df, esq, marg)
            todos.append(r.sum())
            out.append(resumo(f"RL esquecer={esq} margem=R${marg:.0f}", r, acoes))
            if esq == 0.998 and marg == 10.0:
                guardar = (acoes, r)
    out.append(f"\nMediana da grade RL: R$ {np.median(todos):+.0f} | combinações positivas: {sum(t > 0 for t in todos)}/{len(todos)}")
    if len(ta_dias):
        acoes, r = guardar
        rt = r[ta_dias.index]
        out.append(f"RL (padrão) só nos dias com TradingAgents: R$ {rt.sum():+.0f}")

    txt = "\n".join(out)
    print(txt)
    (AQUI / "saida").mkdir(exist_ok=True)
    (AQUI / "saida" / "rl_vies_resumo.txt").write_text(txt, encoding="utf-8")
    acoes, r = guardar
    df.assign(acao_rl=acoes, resultado_rl=r).to_csv(AQUI / "saida" / "rl_vies_dias.csv", sep=";")
    print("\nGravado: saida/rl_vies_resumo.txt e saida/rl_vies_dias.csv")


if __name__ == "__main__":
    main()
