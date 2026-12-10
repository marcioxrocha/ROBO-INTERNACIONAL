"""Backtests WIN$ m1 ohlc de 5 anos dos robos GERENCIAVEIS (stop do gerenciador 0) para o pacote.

Uso: python pacote_backtests.py [AAAA-MM-DD_inicio] [AAAA-MM-DD_fim]
Relatorios em Profiles/Tester/robos_wf/reports/pacote_5a/<TAG>_5a.xlsx
"""
import sys

from regressao import CADASTRO, ROBOS, WF, gravar_set, rodar, tag_de

inicio = sys.argv[1] if len(sys.argv) > 1 else "2021-10-28"
fim = sys.argv[2] if len(sys.argv) > 2 else "2026-10-27"
runs = []
for pasta, ex5, _ in CADASTRO:
    t = tag_de(pasta)
    setf = WF / "gerenciaveis" / f"{t}_PACOTE.set"
    gravar_set(ROBOS / "GERENCIAVEIS" / pasta / "configs" / "1" / "config.set", setf, 0)
    runs.append(f"{t}_5a|{ROBOS / 'GERENCIAVEIS' / pasta / 'estrategia' / (ex5 + '.ex5')}|gerenciaveis\{setf.name}|{inicio}|{fim}")
rodar(runs, "pacote_5a", "WIN$", "m1 ohlc")
