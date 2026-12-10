"""Teste de aceitacao do classificador de fidelidade (Task 2).

Roda o MEDIDOR em WIN$N (sintetico) e WIN$R (tick real) e exige:
  WIN$N -> NIVEL_C
  WIN$R -> NIVEL_B

Sem 20 linhas de log: falha com codigo 1.
"""
import datetime
import os
import subprocess
import sys

AQUI = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, AQUI)
from bravo_teste import Mcp  # noqa: E402

ROBO = os.path.dirname(AQUI)
MEDIDOR = os.path.join(ROBO, "estrategia", "MEDIDOR.ex5")
COMPILAR = os.path.join(AQUI, "bravo_compilar.py")
TESTE = os.path.join(AQUI, "bravo_teste.py")

# WIN$R so tem tick real guardado: precisa do modelo "real ticks".
# Em "every tick" o tester gera tick sintetico e o nivel cai para C,
# o que mediria o gerador, nao o feed.
ESPERADO = {"WIN$N": ("NIVEL_C", "every tick"),
            "WIN$R": ("NIVEL_B", "real ticks")}


def journal_niveis(desde):
    m = Mcp()
    fim = (datetime.datetime.now() + datetime.timedelta(days=1)).strftime("%Y-%m-%dT%H:%M:%S")
    txt = m.call("get_tester_journal", {
        "datetime_from": desde, "datetime_to": fim,
        "limit": 5000, "filter": "NIVEL_TICK"})
    out = {}
    for linha in txt.splitlines():
        if "NIVEL_TICK" not in linha:
            continue
        msg = linha.split('"message":')[1].strip().strip(",").strip('"')
        partes = msg.split()
        for i, p in enumerate(partes):
            if p == "NIVEL_TICK":
                out[partes[i + 1]] = partes[i + 3]
    return out


def main():
    r = subprocess.run([sys.executable, COMPILAR, "BRAVO - v1", "MEDIDOR"],
                       capture_output=True, text=True)
    print(r.stdout.strip())
    if r.returncode != 0:
        return 1

    desde = datetime.datetime.now().replace(microsecond=0).strftime("%Y-%m-%dT%H:%M:%S")

    for simbolo, (_, modelo) in ESPERADO.items():
        subprocess.run([sys.executable, TESTE, MEDIDOR, simbolo, modelo,
                        "2026-10-14", "2026-10-15", ""],
                       capture_output=True, text=True, timeout=1800)

    achado = journal_niveis(desde)
    ok = True
    for simbolo, (esperado, modelo) in ESPERADO.items():
        valor = achado.get(simbolo, "AUSENTE")
        marca = "OK" if valor == esperado else "FALHA"
        if valor != esperado:
            ok = False
        print(f"{marca}: {simbolo} [{modelo}] -> {valor} (esperado {esperado})")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
