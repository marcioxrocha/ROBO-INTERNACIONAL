"""Regressão GERENCIAVEIS x HOMOLOG (fase 1 do gerenciador).

Para cada robô roda o mesmo set nas duas versões, com InpStopDiarioGerente=0 na
GERENCIAVEIS, e exige o mesmo nº de trades e o mesmo lucro. Depois roda a
GERENCIAVEIS com o stop do cadastro e registra o efeito (informativo).

Usa o executor existente c:\\tmp\\mt5mcp\\run_generic_delay.ps1 (MCP do MT5).
Uso (com o terminal reiniciado depois de compilar):
    python regressao.py [--so-ohlc]
Saída: GERENCIAVEIS/ferramentas/RESULTADO_REGRESSAO.txt
"""
import argparse
import json
import subprocess
import sys
from pathlib import Path

MQL5 = Path(r"C:\Users\marci\AppData\Roaming\MetaQuotes\Terminal\D0E8209F77C8CF37AD8BF550E51FF075\MQL5")
ROBOS = MQL5 / "Experts" / "ROBOS"
WF = MQL5 / "Profiles" / "Tester" / "robos_wf"
EXECUTOR = Path(r"c:\tmp\mt5mcp\run_generic_delay.ps1")
SAIDA = Path(__file__).with_name("RESULTADO_REGRESSAO.txt")
SAIDA_RT = Path(__file__).with_name("RESULTADO_REGRESSAO_RT.txt")

# pasta, ex5, stop do cadastro
CADASTRO = [
    ("CCI - v24", "CCI", 500),
    ("DELTA - v23", "DELTA", 250),
    ("DELTA - v24", "DELTA", 250),
    ("QUEN - v34", "QUEN", 130),
    ("ROMEO - v13", "ROMEO", 109),
    ("TANGO - v3", "TANGO", 250),
]
PERIODOS = [
    # tag, símbolo, modelo, de, até
    ("ohlc", "WIN$", "m1 ohlc", "2026-01-02", "2026-10-27"),
    ("rt", "WIN@R", "real ticks", "2026-06-18", "2026-10-27"),
]


def tag_de(pasta: str) -> str:
    return pasta.replace(" - ", "").replace(" ", "")


def gravar_set(origem: Path, destino: Path, stop: float | None) -> None:
    """Copia o set (UTF-8 ou UTF-16) para UTF-16 LE com BOM, ajustando InpStopDiarioGerente."""
    bruto = origem.read_bytes()
    texto = bruto.decode("utf-16") if bruto[:2] in (b"\xff\xfe", b"\xfe\xff") else bruto.decode("utf-8-sig")
    linhas = [l for l in texto.splitlines() if not l.startswith("InpStopDiarioGerente=")]
    if stop is not None:
        linhas.append(f"InpStopDiarioGerente={int(stop) if float(stop).is_integer() else stop}")
    destino.parent.mkdir(parents=True, exist_ok=True)
    destino.write_bytes(b"\xff\xfe" + ("\r\n".join(linhas) + "\r\n").encode("utf-16-le"))


def rodar(runs: list[str], out: str, simbolo: str, modelo: str) -> None:
    cmd = ["powershell", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", str(EXECUTOR),
           "-Runs", ";".join(runs), "-Out", out, "-Symbol", simbolo, "-Model", modelo, "-Deposit", "2600"]
    subprocess.run(cmd, check=False)


def ler(out: str, tag: str) -> dict | None:
    caminho = WF / "reports" / out / f"{tag}.json"
    try:
        return json.loads(caminho.read_text(encoding="utf-8-sig"))
    except (OSError, ValueError):
        return None


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--so-ohlc", action="store_true")
    ap.add_argument("--so-rt", action="store_true")
    ap.add_argument("--stop-grande", action="store_true",
                    help="GERENCIAVEIS com stop 999999999: exercita o acompanhamento da conta sem nunca disparar")
    args = ap.parse_args()
    periodos = PERIODOS[:1] if args.so_ohlc else PERIODOS[1:] if args.so_rt else PERIODOS

    linhas, falhas = [], 0
    for ptag, simbolo, modelo, de, ate in periodos:
        out = f"gerenciaveis_{ptag}" + ("_stopgrande" if args.stop_grande else "")
        runs = []
        for pasta, ex5, stop in CADASTRO:
            t = tag_de(pasta)
            set_h = WF / "gerenciaveis" / f"{t}_HOMOLOG.set"
            set_0 = WF / "gerenciaveis" / f"{t}_GER_STOP0.set"
            set_s = WF / "gerenciaveis" / f"{t}_GER_STOP.set"
            gravar_set(ROBOS / "HOMOLOG" / pasta / "configs" / "1" / "config.set", set_h, None)
            gravar_set(ROBOS / "GERENCIAVEIS" / pasta / "configs" / "1" / "config.set", set_0,
                       999999999 if args.stop_grande else 0)
            gravar_set(ROBOS / "GERENCIAVEIS" / pasta / "configs" / "1" / "config.set", set_s, stop)
            versoes = [("HOMOLOG", set_h), ("GER_STOP0", set_0)]
            if not args.stop_grande:
                versoes.append(("GER_STOP", set_s))
            for versao, setf in versoes:
                pasta_ex5 = "HOMOLOG" if versao == "HOMOLOG" else "GERENCIAVEIS"
                ex5_path = ROBOS / pasta_ex5 / pasta / "estrategia" / f"{ex5}.ex5"
                runs.append(f"{t}_{versao}_{ptag}|{ex5_path}|gerenciaveis\\{setf.name}|{de}|{ate}")
        rodar(runs, out, simbolo, modelo)

        linhas.append(f"== {simbolo} {modelo} {de} -> {ate}")
        for pasta, _, stop in CADASTRO:
            t = tag_de(pasta)
            h, z, s = (ler(out, f"{t}_{v}_{ptag}") for v in ("HOMOLOG", "GER_STOP0", "GER_STOP"))
            if not h or not z:
                falhas += 1
                linhas.append(f"{pasta}: SEM RELATORIO (homolog={bool(h)} stop0={bool(z)})")
                continue
            simbolos_ok = h.get("symbol") == simbolo and z.get("symbol") == simbolo
            igual = h.get("trades") == z.get("trades") and abs(float(h.get("profit", 0)) - float(z.get("profit", 0))) < 0.01
            if not (igual and simbolos_ok):
                falhas += 1
            linhas.append(f"{pasta}: {'OK' if igual and simbolos_ok else 'DIFERENTE'} | homolog trades={h.get('trades')} "
                          f"lucro={h.get('profit')} | ger stop0 trades={z.get('trades')} lucro={z.get('profit')} "
                          f"| simbolo={h.get('symbol')}/{z.get('symbol')}")
            if s:
                linhas.append(f"    com stop {stop}: trades={s.get('trades')} lucro={s.get('profit')} "
                              f"PF={s.get('profit_factor')} ddEq%={s.get('drawdown_percent_equity')}")
    linhas.append(f"RESULTADO: {'APROVADO' if falhas == 0 else f'REPROVADO ({falhas} diferencas/faltas)'}")
    saida = SAIDA_RT if args.so_rt else SAIDA
    if args.stop_grande:
        saida = saida.with_name(saida.stem + "_STOPGRANDE.txt")
    saida.write_text("\n".join(linhas) + "\n", encoding="utf-8")
    print("\n".join(linhas))
    return 0 if falhas == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
