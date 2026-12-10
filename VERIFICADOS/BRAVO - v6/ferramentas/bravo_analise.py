"""Analise de um backtest do BRAVO a partir do xlsx do MT5.

Uso: python bravo_analise.py <relatorio.xlsx> <saida.json> [--ticks]

- custo: R$ 0,51 POR CONTRATO (volume de cada deal de saida), nao por trade;
- posicoes: casa cada saida com a entrada pelo comentario "sl X"/"tp X"
  (preco do SL/TP da ordem); o resto (saida por tempo/fim do dia) em FIFO;
- auditoria das ordens limitadas (--ticks, so para tick real): para cada
  entrada a preco P, olha os negocios reais (last) entre a entrada e a saida.
    atravessou : negociou 1 tick ou mais ALEM de P (compra < P, venda > P)
                 -> a fila em P foi consumida, a execucao e certa;
    so_tocou   : o melhor negocio foi exatamente P -> execucao duvidosa
                 (depende da posicao na fila);
    nao_negociou: nenhum negocio em P (so o ask/bid encostou) -> no mercado
                 real a ordem provavelmente nao executaria.
"""
import datetime as dt
import json
import sys
import warnings
from collections import defaultdict, deque

import openpyxl

warnings.filterwarnings('ignore')
CUSTO = 0.51
TICK = 5.0
UTC = dt.timezone.utc


def ler(xlsx):
    rows = list(openpyxl.load_workbook(xlsx, read_only=True).worksheets[0].iter_rows(values_only=True))
    ativo = next((r[3] for r in rows[:40] if r[0] == 'Ativo:'), None)
    io = next(i for i, r in enumerate(rows) if r[0] == 'Ordens')
    idl = next(i for i, r in enumerate(rows) if any(isinstance(c, str) and 'Dire' in c for c in r))
    ordens = {}
    for r in rows[io + 2:]:
        if r[0] is None or not isinstance(r[1], (int, float)):
            break
        ordens[int(r[1])] = dict(tipo=r[3], preco=float(r[6] or 0), sl=float(r[7] or 0), tp=float(r[8] or 0),
                                 estado=r[11], aberta=r[0])
    deals = []
    for r in rows[idl + 1:]:
        if r[0] is None:
            break
        if r[3] == 'balance':
            continue
        deals.append(dict(id=int(r[1]), t=dt.datetime.strptime(r[0], '%Y.%m.%d %H:%M:%S'), sim=r[2], tipo=r[3], dir=r[4],
                          vol=float(str(r[5]).split()[0]), preco=float(r[6]), ordem=int(r[7] or 0),
                          lucro=float(r[10] or 0) + float(r[8] or 0) + float(r[9] or 0), coment=r[12] or ''))
    # o xlsx lista os deals por ticket, nao por horario: uma limitada enviada cedo e executada
    # no fim do dia aparece antes das outras. Parear exige a ordem cronologica.
    deals.sort(key=lambda d: (d['t'], d['id']))
    return ativo, ordens, deals


def posicoes(ordens, deals):
    abertas = []  # lista de dicts
    fechadas = []
    max_sim = 0
    for d in deals:
        if d['dir'] == 'in':
            o = ordens.get(d['ordem'], {})
            abertas.append(dict(lado=1 if d['tipo'] == 'buy' else -1, t_in=d['t'], p_in=d['preco'], vol=d['vol'],
                                limite=o.get('preco', d['preco']), sl=o.get('sl', 0), tp=o.get('tp', 0),
                                tipo_ordem=o.get('tipo', '')))
            max_sim = max(max_sim, len(abertas))
            continue
        lado_fecha = 1 if d['tipo'] == 'sell' else -1  # venda fecha compra
        cands = [p for p in abertas if p['lado'] == lado_fecha]
        alvo = None
        c = d['coment'].split()
        if len(c) == 2 and c[0] in ('sl', 'tp'):
            px = float(c[1])
            alvo = next((p for p in cands if abs(p[c[0]] - px) < 0.5), None)
        if alvo is None and cands:
            alvo = cands[0]
        if alvo is None:
            continue
        abertas.remove(alvo)
        alvo.update(t_out=d['t'], p_out=d['preco'], lucro=d['lucro'], saida=c[0] if c and c[0] in ('sl', 'tp') else 'tempo',
                    custo=CUSTO * d['vol'])
        fechadas.append(alvo)
    return fechadas, max_sim


