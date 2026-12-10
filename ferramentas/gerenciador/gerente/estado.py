"""Leitura do que os robôs e o serviço exportador escrevem (status_<magic>.json, conta.json).

Arquivo ausente, meio escrito ou corrompido vira None: quem chama trata como "sem status".
"""
import json
from collections import defaultdict
from dataclasses import MISSING, dataclass, field, fields
from pathlib import Path

from .config import Robo


@dataclass
class StatusRobo:
    magic: int
    programa: str
    caminho: str
    stop_diario: float
    pl_realizado: float
    pl_aberto: float
    posicoes: int
    pendentes: int
    pode_entrar: bool
    motivo_bloqueio: str
    stop_atingido: bool
    ts: float
    dia: str = ""        # data de negociação (servidor) a que pl/stop se referem
    instancia: str = ""  # id do gráfico onde o robô roda (detecta duas instâncias do mesmo magic)

    @property
    def pl_dia(self) -> float:
        return self.pl_realizado + self.pl_aberto


@dataclass
class Conta:
    login: int
    saldo: float
    patrimonio: float
    margem: float
    ts: float
    pl_dia_por_magic: dict[int, float]
    magics_com_posicao: set[int]
    posicoes_por_magic: dict[int, int] = field(default_factory=dict)
    magics_com_deal: set[int] = field(default_factory=set)


def _ler_json(caminho: Path):
    try:
        with open(caminho, encoding="utf-8") as f:
            return json.load(f)
    except (OSError, ValueError):
        return None


def ler_status(pasta: Path, magic: int) -> StatusRobo | None:
    d = _ler_json(Path(pasta) / f"status_{magic}.json")
    if not isinstance(d, dict):
        return None
    try:
        valores = {}
        for f in fields(StatusRobo):
            if f.name not in d and f.default is not MISSING:
                continue
            valores[f.name] = f.type(d[f.name]) if f.type in (int, float, str) else bool(d[f.name])
        return StatusRobo(**valores)
    except (KeyError, TypeError, ValueError):
        return None


def ler_conta(pasta: Path) -> Conta | None:
    d = _ler_json(Path(pasta) / "conta.json")
    if not isinstance(d, dict):
        return None
    try:
        pl = defaultdict(float)
        qtd = defaultdict(int)
        com_deal = set()
        for p in d.get("posicoes", []):
            pl[int(p["magic"])] += float(p["lucro"])
            qtd[int(p["magic"])] += 1
        for x in d.get("deals_hoje", []):
            pl[int(x["magic"])] += float(x["lucro"])
            com_deal.add(int(x["magic"]))
        return Conta(int(d["login"]), float(d["saldo"]), float(d["patrimonio"]), float(d["margem"]),
                     float(d["ts"]), dict(pl), set(qtd), dict(qtd), com_deal)
    except (KeyError, TypeError, ValueError):
        return None


def validar(robo: Robo, st: StatusRobo | None, agora_utc: float, max_idade_s: int) -> tuple[bool, str]:
    if st is None:
        return False, "sem status"
    if agora_utc - st.ts > max_idade_s:
        return False, "status velho"
    if "\\gerenciaveis\\" not in st.caminho.lower():
        return False, "fora de GERENCIAVEIS"
    if abs(st.stop_diario - robo.stop_gerente) > 1e-6:
        return False, "stop diferente do cadastro"
    return True, ""
