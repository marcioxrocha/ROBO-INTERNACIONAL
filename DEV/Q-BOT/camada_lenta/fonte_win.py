"""
Fonte de dados do WIN (mini índice Bovespa, B3) para o TradingAgents.

O WIN não existe no Yahoo Finance, e o código do contrato muda a cada 2 meses:

    WIN + letra do mês de vencimento + ano (2 dígitos)
    G=fev  J=abr  M=jun  Q=ago  V=out  Z=dez      ex.: WINV26 = outubro/2026

    Vencimento: quarta-feira mais próxima do dia 15 do mês de vencimento
    (se for feriado, passa para o próximo dia útil).

Este módulo:
  * calcula o contrato vigente em qualquer data (com rolagem alguns dias antes);
  * monta barras diárias a partir do histórico M1 exportado do MT5
    (jev-trader/dados/historico_WIN.csv, série contínua) e entrega ao
    TradingAgents no lugar do yfinance (preços e indicadores);
  * nunca entrega a barra do próprio dia analisado (o viés é gerado antes da
    abertura, então só pregões anteriores entram: sem look-ahead);
  * se o histórico do MT5 não cobrir a data, usa o Ibovespa à vista (^BVSP) do
    Yahoo como aproximação e avisa isso no texto;
  * notícias: busca por Ibovespa/BOVA11, já que não há notícias para "WINV26".
"""
from __future__ import annotations

import datetime as dt
import logging
from pathlib import Path

import pandas as pd

AQUI = Path(__file__).resolve().parent
LETRAS = {2: "G", 4: "J", 6: "M", 8: "Q", 10: "V", 12: "Z"}
# feriados nacionais de data fixa (os móveis, como Carnaval e Corpus Christi,
# nunca caem numa quarta perto do dia 15 de mês par... exceto raramente; ajuste
# em FERIADOS_EXTRAS se precisar)
FERIADOS_FIXOS = {(1, 1), (4, 21), (5, 1), (9, 7), (10, 12), (11, 2), (11, 15), (11, 20), (12, 25)}
FERIADOS_EXTRAS: set[dt.date] = set()
PROXY_YAHOO = "^BVSP"
log = logging.getLogger(__name__)

_cfg: dict = {}
_data_analise: str | None = None  # data do viés: nada desse dia em diante é entregue
_diario: pd.DataFrame | None = None


# ----------------------------------------------------------------- contratos
def _util(d: dt.date) -> bool:
    return d.weekday() < 5 and (d.month, d.day) not in FERIADOS_FIXOS and d not in FERIADOS_EXTRAS


def vencimento(ano: int, mes: int) -> dt.date:
    """Quarta-feira mais próxima do dia 15; se feriado, próximo dia útil."""
    d15 = dt.date(ano, mes, 15)
    delta = 2 - d15.weekday()  # 2 = quarta
    if delta > 3:
        delta -= 7
    elif delta < -3:
        delta += 7
    v = d15 + dt.timedelta(days=delta)
    while not _util(v):
        v += dt.timedelta(days=1)
    return v


def contrato_win(data: dt.date | str, dias_rolagem: int | None = None) -> tuple[str, dt.date]:
    """Contrato WIN vigente na data -> (código, vencimento).

    Troca para o próximo contrato `dias_rolagem` dias corridos antes do
    vencimento (a liquidez migra antes; 0 = só no dia do vencimento).
    """
    if isinstance(data, str):
        data = dt.date.fromisoformat(data)
    if dias_rolagem is None:
        dias_rolagem = int(_cfg.get("dias_rolagem", 2))
    ano, mes = data.year, data.month
    for _ in range(8):
        if mes in LETRAS:
            v = vencimento(ano, mes)
            if data < v - dt.timedelta(days=dias_rolagem):
                return f"WIN{LETRAS[mes]}{ano % 100:02d}", v
        mes += 1
        if mes > 12:
            mes, ano = 1, ano + 1
    raise RuntimeError(f"não achei contrato para {data}")


def contexto_instrumento(codigo: str, venc: dt.date, data: str) -> str:
    """Texto que o TradingAgents injeta em todos os agentes (em inglês, como os prompts)."""
    return (
        f"The instrument to analyze is `{codigo}`: the B3 (Brazil) Mini Ibovespa futures contract "
        f"(\"mini índice\", root WIN) expiring on {venc.isoformat()}. WIN contracts roll every two months "
        "(letters G=Feb, J=Apr, M=Jun, Q=Aug, V=Oct, Z=Dec; expiry on the Wednesday closest to the 15th). "
        "Prices are in Ibovespa index points; 1 point = R$0.20 per contract; minimum tick = 5 points. "
        "The price history comes from MetaTrader 5 (continuous WIN series, rolled at each expiry) and "
        f"contains only sessions BEFORE {data} (the analysis is made before the market opens). "
        "It is a futures contract on an index: there are no company fundamentals, earnings or insider data. "
        "Main drivers: Ibovespa heavyweights (Vale, Petrobras, Itaú, Bradesco, B3), foreign investor flows, "
        "Brazilian interest rates (Selic/Copom, DI futures), fiscal news, USD/BRL, US equity futures and "
        "commodities (iron ore, oil). The goal is a directional bias for day trading WIN on this session. "
        f"Use this exact ticker `{codigo}` in every tool call, report and recommendation."
    )


