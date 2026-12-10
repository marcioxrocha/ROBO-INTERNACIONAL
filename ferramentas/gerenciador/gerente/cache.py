"""Cache permanente: guarda a última informação obtida de cada fonte, sem expiração.

Quando uma fonte falha, o gerenciador usa a última informação disponível daqui.
"""
import json
from pathlib import Path

from .controle import escrever_atomico


class Cache:
    def __init__(self, pasta: Path):
        self.pasta = Path(pasta)

    def _arquivo(self, fonte: str) -> Path:
        return self.pasta / f"cache_{fonte}.json"

    def gravar(self, fonte: str, valor: dict, ts: float) -> None:
        escrever_atomico(self._arquivo(fonte), json.dumps({"ts": ts, "valor": valor}))

    def ler(self, fonte: str) -> tuple[dict, float] | None:
        try:
            d = json.loads(self._arquivo(fonte).read_text(encoding="utf-8"))
            return d["valor"], float(d["ts"])
        except (OSError, ValueError, KeyError, TypeError):
            return None
