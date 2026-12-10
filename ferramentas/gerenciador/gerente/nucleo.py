"""Núcleo do gerenciador: modo por robô, decisão pelo tipo de dia, regra B e arquivos de controle.

O ciclo roda a cada poucos segundos. O modo de cada robô (auto / ligado / desligado) é persistido
em pasta_dados/estado_gerente.json. No modo auto, quem decide é o score do pacote de estatística
para as classes do dia; tudo sempre limitado pelo máximo de robôs e pela regra dos 55%.
Toda fonte que falha cai para a última informação disponível (cache).
"""
import json
import logging
from dataclasses import asdict
import threading
import time
import hashlib
from datetime import date, datetime, timedelta
from pathlib import Path
from typing import Callable

from .agenda import Evento, consulta_devida, em_janela_de_evento
from .cache import Cache
from .config import Config
from .controle import definir_stop, escrever_atomico, escrever_ctl, escrever_heartbeat, stop_ativo
from .estado import Conta, ler_conta, ler_status, validar
from .classes import Barra, LimiaresClasses, classes_do_dia
from .decisao import decidir, score
from .diario import Diario, exportar_zip, importar_zip
from .medicao import carregar_diarios, medir, resumo, vetos_do_diario
from .ia import montar_contexto, montar_fixos
from .pacote import carregar as carregar_pacote
from .risco import ItemRisco, orcamento_usado, pode_ligar

MODOS = ("auto", "ligado", "desligado")
INTERVALO_MERCADO_S = 60
HORA_FECHAMENTO = datetime.strptime("18:35", "%H:%M").time()  # depois do fim do pregão do WIN
NOMES_EVENTOS = {840050014: "Fed", 840030016: "Payroll", 840030035: "CPI EUA", 76020002: "Selic"}


