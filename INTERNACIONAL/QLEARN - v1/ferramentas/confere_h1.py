#!/usr/bin/env python
"""QLEARN dois tempos: confere a exportacao <chave>_barras.csv contra <chave>_h1.csv.

Uso: python -I confere_h1.py <pasta> <chave>
  <pasta> = a pasta dos dados (QLEARN\\dados) com as subpastas aprender/avaliar, ou
            uma subpasta so (a que tem os <chave>_barras.csv). Cada subpasta achada e conferida.
Confere, por subpasta:
  (a) ema_lenta e atr de cada linha da barras = os do H1 de maior tempo com tempo+3600 <= t_k+60
      (t_k = abertura da M1 da linha), tolerancia 1e-6 relativa;
  (b) nenhum campo vazio ou nan; _m1.csv com o mesmo numero de linhas e os mesmos tempos;
  (c) ocupacao (%) dos 10 regimes, com as formulas de cerebro/src/regime.rs e o #config do CSV.
Sai com codigo 1 se houver qualquer violacao.
"""
import bisect
import math
import os
import sys

NOMES = ["alta calma", "alta normal", "alta volatil", "baixa calma", "baixa normal",
         "baixa volatil", "lateral calmo", "lateral volatil", "caos", "transicao"]
TOL = 1e-6


def ler_barras(caminho):
    cfg = None
    linhas = []
    with open(caminho, encoding="ascii") as f:
        for lin in f:
            lin = lin.rstrip("\r\n")
            if lin.startswith("#config="):
                cfg = [float(x) for x in lin[8:].split(";")]
            elif lin.startswith("#") or not lin:
                continue
            else:
                linhas.append(lin.split(";"))
    return cfg, linhas


def ler_h1(caminho):
    tempos, vals = [], []
    with open(caminho, encoding="ascii") as f:
        for lin in f:
            lin = lin.rstrip("\r\n")
            if lin.startswith("#") or not lin:
                continue
            p = lin.split(";")
            tempos.append(int(p[0]))
            vals.append((float(p[1]), float(p[2]), float(p[3])))
    return tempos, vals


def parece_igual(a, b):
    return abs(a - b) <= TOL * max(1.0, abs(a), abs(b))


def regime(o, c):
    # espelho de cerebro/src/regime.rs::regime
    razao = (o["atr"] / o["fech"] * 100.0) / o["natr"]
    vol = 0 if razao < c["vol_calma"] else (2 if razao > c["vol_volatil"] else 1)
    alta = o["er"] > o["el"] and o["fech"] > o["el"]
    baixa = o["er"] < o["el"] and o["fech"] < o["el"]
    if o["adx"] >= c["adx_tendencia"]:
        if alta:
            return vol
        if baixa:
            return 3 + vol
    elif o["adx"] < c["adx_lateral"]:
        if razao <= c["vol_volatil"]:
            return 6
        if razao <= c["vol_caos"] and o["bb_inf"] <= o["fech"] <= o["bb_sup"]:
            return 7
        return 8
    return 9


def conferir(pasta, chave):
    pb = os.path.join(pasta, chave + "_barras.csv")
    ph = os.path.join(pasta, chave + "_h1.csv")
    pm = os.path.join(pasta, chave + "_m1.csv")
    cfg_v, barras = ler_barras(pb)
    h1_t, h1_v = ler_h1(ph)
    if cfg_v is None or len(cfg_v) < 13:
        print("  ERRO: #config ausente ou curto")
        return 1
    # ordem de Config::de_slice: 8 adx_lateral, 9 adx_tendencia, 10 vol_calma, 11 vol_volatil, 12 vol_caos
    c = {"adx_lateral": cfg_v[8], "adx_tendencia": cfg_v[9], "vol_calma": cfg_v[10],
         "vol_volatil": cfg_v[11], "vol_caos": cfg_v[12]}
    viol = vazios = sem_h1 = 0
    ocup = [0] * 10
    tempos_barras = []
    exemplos = []
    for p in barras:
        if len(p) != 14:
            vazios += 1
            continue
        if any(x == "" or x.lower() in ("nan", "inf", "-inf") for x in p):
            vazios += 1
            continue
        t = int(p[0])
        tempos_barras.append(t)
        er, el, adx, atr, natr, rsi, bbs, bbi = (float(x) for x in p[6:14])
        fech = float(p[4])
        # H1 de maior tempo com tempo + 3600 <= t + 60  =>  tempo <= t - 3540
        i = bisect.bisect_right(h1_t, t - 3540) - 1
        if i < 0:
            sem_h1 += 1
            continue
        _, hel, hatr = h1_v[i]
        if not (parece_igual(el, hel) and parece_igual(atr, hatr)):
            viol += 1
            if len(exemplos) < 5:
                exemplos.append((t, h1_t[i], el, hel, atr, hatr))
        ocup[regime({"atr": atr, "fech": fech, "natr": natr, "er": er, "el": el, "adx": adx,
                     "bb_inf": bbi, "bb_sup": bbs}, c)] += 1
    # M1 do mesmo conjunto de tempos
    m1_t = []
    with open(pm, encoding="ascii") as f:
        for lin in f:
            if lin.startswith("#") or not lin.strip():
                continue
            m1_t.append(int(lin.split(";")[0]))
    m1_dif = 0 if m1_t == tempos_barras else 1
    total = sum(ocup)
    print("  linhas barras=%d (validas %d) H1=%d M1=%d" % (len(barras), len(tempos_barras), len(h1_t), len(m1_t)))
    print("  violacoes de fronteira=%d  vazios/nan=%d  sem H1 anterior=%d  m1 diferente das barras=%d"
          % (viol, vazios, sem_h1, m1_dif))
    for e in exemplos:
        print("   ex: t=%d h1=%d ema_lenta %.10g vs %.10g, atr %.10g vs %.10g" % e)
    print("  ocupacao dos regimes (%d linhas):" % total)
    for k in range(10):
        pc = 100.0 * ocup[k] / total if total else 0.0
        print("   %d %-14s %8d  %6.2f%%" % (k, NOMES[k], ocup[k], pc))
    return 1 if (viol or vazios or sem_h1 or m1_dif or total == 0) else 0


def main():
    if len(sys.argv) != 3:
        print(__doc__)
        return 2
    raiz, chave = sys.argv[1], sys.argv[2]
    pastas = [raiz] if os.path.exists(os.path.join(raiz, chave + "_barras.csv")) else \
        [os.path.join(raiz, d) for d in sorted(os.listdir(raiz))
         if os.path.exists(os.path.join(raiz, d, chave + "_barras.csv"))]
    if not pastas:
        print("nenhum %s_barras.csv em %s" % (chave, raiz))
        return 2
    rc = 0
    for p in pastas:
        print("== %s" % p)
        rc |= conferir(p, chave)
    print("RESULTADO: %s" % ("FALHOU" if rc else "OK"))
    return rc


if __name__ == "__main__":
    sys.exit(main())
