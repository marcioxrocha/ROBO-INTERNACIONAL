"""Configuração do gerenciador e cadastro dos robôs (config.toml)."""
import os
import tomllib
from dataclasses import dataclass
from pathlib import Path

PAPEIS = ("LAB", "PROD")
VARIAVEL_CHAVE = "GERENTE_CHAVE_EXTERNA"  # nome fixo da variável de ambiente com a chave da API de análise


@dataclass(frozen=True)
class Robo:
    nome: str
    magic: int
    stop_diario: float        # perda máxima do dia usada na regra dos 55%
    stop_gerente: float = 0.0  # InpStopDiarioGerente que o robô deve reportar (0 = stop do gerenciador desligado)
    tag: str = ""              # prefixo dos relatórios de backtest (ex.: CCIv24)
    pasta: str = ""            # pasta do robô em GERENCIAVEIS (ex.: "CCI - v24")
    bloqueio_evento: bool = True  # sem entradas de 15 min antes a 15 min depois de evento forte


@dataclass(frozen=True)
class Config:
    papel: str
    login: int
    capital: float
    risco_max_pct: float
    max_robos: int
    porta: int
    pasta_common: Path
    pasta_dados: Path
    heartbeat_intervalo_s: int
    status_max_idade_s: int
    robos: tuple[Robo, ...]
    mcp_url: str = "http://127.0.0.1:22346/mcp"
    mcp_token_env: str = "MT5_MCP_TOKEN"
    raiz_robos: Path = Path(".")
    relatorios_win: Path = Path(".")
    relatorios_winr: Path = Path(".")
    simbolo_win: str = "WIN$"
    simbolo_wdo: str = "WDO$"
    eventos: tuple[int, ...] = ()
    pacote_desde: str = "2021-10-28"
    demo_desde: str = "2026-06-18"
    congelar_auto_apos: str = "09:05"  # depois disso o Auto só desliga; não liga quem estava fora
    analise_modelo: str = "deepseek-flash"
    analise_url: str = "https://api.deepseek.com/chat/completions"
    analise_max_tokens: int = 60000
    analise_teto_diario: int = 10
    analise_fim: str = "17:00"
    janela_evento_min: int = 15
    choque_win_pct: float = 1.0       # movimento do WIN em choque_janela_min que dispara consulta extra
    choque_wdo_pct: float = 0.7
    choque_janela_min: int = 15
    choque_intervalo_min: int = 30    # mínimo entre duas consultas por movimento brusco
    cotacoes: tuple[str, ...] = ("ES=F", "EWZ", "USDBRL=X", "^VIX", "DX-Y.NYB", "^TNX")
    feeds_rss: tuple[tuple[str, str], ...] = ()

    @property
    def pasta_troca(self) -> Path:
        return self.pasta_common / "GERENCIADOR" / str(self.login)

    @property
    def limite_risco(self) -> float:
        return self.capital * self.risco_max_pct


