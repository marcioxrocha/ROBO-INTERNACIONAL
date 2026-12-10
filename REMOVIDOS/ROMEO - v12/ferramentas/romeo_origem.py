"""Origem do set do ROMEO v10: compara os inputs numericos do config.set com os parametros
(texto nome=valor em UTF-16) de cada .tst/.opt ROMEO.* do cache do testador.

Uso: python romeo_origem.py [desde AAAA-MM-DD]   (so arquivos modificados a partir dessa data)
"""
import datetime as dt
import glob
import os
import re
import sys

ROBOS = r'C:\Users\marci\AppData\Roaming\MetaQuotes\Terminal\D0E8209F77C8CF37AD8BF550E51FF075\MQL5\Experts\ROBOS'
CACHE = r'C:\Users\marci\AppData\Roaming\MetaQuotes\Terminal\D0E8209F77C8CF37AD8BF550E51FF075\Tester\cache'
SET = ROBOS + r'\VERIFICADOS\ROMEO - v10\configs\1\config.set'
DESDE = dt.datetime.fromisoformat(sys.argv[1]) if len(sys.argv) > 1 else dt.datetime(2026, 1, 1)

b = open(SET, 'rb').read()
t = b.decode('utf-16') if b[:2] in (b'\xff\xfe', b'\xfe\xff') else b.decode('utf-8', 'replace')
alvo, otim = {}, []
for l in t.splitlines():
    if '=' in l and not l.startswith(';'):
        k, v = l.split('=', 1)
        c = v.split('||')
        if re.fullmatch(r'-?[0-9.]+', c[0].strip()):
            alvo[k.strip()] = float(c[0])
            if len(c) >= 5 and c[4].strip() == 'Y':
                otim.append(k.strip())
print('otimizados no set (Y):', otim)

res = []
for f in glob.glob(CACHE + r'\ROMEO.*'):
    mt = dt.datetime.fromtimestamp(os.path.getmtime(f))
    if mt < DESDE:
        continue
    txt = open(f, 'rb').read(150000).decode('utf-16le', 'ignore')
    pares = dict(re.findall(r'([A-Za-z_][A-Za-z0-9_]*)=(-?[0-9.]+)(?:\|\|[^\r\n]*)?\r\n', txt))
    comuns = [k for k in alvo if k in pares]
    if not comuns:
        res.append((0, 0, mt, os.path.basename(f), ['(sem texto de parametros)']))
        continue
    dif = [k for k in comuns if abs(float(pares[k]) - alvo[k]) > 1e-9]
    res.append((len(comuns) - len(dif), len(comuns), mt, os.path.basename(f), dif))
res.sort(key=lambda r: r[2])
for r in res:
    marca = '  <== TODOS iguais' if r[1] and r[0] == r[1] else ''
    print(f'{r[0]:2d}/{r[1]:<2d} {r[2]:%m-%d %H:%M}  {r[3][:72]}{marca}  dif={",".join(r[4][:6])}')
