"""Compila um EA da casa apesar do MetaEditor CLI nao aceitar caminho com espaco.

Cria junctions sem espaco para a pasta do robo e para DEV/INCLUDES (o painel.mqh
sobe dois niveis ate INCLUDES/CDATA.mqh), roda o metaeditor sobre a junction e
resume o log.

Uso: python bravo_compilar.py "BRAVO - v1" BRAVO
Saida: codigo 0 se 0 erros.
"""
import os
import subprocess
import sys
import time

EXE = r"C:\Program Files\MetaTrader 5\metaeditor64.exe"
DEV = (r"C:\Users\marci\AppData\Roaming\MetaQuotes\Terminal"
       r"\D0E8209F77C8CF37AD8BF550E51FF075\MQL5\Experts\ROBOS\DEV")
RAIZ = os.path.join(os.environ.get("TEMP", r"C:\Temp"), "bravo_build")
LINK_ROBO = os.path.join(RAIZ, "robo")
LINK_INC = os.path.join(RAIZ, "INCLUDES")
LOG = os.path.join(RAIZ, "compile.log")


def juncao(link, alvo):
    if os.path.exists(link):
        subprocess.run(["cmd", "/c", "rmdir", link], capture_output=True)
    r = subprocess.run(["cmd", "/c", "mklink", "/J", link, alvo],
                       capture_output=True, text=True, errors="ignore")
    if r.returncode != 0:
        print("FALHA junction", link, r.stdout.strip()[:120])
        sys.exit(2)


def compilar(pasta_robo, arquivo):
    os.makedirs(RAIZ, exist_ok=True)
    juncao(LINK_ROBO, os.path.join(DEV, pasta_robo))
    juncao(LINK_INC, os.path.join(DEV, "INCLUDES"))

    src = os.path.join(LINK_ROBO, "estrategia", arquivo + ".mq5")
    if not os.path.exists(src):
        print("NAO EXISTE:", src)
        sys.exit(2)
    if os.path.exists(LOG):
        os.remove(LOG)

    subprocess.run([EXE, f"/compile:{src}", f"/log:{LOG}"],
                   capture_output=True, timeout=300)
    time.sleep(1)
    if not os.path.exists(LOG):
        print("SEM LOG: o metaeditor nao compilou (caminho invalido?)")
        sys.exit(2)

    txt = open(LOG, "rb").read().decode("utf-16", errors="ignore")
    linhas = txt.splitlines()
    erros = [l for l in linhas if ": error " in l]
    result = [l for l in linhas if l.startswith("Result:")]

    print(result[-1] if result else "sem linha Result:")
    for l in erros[:20]:
        print(l)

    ex5 = os.path.join(DEV, pasta_robo, "estrategia", arquivo + ".ex5")
    print("ex5:", os.path.exists(ex5))
    return 0 if not erros else 1


if __name__ == "__main__":
    sys.exit(compilar(sys.argv[1], sys.argv[2]))
