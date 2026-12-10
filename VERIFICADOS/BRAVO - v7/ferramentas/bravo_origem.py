"""Origem do set do BRAVO: compara os parametros (texto nome=valor em UTF-16) de cada .tst/.opt do
cache do testador com o config.set da VERIFICADOS (todos os inputs numericos do set).

Uso: python bravo_origem.py [caminho_do_set]
"""
import datetime as dt
import glob
import os
import re
import sys

ROBOS = r'C:\Users\marci\AppData\Roaming\MetaQuotes\Terminal\D0E8209F77C8CF37AD8BF550E51FF075\MQL5\Experts\ROBOS'
CACHE = r'C:\Users\marci\AppData\Roaming\MetaQuotes\Terminal\D0E8209F77C8CF37AD8BF550E51FF075\Tester\cache'
SET = sys.argv[1] if len(sys.argv) > 1 else ROBOS + r'\VERIFICADOS\BRAVO - v1\configs\1\config.set'

b = open(SET, 'rb').read()
t = b.decode('utf-16') if b[:2] in (b'\xff\xfe', b'\xfe\xff') else b.decode('utf-8', 'replace')
alvo = {}
for l in t.splitlines():
    if '=' in l and not l.startswith(';'):
        k, v = l.split('=', 1)
        c = v.split('||')[0].strip()
        if re.fullmatch(r'-?[0-9.]+', c) and not k.startswith(('Inp' + 'TimeFrame',)):
            alvo[k.strip()] = float(c)

res = []
for f in glob.glob(CACHE + r'\BRAVO.*'):
    txt = open(f, 'rb').read(120000).decode('utf-16le', 'ignore')
    pares = dict(re.findall(r'([A-Za-z_][A-Za-z0-9_]*)=(-?[0-9.]+)(?:\|\|[^\r\n]*)?\r\n', txt))
    comuns = [k for k in alvo if k in pares]
    if not comuns:
        continue
    dif = [k for k in comuns if abs(float(pares[k]) - alvo[k]) > 1e-9]
    m = re.search(r'\.(\d{8})[._](\d{8})\.', os.path.basename(f))
    res.append((len(comuns) - len(dif), len(comuns), dt.datetime.fromtimestamp(os.path.getmtime(f)),
                m.group(1) + '-' + m.group(2) if m else '?', os.path.basename(f), dif))
res.sort(key=lambda r: r[2])
print(f'{len(alvo)} parametros do set comparados; arquivos em ordem de horario')
for r in res:
    marca = '  <== TODOS iguais' if r[0] == r[1] else ''
    print(f'{r[0]:2d}/{r[1]}  {r[2]:%m-%d %H:%M}  {r[3]}  {r[4][:58]}{marca}  dif={",".join(r[5][:6])}')
