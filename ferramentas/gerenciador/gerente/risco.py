"""Regra B: soma das perdas máximas do dia dos robôs ligados <= risco_max_pct x capital.

Robô ligado ainda pode perder até o stop diário (ou já perdeu mais que ele);
robô desligado conta só o que já perdeu (posição aberta continua contando).
Lucro de um robô não compensa a perda de outro.
"""
from dataclasses import dataclass, replace

from .config import Config


@dataclass(frozen=True)
class ItemRisco:
    magic: int
    ligado: bool
    stop: float
    pl_dia: float


def _contribuicao(i: ItemRisco) -> float:
    perda = max(0.0, -i.pl_dia)
    return max(i.stop, perda) if i.ligado else perda


def orcamento_usado(itens: list[ItemRisco]) -> float:
    return sum(_contribuicao(i) for i in itens)


def pode_ligar(itens: list[ItemRisco], magic: int, cfg: Config) -> tuple[bool, str]:
    outros_ligados = sum(1 for i in itens if i.ligado and i.magic != magic)
    if outros_ligados >= cfg.max_robos:
        return False, "maximo de robos"
    simulado = [replace(i, ligado=True) if i.magic == magic else i for i in itens]
    if orcamento_usado(simulado) > cfg.limite_risco + 1e-9:
        return False, "risco acima de 55%"
    return True, ""


def quem_desligar(itens: list[ItemRisco], ordem_ligacao: list[int], cfg: Config) -> list[int]:
    atual = {i.magic: i for i in itens}
    fila = [m for m in reversed(ordem_ligacao) if m in atual and atual[m].ligado]
    desligados = []
    while orcamento_usado(list(atual.values())) > cfg.limite_risco + 1e-9 and fila:
        m = fila.pop(0)
        atual[m] = replace(atual[m], ligado=False)
        desligados.append(m)
    return desligados
