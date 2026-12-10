"""Le o journal do testador pelo MCP do MT5 e imprime as linhas que casam com cada filtro.

Uso: python bravo_journal.py <de HH:MM> <filtro1> [filtro2 ...] [--limit N] [--ultimos]
  de: hora local de hoje (relogio da maquina) a partir da qual buscar.
  --ultimos: imprime so os N registros mais recentes de cada filtro.
"""
import datetime as dt
import json
import sys

from bravo_teste import Mcp


def main():
    args = sys.argv[1:]
    limit, ultimos = 400, False
    if '--limit' in args:
        i = args.index('--limit'); limit = int(args[i + 1]); del args[i:i + 2]
    if '--ultimos' in args:
        args.remove('--ultimos'); ultimos = True
    hh, filtros = args[0], args[1:]
    hoje = dt.date.today().isoformat()
    m = Mcp()
    for f in filtros:
        t = m.call('get_tester_journal', {'datetime_from': f'{hoje}T{hh}:00', 'datetime_to': f'{hoje}T23:59:59',
                                          'filter': f, 'limit': 5000 if ultimos else limit})
        try:
            o = json.loads(t)
        except Exception:
            print(f'[{f}] resposta nao-json: {t[:300]}'); continue
        recs = o.get('records', [])
        if ultimos:
            recs = recs[-limit:]
        print(f'== {f}: {len(recs)} registros (truncado={o.get("truncated")})')
        for r in recs:
            print(r['time'], '|', r['message'])


if __name__ == '__main__':
    main()
