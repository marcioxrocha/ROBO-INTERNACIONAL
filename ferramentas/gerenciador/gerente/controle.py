"""Arquivos que o Python escreve para os robôs (ctl_<magic>.txt, STOP, heartbeat.txt).

Escrita sempre atômica: grava <nome>.tmp e renomeia, para o robô nunca ler meio arquivo.
Conteúdo em ASCII puro (o MQL5 lê com FILE_ANSI).
"""
import os
import unicodedata
from datetime import date
from pathlib import Path


def _ascii(texto: str) -> str:
    texto = unicodedata.normalize("NFKD", texto).encode("ascii", "ignore").decode("ascii")
    return " ".join(texto.replace("\r", " ").replace("\n", " ").split())


def escrever_atomico(caminho: Path, texto: str) -> None:
    caminho = Path(caminho)
    caminho.parent.mkdir(parents=True, exist_ok=True)
    tmp = caminho.with_name(caminho.name + ".tmp")
    with open(tmp, "w", encoding="ascii", newline="\n") as f:
        f.write(texto)
    os.replace(tmp, caminho)


def escrever_ctl(pasta: Path, magic: int, ligado: bool, motivo: str, seq: int, hoje: date,
                 agora_utc: float) -> None:
    texto = (f"data={hoje.isoformat()}\n"
             f"estado={'LIGADO' if ligado else 'DESLIGADO'}\n"
             f"motivo={_ascii(motivo)}\n"
             f"seq={int(seq)}\n"
             f"ts={int(agora_utc)}\n")
    escrever_atomico(Path(pasta) / f"ctl_{magic}.txt", texto)


def definir_stop(pasta: Path, ativo: bool) -> None:
    caminho = Path(pasta) / "STOP"
    if ativo:
        escrever_atomico(caminho, "STOP\n")
    else:
        caminho.unlink(missing_ok=True)


def stop_ativo(pasta: Path) -> bool:
    return (Path(pasta) / "STOP").exists()


def escrever_heartbeat(pasta: Path, agora_utc: float) -> None:
    escrever_atomico(Path(pasta) / "heartbeat.txt", str(int(agora_utc)))
