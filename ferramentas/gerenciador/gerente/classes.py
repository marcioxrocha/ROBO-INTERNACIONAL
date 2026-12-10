"""Tipos de dia (spec seção 6). Ex-ante: só barras anteriores ao dia; GAP só com a barra do dia."""
from dataclasses import dataclass
from datetime import date
from statistics import median

CLASSES_EX_POST = ("QUEDA_CONTINUA", "ALTA_CONTINUA", "LATERAL")


@dataclass(frozen=True)
class Barra:
    data: date
    abertura: float
    maxima: float
    minima: float
    fechamento: float


@dataclass(frozen=True)
class LimiaresClasses:
    choque_queda_win_pct: float = -2.0
    choque_alta_wdo_pct: float = 1.0
    choque_ret_abs_pct: float = 3.0
    choque_range_pct: float = 4.0
    calmo_razao: float = 0.8
    volatil_razao: float = 1.3
    janela_vol: int = 20
    gap_pct: float = 1.0
    continua_pct: float = 2.0


def _ret(b: Barra, anterior: Barra) -> float:
    return (b.fechamento / anterior.fechamento - 1) * 100


def _range(b: Barra, anterior: Barra) -> float:
    return (b.maxima - b.minima) / anterior.fechamento * 100


def _choque(win: list[Barra], i: int, wdo_por_dia: dict[date, tuple[Barra, Barra]], L: LimiaresClasses) -> bool:
    if i < 1:
        return False
    b, a = win[i], win[i - 1]
    r = _ret(b, a)
    par = wdo_por_dia.get(b.data)
    r_wdo = _ret(*par) if par else 0.0
    return ((r <= L.choque_queda_win_pct and r_wdo >= L.choque_alta_wdo_pct)
            or abs(r) >= L.choque_ret_abs_pct or _range(b, a) >= L.choque_range_pct)


def classes_do_dia(win: list[Barra], wdo: list[Barra], dia: date, eventos: set[date],
                   L: LimiaresClasses) -> set[str]:
    win = sorted(win, key=lambda b: b.data)
    wdo = sorted(wdo, key=lambda b: b.data)
    wdo_por_dia = {wdo[k].data: (wdo[k], wdo[k - 1]) for k in range(1, len(wdo))}
    antes = [b for b in win if b.data < dia]
    hoje = next((b for b in win if b.data == dia), None)
    c = set()
    if dia in eventos:
        c.add("EVENTO")
    n = len(antes)
    if n >= 2 and _choque(antes, n - 1, wdo_por_dia, L):
        c.add("CHOQUE_D1")
    elif n >= 3 and _choque(antes, n - 2, wdo_por_dia, L):
        c.add("CHOQUE_D2")
    if n >= L.janela_vol + 2:
        ranges = [_range(antes[k], antes[k - 1]) for k in range(n - L.janela_vol - 1, n - 1)]
        razao = _range(antes[-1], antes[-2]) / median(ranges)
        c.add("CALMO" if razao < L.calmo_razao else "VOLATIL" if razao > L.volatil_razao else "NORMAL")
    if hoje is not None and antes:
        gap = (hoje.abertura / antes[-1].fechamento - 1) * 100
        c.add("GAP_BAIXA" if gap <= -L.gap_pct else "GAP_ALTA" if gap >= L.gap_pct else "SEM_GAP")
    return c


def rotulo_ex_post(win: list[Barra], dia: date, L: LimiaresClasses = LimiaresClasses()) -> str | None:
    win = sorted(win, key=lambda b: b.data)
    idx = next((k for k, b in enumerate(win) if b.data == dia), None)
    if idx is None or idx == 0:
        return None
    r = _ret(win[idx], win[idx - 1])
    return "QUEDA_CONTINUA" if r <= -L.continua_pct else "ALTA_CONTINUA" if r >= L.continua_pct else "LATERAL"
