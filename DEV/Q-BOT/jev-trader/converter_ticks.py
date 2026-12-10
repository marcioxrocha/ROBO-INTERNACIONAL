"""
Converte ticks exportados do MetaTrader 5 em candles de 1 minuto (ou N minutos)
no formato que o jev-trader usa (time,open,high,low,close,volume).

Aceita o formato do MT5: <DATE> <TIME> <BID> <ASK> <LAST> <VOLUME> [<FLAGS>],
separado por TAB, com campos vazios ou 0.0 = "não mudou". Usa só negócios
(LAST > 0), ignora o leilão antes das 09:00 e ticks a partir de 18:30.
Processa arquivos de vários GB em paralelo, sem carregar tudo na memória.

Uso:
    python converter_ticks.py dados\\WIN.csv
    python converter_ticks.py dados\\WIN.csv --saida dados\\historico_WIN.csv --tf 5
"""
import argparse
import os
import sys
import time
from multiprocessing import Pool, cpu_count

INICIO = b"09"      # descarta leilão de pré-abertura
FIM = b"18:30"      # descarta ticks a partir deste horário


def processar(args):
    arq, ini, fim, tf = args
    velas = []  # [chave(bytes), o, h, l, c, v]
    with open(arq, "rb") as f:
        if ini > 0:
            f.seek(ini - 1)
            if f.read(1) != b"\n":
                f.readline()
        pos = f.tell()
        key = None
        o = h = l = c = v = 0.0
        for linha in f:
            if pos >= fim:
                break
            pos += len(linha)
            p = linha.split(b"\t")
            if len(p) < 6 or not p[0][:1].isdigit():
                continue
            last = p[4].strip()
            if not last or last in (b"0", b"0.0"):
                continue
            t = p[1]
            if t[:2] < INICIO or t[:5] >= FIM:
                continue
            try:
                px = float(last)
                vol = float(p[5]) if p[5].strip() else 0.0
            except ValueError:
                continue
            if px <= 0:
                continue
            if tf > 1:
                mm = (int(t[3:5]) // tf) * tf
                k = p[0] + b" " + t[:3] + b"%02d" % mm
            else:
                k = p[0] + b" " + t[:5]
            if k != key:
                if key is not None:
                    velas.append([key, o, h, l, c, v])
                key = k
                o = h = l = c = px
                v = vol
            else:
                if px > h:
                    h = px
                if px < l:
                    l = px
                c = px
                v += vol
        if key is not None:
            velas.append([key, o, h, l, c, v])
    return velas


def main():
    ap = argparse.ArgumentParser(description="Ticks do MT5 -> candles para o jev-trader")
    ap.add_argument("entrada", help="arquivo de ticks exportado do MetaTrader")
    ap.add_argument("--saida", default=os.path.join("dados", "historico_WIN.csv"))
    ap.add_argument("--tf", type=int, default=1, help="minutos por candle (padrão 1)")
    ap.add_argument("--processos", type=int, default=max(1, cpu_count()))
    a = ap.parse_args()

    tam = os.path.getsize(a.entrada)
    pedacos = max(a.processos * 4, tam // (256 * 1024 * 1024) + 1)
    limites = [(a.entrada, tam * i // pedacos, tam * (i + 1) // pedacos, a.tf) for i in range(pedacos)]
    print(f"{a.entrada}: {tam / 1e9:.2f} GB em {pedacos} pedaços, {a.processos} processos…")
    t0 = time.time()

    todas = []
    with Pool(a.processos) as pool:
        for i, velas in enumerate(pool.imap(processar, limites), 1):
            # une o candle que ficou dividido entre dois pedaços
            if todas and velas and todas[-1][0] == velas[0][0]:
                x, y = todas[-1], velas.pop(0)
                x[2] = max(x[2], y[2]); x[3] = min(x[3], y[3]); x[4] = y[4]; x[5] += y[5]
            todas.extend(velas)
            print(f"\r  {i}/{pedacos} pedaços · {len(todas)} candles", end="", flush=True)
    print()

    os.makedirs(os.path.dirname(a.saida) or ".", exist_ok=True)
    with open(a.saida, "w", newline="\n") as out:
        out.write("time,open,high,low,close,volume\n")
        for k, o, h, l, c, v in todas:
            out.write(f"{k.decode()},{o:.0f},{h:.0f},{l:.0f},{c:.0f},{v:.0f}\n")
    dias = len({k[:10] for k, *_ in todas})
    print(f"OK: {len(todas)} candles de {a.tf} min, {dias} pregões -> {a.saida} ({time.time() - t0:.0f}s)")
    if todas:
        print(f"Período: {todas[0][0].decode()} a {todas[-1][0].decode()}")


if __name__ == "__main__":
    main()