# ----------------------------------------------------------------- preços
def configurar(cfg: dict) -> None:
    global _cfg
    _cfg = cfg


def _arquivo_m1() -> Path:
    p = _cfg.get("historico_win") or "../jev-trader/dados/historico_WIN.csv"
    return (AQUI / p).resolve()


def carregar_diario() -> pd.DataFrame:
    """Barras diárias do WIN (Date, Open, High, Low, Close, Volume), com cache em CSV."""
    global _diario
    if _diario is not None:
        return _diario
    fonte = _arquivo_m1()
    cache = fonte.with_name("WIN_diario.csv")
    if cache.exists() and (not fonte.exists() or cache.stat().st_mtime >= fonte.stat().st_mtime):
        df = pd.read_csv(cache, parse_dates=["Date"])
    elif fonte.exists():
        df = _m1_para_diario(fonte)
        # gravação atômica: vários processos paralelos podem montar ao mesmo tempo
        import os
        tmp = cache.with_name(f"WIN_diario.{os.getpid()}.tmp")
        df.to_csv(tmp, index=False)
        os.replace(tmp, cache)
    else:
        df = pd.DataFrame(columns=["Date", "Open", "High", "Low", "Close", "Volume"])
    _diario = df
    return df


def _m1_para_diario(fonte: Path) -> pd.DataFrame:
    """Lê o export de barras do MT5 (<DATE> <TIME> <OPEN> ...; UTF-8 ou UTF-16, tab)."""
    bruto = fonte.read_bytes()[:4]
    enc = "utf-16" if bruto[:2] in (b"\xff\xfe", b"\xfe\xff") or b"\x00" in bruto else "utf-8"
    df = pd.read_csv(fonte, sep="\t", encoding=enc)
    df.columns = [c.strip("<>").upper() for c in df.columns]
    vol = "VOL" if "VOL" in df.columns and df["VOL"].sum() > 0 else "TICKVOL"
    df["DIA"] = pd.to_datetime(df["DATE"].astype(str).str.replace(".", "-", regex=False))
    g = df.groupby("DIA", sort=True)
    out = pd.DataFrame({
        "Open": g["OPEN"].first(), "High": g["HIGH"].max(), "Low": g["LOW"].min(),
        "Close": g["CLOSE"].last(), "Volume": g[vol].sum(),
    }).reset_index().rename(columns={"DIA": "Date"})
    return out


def _limite(data: str) -> str:
    """Nunca passa da data da análise (o agente pode pedir datas futuras)."""
    return min(data, _data_analise) if _data_analise else data


def _janela(curr_date: str) -> pd.DataFrame | None:
    """Barras ANTES de curr_date. None se o histórico do MT5 não cobre essa data."""
    df = carregar_diario()
    if df.empty:
        return None
    d = pd.Timestamp(_limite(curr_date)).normalize()
    antes = df[df["Date"] < d]
    if antes.empty or (d - antes["Date"].iloc[-1]).days > 6:
        return None
    return antes.copy()


def eh_win(symbol: str) -> bool:
    return str(symbol).upper().startswith("WIN")


def get_stock_data(symbol: str, start_date: str, end_date: str) -> str:
    fim = (pd.Timestamp(end_date) + pd.Timedelta(days=1)).strftime("%Y-%m-%d")
    df = _janela(fim) if eh_win(symbol) else None
    if df is None:
        from tradingagents.dataflows.vendors.yahoo.market import get_YFin_data_online
        alvo = PROXY_YAHOO if eh_win(symbol) else symbol
        txt = get_YFin_data_online(alvo, start_date, end_date)
        if eh_win(symbol):
            txt = (f"# NOTE: MetaTrader 5 WIN history does not cover this date; showing Ibovespa spot "
                   f"({PROXY_YAHOO}) as a proxy. WIN trades at a premium (basis) over spot.\n") + txt
        return txt
    df = df[df["Date"] >= pd.Timestamp(start_date)]
    df = df[df["Date"] <= pd.Timestamp(end_date)]
    csv = df.assign(Date=df["Date"].dt.strftime("%Y-%m-%d")).to_csv(index=False)
    return (f"# Daily OHLCV for {symbol} (B3 mini Ibovespa futures, points; source MetaTrader 5) "
            f"from {start_date} to {end_date} — sessions before the analysis date only\n"
            f"# Total records: {len(df)}\n\n{csv}")


