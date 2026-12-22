"""Auditoria BRAVO v6: pareamento, bonus de preenchimento, motivo de saida, por ano/mes.
Uso: python b6_audit.py <xlsx> [lado_tick=5]
"""
import sys, json
from collections import defaultdict
sys.path.insert(0, r"C:\Users\marci\AppData\Roaming\MetaQuotes\Terminal\D0E8209F77C8CF37AD8BF550E51FF075\MQL5\Experts\ROBOS\VERIFICADOS\BRAVO - v6\ferramentas")
import bravo_analise as ba

xlsx = sys.argv[1]
ativo, ordens, deals = ba.ler(xlsx)
fech, maxsim = ba.posicoes(ordens, deals)
PT = 0.2
# bonus de entrada: limite x execucao
bon_in = 0.0; bon_out = 0.0; n_in = 0
for p in fech:
    v = p['vol']
    b_in = (p['limite'] - p['p_in']) * p['lado'] if p['limite'] else 0.0
    if p['saida'] in ('sl', 'tp'):
        alvo = p[p['saida']]
        b_out = (p['p_out'] - alvo) * p['lado']
    else:
        b_out = 0.0
    p['b_in'] = b_in; p['b_out'] = b_out
    p['bonus_rs'] = (b_in + b_out) * v * PT
    bon_in += b_in * v * PT; bon_out += b_out * v * PT

def mot(p):
    if p['saida'] in ('sl', 'tp'): return p['saida']
    h = p['t_out'].hour * 60 + p['t_out'].minute
    if h >= 18 * 60 + 25: return 'fecha_dia'
    dur = (p['t_out'] - p['t_in']).total_seconds() / 60
    return 'ea_close(dur<120)' if dur < 119 else 'ea_close(>=120)'

def res(ps):
    br = sum(p['lucro'] for p in ps); cu = sum(p['custo'] for p in ps)
    gw = sum(p['lucro'] for p in ps if p['lucro'] > 0); gl = -sum(p['lucro'] for p in ps if p['lucro'] < 0)
    bo = sum(p['bonus_rs'] for p in ps)
    return dict(n=len(ps), bruto=round(br), liq=round(br - cu), pf=round(gw / gl, 2) if gl else None,
                wr=round(100 * sum(p['lucro'] > 0 for p in ps) / max(len(ps), 1), 1), bonus=round(bo), honesto=round(br - cu - bo))

out = dict(ativo=ativo, simbolos=sorted({d['sim'] for d in deals}), maxsim=maxsim, geral=res(fech),
           bonus_entrada=round(bon_in), bonus_saida_sltp=round(bon_out))
out['dist_sl_media'] = round(sum(abs(p['p_in'] - p['sl']) for p in fech if p['sl']) / max(1, sum(1 for p in fech if p['sl'])), 1)
out['dist_tp_media'] = round(sum(abs(p['tp'] - p['p_in']) for p in fech if p['tp']) / max(1, sum(1 for p in fech if p['tp'])), 1)
out['contratos_medio'] = round(sum(p['vol'] for p in fech) / max(len(fech), 1), 2)
m = defaultdict(list)
for p in fech: m[mot(p)].append(p)
out['por_motivo'] = {k: res(v) for k, v in sorted(m.items())}
a = defaultdict(list)
for p in fech: a[p['t_out'].year].append(p)
out['por_ano'] = {k: res(v) for k, v in sorted(a.items())}
hh = defaultdict(list)
for p in fech: hh[p['t_in'].hour].append(p)
out['por_hora_entrada'] = {k: res(v) for k, v in sorted(hh.items())}
mm = defaultdict(list)
for p in fech: mm[p['t_out'].strftime('%Y-%m')].append(p)
out['por_mes'] = {k: (res(v)['liq'], res(v)['honesto']) for k, v in sorted(mm.items())}
# dias
dia = defaultdict(float)
for p in fech: dia[p['t_out'].date()] += p['lucro'] - p['custo']
out['dias'] = len(dia); out['dias_neg'] = sum(v < 0 for v in dia.values())
srt = sorted(dia.items(), key=lambda x: x[1])
out['piores_dias'] = [(str(k), round(v)) for k, v in srt[:5]]
out['melhores_dias'] = [(str(k), round(v)) for k, v in srt[-5:]]
top = sorted(fech, key=lambda p: -p['lucro'])[:5]
out['top5'] = [(str(p['t_in']), p['lado'], p['p_in'], p['p_out'], round(p['lucro']), mot(p)) for p in top]
# curva / DD liquido
eq = 0; pk = 0; dd = 0
for p in sorted(fech, key=lambda p: p['t_out']):
    eq += p['lucro'] - p['custo']; pk = max(pk, eq); dd = max(dd, pk - eq)
out['dd_liq'] = round(dd)
print(json.dumps(out, ensure_ascii=False, indent=1, default=str))
