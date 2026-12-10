"""Diário das decisões (spec seção 11): uma linha JSON por mudança de decisão e o fechamento do dia.

Arquivos em pasta_dados/diario/AAAA-MM-DD.jsonl. A PROD exporta um .zip; o LAB importa em
pasta_dados/diarios_importados/<papel>_<login>/ para medir os vetos da análise.
"""
import io
import json
import re
import zipfile
from datetime import datetime
from pathlib import Path

CAMPOS_ANALISE = ("hora", "motivo", "modelo", "probabilidades", "vetos", "surpresa_evento", "justificativa")
NOME_DIA = re.compile(r"^\d{4}-\d{2}-\d{2}\.jsonl$")


def _resumo_analise(analise: dict | None) -> dict | None:
    if not analise:
        return None
    return {k: analise[k] for k in CAMPOS_ANALISE if k in analise}


def ler_dia(pasta: Path, dia: str, raiz_diario: bool = True) -> list[dict]:
    arq = (Path(pasta) / "diario" if raiz_diario else Path(pasta)) / f"{dia}.jsonl"
    linhas = []
    try:
        texto = arq.read_text(encoding="utf-8")
    except OSError:
        return []
    for l in texto.splitlines():
        try:
            linhas.append(json.loads(l))
        except ValueError:
            continue
    return linhas


class Diario:
    def __init__(self, pasta_dados: Path):
        self.pasta = Path(pasta_dados) / "diario"
        self._ultima: dict[str, str] = {}

    def _chave(self, classes, analise, robos) -> str:
        sem_pl = {m: {k: v for k, v in r.items() if k != "pl_dia"} for m, r in robos.items()}
        a = _resumo_analise(analise) or {}
        return json.dumps([sorted(classes), a.get("hora"), a.get("vetos"), sem_pl], sort_keys=True, default=str)

    def _anexar(self, dia: str, registro: dict) -> None:
        self.pasta.mkdir(parents=True, exist_ok=True)
        with open(self.pasta / f"{dia}.jsonl", "a", encoding="utf-8") as f:
            f.write(json.dumps(registro, ensure_ascii=False, default=str) + "\n")

    def registrar(self, agora: datetime, motivo: str, classes, analise: dict | None, robos: dict) -> bool:
        dia = agora.date().isoformat()
        chave = self._chave(classes, analise, robos)
        if dia not in self._ultima:  # reinício: compara com a última decisão já gravada hoje
            anteriores = [l for l in ler_dia(self.pasta.parent, dia) if l.get("tipo") == "decisao"]
            if anteriores:
                u = anteriores[-1]
                self._ultima[dia] = self._chave(u.get("classes", []), u.get("analise"), u.get("robos", {}))
        if self._ultima.get(dia) == chave:
            return False
        self._ultima[dia] = chave
        self._anexar(dia, {"tipo": "decisao", "hora": agora.isoformat(timespec="seconds"), "motivo": motivo,
                           "classes": sorted(classes), "analise": _resumo_analise(analise), "robos": robos})
        return True

    def fechar_dia(self, dia: str, pl_por_magic: dict[int, float]) -> None:
        if any(l.get("tipo") == "fechamento" for l in ler_dia(self.pasta.parent, dia)):
            return
        self._anexar(dia, {"tipo": "fechamento", "dia": dia,
                           "pl_por_magic": {str(m): round(float(v), 2) for m, v in pl_por_magic.items()}})


def exportar_zip(pasta_dados: Path, papel: str, login: int, agora: datetime) -> tuple[str, bytes]:
    buf = io.BytesIO()
    with zipfile.ZipFile(buf, "w", zipfile.ZIP_DEFLATED) as z:
        z.writestr("origem.json", json.dumps({"papel": papel, "login": login}))
        for arq in sorted((Path(pasta_dados) / "diario").glob("*.jsonl")):
            z.write(arq, arq.name)
    return f"diario_{papel}_{login}_{agora:%Y%m%d_%H%M}.zip", buf.getvalue()


def importar_zip(dados: bytes, pasta_dados: Path) -> tuple[str, int]:
    try:
        with zipfile.ZipFile(io.BytesIO(dados)) as z:
            if sum(i.file_size for i in z.infolist()) > 50 * 1024 * 1024:
                raise ValueError("diario grande demais")
            nomes = [n for n in z.namelist() if n != "origem.json"]
            if any(not NOME_DIA.match(n) for n in nomes):
                raise ValueError("diario com arquivo inesperado")
            origem = json.loads(z.read("origem.json"))
            pasta = Path(pasta_dados) / "diarios_importados" / f"{origem['papel']}_{int(origem['login'])}"
            pasta.mkdir(parents=True, exist_ok=True)
            for n in nomes:
                (pasta / n).write_bytes(z.read(n))
    except ValueError:
        raise
    except Exception as e:
        raise ValueError(f"arquivo nao e um diario valido: {e}") from e
    return f"{origem['papel']}_{int(origem['login'])}", len(nomes)
