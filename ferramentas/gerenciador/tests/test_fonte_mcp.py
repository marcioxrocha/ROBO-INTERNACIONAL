import pytest

from gerente.fonte_mcp import ClienteMcp, conta_de_respostas

INFO = {"account": {"server": "XPMT5-DEMO", "login": "516479991", "type": "demo", "margin_mode": "hedging",
                    "balance": 890276.00, "margin": 12.5, "equity": 890300.00, "currency": "BRL"}}
ABERTAS = {"positions": [{"position_id": "2562421926", "action": "sell", "symbol": "WINV26",
                          "magic_number": 4022, "volume": 1, "profit": 56.0}],
           "orders": []}
HISTORICO = {"orders": [], "deals": [
    {"deal_id": "1", "position_id": "9", "symbol": "WINZ26", "action": "buy", "entry": "in",
     "volume": 1, "profit": 0.0, "magic_number": 16033},
    {"deal_id": "2", "position_id": "9", "symbol": "WINZ26", "action": "sell", "entry": "out",
     "volume": 1, "profit": -40.0, "magic_number": 16033},
]}


def test_recusa_ferramenta_de_ordem(monkeypatch):
    c = ClienteMcp("http://127.0.0.1:1/mcp", "x")
    monkeypatch.setattr(c, "_post", lambda *a, **k: pytest.fail("nao deveria fazer requisicao"))
    with pytest.raises(ValueError, match="leitura"):
        c.chamar("trade_send_market_order", {"symbol": "WINZ26", "type": "buy", "volume": 1})


def test_conta_de_respostas_soma_deals_e_posicoes():
    c = conta_de_respostas(INFO, ABERTAS, HISTORICO, ts=1000.0)
    assert c.login == 516479991
    assert c.saldo == pytest.approx(890276.0) and c.patrimonio == pytest.approx(890300.0)
    assert c.margem == pytest.approx(12.5)
    assert c.pl_dia_por_magic == {16033: pytest.approx(-40.0), 4022: pytest.approx(56.0)}
    assert c.magics_com_posicao == {4022}
    assert c.ts == 1000.0


def test_conta_de_respostas_sem_posicoes_nem_deals():
    c = conta_de_respostas(INFO, {"positions": [], "orders": []}, {"orders": [], "deals": []}, ts=1.0)
    assert c.pl_dia_por_magic == {} and c.magics_com_posicao == set()


def test_deal_sem_magic_vira_zero():
    hist = {"orders": [], "deals": [{"deal_id": "7", "action": "balance", "profit": 1000.0}]}
    c = conta_de_respostas(INFO, {"positions": [], "orders": []}, hist, ts=1.0)
    assert c.pl_dia_por_magic == {0: pytest.approx(1000.0)}


def test_mercado_via_mcp_pede_d1_e_eventos_de_hoje():
    from datetime import date, datetime
    from types import SimpleNamespace

    from gerente.fonte_mcp import mercado_via_mcp

    chamadas = []

    class Falso:
        def chamar(self, nome, args):
            chamadas.append((nome, args))
            if nome == "get_chart_history":
                preco = 100000 if args["symbol"] == "WIN$" else 5000
                return {"history": [{"time": "2026-10-28T00:00:00", "open": preco, "high": preco, "low": preco,
                                     "close": preco}]}
            return {"values": [{"time": "2026-10-29T15:00:00"}]} if args["event_id"] == "840050014" else {"values": []}

    cfg = SimpleNamespace(simbolo_win="WIN$", simbolo_wdo="WDO$", eventos=(840050014, 76020002))
    win, wdo, eventos = mercado_via_mcp(Falso(), cfg, datetime(2026, 10, 29, 8, 40))
    assert win[0].fechamento == 100000 and wdo[0].fechamento == 5000
    assert eventos == {date(2026, 10, 29)}
    hist = [a for n, a in chamadas if n == "get_chart_history"]
    assert hist[0]["period"] == "D1" and hist[0]["datetime_from"] == "2026-09-14T00:00:00"
    ev = [a for n, a in chamadas if n == "economic_calendar_list_values"]
    assert ev[0]["datetime_from"] == "2026-10-29T00:00:00" and ev[0]["datetime_to"] == "2026-10-30T00:00:00"


def test_movimento_via_mcp_variacao_em_15_minutos():
    from datetime import datetime
    from types import SimpleNamespace

    from gerente.fonte_mcp import movimento_via_mcp

    class Falso:
        def chamar(self, nome, args):
            base = 100000 if args["symbol"] == "WIN$" else 5000
            fim = 98500 if args["symbol"] == "WIN$" else 5040
            return {"history": [{"time": "2026-10-29T10:40:00", "open": base, "high": base, "low": base, "close": base},
                                {"time": "2026-10-29T10:45:00", "open": base, "high": base, "low": base, "close": base},
                                {"time": "2026-10-29T10:55:00", "open": fim, "high": fim, "low": fim, "close": fim}]}

    cfg = SimpleNamespace(simbolo_win="WIN$", simbolo_wdo="WDO$", choque_janela_min=15)
    m = movimento_via_mcp(Falso(), cfg, datetime(2026, 10, 29, 11, 0))
    assert m["WIN"] == pytest.approx(-1.5) and m["WDO"] == pytest.approx(0.8)


def test_ferramentas_do_testador_so_com_permissao(monkeypatch):
    c = ClienteMcp("http://127.0.0.1:1/mcp", "x")
    monkeypatch.setattr(c, "_post", lambda *a, **k: pytest.fail("nao deveria fazer requisicao"))
    with pytest.raises(ValueError):
        c.chamar("tester_run_backtest", {})
    t = ClienteMcp("http://127.0.0.1:1/mcp", "x", permitir_tester=True)
    with pytest.raises(ValueError):
        t.chamar("trade_send_market_order", {})      # ordem continua proibida
    assert "tester_run_backtest" in t.permitidas