def auditar(fechadas, simbolo):
    import MetaTrader5 as mt5
    if not mt5.initialize():
        raise SystemExit(f'MT5 nao inicializou: {mt5.last_error()}')
    try:
        for p in fechadas:
            a = p['t_in'].replace(tzinfo=UTC)
            b = (p['t_out'] + dt.timedelta(seconds=1)).replace(tzinfo=UTC)
            tk = mt5.copy_ticks_range(simbolo, a, b, mt5.COPY_TICKS_TRADE)
            last = [float(x['last']) for x in tk if x['last'] > 0] if tk is not None else []
            P = p['p_in']
            # saida: o preco de saida precisa estar dentro da faixa negociada em +-60s
            e0 = (p['t_out'] - dt.timedelta(seconds=60)).replace(tzinfo=UTC)
            e1 = (p['t_out'] + dt.timedelta(seconds=60)).replace(tzinfo=UTC)
            te = mt5.copy_ticks_range(simbolo, e0, e1, mt5.COPY_TICKS_TRADE)
            le = [float(x['last']) for x in te if x['last'] > 0] if te is not None else []
            p['saida_podre'] = bool(le) and not (min(le) - TICK <= p['p_out'] <= max(le) + TICK)
            if not last:
                p['fill'] = 'nao_negociou'
                continue
            if p['lado'] > 0:
                melhor = min(last)
                p['fill'] = 'atravessou' if melhor <= P - TICK else 'so_tocou' if melhor <= P else 'nao_negociou'
            else:
                melhor = max(last)
                p['fill'] = 'atravessou' if melhor >= P + TICK else 'so_tocou' if melhor >= P else 'nao_negociou'
    finally:
        mt5.shutdown()


def curva_limpa(todas, limpo, png, out, dep=2600.0):
    """Curva liquida com e sem as execucoes que nunca negociaram (ticks podres)."""
    import matplotlib
    matplotlib.use('Agg')
    import matplotlib.pyplot as plt
    fig, ax = plt.subplots(figsize=(12, 5))
    for ps, cor, rot, eh_limpo in ((todas, '#9e9e9e', 'como o MT5 mostra (com os ticks podres)', False),
                                   (limpo, '#2ca02c', 'limpo: entrada e saída com negócio real no preço', True)):
        ps = sorted(ps, key=lambda p: p['t_out'])
        t, s = [ps[0]['t_in']] if ps else [], [dep]
        for p in ps:
            t.append(p['t_out']); s.append(s[-1] + p['lucro'] - p['custo'])
        ax.plot(t, s, lw=1.3, color=cor, label=rot)
        if eh_limpo:
            pk, dd = dep, 0.0
            for x in s:
                pk = max(pk, x); dd = max(dd, pk - x)
            out['limpo']['queda_max_rs'] = round(dd, 2)
            out['limpo']['saldo_min'] = round(min(s), 2)
    ax.axhline(dep, color='gray', lw=.8, ls='--'); ax.set_yscale('log'); ax.grid(alpha=.3); ax.legend(loc='upper left')
    ax.set_ylabel('saldo líquido (R$, escala log)'); ax.set_title('Dados reais (WIN$R): efeito dos ticks podres das 18:25')
    fig.tight_layout(); fig.savefig(png, dpi=110); plt.close(fig)


def resumo(fechadas):
    g = dict(trades=len(fechadas), contratos=sum(p['vol'] for p in fechadas),
             bruto=round(sum(p['lucro'] for p in fechadas), 2))
    g['custo'] = round(sum(p['custo'] for p in fechadas), 2)
    g['liquido'] = round(g['bruto'] - g['custo'], 2)
    g['por_saida'] = {}
    for s in ('tp', 'sl', 'tempo'):
        ps = [p for p in fechadas if p['saida'] == s]
        g['por_saida'][s] = dict(n=len(ps), bruto=round(sum(p['lucro'] for p in ps), 2))
    return g


