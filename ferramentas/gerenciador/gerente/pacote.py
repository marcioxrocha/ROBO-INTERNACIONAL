"""Pacote de estatística: gerado no LAB, exportado num .zip, importado na PROD (spec 7.4).

A idade do pacote nunca bloqueia nada; importar um arquivo inválido mantém o pacote atual.
"""
import io
import json
import zipfile
from datetime import datetime
from pathlib import Path

from .controle import escrever_atomico

FORMATO = 1
ARQUIVO_ATUAL = "pacote_atual.json"


def montar(robos: dict[int, dict], manifest: dict, agora: datetime | None = None) -> dict:
    agora = agora or datetime.now()
    return {"manifest": {"formato": FORMATO, "gerado_em": agora.isoformat(timespec="seconds"), **manifest},
            "robos": {str(m): r for m, r in robos.items()}}


def para_zip(pacote: dict) -> tuple[str, bytes]:
    quando = datetime.fromisoformat(pacote["manifest"]["gerado_em"])
    buf = io.BytesIO()
    with zipfile.ZipFile(buf, "w", zipfile.ZIP_DEFLATED) as z:
        z.writestr("manifest.json", json.dumps(pacote["manifest"], indent=1))
        z.writestr("estatisticas.json", json.dumps(pacote["robos"], indent=1))
    return f"pacote_{quando:%Y%m%d_%H%M}.zip", buf.getvalue()


def exportar(pacote: dict, pasta: Path) -> Path:
    pasta = Path(pasta)
    pasta.mkdir(parents=True, exist_ok=True)
    nome, dados = para_zip(pacote)
    destino = pasta / nome
    destino.write_bytes(dados)
    return destino


MAX_DESCOMPACTADO = 20 * 1024 * 1024


def _numero(x) -> bool:
    return isinstance(x, (int, float)) and not isinstance(x, bool)


def _validar(pacote: dict) -> None:
    if not isinstance(pacote, dict) or not isinstance(pacote.get("manifest"), dict) \
            or not isinstance(pacote.get("robos"), dict):
        raise ValueError("pacote invalido: manifest e estatisticas precisam ser objetos")
    if pacote["manifest"].get("formato") != FORMATO:
        raise ValueError(f"pacote com formato {pacote['manifest'].get('formato')!r}; este programa le o formato {FORMATO}")
    for magic, r in pacote["robos"].items():
        if not isinstance(r, dict) or not isinstance(r.get("classes"), dict) or "perda_max_dia" not in r:
            raise ValueError(f"pacote invalido: robo {magic} sem classes ou perda_max_dia")
        if not _numero(r["perda_max_dia"]) or r["perda_max_dia"] < 0:
            raise ValueError(f"pacote invalido: robo {magic} com perda_max_dia {r['perda_max_dia']!r}")
        for classe, c in r["classes"].items():
            if not (isinstance(c, dict) and _numero(c.get("media")) and _numero(c.get("n"))
                    and isinstance(c.get("fraca"), bool)):
                raise ValueError(f"pacote invalido: robo {magic} classe {classe} sem media/n/fraca")


def ler_zip(dados: bytes) -> dict:
    try:
        with zipfile.ZipFile(io.BytesIO(dados)) as z:
            if sum(i.file_size for i in z.infolist()) > MAX_DESCOMPACTADO:
                raise ValueError("pacote grande demais depois de descompactar")
            pacote = {"manifest": json.loads(z.read("manifest.json")),
                      "robos": json.loads(z.read("estatisticas.json"))}
    except ValueError:
        raise
    except Exception as e:
        raise ValueError(f"arquivo nao e um pacote valido: {e}") from e
    _validar(pacote)
    return pacote


def importar(origem: Path, pasta_dados: Path) -> dict:
    pacote = ler_zip(Path(origem).read_bytes())
    salvar(pacote, pasta_dados)
    return pacote


def salvar(pacote: dict, pasta_dados: Path) -> None:
    _validar(pacote)
    escrever_atomico(Path(pasta_dados) / ARQUIVO_ATUAL, json.dumps(pacote, ensure_ascii=True))


def carregar(pasta_dados: Path) -> dict | None:
    try:
        pacote = json.loads((Path(pasta_dados) / ARQUIVO_ATUAL).read_text(encoding="utf-8"))
        _validar(pacote)
        return pacote
    except (OSError, ValueError, KeyError, TypeError):
        return None
