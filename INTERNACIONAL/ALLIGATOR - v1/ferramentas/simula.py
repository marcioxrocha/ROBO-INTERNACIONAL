# Simulacao aproximada do ALLIGATOR (regras do .mq5) sobre as barras do XM aberto; so leitura.
# Spread da propria barra; na mesma barra o stop vem antes do alvo; resultado em R (1 R = stop).
import MetaTrader5 as mt5, numpy as np
AZ, VM, VD, J, SW = (21, 8), (13, 5), (8, 3), 5, 60
def smma(x, n):
    o = np.full(len(x), np.nan); o[n-1] = x[:n].mean()
    for i in range(n, len(x)): o[i] = (o[i-1]*(n-1)+x[i])/n
    return o
def desl(x, k): return x if k == 0 else np.r_[np.full(k, np.nan), x[:-k]]
def simula(r, pt, proj, saida, alvo, custo=True):
    o, h, l, c = (r[k].astype(float) for k in ('open', 'high', 'low', 'close')); sp = r['spread']*pt*custo
    m = (h+l)/2; azul = desl(smma(m, AZ[0]), AZ[1]); vd = smma(m, VD[0]); vm = smma(m, VM[0]); verde = desl(vd, VD[1])
    boca = vd-desl(vm, VM[1]-VD[1]) if proj else verde-desl(vm, VM[1])
    tr = np.maximum(h, np.r_[c[0], c[:-1]])-np.minimum(l, np.r_[c[0], c[:-1]])
    cs = np.cumsum(tr); atr = np.r_[np.full(14, np.nan), (cs[14:]-cs[:-14])/14]
    def comp(d):
        a, b = d*(c-azul) > 0, d*boca > 0; ok = a & b
        if saida == 'verde': ok = ok & (d*(c-verde) > 0)
        x = np.zeros(len(c), bool); y = x.copy()
        for k in range(1, J+1): x |= desl((~a).astype(float), k) == 1; y |= desl((~b).astype(float), k) == 1
        return ok & x & y
    sig = {}
    for d in (1, -1):
        q = comp(d); q[1:] &= ~q[:-1].copy(); sig[d] = q
    R = []; pos = None
    for i in range(200, len(c)):
        j = i-1                                   # barra fechada; decisao na abertura da barra i
        if pos:
            d, e, sl, tp, dist, _ = pos
            if (saida == 'vermelha' and d*boca[j] < 0) or (saida == 'verde' and d*(c[j]-verde[j]) < 0):
                R.append(d*((o[i] if d > 0 else o[i]+sp[i])-e)/dist); pos = None
        if not pos:
            for d in (1, -1):
                if sig[d][j]:
                    e = o[i]+sp[i] if d > 0 else o[i]; dist = max(2*atr[j], sp[i]); t = 3*atr[j]
                    if alvo == 'swing':
                        n = h[j-SW+1:j+1].max() if d > 0 else l[j-SW+1:j+1].min()
                        if d*(n-e) >= atr[j]: t = d*(n-e)
                    pos = (d, e, e-d*dist, e+d*max(t, sp[i]), dist, i); break
        if pos:
            d, e, sl, tp, dist, _ = pos; s = 0 if d > 0 else sp[i]
            if (l[i] <= sl if d > 0 else h[i]+s >= sl): R.append(min(-1, d*(o[i]+s-e)/dist)); pos = None
            elif (h[i] >= tp if d > 0 else l[i]+s <= tp): R.append(d*(tp-e)/dist); pos = None
    return np.array(R), np.nanmedian(sp/atr)
def pf(R): return R[R > 0].sum()/-R[R < 0].sum()
assert mt5.initialize(r'C:\Program Files\XM Global MT5\terminal64.exe', timeout=30000), mt5.last_error()
try:
    for a in ('BTCUSD', 'GOLD'):
        pt = mt5.symbol_info(a).point
        for tf in ('M1', 'M5', 'M15', 'H1'):
            r = None
            for n in (99000, 60000, 30000, 10000):
                r = mt5.copy_rates_from_pos(a, getattr(mt5, 'TIMEFRAME_'+tf), 1, n)
                if r is not None and len(r): break
            if r is None or not len(r): print(a, tf, 'sem dados', mt5.last_error()); continue
            print(f"{a} {tf} {np.datetime64(int(r['time'][0]),'s')} a {np.datetime64(int(r['time'][-1]),'s')} ({len(r)} barras)")
            casos = [(True, 'vermelha', 'swing'), (True, 'verde', 'swing'), (True, 'nenhuma', 'atr'), (False, 'vermelha', 'swing')]
            for p, s, t in casos:
                R, q = simula(r, pt, p, s, t); B, _ = simula(r, pt, p, s, t, False)
                print(f"  {'proj' if p else 'exib'}/{s}/{t}: {len(R)} ops, acerto {100*(R>0).mean():.0f}%, PF {pf(R):.2f}, media {R.mean():+.3f}R, soma {R.sum():+.0f}R | sem spread PF {pf(B):.2f} | spread/ATR {q:.2f}")
finally: mt5.shutdown()