def get_indicators(symbol: str, indicator: str, curr_date: str, look_back_days: int) -> str:
    from stockstats import wrap

    df = _janela(curr_date) if eh_win(symbol) else None
    if df is None:
        from tradingagents.dataflows.vendors.yahoo.market import get_stock_stats_indicators_window
        return get_stock_stats_indicators_window(PROXY_YAHOO if eh_win(symbol) else symbol,
                                                 indicator, curr_date, look_back_days)
    s = wrap(df.rename(columns=str.lower).set_index("date"))
    try:
        serie = s[indicator]
    except Exception as e:
        raise ValueError(f"Indicator {indicator} is not supported: {e}")
    curr_date = _limite(curr_date)
    ini = pd.Timestamp(curr_date) - pd.Timedelta(days=int(look_back_days))
    serie = serie[serie.index >= ini]
    linhas = "\n".join(f"{i.strftime('%Y-%m-%d')}: {'N/A' if pd.isna(v) else round(float(v), 2)}"
                       for i, v in serie.iloc[::-1].items())
    return (f"## {indicator} values for {symbol} from {ini.strftime('%Y-%m-%d')} to {curr_date} "
            f"(daily, sessions before {curr_date}):\n\n{linhas}\n")


def get_closes(symbol: str, start_date: str, end_date: str) -> pd.Series:
    """Fechamentos para o 'settlement' (memória de acertos) do TradingAgents."""
    from tradingagents.dataflows.vendors.yahoo.market import get_closes as closes_yahoo

    if not eh_win(symbol):
        return closes_yahoo(symbol, start_date, end_date)
    df = carregar_diario()
    m = (df["Date"] >= pd.Timestamp(start_date)) & (df["Date"] < pd.Timestamp(end_date))
    return df.loc[m].set_index("Date")["Close"]


def get_news(ticker: str, start_date: str, end_date: str) -> str:
    """Notícias do Ibovespa/BOVA11 (não existem notícias para o código do contrato)."""
    from tradingagents.dataflows.vendors.yahoo.news import get_news_yfinance

    if not eh_win(ticker):
        return get_news_yfinance(ticker, start_date, end_date)
    partes = []
    for alvo in (PROXY_YAHOO, "BOVA11.SA"):
        try:
            partes.append(get_news_yfinance(alvo, start_date, end_date))
        except Exception as e:  # sem notícia para um deles não é erro
            log.info("sem notícias para %s: %s", alvo, e)
    if not partes:
        return f"No Ibovespa news found between {start_date} and {end_date}."
    return (f"# News for {ticker} (mini Ibovespa futures) — searched as Ibovespa ({PROXY_YAHOO}) and BOVA11\n\n"
            + "\n\n".join(partes))


def instalar(cfg: dict, data_analise: str | None = None) -> None:
    """Registra esta fonte no roteador do TradingAgents (chamar depois do import)."""
    global _data_analise
    from tradingagents.dataflows import router
    from tradingagents.graph import settlement

    configurar(cfg)
    _data_analise = data_analise
    router.VENDOR_METHODS["get_stock_data"]["mt5_win"] = get_stock_data
    router.VENDOR_METHODS["get_indicators"]["mt5_win"] = get_indicators
    router.VENDOR_METHODS["get_news"]["win_noticias"] = get_news
    settlement.get_closes = get_closes
    # o "snapshot verificado" do analista de mercado (e os indicadores do Yahoo)
    # chamam load_ohlcv direto, sem passar pelo roteador: troca nesses módulos também
    from tradingagents.dataflows.vendors.yahoo import market, ohlcv, snapshot
    original = ohlcv.load_ohlcv
    if not getattr(original, "_win", False):
        def load_ohlcv_win(symbol, curr_date, *a, **k):
            if eh_win(symbol):
                df = _janela((pd.Timestamp(curr_date) + pd.Timedelta(days=1)).strftime("%Y-%m-%d"))
                if df is not None:
                    return df.reset_index(drop=True)
                return original(PROXY_YAHOO, curr_date, *a, **k)
            return original(symbol, curr_date, *a, **k)
        load_ohlcv_win._win = True
        for mod in (ohlcv, market, snapshot):
            mod.load_ohlcv = load_ohlcv_win


if __name__ == "__main__":  # teste rápido: python fonte_win.py 2026-07-06
    import sys

    data = sys.argv[1] if len(sys.argv) > 1 else dt.date.today().isoformat()
    cod, v = contrato_win(data)
    print(f"{data}: contrato vigente {cod} (vence {v})")
    df = carregar_diario()
    if len(df):
        print(f"histórico diário do MT5: {len(df)} pregões, {df['Date'].iloc[0].date()} a {df['Date'].iloc[-1].date()}")
        j = _janela(data)
        print("últimos pregões antes da data:" if j is not None else "histórico não cobre a data (usará ^BVSP)")
        if j is not None:
            print(j.tail(3).to_string(index=False))