class Gerente:
    def __init__(self, cfg: Config, relogio: Callable[[], datetime] = datetime.now,
                 relogio_utc: Callable[[], float] = time.time,
                 fonte_conta: Callable[[], Conta | None] | None = None,
                 fonte_mercado: Callable[[], tuple[list[Barra], list[Barra], set[date]] | None] | None = None,
                 analista: Callable[[str, set[int], str], dict] | None = None,
                 buscar_internet: Callable[[], tuple[dict, list[dict]]] | None = None,
                 eventos_hoje: Callable[[], list[Evento]] | None = None,
                 executar: Callable[[Callable[[], None]], None] | None = None,
                 pl_vetos: Callable[[], dict[int, dict[date, float]]] | None = None,
                 fonte_movimento: Callable[[], dict[str, float]] | None = None):
        self.cfg = cfg
        self._fonte_movimento = fonte_movimento
        self._movimento_ts: float | None = None
        self._ultimo_choque: datetime | None = None
        self._pl_vetos = pl_vetos
        self._diario = Diario(cfg.pasta_dados)
        self._analista = analista
        self._buscar_internet = buscar_internet
        self._fonte_eventos = eventos_hoje
        self._executar = executar or (lambda f: threading.Thread(target=f, daemon=True).start())
        self._eventos: list[Evento] = []
        self._consultando = False
        self._erro_analise = ""
        self._fim_ultima_consulta: datetime | None = None
        self._proxima_tentativa: datetime | None = None   # depois de falha, agenda só tenta de novo daqui a 5 min
        self._candidatos_regra: set[int] = set()
        self._fonte_mercado = fonte_mercado
        self._classes_hoje: set[str] = set()
        self._mercado_ts: float | None = None
        self._mercado_dia = None
        self._pacote = None
        self._pacote_mtime = None
        self._scores: dict[int, tuple[float | None, str]] = {}
        self._auto_dia = None              # dia da decisão do Auto
        self._auto_ligados: set[int] = set()
        self._refazer = False              # botão Atualizar: refaz a decisão mesmo congelada
        self._arq_consultas = Path(cfg.pasta_dados) / "consultas_analise.json"
        self._arq_modelo = Path(cfg.pasta_dados) / "config_analise.json"
        self._modelo = self._ler_modelo()
        self._relogio = relogio
        self._relogio_utc = relogio_utc
        self._fonte_conta = fonte_conta
        self._cache = Cache(cfg.pasta_dados)
        self._fonte_usada = None
        self._lock = threading.RLock()
        self._robos = {r.magic: r for r in cfg.robos}
        self._arquivo_estado = Path(cfg.pasta_dados) / "estado_gerente.json"
        self._modo = {m: "auto" for m in self._robos}
        self._ordem: list[int] = []
        self._seq = 0
        self._carregar()
        self._efetivo = {m: False for m in self._robos}
        self._motivo = {m: "desligado" for m in self._robos}
        self._escrito: dict[int, tuple[bool, str]] = {}
        self._data_ctl = None
        self._ultimo_hb = None
        self._status = {}
        self._conta = None
        self._alarmes: list[str] = []
        self._ultimo_ciclo = None
        self._hoje_iso = relogio().date().isoformat()
        self._instancias: dict[int, dict[str, float]] = {}
        self._risco_dados: dict[int, float] = {}
        self._divergencia_desde: dict[int, float] = {}

    # ---- persistência -------------------------------------------------
    def _carregar(self) -> None:
        try:
            d = json.loads(self._arquivo_estado.read_text(encoding="utf-8"))
            for k, v in d.get("desejado", {}).items():  # formato da fase 1
                if int(k) in self._modo and v:
                    self._modo[int(k)] = "ligado"
            for k, v in d.get("modo", {}).items():
                if int(k) in self._modo and v in MODOS:
                    self._modo[int(k)] = v
            self._ordem = [int(m) for m in d.get("ordem", []) if int(m) in self._robos]
            self._seq = int(d.get("seq", 0))
        except (OSError, ValueError, TypeError, AttributeError):
            self._modo = {m: "auto" for m in self._robos}
            self._ordem = []

    def _salvar(self) -> None:
        d = {"modo": {str(m): v for m, v in self._modo.items()}, "ordem": self._ordem, "seq": self._seq}
        self._arquivo_estado.parent.mkdir(parents=True, exist_ok=True)
        escrever_atomico(self._arquivo_estado, json.dumps(d))

    # ---- leitura --------------------------------------------------------
    def _itens(self, ligados: dict[int, bool]) -> list[ItemRisco]:
        itens = []
        for m, r in self._robos.items():
            st, valido = self._status.get(m, (None, False))
            if valido and st.dia and st.dia != self._hoje_iso:
                pl = 0.0  # status ainda com o P/L de ontem (robô sem tick desde a virada)
            elif valido:
                pl = st.pl_dia
            elif self._conta is not None:
                pl = self._conta.pl_dia_por_magic.get(m, 0.0)
            else:
                pl = 0.0
            itens.append(ItemRisco(m, ligados[m], self._risco(m)[0], pl))
        return itens

    def _risco(self, magic: int) -> tuple[float, str]:
        """Perda máxima do dia: pacote -> risco_robos.json -> cadastro."""
        robo_pacote = (self._pacote or {}).get("robos", {}).get(str(magic))
        if robo_pacote is not None and robo_pacote["perda_max_dia"] > 0:  # 0 = sem dado de perda, nunca "sem risco"
            return float(robo_pacote["perda_max_dia"]), "pacote"
        if magic in self._risco_dados:
            return self._risco_dados[magic], "dados"
        return self._robos[magic].stop_diario, "cadastro"

    def _ler_risco_dados(self) -> None:
        try:
            d = json.loads((Path(self.cfg.pasta_dados) / "risco_robos.json").read_text(encoding="utf-8"))
            self._risco_dados = {int(m): float(v["perda_max_dia"]) for m, v in d["robos"].items()}
        except (OSError, ValueError, KeyError, TypeError, AttributeError):
            self._risco_dados = {}

    def _ler_conta(self, agora_utc: float) -> None:
        """MCP -> conta.json do exportador -> cache (última informação disponível)."""
        conta, fonte = None, None
        if self._fonte_conta is not None:
            try:
                conta, fonte = self._fonte_conta(), "mcp"
            except Exception:
                conta = None
        if conta is None:
            arq = ler_conta(self.cfg.pasta_troca)
            if arq is not None and agora_utc - arq.ts <= self.cfg.status_max_idade_s:
                conta, fonte = arq, "exportador"
        if conta is not None:
            d = asdict(conta)
            d["magics_com_posicao"] = sorted(d["magics_com_posicao"])
            d["pl_dia_por_magic"] = {str(k): v for k, v in d["pl_dia_por_magic"].items()}
            d["posicoes_por_magic"] = {str(k): v for k, v in d["posicoes_por_magic"].items()}
            d["magics_com_deal"] = sorted(d["magics_com_deal"])
            d["dia"] = self._hoje_iso
            self._cache.gravar("conta", d, conta.ts)
        else:
            lido = self._cache.ler("conta")
            if lido is not None:
                d, _ = lido
                try:
                    mesmo_dia = d.get("dia") == self._hoje_iso
                    conta = Conta(int(d["login"]), float(d["saldo"]), float(d["patrimonio"]), float(d["margem"]),
                                  float(d["ts"]),
                                  {int(k): float(v) for k, v in d["pl_dia_por_magic"].items()} if mesmo_dia else {},
                                  set(int(m) for m in d["magics_com_posicao"]),
                                  {int(k): int(v) for k, v in d.get("posicoes_por_magic", {}).items()},
                                  set(int(m) for m in d.get("magics_com_deal", [])) if mesmo_dia else set())
                    fonte = "cache"
                except (KeyError, TypeError, ValueError):
                    conta = None
        self._conta, self._fonte_usada = conta, fonte

    def _ler_pacote(self) -> None:
        arq = Path(self.cfg.pasta_dados) / "pacote_atual.json"
        try:
            mtime = arq.stat().st_mtime
        except OSError:
            self._pacote, self._pacote_mtime = None, None
            return
        if mtime != self._pacote_mtime:
            self._pacote, self._pacote_mtime = carregar_pacote(self.cfg.pasta_dados), mtime

    def _mercado_do_exportador(self) -> tuple[list[Barra], list[Barra], set[date]] | None:
        def conv(lst):
            return [Barra(datetime.strptime(b["data"], "%Y.%m.%d").date(), b["abertura"], b["maxima"],
                          b["minima"], b["fechamento"]) for b in lst]
        try:
            d1 = json.loads((self.cfg.pasta_troca / "d1.json").read_text(encoding="utf-8"))
            eventos = set()
            try:
                cal = json.loads((self.cfg.pasta_troca / "calendario.json").read_text(encoding="utf-8"))
                # só os eventos que a estatística usa (cfg.eventos); exportador antigo sem "id" não marca EVENTO
                eventos = {datetime.strptime(e["hora_local"][:10], "%Y.%m.%d").date()
                           for e in cal.get("eventos", []) if e.get("id") in self.cfg.eventos}
            except (OSError, ValueError, KeyError):
                pass
            return conv(d1["WIN"]), conv(d1["WDO"]), eventos
        except (OSError, ValueError, KeyError, TypeError):
            return None

    def _ler_mercado(self, agora_utc: float, forcar: bool = False) -> None:
        """Classes de hoje: fonte (MCP) -> d1.json do exportador -> cache. Recalcula a cada minuto."""
        hoje = self._relogio().date()
        if (not forcar and self._mercado_dia == hoje and self._mercado_ts is not None
                and agora_utc - self._mercado_ts < INTERVALO_MERCADO_S):
            return
        dados = None
        if self._fonte_mercado is not None:
            try:
                dados = self._fonte_mercado()
            except Exception:
                dados = None
        if dados is None:
            dados = self._mercado_do_exportador()
        if dados is not None:
            win, wdo, eventos = dados
            self._cache.gravar("mercado", {
                "win": [[b.data.isoformat(), b.abertura, b.maxima, b.minima, b.fechamento] for b in win],
                "wdo": [[b.data.isoformat(), b.abertura, b.maxima, b.minima, b.fechamento] for b in wdo],
                "eventos": sorted(d.isoformat() for d in eventos)}, agora_utc)
        else:
            # sem fonte: recalcula a classificação de HOJE com os candles guardados (nunca reaproveita
            # as classes de outro dia, como o gap de ontem)
            lido = self._cache.ler("mercado")
            if lido is not None:
                try:
                    conv = lambda lst: [Barra(date.fromisoformat(x[0]), *map(float, x[1:])) for x in lst]  # noqa: E731
                    dados = (conv(lido[0]["win"]), conv(lido[0]["wdo"]),
                             {date.fromisoformat(d) for d in lido[0]["eventos"]})
                except (KeyError, TypeError, ValueError):
                    dados = None
        if dados is not None:
            win, wdo, eventos = dados
            classes = classes_do_dia(win, wdo, hoje, eventos, LimiaresClasses())
        else:
            classes = set()
        self._classes_hoje, self._mercado_ts, self._mercado_dia = classes, agora_utc, hoje
        self._eventos = self._ler_eventos(hoje, agora_utc)

    def _ler_eventos(self, hoje: date, agora_utc: float) -> list[Evento]:
        """Eventos fortes de hoje com horário: fonte (MCP) -> calendario.json do exportador -> cache."""
        eventos = None
        if self._fonte_eventos is not None:
            try:
                eventos = self._fonte_eventos()
            except Exception:
                eventos = None
        if eventos is None:
            try:
                cal = json.loads((self.cfg.pasta_troca / "calendario.json").read_text(encoding="utf-8"))
                eventos = [Evento(datetime.strptime(e["hora_local"], "%Y.%m.%d %H:%M"),
                                  NOMES_EVENTOS.get(e["id"], e.get("nome", "evento")))
                           for e in cal.get("eventos", []) if e.get("id") in self.cfg.eventos]
            except (OSError, ValueError, KeyError, TypeError):
                eventos = None
        if eventos is not None:
            self._cache.gravar("eventos", {"lista": [[e.hora.isoformat(), e.nome] for e in eventos]}, agora_utc)
        else:
            lido = self._cache.ler("eventos")
            eventos = [Evento(datetime.fromisoformat(h), nome) for h, nome in lido[0]["lista"]] if lido else []
        return [e for e in eventos if e.hora.date() == hoje]

    def _versao_local(self, magic: int) -> str | None:
        r = self._robos[magic]
        if not r.pasta:
            return None
        setf = self.cfg.raiz_robos / "GERENCIAVEIS" / r.pasta / "configs" / "1" / "config.set"
        try:
            return hashlib.sha256(setf.read_bytes()).hexdigest()
        except OSError:
            return None

    def _ler(self, agora_utc: float) -> None:
        pasta = self.cfg.pasta_troca
        self._hoje_iso = self._relogio().date().isoformat()
        self._ler_pacote()
        self._ler_mercado(agora_utc)
        self._ler_risco_dados()
        self._ler_conta(agora_utc)
        self._status = {}
        self._validacao = {}
        for m, r in self._robos.items():
            st = ler_status(pasta, m)
            ok, motivo = validar(r, st, agora_utc, self.cfg.status_max_idade_s)
            self._status[m] = (st, ok)
            self._validacao[m] = motivo
            if ok and st.instancia:
                self._instancias.setdefault(m, {})[st.instancia] = agora_utc

    # ---- ciclo ----------------------------------------------------------
    def ciclo(self) -> None:
        with self._lock:
            agora = self._relogio()
            agora_utc = self._relogio_utc()
            hoje = agora.date()
            self._ler(agora_utc)

            candidato, motivo = self._decidir()
            self._efetivo, self._motivo = candidato, motivo

            novo_dia = self._data_ctl != hoje
            for m in self._robos:
                atual = (candidato[m], motivo[m] or "manual")
                if novo_dia or self._escrito.get(m) != atual:
                    self._seq += 1
                    escrever_ctl(self.cfg.pasta_troca, m, atual[0], atual[1], self._seq, hoje, agora_utc)
                    self._escrito[m] = atual
            if novo_dia:
                self._data_ctl = hoje
                self._salvar()

            if self._ultimo_hb is None or agora_utc - self._ultimo_hb >= self.cfg.heartbeat_intervalo_s:
                escrever_heartbeat(self.cfg.pasta_troca, agora_utc)
                self._ultimo_hb = agora_utc

            self._talvez_consultar()
            self._alarmes = self._calcular_alarmes(agora_utc)
            self._ultimo_ciclo = agora
            self._registrar_diario(agora)

    def _registrar_diario(self, agora: datetime) -> None:
        try:
            robos = {}
            for m in self._robos:
                st, valido = self._status.get(m, (None, False))
                robos[str(m)] = {"modo": self._modo[m], "score": self._scores.get(m, (None, ""))[0],
                                 "efetivo": self._efetivo[m], "motivo": self._motivo[m],
                                 "pl_dia": st.pl_dia if (st and valido) else None}
            self._diario.registrar(agora, "ciclo", self._classes_hoje, self._analise_de_hoje(), robos)
            if agora.time() >= HORA_FECHAMENTO and self._conta is not None and self._fonte_usada != "cache":
                self._diario.fechar_dia(agora.date().isoformat(),
                                        {m: self._conta.pl_dia_por_magic.get(m, 0.0) for m in self._robos})
        except OSError:
            pass  # diário nunca derruba o ciclo

    # ---- diário e medição dos vetos -------------------------------------------
    def exportar_diario(self) -> tuple[str, bytes]:
        return exportar_zip(self.cfg.pasta_dados, self.cfg.papel, self.cfg.login, self._relogio())

    def importar_diario(self, dados: bytes) -> tuple[str, int]:
        return importar_zip(dados, self.cfg.pasta_dados)

    def vetos_medidos(self) -> dict:
        vetos = vetos_do_diario(carregar_diarios(self.cfg.pasta_dados))
        pl = {}
        if self._pl_vetos is not None:
            try:
                pl = self._pl_vetos()
            except Exception:
                pl = {}
        medidas = medir(vetos, pl)
        return {"resumo": resumo(medidas), "medidas": medidas}

    def _decidir(self) -> tuple[dict[int, bool], dict[int, str]]:
        indisponivel = {}
        for m in self._robos:
            st, valido = self._status[m]
            if not valido:
                indisponivel[m] = self._validacao[m]
            elif st.stop_atingido and (not st.dia or st.dia == self._hoje_iso):
                indisponivel[m] = "stop diario atingido"
        robos_pacote = (self._pacote or {}).get("robos", {})
        analise = self._analise_de_hoje()
        probs = analise["probabilidades"] if analise else None
        self._scores = {}
        for m in self._robos:
            stats = robos_pacote.get(str(m), {}).get("classes", {})
            base = score(stats, self._classes_hoje)
            com_analise = score(stats, self._classes_hoje, probs) if probs else base
            # a análise nunca liga: só usa o score com probabilidades se a regra sozinha já ligaria
            self._scores[m] = com_analise if base[0] is not None and base[0] > 0 else base
        ordem = [m for m in self._ordem if m in self._robos] + [m for m in self._robos if m not in self._ordem]
        modos = {m: ("desligado" if m in indisponivel else self._modo[m]) for m in ordem}
        itens = {i.magic: i for i in self._itens({m: False for m in self._robos})}
        scores = {m: s for m, (s, _) in self._scores.items()}
        riscos = {m: i.stop for m, i in itens.items()}
        pl = {m: i.pl_dia for m, i in itens.items()}
        decisao = decidir(modos, scores, riscos, pl, self.cfg)
        # candidatos para a análise = o que a regra quer ligar no Auto, antes de veto, congelamento e evento
        self._candidatos_regra = {m for m in self._robos if self._modo[m] == "auto" and decisao[m][0]}

        # Vetos da análise: só robôs em Auto (a análise nunca liga nem vence a escolha manual)
        vetos = {v["magic"]: v["motivo"] for v in (analise or {}).get("vetos", [])
                 if v["magic"] in self._robos and self._modo[v["magic"]] == "auto"}
        if vetos:
            modos = {m: ("desligado" if m in vetos else modo) for m, modo in modos.items()}
            decisao = decidir(modos, scores, riscos, pl, self.cfg)
            for m, motivo_veto in vetos.items():
                decisao[m] = (False, f"vetado pela analise: {motivo_veto}")

        # Depois do horário de congelamento o Auto só desliga: quem estava fora não entra no meio do pregão
        # (a estatística é de dia inteiro). Primeira decisão do dia e o botão Atualizar refazem a lista.
        agora = self._relogio()
        congela = datetime.strptime(self.cfg.congelar_auto_apos, "%H:%M").time()
        ligados_auto = {m for m in self._robos if self._modo[m] == "auto" and decisao[m][0]}
        congelados = set()
        limite = (datetime.combine(agora.date(), congela) + timedelta(minutes=5)).time()
        gap_respondido = (self._analista is None or (self._fim_ultima_consulta is not None
                          and self._fim_ultima_consulta >= datetime.combine(agora.date(), congela)))
        aberto = agora.time() < congela or (not gap_respondido and agora.time() < limite)
        if self._auto_dia != agora.date() or aberto or self._refazer:
            self._auto_dia, self._auto_ligados, self._refazer = agora.date(), ligados_auto, False
        else:
            congelados = {m for m in ligados_auto if m not in self._auto_ligados}
            if congelados:
                modos = {m: ("desligado" if m in congelados else modo) for m, modo in modos.items()}
                decisao = decidir(modos, scores, riscos, pl, self.cfg)
                for m in congelados:
                    decisao[m] = (False, "decisao do dia congelada")
        candidato = {m: decisao[m][0] for m in self._robos}
        motivo = {m: indisponivel[m] if m in indisponivel and self._modo[m] != "desligado" else decisao[m][1]
                  for m in self._robos}
        evento = em_janela_de_evento(agora, self._eventos, self.cfg.janela_evento_min, self.cfg.janela_evento_min)
        if evento is not None:
            for m, r in self._robos.items():
                if candidato[m] and r.bloqueio_evento:
                    candidato[m], motivo[m] = False, f"janela de evento: {evento.nome}"
        return candidato, motivo

    # ---- análise externa ------------------------------------------------
    def _ler_modelo(self) -> str:
        try:
            return json.loads(self._arq_modelo.read_text(encoding="utf-8"))["modelo"] or self.cfg.analise_modelo
        except (OSError, ValueError, KeyError, TypeError):
            return self.cfg.analise_modelo

    def aplicar_config(self, cfg: Config) -> None:
        """Nova configuração salva pela tela; robôs novos entram em Auto, removidos saem."""
        with self._lock:
            self.cfg = cfg
            self._robos = {r.magic: r for r in cfg.robos}
            self._modo = {m: self._modo.get(m, "auto") for m in self._robos}
            self._ordem = [m for m in self._ordem if m in self._robos]
            self._efetivo = {m: self._efetivo.get(m, False) for m in self._robos}
            self._motivo = {m: self._motivo.get(m, "desligado") for m in self._robos}
            self._escrito = {m: v for m, v in self._escrito.items() if m in self._robos}
            self._salvar()
            self._refazer = True
        self.ciclo()

    def definir_modelo(self, nome: str) -> None:
        nome = nome.strip()
        if not nome or len(nome) > 100:
            raise ValueError("nome de modelo vazio ou longo demais")
        with self._lock:
            self._modelo = nome
            escrever_atomico(self._arq_modelo, json.dumps({"modelo": nome}))

    def _consultas_hoje(self) -> list[datetime]:
        try:
            d = json.loads(self._arq_consultas.read_text(encoding="utf-8"))
            if d.get("dia") == self._relogio().date().isoformat():
                return [datetime.fromisoformat(h) for h in d.get("horas", [])]
        except (OSError, ValueError, TypeError):
            pass
        return []

    def _registrar_consulta(self, quando: datetime) -> None:
        horas = self._consultas_hoje() + [quando]
        escrever_atomico(self._arq_consultas, json.dumps({"dia": quando.date().isoformat(),
                                                           "horas": [h.isoformat() for h in horas]}))

    def _analise_de_hoje(self) -> dict | None:
        lido = self._cache.ler("analise")
        if lido is None or lido[0].get("dia") != self._relogio().date().isoformat():
            return None
        return lido[0]

    def _talvez_consultar(self, motivo: str | None = None) -> None:
        """Chamado com o lock. Dispara a consulta devida (ou a manual) fora do lock."""
        if self._analista is None or self._consultando:
            return
        agora = self._relogio()
        feitas = self._consultas_hoje()
        if motivo is None:
            if self._proxima_tentativa is not None and agora < self._proxima_tentativa:
                return
            fim = datetime.strptime(self.cfg.analise_fim, "%H:%M").time()
            motivo = consulta_devida(agora, self._eventos, feitas, self.cfg.analise_teto_diario, fim,
                                     self.cfg.janela_evento_min, self.cfg.janela_evento_min)
            if motivo is None and len(feitas) < self.cfg.analise_teto_diario and agora.time() <= fim:
                motivo = self._movimento_brusco(agora)
        elif len(feitas) >= self.cfg.analise_teto_diario:
            motivo = None
        if motivo is None:
            return
        self._consultando = True
        candidatos = [{"magic": m, "nome": self._robos[m].nome, "score": self._scores.get(m, (0, ""))[0] or 0.0,
                       "classes": self._scores.get(m, (0, ""))[1]}
                      for m in self._robos if m in self._candidatos_regra]
        fixos_args = dict(agora=agora, motivo=motivo, classes=set(self._classes_hoje),
                          eventos=[(e.nome, e.hora) for e in self._eventos], candidatos=candidatos)
        modelo, magics_auto = self._modelo, {c["magic"] for c in candidatos}
        self._executar(lambda: self._consultar(fixos_args, magics_auto, modelo))

    def _movimento_brusco(self, agora: datetime) -> str | None:
        """Choque no pregão (WIN/WDO andando forte em poucos minutos) pede uma consulta extra.
        A consulta só pode vetar mais: a análise nunca liga robô."""
        if self._ultimo_choque is not None and \
                agora - self._ultimo_choque < timedelta(minutes=self.cfg.choque_intervalo_min):
            return None
        agora_utc = self._relogio_utc()
        if self._movimento_ts is not None and agora_utc - self._movimento_ts < INTERVALO_MERCADO_S:
            return None
        self._movimento_ts = agora_utc
        mov = {}
        if self._fonte_movimento is not None:
            try:
                mov = self._fonte_movimento() or {}
            except Exception:
                mov = {}
        if not mov:
            mov = self._movimento_do_exportador(agora, agora_utc)
        limites = {"WIN": self.cfg.choque_win_pct, "WDO": self.cfg.choque_wdo_pct}
        fortes = [f"{k} {v:+.1f}%" for k, v in mov.items() if k in limites and abs(v) >= limites[k]]
        if not fortes:
            return None
        self._ultimo_choque = agora
        return f"movimento brusco: {', '.join(fortes)} em {self.cfg.choque_janela_min} min"

    def _movimento_do_exportador(self, agora: datetime, agora_utc: float) -> dict[str, float]:
        """Sem MCP: barras de 5 min do m5.json do exportador (só se o arquivo for recente)."""
        try:
            d = json.loads((self.cfg.pasta_troca / "m5.json").read_text(encoding="utf-8"))
            if agora_utc - float(d["ts"]) > 300:
                return {}
            ref = agora - timedelta(minutes=self.cfg.choque_janela_min)
            mov = {}
            for nome in ("WIN", "WDO"):
                barras = [(datetime.strptime(b["hora"], "%Y.%m.%d %H:%M"), float(b["fechamento"]))
                          for b in d.get(nome, [])]
                antes = [f for h, f in barras if h <= ref]
                if barras and antes and antes[-1] > 0:
                    mov[nome] = (barras[-1][1] / antes[-1] - 1) * 100
            return mov
        except (OSError, ValueError, KeyError, TypeError):
            return {}

    def liberar_vetos(self) -> None:
        """Decisão do usuário: tira os vetos de hoje e refaz a decisão (mesmo depois do congelamento).
        Uma consulta seguinte pode vetar de novo."""
        with self._lock:
            analise = self._analise_de_hoje()
            if analise is not None:
                hora = self._relogio().strftime("%H:%M")
                self._cache.gravar("analise", {**analise, "vetos": [], "vetos_liberados": hora}, self._relogio_utc())
            self._refazer = True
        self.ciclo()

    def _consultar(self, fixos_args: dict, magics_auto: set[int], modelo: str) -> None:
        """Roda fora do lock: internet + análise; guarda no cache. Falha = mantém a última resposta."""
        try:
            cotacoes, noticias = {}, []
            if self._buscar_internet is not None:
                try:
                    cotacoes, noticias = self._buscar_internet()
                except Exception:
                    cotacoes, noticias = {}, []
                anterior = (self._cache.ler("internet") or ({}, 0))[0]
                # fonte vazia (bloqueio, rede fora) não apaga o que já se tinha: usa a última informação
                cotacoes = cotacoes or anterior.get("cotacoes", {})
                noticias = noticias or anterior.get("noticias", [])
                if cotacoes or noticias:
                    self._cache.gravar("internet", {"cotacoes": cotacoes, "noticias": noticias}, self._relogio_utc())
            fixos = montar_fixos(cotacoes=cotacoes, **fixos_args)
            textos = [f"[{n.get('fonte', '')}] {n.get('titulo', '')}: {n.get('resumo', '')}" for n in noticias]
            contexto, _ = montar_contexto(fixos, textos, self.cfg.analise_max_tokens)
            resultado = self._analista(contexto, magics_auto, modelo)
            agora = fixos_args["agora"]
            # vetos acumulam no dia: uma consulta nova não desfaz o veto de uma anterior
            anterior = self._analise_de_hoje() or {}
            novos = {v["magic"] for v in resultado.get("vetos", [])}
            resultado = {**resultado, "vetos": resultado.get("vetos", []) +
                         [v for v in anterior.get("vetos", []) if v["magic"] not in novos]}
            self._cache.gravar("analise", {**resultado, "dia": agora.date().isoformat(),
                                           "hora": agora.strftime("%H:%M"), "motivo": fixos_args["motivo"]},
                               self._relogio_utc())
            self._erro_analise = ""
            self._proxima_tentativa = None
            self._registrar_consulta(agora)       # só consulta respondida conta no teto do dia
        except Exception as e:
            logging.exception("analise externa falhou")
            self._erro_analise = (f"{type(e).__name__}: {e}" if str(e) else type(e).__name__)[:300]
            self._proxima_tentativa = fixos_args["agora"] + timedelta(minutes=5)
        finally:
            self._fim_ultima_consulta = self._relogio()
            self._consultando = False

    def _calcular_alarmes(self, agora_utc: float) -> list[str]:
        alarmes = []
        for m, r in self._robos.items():
            _, valido = self._status[m]
            if self._modo[m] != "desligado" and not valido:
                alarmes.append(f"{r.nome}: {self._validacao[m]}")
        if self._conta is None or self._fonte_usada == "cache":
            alarmes.append("conta sem dados recentes")
        sem_dados = [r.nome for m, r in self._robos.items() if self._risco(m)[1] == "cadastro"]
        if sem_dados:
            alarmes.append(f"risco sem dados gerados: usando cadastro ({', '.join(sem_dados)})")
        if self._pacote is None:
            alarmes.append("sem pacote de estatistica: robos em modo auto ficam desligados")
        else:
            for m, r in self._robos.items():
                esperado = self._pacote["robos"].get(str(m), {}).get("set_sha256")
                local = self._versao_local(m)
                if esperado and local and esperado != local:
                    alarmes.append(f"estatistica de versao anterior: {r.nome} (set mudou depois do pacote)")
        janela = self.cfg.status_max_idade_s
        for m, vistas in self._instancias.items():
            recentes = [i for i, ts in vistas.items() if agora_utc - ts <= janela]
            if len(recentes) > 1:
                alarmes.append(f"duas instancias do magic {m}")
        if self._conta is not None:
            for m in sorted(self._conta.magics_com_posicao | self._conta.magics_com_deal):
                if m in self._robos and not self._status[m][1]:
                    alarmes.append(f"instancia fora do gerenciador: {m}")
            for m in self._robos:
                st, valido = self._status[m]
                excede = valido and self._conta.posicoes_por_magic.get(m, 0) > st.posicoes
                if not excede:
                    self._divergencia_desde.pop(m, None)
                    continue
                desde = self._divergencia_desde.setdefault(m, agora_utc)
                if agora_utc - desde >= 30:  # status do robô atualiza a cada 10 s
                    alarmes.append(f"posicao do magic {m} fora do gerenciador")
        return alarmes

    # ---- pedidos da tela ------------------------------------------------
    def pedir_ligar(self, magic: int) -> tuple[bool, str]:
        with self._lock:
            if magic not in self._robos:
                raise KeyError(magic)
            self._ler(self._relogio_utc())
            ok, motivo = pode_ligar(self._itens(dict(self._efetivo)), magic, self.cfg)
            if not ok:
                return ok, motivo
            self._modo[magic] = "ligado"
            self._ordem = [m for m in self._ordem if m != magic] + [magic]
            self._salvar()
            return True, ""

    def pedir_desligar(self, magic: int) -> None:
        with self._lock:
            if magic not in self._robos:
                raise KeyError(magic)
            self._modo[magic] = "desligado"
            self._ordem = [m for m in self._ordem if m != magic]
            self._salvar()

    def definir_modo(self, magic: int, modo: str) -> None:
        with self._lock:
            if magic not in self._robos:
                raise KeyError(magic)
            if modo not in MODOS:
                raise ValueError(f"modo invalido: {modo!r}")
            self._modo[magic] = modo
            self._ordem = [m for m in self._ordem if m != magic] + ([magic] if modo == "ligado" else [])
            self._salvar()

    def parar_tudo(self) -> None:
        with self._lock:
            definir_stop(self.cfg.pasta_troca, True)

    def retomar(self) -> None:
        with self._lock:
            definir_stop(self.cfg.pasta_troca, False)

    def refazer(self) -> None:
        """Refaz a decisão (ex.: depois de importar um pacote) sem gastar consulta da análise."""
        with self._lock:
            self._refazer = True
            self._ler_mercado(self._relogio_utc(), forcar=True)
        self.ciclo()

    def atualizar(self) -> None:
        with self._lock:
            self._refazer = True
            self._ler_mercado(self._relogio_utc(), forcar=True)
            self._talvez_consultar("manual")
        self.ciclo()

    def instantaneo(self) -> dict:
        with self._lock:
            robos = []
            for m, r in self._robos.items():
                st, _ = self._status.get(m, (None, False))
                robos.append({
                    "nome": r.nome, "magic": m, "modo": self._modo[m], "desejado": self._modo[m] == "ligado",
                    "efetivo": self._efetivo[m],
                    "score": self._scores.get(m, (None, ""))[0], "score_classes": self._scores.get(m, (None, ""))[1],
                    "valido": self._status.get(m, (None, False))[1], "motivo": self._motivo[m],
                    "stop": r.stop_diario, "risco": self._risco(m)[0], "risco_fonte": self._risco(m)[1],
                    "pl_dia": st.pl_dia if st else None,
                    "posicoes": st.posicoes if st else None, "pendentes": st.pendentes if st else None,
                    "stop_atingido": st.stop_atingido if st else False,
                })
            conta = None
            if self._conta is not None:
                conta = {"saldo": self._conta.saldo, "patrimonio": self._conta.patrimonio, "ts": self._conta.ts,
                         "fonte": self._fonte_usada, "idade_s": self._relogio_utc() - self._conta.ts}
            return {
                "agora": (self._ultimo_ciclo or self._relogio()).isoformat(timespec="seconds"),
                "parado": stop_ativo(self.cfg.pasta_troca),
                "limite": self.cfg.limite_risco,
                "usado": orcamento_usado(self._itens(self._efetivo)) if self._status else 0.0,
                "max_robos": self.cfg.max_robos,
                "ligados": sum(self._efetivo.values()),
                "robos": robos,
                "alarmes": list(self._alarmes),
                "conta": conta,
                "papel": self.cfg.papel,
                "analise": {"resultado": self._analise_de_hoje(), "erro": self._erro_analise,
                            "hora": (self._analise_de_hoje() or {}).get("hora"), "modelo": self._modelo,
                            "consultas_hoje": len(self._consultas_hoje()), "teto": self.cfg.analise_teto_diario,
                            "consultando": self._consultando, "ativa": self._analista is not None},
                "eventos_hoje": [{"nome": e.nome, "hora": e.hora.strftime("%H:%M")} for e in self._eventos],
                "classes_hoje": sorted(self._classes_hoje),
                "pacote": None if self._pacote is None else {
                    "gerado_em": self._pacote["manifest"]["gerado_em"],
                    "origem": self._pacote["manifest"].get("origem", ""),
                    "avisos": self._pacote["manifest"].get("avisos", [])},
            }
