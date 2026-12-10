"""Medição dos vetos da análise (spec seção 11): quanto cada veto salvou ou custou.

Um veto é medido pelo resultado líquido que o robô teve naquele dia no backtest WIN@R tick real
(mesmos relatórios do pacote, sem os dias de book podre). Dia sem dado = "sem medida", nunca zero.
"""
from datetime import date
from pathlib import Path

from .diario import ler_dia

PREFIXO_VETO = "vetado pela analise"


def carregar_diarios(pasta_dados: Path) -> dict[str, list[dict]]:
    """Diário próprio + todos os importados, por dia."""
    pasta_dados = Path(pasta_dados)
    pastas = [pasta_dados / "diario"] + sorted(p for p in (pasta_dados / "diarios_importados").glob("*") if p.is_dir())
    diarios: dict[str, list[dict]] = {}
    for pasta in pastas:
        for arq in sorted(pasta.glob("*.jsonl")):
            diarios.setdefault(arq.stem, []).extend(ler_dia(pasta, arq.stem, raiz_diario=False))
    return diarios


def vetos_do_diario(diarios: dict[str, list[dict]]) -> dict[tuple[str, int], str]:
    vetos = {}
    for dia, linhas in diarios.items():
        for l in linhas:
            if l.get("tipo") != "decisao":
                continue
            for magic, r in (l.get("robos") or {}).items():
                motivo = str(r.get("motivo", ""))
                if motivo.startswith(PREFIXO_VETO):
                    vetos.setdefault((dia, int(magic)), motivo)
    return vetos


def medir(vetos: dict[tuple[str, int], str], pl_por_magic: dict[int, dict[date, float]]) -> list[dict]:
    medidas = []
    for (dia, magic), motivo in sorted(vetos.items()):
        pl = pl_por_magic.get(magic, {}).get(date.fromisoformat(dia))
        medidas.append({"dia": dia, "magic": magic, "motivo": motivo, "pl": None if pl is None else round(pl, 2)})
    return medidas


def resumo(medidas: list[dict]) -> dict:
    medidos = [m["pl"] for m in medidas if m["pl"] is not None]
    salvou = round(sum(-p for p in medidos if p < 0), 2)
    custou = round(sum(p for p in medidos if p > 0), 2)
    return {"vetos": len(medidas), "medidos": len(medidos), "sem_medida": len(medidas) - len(medidos),
            "salvou": float(salvou), "custou": float(custou), "saldo": float(round(salvou - custou, 2))}


def pl_winr_por_magic(cfg) -> dict[int, dict[date, float]]:
    """Resultado líquido diário de cada robô no WIN@R tick real (relatório do pacote), sem book podre."""
    from .gerar_pacote import dias_podres, simbolo_do_relatorio
    from .risco_dados import deals_do_xlsx, perdas_diarias

    resultado = {}
    for r in cfg.robos:
        xlsx = Path(cfg.relatorios_winr) / f"{r.tag}_GER_STOP0_rt.xlsx"
        if not r.tag or not xlsx.exists() or simbolo_do_relatorio(xlsx) != "WIN@R":
            continue
        deals = deals_do_xlsx(xlsx)
        podres = dias_podres(deals)
        resultado[r.magic] = {d: v for d, v in perdas_diarias(deals).items() if d not in podres}
    return resultado