def main():
    xlsx, saida = sys.argv[1], sys.argv[2]
    com_ticks = '--ticks' in sys.argv
    ativo, ordens, deals = ler(xlsx)
    fechadas, max_sim = posicoes(ordens, deals)
    est = defaultdict(int)
    for o in ordens.values():
        est[f"{o['tipo']}|{o['estado']}"] += 1
    out = dict(ativo=ativo, simbolos_deals=sorted({d['sim'] for d in deals}), ordens_por_estado=dict(est),
               max_simultaneas=max_sim, geral=resumo(fechadas))
    # distancia real do stop e do alvo, medida da entrada (o EA calcula SL/TP a partir do bid/ask, nao do limite)
    dsl = [abs(p['p_in'] - p['sl']) for p in fechadas if p['sl']]
    dtp = [abs(p['tp'] - p['p_in']) for p in fechadas if p['tp']]
    out['dist_sl_media'] = round(sum(dsl) / len(dsl), 1) if dsl else None
    out['dist_tp_media'] = round(sum(dtp) / len(dtp), 1) if dtp else None
    out['contratos_por_trade'] = round(out['geral']['contratos'] / max(len(fechadas), 1), 2)
    # break-even do EA chama PositionModify(sl, tp=0): a posicao perde o alvo e so sai por tempo/SL.
    # Sinal disso: saida por tempo ALEM do preco do alvo original.
    alem = [p for p in fechadas if p['saida'] == 'tempo' and p['tp'] and (p['p_out'] - p['tp']) * p['lado'] > 0]
    out['tempo_alem_do_alvo'] = dict(n=len(alem), bruto=round(sum(p['lucro'] for p in alem), 2))
    ano = defaultdict(list)
    for p in fechadas:
        ano[str(p['t_out'].year)].append(p)
    out['por_ano'] = {a: resumo(v) for a, v in sorted(ano.items())}
    dia = defaultdict(float)
    for p in fechadas:
        dia[p['t_out'].date()] += p['lucro'] - p['custo']
    out['dias'] = len(dia); out['dias_neg'] = sum(1 for v in dia.values() if v < 0)
    if dia:
        k = min(dia, key=dia.get); out['pior_dia'] = round(dia[k], 2); out['pior_dia_data'] = k.strftime('%d/%m/%Y')
    top = sorted(fechadas, key=lambda p: -p['lucro'])
    out['maior_trade'] = round(top[0]['lucro'], 2) if top else 0
    out['liquido_sem_top3'] = round(out['geral']['liquido'] - sum(p['lucro'] - p['custo'] for p in top[:3]), 2)
    if com_ticks:
        auditar(fechadas, out['simbolos_deals'][0])
        out['fills'] = {}
        for k in ('atravessou', 'so_tocou', 'nao_negociou'):
            ps = [p for p in fechadas if p.get('fill') == k]
            out['fills'][k] = resumo(ps)
            out['fills'][k]['vencedores'] = sum(1 for p in ps if p['lucro'] > 0)
        podre = lambda p: p.get('fill') == 'nao_negociou' or p.get('saida_podre')
        out['podres_lista'] = [dict(entrada=p['t_in'], lado='C' if p['lado'] > 0 else 'V', limite=p['limite'], preco=p['p_in'],
                                    saida=p['t_out'], preco_saida=p['p_out'], motivo=p['saida'], lucro=p['lucro'],
                                    entrada_sem_negocio=p.get('fill') == 'nao_negociou', saida_fora_da_faixa=p.get('saida_podre'))
                               for p in fechadas if podre(p)]
        out['podres'] = resumo([p for p in fechadas if podre(p)])
        limpo = [p for p in fechadas if not podre(p)]
        out['limpo'] = resumo(limpo)
        gl = sum(p['lucro'] for p in limpo if p['lucro'] > 0); pl = -sum(p['lucro'] for p in limpo if p['lucro'] < 0)
        out['limpo']['pf'] = round(gl / pl, 3) if pl else None
        out['limpo']['vencedores'] = sum(1 for p in limpo if p['lucro'] > 0)
        if '--png' in sys.argv:
            curva_limpa(fechadas, limpo, sys.argv[sys.argv.index('--png') + 1], out)
    json.dump(out, open(saida, 'w', encoding='utf-8'), ensure_ascii=False, indent=1, default=str)
    print(json.dumps({k: v for k, v in out.items() if k != 'por_ano'}, ensure_ascii=False, default=str))


if __name__ == '__main__':
    main()
