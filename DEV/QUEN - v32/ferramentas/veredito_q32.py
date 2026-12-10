"""Veredito do QUEN v32 (Markov) contra o QUEN v23.

uso:
  python veredito_q32.py --autoteste                 # confere as metricas no xlsx 5a do v23 VERIFICADOS
  python veredito_q32.py <pasta reports\\q32> <markov_q32_011.csv> <d1 WIN$ json do MCP get_chart_history>

Metricas por periodo (treino < 2024-01-01 <= teste; RT a parte), so deals de saida,
liquido de 2 x R$0,51 x volume: lucro, fator de lucro, drawdown em R$ (pico-vale do equity
liquido por trade) e trades. APROVADO = Q32_011 com DD <= DD v23 e PF > PF v23 em treino E teste.
"""
import os
import sys
import warnings

import openpyxl

warnings.filterwarnings('ignore')
CUSTO = 0.51
V23_5A = (r'C:\Users\marci\AppData\Roaming\MetaQuotes\Terminal\D0E8209F77C8CF37AD8BF550E51FF075\MQL5'
          r'\Experts\ROBOS\VERIFICADOS\QUEN - v23\relatorios\2021-2026\relatorio_mt5_QUEN23_WIN_OHLC_5A.xlsx')


def deals(xlsx):
    """(data AAAA-MM-DD, direcao, volume, lucro) de cada deal buy/sell."""
    ws = openpyxl.load_workbook(xlsx, read_only=True).worksheets[0]
    achou = False
    for r in ws.iter_rows(values_only=True):
        if not achou:
            achou = bool(r) and isinstance(r[4], str) and r[4].startswith('Dire') and r[1] and str(r[1]).startswith('Oferta')
            continue
        if not r or not r[0] or r[3] not in ('buy', 'sell'):
            continue
        yield str(r[0])[:10].replace('.', '-'), r[4], float(r[5] or 0), float(r[10] or 0)


def metricas(lista):
    """lista de (data, liquido) em ordem -> (lucro, pf, dd, n)."""
    gan = sum(v for _, v in lista if v > 0)
    per = -sum(v for _, v in lista if v < 0)
    eq = pico = dd = 0.0
    for _, v in lista:
        eq += v
        pico = max(pico, eq)
        dd = max(dd, pico - eq)
    return gan - per, (gan / per if per else 0.0), dd, len(lista)


def saidas(xlsx):
    return [(d, lucro - 2 * CUSTO * vol) for d, direc, vol, lucro in deals(xlsx) if direc != 'in']


PERIODOS = {'treino': lambda d: d < '2024-01-01', 'teste': lambda d: d >= '2024-01-01'}


def fmt(m):
    return f'lucro {m[0]:9.0f}  PF {m[1]:5.2f}  DD {m[2]:6.0f}  trades {m[3]:5d}'


def autoteste():
    s = saidas(V23_5A)
    m = metricas([x for x in s if PERIODOS['teste'](x[0])])
    print('v23 teste:', fmt(m))
    ok = round(m[0]) == 15283 and round(m[1], 2) == 1.42 and round(m[2]) == 937
    print('AUTOTESTE', 'ok' if ok else 'FALHOU (esperado lucro 15283, PF 1.42, DD 937)')
    sys.exit(0 if ok else 1)


def estado_oraculo(d1json):
    """data -> estado de ONTEM pelo D1 do WIN$ da corretora (o que o robo ve ao vivo)."""
    from paridade_markov import carrega_d1, oraculo
    dias, d1 = carrega_d1(d1json)
    orc = oraculo(dias, d1)
    return {dias[i]: orc[dias[i - 1]][1] for i in range(1, len(dias)) if dias[i - 1] in orc}


def main(pasta, csv, d1json):
    x = lambda tag: os.path.join(pasta, tag + '.xlsx')
    res = {}
    for tag in ('Q23_REF', 'Q32_OFF', 'Q32_011', 'Q32_012'):
        s = saidas(x(tag))
        res[tag] = {p: metricas([t for t in s if f(t[0])]) for p, f in PERIODOS.items()}
        for p in PERIODOS:
            print(f'{tag:8s} {p:6s} {fmt(res[tag][p])}')

    # No tester de tick real o D1 do WIN$ sai deformado (montado dos ticks da serie ajustada), entao o
    # v32 0-1-1 em RT e medido como v23 RT sem os dias de ontem CALMO pelo oraculo. A equivalencia
    # (v23 filtrado == v32 real) e conferida nos 5 anos, onde existem os dois lados.
    est = estado_oraculo(d1json)
    filtra = lambda s: [t for t in s if est.get(t[0]) != 'CALMO']
    eq_a, eq_b = metricas(filtra(saidas(x('Q23_REF')))), metricas(saidas(x('Q32_011')))
    equiv = all(abs(u - v) < 0.01 for u, v in zip(eq_a, eq_b))
    print('EQUIVALENCIA 5a (v23 filtrado x v32 real)', 'ok' if equiv else f'FALHOU {fmt(eq_a)} x {fmt(eq_b)}')
    res['Q23_RT'] = {'rt': metricas(saidas(x('Q23_RT')))}
    res['Q32_011_RT'] = {'rt': metricas(filtra(saidas(x('Q23_RT'))))}
    for tag in ('Q23_RT', 'Q32_011_RT'):
        print(f'{tag:10s} rt     {fmt(res[tag]["rt"])}')

    # regressao: OFF == v23
    a, b = list(deals(x('Q23_REF'))), list(deals(x('Q32_OFF')))
    regr = len(a) == len(b) and abs(sum(d[3] for d in a) - sum(d[3] for d in b)) < 0.01
    print('REGRESSAO', 'ok' if regr else f'FALHOU ({len(a)} x {len(b)} deals)')

    # nenhum deal de entrada em dia com lote 0
    fora = {l.split(';')[0] for l in open(csv, encoding='utf-8-sig') if l.strip().endswith(';0')}
    entradas_fora = sum(1 for d, direc, _, _ in deals(x('Q32_011')) if direc == 'in' and d in fora)
    print(f'DIAS FORA: {len(fora)} | entradas nesses dias: {entradas_fora}', 'ok' if entradas_fora == 0 else 'FALHOU')

    aprov = all(res['Q32_011'][p][2] <= res['Q23_REF'][p][2] and res['Q32_011'][p][1] > res['Q23_REF'][p][1]
                for p in PERIODOS)
    rt_ok = (res['Q32_011_RT']['rt'][2] <= res['Q23_RT']['rt'][2] and res['Q32_011_RT']['rt'][1] >= res['Q23_RT']['rt'][1])
    veredito = 'APROVADO' if aprov and regr and entradas_fora == 0 and equiv else 'REPROVADO'
    print('VEREDITO', veredito + ('' if rt_ok else ' + ALERTA RT'))


if __name__ == '__main__':
    if len(sys.argv) > 1 and sys.argv[1] == '--autoteste':
        autoteste()
    main(sys.argv[1], sys.argv[2], sys.argv[3])
