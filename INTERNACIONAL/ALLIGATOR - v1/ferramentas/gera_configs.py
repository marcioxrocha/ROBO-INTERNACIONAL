# Gera configs/<ativo>/*.set e *.ini a partir dos inputs do ALLIGATOR.mq5 (todos explicitos).
import re, pathlib
raiz = pathlib.Path(__file__).resolve().parent.parent
src = (raiz / 'estrategia/ALLIGATOR.mq5').read_text(encoding='utf-8-sig')
enums = {}
for corpo in re.findall(r'enum \w+\s*\{(.*?)\}', src, re.S):
    for i, n in enumerate(re.findall(r'^\s*(\w+)\s*,?\s*//', corpo, re.M)): enums[n] = str(i)
padrao = {n: enums.get(v, v) for n, v in re.findall(r'^input (?!group)\w+\s+(\w+)\s*=\s*([^;]+);', src, re.M)}
TF = {'M1': 1, 'M5': 5, 'M15': 15, 'H1': 16385}
for ativo in ('BTCUSD', 'GOLD'):
    for tf, cod in TF.items():
        v = dict(padrao, InpTempo=str(cod))
        linhas = '\n'.join(f'{k}={x}' for k, x in v.items()) + '\n'
        p = raiz / 'configs' / ativo
        (p / f'{tf}.set').write_text(linhas, encoding='utf-16')
        (p / f'{tf}.ini').write_text(f"""[Tester]
Expert=ROBOS\\INTERNACIONAL\\ALLIGATOR - v1\\estrategia\\ALLIGATOR.ex5
Symbol={ativo}
Period={tf}
Optimization=0
Model=4
FromDate=2026.01.01
ToDate=2026.12.24
ForwardMode=0
Deposit=10000.00
Currency=USD
ProfitInPips=0
Leverage=100
ExecutionMode=0
Visual=0
Report=\\alligator_{ativo}_{tf}
ReplaceReport=1
ShutdownTerminal=1
[TesterInputs]
{linhas}""", encoding='ascii')