def carregar_config(caminho: Path) -> Config:
    caminho = Path(caminho)
    with open(caminho, "rb") as f:
        d = tomllib.load(f)

    papel = d["papel"]
    if papel not in PAPEIS:
        raise ValueError(f"papel deve ser LAB ou PROD, veio {papel!r}")

    robos = tuple(Robo(r["nome"], int(r["magic"]), float(r["stop_diario"]), float(r.get("stop_gerente", 0.0)),
                       r.get("tag", ""), r.get("pasta", ""), bool(r.get("bloqueio_evento", True)))
                  for r in d.get("robo", []))
    vistos = set()
    for r in robos:
        if r.magic in vistos:
            raise ValueError(f"magic duplicado no cadastro: {r.magic}")
        if r.stop_diario < 0:
            raise ValueError(f"stop_diario negativo: {r.nome}")
        vistos.add(r.magic)

    if int(d["max_robos"]) < 1:
        raise ValueError("max_robos deve ser >= 1")
    if not 0 < float(d["risco_max_pct"]) <= 1:
        raise ValueError("risco_max_pct deve estar em (0, 1]")

    pasta_common = d.get("pasta_common", "")
    if pasta_common:
        pasta_common = Path(pasta_common)
    else:
        pasta_common = Path(os.environ["APPDATA"]) / "MetaQuotes/Terminal/Common/Files"

    pasta_dados = Path(d.get("pasta_dados", "dados"))
    if not pasta_dados.is_absolute():
        pasta_dados = caminho.parent / pasta_dados

    if d.get("raiz_robos"):
        raiz = (caminho.parent / d["raiz_robos"]).resolve()
    else:  # descobre a pasta ROBOS subindo a partir do config até achar GERENCIAVEIS
        raiz = next((p for p in [caminho.parent.resolve(), *caminho.parent.resolve().parents]
                     if (p / "GERENCIAVEIS").is_dir()), caminho.parent.resolve())
    relatorios = raiz.parent.parent / "Profiles" / "Tester" / "robos_wf" / "reports"
    return Config(
        papel=papel,
        login=int(d["login"]),
        capital=float(d["capital"]),
        risco_max_pct=float(d["risco_max_pct"]),
        max_robos=int(d["max_robos"]),
        porta=int(d["porta"]),
        pasta_common=pasta_common,
        pasta_dados=pasta_dados,
        heartbeat_intervalo_s=int(d["heartbeat_intervalo_s"]),
        status_max_idade_s=int(d["status_max_idade_s"]),
        robos=robos,
        mcp_url=d.get("mcp_url", "http://127.0.0.1:22346/mcp"),
        mcp_token_env=d.get("mcp_token_env", "MT5_MCP_TOKEN"),
        raiz_robos=raiz,
        relatorios_win=Path(d.get("relatorios_win", "")) if d.get("relatorios_win") else relatorios / "pacote_5a",
        relatorios_winr=Path(d.get("relatorios_winr", "")) if d.get("relatorios_winr") else relatorios / "gerenciaveis_rt",
        simbolo_win=d.get("simbolo_win", "WIN$"),
        simbolo_wdo=d.get("simbolo_wdo", "WDO$"),
        eventos=tuple(int(e) for e in d.get("eventos", [])),
        pacote_desde=d.get("pacote_desde", "2021-10-28"),
        demo_desde=d.get("demo_desde", "2026-06-18"),
        congelar_auto_apos=d.get("congelar_auto_apos", "09:05"),
        analise_modelo=d.get("analise_modelo", "deepseek-flash"),
        analise_url=d.get("analise_url", "https://api.deepseek.com/chat/completions"),
        analise_max_tokens=int(d.get("analise_max_tokens", 60000)),
        analise_teto_diario=int(d.get("analise_teto_diario", 10)),
        analise_fim=d.get("analise_fim", "17:00"),
        janela_evento_min=int(d.get("janela_evento_min", 15)),
        choque_win_pct=float(d.get("choque_win_pct", 1.0)),
        choque_wdo_pct=float(d.get("choque_wdo_pct", 0.7)),
        choque_janela_min=int(d.get("choque_janela_min", 15)),
        choque_intervalo_min=int(d.get("choque_intervalo_min", 30)),
        cotacoes=tuple(d.get("cotacoes", ("ES=F", "EWZ", "USDBRL=X", "^VIX", "DX-Y.NYB", "^TNX"))),
        feeds_rss=tuple((f[0], f[1]) for f in d.get("feeds_rss", [])),
    )


# ---- configuração pela tela ----------------------------------------------------------
# Mudança nestes campos só vale depois de reiniciar o programa (porta, conta, pastas).
CAMPOS_REINICIO = {"papel", "login", "porta", "pasta_common", "pasta_dados", "mcp_url", "mcp_token_env"}


def config_para_dict(cfg: Config) -> dict:
    """Config -> dicionário com as mesmas chaves do config.toml (robôs em "robo")."""
    from dataclasses import asdict, fields

    d = {}
    for f in fields(Config):
        v = getattr(cfg, f.name)
        if f.name == "robos":
            d["robo"] = [asdict(r) for r in v]
        elif isinstance(v, Path):
            d[f.name] = str(v)
        elif f.name == "feeds_rss":
            d[f.name] = [list(x) for x in v]
        elif isinstance(v, tuple):
            d[f.name] = list(v)
        else:
            d[f.name] = v
    return d


def _valor_toml(v) -> str:
    import json

    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, (int, float)):
        return repr(v)
    if isinstance(v, str):
        return json.dumps(v, ensure_ascii=False)  # string básica do TOML usa os mesmos escapes
    if isinstance(v, (list, tuple)):
        return "[" + ", ".join(_valor_toml(x) for x in v) + "]"
    raise ValueError(f"valor nao suportado no config: {v!r}")


def dict_para_toml(d: dict) -> str:
    linhas = ["# Gerenciador de robos - gravado pela tela de configuracoes"]
    for k, v in d.items():
        if k != "robo":
            linhas.append(f"{k} = {_valor_toml(v)}")
    for r in d.get("robo", []):
        linhas += ["", "[[robo]]"] + [f"{k} = {_valor_toml(v)}" for k, v in r.items()]
    return "\n".join(linhas) + "\n"


def salvar_config(d: dict, caminho: Path) -> Config:
    """Valida carregando uma cópia ao lado; só então substitui o config.toml (nunca deixa o arquivo quebrado)."""
    caminho = Path(caminho)
    tmp = caminho.with_name(".config_novo.toml")
    try:
        tmp.write_text(dict_para_toml(d), encoding="utf-8")
        cfg = carregar_config(tmp)
    except (KeyError, TypeError, ValueError, tomllib.TOMLDecodeError) as e:
        tmp.unlink(missing_ok=True)
        raise ValueError(f"configuracao invalida: {e}") from e
    os.replace(tmp, caminho)
    return carregar_config(caminho)
