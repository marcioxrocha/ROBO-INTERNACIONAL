"""python -m gerente --config config.toml"""
import argparse
import logging
import os
import sys
import threading
import time
import webbrowser
from datetime import datetime
from pathlib import Path

from .config import VARIAVEL_CHAVE, carregar_config
from .ia import consultar, modelos_disponiveis, post_json
from .internet import buscar_cotacoes, buscar_noticias
from .fonte_mcp import ClienteMcp, conta_via_mcp, eventos_hoje_via_mcp, mercado_via_mcp, movimento_via_mcp
from .gerar_pacote import gerar
from .medicao import pl_winr_por_magic
from .nucleo import Gerente
from .servidor import criar_servidor

INTERVALO_CICLO_S = 2


def _laco(gerente: Gerente) -> None:
    while True:
        try:
            gerente.ciclo()
        except Exception:
            logging.exception("erro no ciclo")
        time.sleep(INTERVALO_CICLO_S)


def achar_config(arg: Path | None, pasta_programa: Path) -> Path:
    """--config explícito; senão config.toml na pasta do programa (ao lado do .exe)."""
    if arg is not None:
        if not Path(arg).exists():
            raise SystemExit(f"arquivo de configuracao {arg} nao existe")
        return Path(arg)
    padrao = Path(pasta_programa) / "config.toml"
    if not padrao.exists():  # primeira execução: cria um config padrão, ajustável pela tela
        padrao.write_text((Path(__file__).parent / "config_padrao.toml").read_text(encoding="utf-8"), encoding="utf-8")
    return padrao


def main() -> None:
    p = argparse.ArgumentParser(prog="gerente")
    p.add_argument("--config", type=Path, default=None)
    p.add_argument("--sem-navegador", action="store_true")
    args = p.parse_args()

    pasta_programa = Path(sys.executable).parent if getattr(sys, "frozen", False) else Path.cwd()
    caminho_config = achar_config(args.config, pasta_programa)
    cfg = carregar_config(caminho_config)
    cfg.pasta_dados.mkdir(parents=True, exist_ok=True)
    logging.basicConfig(filename=cfg.pasta_dados / "gerente.log", level=logging.INFO,
                        format="%(asctime)s %(levelname)s %(message)s")
    logging.info("iniciando papel=%s login=%s pasta=%s", cfg.papel, cfg.login, cfg.pasta_troca)

    fonte_conta = fonte_mercado = gerador = None
    token = os.environ.get(cfg.mcp_token_env, "")
    if cfg.mcp_url and token:
        cliente = ClienteMcp(cfg.mcp_url, token)
        fonte_conta = lambda: conta_via_mcp(cliente, datetime.now(), time.time())  # noqa: E731
        fonte_mercado = lambda: mercado_via_mcp(cliente, cfg, datetime.now())  # noqa: E731
        if cfg.papel == "LAB":
            cliente_longo = ClienteMcp(cfg.mcp_url, token, timeout_s=300, permitir_tester=True)
            gerador = lambda: gerar(cfg, cliente_longo)  # noqa: E731
        logging.info("conta e mercado pelo MCP em %s", cfg.mcp_url)
    else:
        logging.warning("MCP desligado (mcp_url vazio ou variavel %s sem token): conta e mercado so pelo exportador",
                        cfg.mcp_token_env)

    analista = buscar_internet = eventos_hoje = None
    chave = os.environ.get(VARIAVEL_CHAVE, "")
    if chave:
        analista = lambda contexto, magics, modelo: consultar(  # noqa: E731
            post_json, cfg.analise_url, chave, modelo, contexto, magics)
        logging.info("analise externa ativa (%s)", cfg.analise_url)
    else:
        logging.warning("analise externa desligada: variavel %s sem chave; decisao so pela regra", VARIAVEL_CHAVE)
    buscar_internet = lambda: (buscar_cotacoes(list(cfg.cotacoes)),  # noqa: E731
                               buscar_noticias([list(f) for f in cfg.feeds_rss]))
    if fonte_mercado is not None:
        eventos_hoje = lambda: eventos_hoje_via_mcp(cliente, cfg, datetime.now())  # noqa: E731

    pl_vetos = (lambda: pl_winr_por_magic(cfg)) if cfg.papel == "LAB" else None  # noqa: E731
    fonte_movimento = (lambda: movimento_via_mcp(cliente, cfg, datetime.now())) if fonte_mercado else None  # noqa: E731
    gerente = Gerente(cfg, fonte_conta=fonte_conta, fonte_mercado=fonte_mercado, analista=analista,
                      buscar_internet=buscar_internet, eventos_hoje=eventos_hoje, pl_vetos=pl_vetos,
                      fonte_movimento=fonte_movimento)
    threading.Thread(target=_laco, args=(gerente,), daemon=True).start()
    listar_modelos = (lambda: modelos_disponiveis(gerente.cfg.analise_url, chave)) if chave else None  # noqa: E731
    servidor = criar_servidor(gerente, cfg.porta, gerador=gerador, caminho_config=caminho_config,
                              listar_modelos=listar_modelos)
    url = f"http://127.0.0.1:{cfg.porta}/"
    logging.info("painel em %s", url)
    if not args.sem_navegador:
        webbrowser.open(url)
    servidor.serve_forever()


if __name__ == "__main__":
    main()
