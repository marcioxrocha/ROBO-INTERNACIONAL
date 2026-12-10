"""Quando consultar a IA e quando bloquear entradas por evento (spec 8.4 e 9, passo 6)."""
from dataclasses import dataclass
from datetime import datetime, time, timedelta

PRE_ABERTURA = time(8, 40)
GAP = time(9, 5)


@dataclass(frozen=True)
class Evento:
    hora: datetime
    nome: str


def _horarios(dia: datetime, eventos: list[Evento], antes_min: int, depois_min: int) -> list[tuple[datetime, str]]:
    h = [(datetime.combine(dia.date(), PRE_ABERTURA), "pre-abertura"), (datetime.combine(dia.date(), GAP), "gap")]
    for e in eventos:
        h.append((e.hora - timedelta(minutes=antes_min), f"antes de {e.nome}"))
        h.append((e.hora + timedelta(minutes=depois_min), f"depois de {e.nome}"))
    return sorted(h)


def consulta_devida(agora: datetime, eventos: list[Evento], feitas: list[datetime], teto: int, fim: time,
                    antes_min: int = 15, depois_min: int = 15) -> str | None:
    """Motivo da consulta que está devida agora, ou None. Só a mais recente que ainda não foi coberta."""
    if len(feitas) >= teto or agora.time() > fim:
        return None
    passados = [(h, motivo) for h, motivo in _horarios(agora, eventos, antes_min, depois_min)
                if h <= agora and h.time() <= fim]
    if not passados:
        return None
    hora, motivo = passados[-1]
    return None if any(f >= hora for f in feitas) else motivo


def em_janela_de_evento(agora: datetime, eventos: list[Evento], antes_min: int = 15,
                        depois_min: int = 15) -> Evento | None:
    for e in eventos:
        if e.hora - timedelta(minutes=antes_min) <= agora <= e.hora + timedelta(minutes=depois_min):
            return e
    return None
