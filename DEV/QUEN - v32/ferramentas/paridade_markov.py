"""Paridade do estado de Markov: CSV gravado pelo QUEN v32 no tester x oraculo Python.

uso: python paridade_markov.py <markov_TAG.csv> <d1_WIN$.json do MCP get_chart_history>
Oraculo = mesma regra do markov_lote.py: razao = range(ontem)/mediana(range dos 20 dias antes),
range(d) = (high-low)/close(d-1); < 0,8 CALMO, > 1,3 VOLATIL.
"""
import json
import statistics as st
import sys

LIM_CALMO, LIM_VOL, JANELA = 0.8, 1.3, 20


def carrega_d1(caminho):
    raw = open(caminho, 'rb').read().decode('utf-8-sig')
    hist = json.loads(json.loads(raw)['content'][0]['text'])['history']
    return [b['time'][:10] for b in hist], hist


def oraculo(dias, d1):
    """data -> (razao, estado) usando como 'ontem' o pregao anterior a data."""
    rng = [None] + [(d1[k]['high'] - d1[k]['low']) / d1[k - 1]['close'] for k in range(1, len(d1))]
    out = {}
    for i in range(JANELA + 2, len(d1) + 1):
        j = i - 1                                   # ontem
        med = st.median(rng[j - JANELA:j])
        x = rng[j] / med
        est = 'CALMO' if x < LIM_CALMO else ('VOLATIL' if x > LIM_VOL else 'NORMAL')
        out[dias[j]] = (x, est)                     # chave = data de ONTEM
    return out


def main():
    csv, d1json = sys.argv[1], sys.argv[2]
    dias, d1 = carrega_d1(d1json)
    orc = oraculo(dias, d1)
    idx = {d: i for i, d in enumerate(dias)}
    ok = total = fora = 0
    erros = []
    for linha in open(csv, encoding='utf-8-sig'):
        p = linha.strip().split(';')
        if len(p) < 4 or p[0] == 'data':
            continue
        data, razao, estado = p[0], float(p[1]), p[2]
        i = idx.get(data)
        if i is None or i == 0 or dias[i - 1] not in orc:
            fora += 1
            continue
        x, est = orc[dias[i - 1]]
        total += 1
        if est == estado and abs(x - razao) <= 1e-6:
            ok += 1
        else:
            erros.append(f'{data}: mql5 {estado} {razao:.6f} x python {est} {x:.6f}')
    for e in erros[:15]:
        print('DIVERGE', e)
    print(f'PARIDADE {"ok" if ok == total and total > 0 else "FALHOU"} {ok}/{total} (sem oraculo: {fora})')
    sys.exit(0 if ok == total and total > 0 else 1)


if __name__ == '__main__':
    main()
