"""Auditoria de preenchimento do QUEN v35 (scalper: fecha a mercado ao atingir +25 pts).
Para cada trade (1 contrato), casa a transacao com a ordem (seção Ordens do xlsx) e reprecifica:
  A  = como o testador executou
  B  = entrada no preco da ordem (limit/stop); saidas como o testador (mercado no preco dele, SL/TP no preco da ordem)
  C  = entrada no preco da ordem; saida do trailing (fechamento a mercado com lucro) em exatamente +ATIV pts sobre a ordem
Custos: R$0,51 e R$1,02 por trade. Uso: python q35_fills.py <xlsx> [<xlsx> ...]  -> imprime json por arquivo."""
import datetime as dt
import json
import re
import statistics
import sys
import warnings
from collections import defaultdict

import openpyxl

warnings.filterwarnings('ignore')
PT = 0.2          # R$ por ponto por contrato (WIN)
ATIV = 25         # 5 x tick size 5 = ativacao do "trailing"


def ler(x):
    rows = list(openpyxl.load_workbook(x, read_only=True).worksheets[0].iter_rows(values_only=True))
    io = next(i for i, r in enumerate(rows) if r[0] == 'Ordens')
    it = next(i for i, r in enumerate(rows) if r[0] == 'Transações')
    ordens = {}
    for r in rows[io + 2:it]:
        if isinstance(r[1], int):
            ordens[r[1]] = dict(tipo=str(r[3]), preco=float(r[6] or 0), estado=str(r[11]), com=str(r[12] or ''))
    deals = []
    for r in rows[it + 2:]:
        if r[4] in ('in', 'out', 'in/out'):
            deals.append(dict(t=dt.datetime.strptime(r[0], '%Y.%m.%d %H:%M:%S'), dir=r[4], tipo=r[3], vol=float(r[5] or 1),
                              preco=float(r[6] or 0), ordem=r[7], lucro=float(r[10] or 0), com=str(r[12] or '')))
    return ordens, deals


def auditar(x):
    return resumir(x, trades_de(x))


def trades_de(x):
    ordens, ds = ler(x)
    # conta hedge: compra e venda podem estar abertas juntas -> fila por lado (saida 'sell' fecha compra, 'buy' fecha venda)
    filas, tr = {'buy': [], 'sell': []}, []
    for d in ds:
        if d['dir'] == 'in':
            filas[d['tipo']].append(d)
        else:
            f = filas['buy' if d['tipo'] == 'sell' else 'sell']
            if not f:
                continue
            e = f.pop(0)
            lado = 1 if e['tipo'] == 'buy' else -1
            oe = ordens.get(e['ordem'], {})
            tipo_e = oe.get('tipo', '?')
            pend = ('limit' in tipo_e) or ('stop' in tipo_e)
            pe_ord = oe.get('preco') if pend and oe.get('preco') else e['preco']
            c = d['com'].lower()
            m = re.match(r'(sl|tp)\s+(\d+)', c)
            if m:
                saida, ps_ord = m.group(1).upper(), float(m.group(2))
            elif d['t'].time() >= dt.time(14, 59):
                saida, ps_ord = 'fim_dia', d['preco']
            else:
                pts_a = (d['preco'] - e['preco']) * lado
                saida, ps_ord = ('trailing' if pts_a > 0 else 'mercado_perda'), d['preco']
            a = (d['preco'] - e['preco']) * lado
            b = (ps_ord - pe_ord) * lado
            cc = ATIV if saida == 'trailing' else b
            tr.append(dict(ent=e['t'], sai=d['t'], tipo_e=tipo_e, saida=saida, a=a, b=b, c=cc,
                           bonus_ent=(pe_ord - e['preco']) * lado if pend else 0.0,
                           bonus_sai=(d['preco'] - ps_ord) * lado, seg=(d['t'] - e['t']).total_seconds()))
    return tr


def resumir(x, tr):
    n = len(tr)
    res = dict(arquivo=x.split('\\')[-1], trades=n)
    for k in ('a', 'b', 'c'):
        pts = sum(t[k] for t in tr)
        res[k] = dict(pts=round(pts), bruto=round(pts * PT, 2), liq_051=round(pts * PT - 0.51 * n, 2), liq_102=round(pts * PT - 1.02 * n, 2),
                      win=round(100 * sum(t[k] > 0 for t in tr) / max(1, n), 1),
                      pf=round(sum(t[k] for t in tr if t[k] > 0) / max(1e-9, -sum(t[k] for t in tr if t[k] < 0)), 3))
    por_tipo = defaultdict(list)
    for t in tr:
        por_tipo[t['tipo_e']].append(t['bonus_ent'])
    res['bonus_entrada_por_tipo'] = {k: dict(n=len(v), medio=round(sum(v) / len(v), 1), melhor=sum(x > 0 for x in v), pior=sum(x < 0 for x in v))
                                     for k, v in por_tipo.items()}
    res['bonus_entrada_total_RS'] = round(sum(t['bonus_ent'] for t in tr) * PT, 2)
    sai = defaultdict(list)
    for t in tr:
        sai[t['saida']].append(t)
    res['por_saida'] = {k: dict(n=len(v), pts_med_A=round(statistics.median([t['a'] for t in v]), 1), pts_medio_A=round(sum(t['a'] for t in v) / len(v), 1),
                                pts_medio_B=round(sum(t['b'] for t in v) / len(v), 1), pts_med_B=round(statistics.median([t['b'] for t in v]), 1),
                                bruto_A=round(sum(t['a'] for t in v) * PT, 2), bruto_B=round(sum(t['b'] for t in v) * PT, 2),
                                seg_mediana=statistics.median([t['seg'] for t in v])) for k, v in sai.items()}
    rap = [t for t in tr if t['saida'] == 'trailing' and t['seg'] <= 5]
    res['trailing_ate_5s'] = dict(n=len(rap), pct_dos_trailing=round(100 * len(rap) / max(1, len(sai['trailing'])), 1),
                                  pts_medio_A=round(sum(t['a'] for t in rap) / max(1, len(rap)), 1),
                                  pts_medio_B=round(sum(t['b'] for t in rap) / max(1, len(rap)), 1),
                                  bonus_ent_medio=round(sum(t['bonus_ent'] for t in rap) / max(1, len(rap)), 1))
    ano = defaultdict(lambda: dict(n=0, a=0.0, b=0.0, c=0.0))
    for t in tr:
        y = ano[str(t['sai'].year)]; y['n'] += 1; y['a'] += t['a']; y['b'] += t['b']; y['c'] += t['c']
    res['por_ano'] = {k: dict(trades=v['n'], liq_A=round(v['a'] * PT - 0.51 * v['n'], 2), liq_B=round(v['b'] * PT - 0.51 * v['n'], 2),
                              liq_C=round(v['c'] * PT - 0.51 * v['n'], 2)) for k, v in sorted(ano.items())}
    ent_dia = defaultdict(int)
    for t in tr:
        ent_dia[t['ent'].date()] += 1
    res['entradas_dia_max'] = max(ent_dia.values()) if ent_dia else 0
    res['dias_mais_de_5'] = sum(v > 5 for v in ent_dia.values())
    res['setup_venda_limitada'] = sum(1 for t in tr if t['tipo_e'] == 'sell limit')
    res['entradas_pre_9h'] = sum(1 for t in tr if t['ent'].time() < dt.time(9, 0))
    return res


if __name__ == '__main__':
    out = [auditar(x) for x in sys.argv[1:]]
    print(json.dumps(out, ensure_ascii=False, indent=1, default=str))
