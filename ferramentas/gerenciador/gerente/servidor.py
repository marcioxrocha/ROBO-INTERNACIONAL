"""Servidor local (127.0.0.1) do painel e da API JSON."""
import json
import re
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

from dataclasses import replace

from .config import CAMPOS_REINICIO, config_para_dict, salvar_config
from .nucleo import Gerente
from .pacote import carregar, ler_zip, para_zip, salvar

PAINEL = Path(__file__).parent / "web" / "painel.html"
ROTA_ROBO = re.compile(r"^/api/robo/(\d+)/(ligar|desligar)$")
ROTA_MODO = re.compile(r"^/api/robo/(\d+)/modo/(\w+)$")
MAX_PACOTE_BYTES = 50 * 1024 * 1024


def criar_servidor(gerente: Gerente, porta: int, gerador=None, caminho_config=None,
                   listar_modelos=None) -> ThreadingHTTPServer:
    """gerador: função sem argumentos que gera o pacote (só no LAB); roda numa thread."""
    gerando = threading.Lock()

    def _gerar():
        try:
            gerador()
        finally:
            gerando.release()
            gerente.refazer()

    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *args):
            pass

        def _permitido(self, comando: bool) -> bool:
            """Só a própria tela: Host local (contra DNS rebinding), Origin local e, em comandos,
            o cabeçalho X-Gerente que o painel envia (página de outro site não consegue enviar)."""
            porta = self.server.server_address[1]
            locais = {f"127.0.0.1:{porta}", f"localhost:{porta}"}
            origem = self.headers.get("Origin")
            ok = self.headers.get("Host", "") in locais and (origem is None or origem in {f"http://{h}" for h in locais})
            if ok and comando:
                ok = self.headers.get("X-Gerente") == "1"
            if not ok:
                self._json(403, {"erro": "requisicao recusada: so a tela do gerenciador pode fazer isso"})
            return ok

        def _json(self, codigo: int, corpo) -> None:
            dados = json.dumps(corpo).encode("utf-8")
            self.send_response(codigo)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Content-Length", str(len(dados)))
            self.end_headers()
            self.wfile.write(dados)

        def do_GET(self):
            if not self._permitido(comando=False):
                return
            if self.path in ("/", "/index.html"):
                dados = PAINEL.read_bytes()
                self.send_response(200)
                self.send_header("Content-Type", "text/html; charset=utf-8")
                self.send_header("Content-Length", str(len(dados)))
                self.end_headers()
                self.wfile.write(dados)
            elif self.path == "/api/estado":
                self._json(200, gerente.instantaneo())
            elif self.path == "/api/pacote/exportar":
                pacote = carregar(gerente.cfg.pasta_dados)
                if pacote is None:
                    self._json(404, {"erro": "nenhum pacote para exportar"})
                    return
                nome, dados = para_zip(pacote)
                self.send_response(200)
                self.send_header("Content-Type", "application/zip")
                self.send_header("Content-Disposition", f"attachment; filename={nome}")
                self.send_header("Content-Length", str(len(dados)))
                self.end_headers()
                self.wfile.write(dados)
            elif self.path == "/api/diario/exportar":
                nome, dados = gerente.exportar_diario()
                self.send_response(200)
                self.send_header("Content-Type", "application/zip")
                self.send_header("Content-Disposition", f"attachment; filename={nome}")
                self.send_header("Content-Length", str(len(dados)))
                self.end_headers()
                self.wfile.write(dados)
            elif self.path == "/api/config":
                self._json(200, {"config": config_para_dict(gerente.cfg), "reiniciar_campos": sorted(CAMPOS_REINICIO),
                                 "arquivo": str(caminho_config or "")})
            elif self.path == "/api/analise/modelos":
                try:
                    self._json(200, {"modelos": listar_modelos() if listar_modelos else []})
                except Exception as e:
                    self._json(200, {"modelos": [], "erro": str(e)[:300]})
            elif self.path == "/api/vetos":
                self._json(200, gerente.vetos_medidos())
            elif self.path == "/api/pacote/progresso":
                arq = Path(gerente.cfg.pasta_dados) / "progresso_pacote.json"
                try:
                    corpo = json.loads(arq.read_text(encoding="utf-8"))
                except (OSError, ValueError):
                    corpo = {}
                corpo["gerando"] = gerando.locked()
                self._json(200, corpo)
            else:
                self._json(404, {"erro": "nao encontrado"})

        def do_POST(self):
            if not self._permitido(comando=True):
                return
            m = ROTA_ROBO.match(self.path)
            mm = ROTA_MODO.match(self.path)
            try:
                if mm:
                    try:
                        gerente.definir_modo(int(mm.group(1)), mm.group(2))
                    except ValueError as e:
                        self._json(400, {"erro": str(e)})
                        return
                    gerente.ciclo()
                    self._json(200, {"ok": True})
                elif self.path == "/api/pacote/importar":
                    tamanho = int(self.headers.get("Content-Length") or 0)
                    if tamanho <= 0 or tamanho > MAX_PACOTE_BYTES:
                        self._json(400, {"erro": "pacote vazio ou grande demais"})
                        return
                    try:
                        pacote = ler_zip(self.rfile.read(tamanho))
                    except ValueError as e:
                        self._json(400, {"erro": str(e)})
                        return
                    salvar(pacote, gerente.cfg.pasta_dados)
                    gerente.refazer()
                    self._json(200, {"ok": True, "gerado_em": pacote["manifest"]["gerado_em"]})
                elif self.path == "/api/diario/importar":
                    tamanho = int(self.headers.get("Content-Length") or 0)
                    if tamanho <= 0 or tamanho > MAX_PACOTE_BYTES:
                        self._json(400, {"erro": "diario vazio ou grande demais"})
                        return
                    try:
                        origem, dias = gerente.importar_diario(self.rfile.read(tamanho))
                    except ValueError as e:
                        self._json(400, {"erro": str(e)})
                        return
                    self._json(200, {"ok": True, "origem": origem, "dias": dias})
                elif self.path == "/api/config":
                    if caminho_config is None:
                        self._json(400, {"erro": "programa iniciado sem arquivo de configuracao"})
                        return
                    tamanho = int(self.headers.get("Content-Length") or 0)
                    try:
                        novo = salvar_config(json.loads(self.rfile.read(min(tamanho, 1_000_000)) or b"{}"),
                                             caminho_config)
                    except ValueError as e:
                        self._json(400, {"erro": str(e)})
                        return
                    atual = gerente.cfg
                    reiniciar = sorted(c for c in CAMPOS_REINICIO if getattr(novo, c) != getattr(atual, c))
                    # campos de reinício continuam com o valor atual até o programa ser reiniciado
                    gerente.aplicar_config(replace(novo, **{c: getattr(atual, c) for c in CAMPOS_REINICIO}))
                    self._json(200, {"ok": True, "reiniciar": reiniciar})
                elif self.path == "/api/analise/liberar-vetos":
                    gerente.liberar_vetos()
                    self._json(200, {"ok": True})
                elif self.path == "/api/analise/modelo":
                    tamanho = int(self.headers.get("Content-Length") or 0)
                    try:
                        corpo = json.loads(self.rfile.read(min(tamanho, 10000)) or b"{}")
                        gerente.definir_modelo(str(corpo.get("modelo", "")))
                    except (ValueError, AttributeError) as e:
                        self._json(400, {"erro": str(e)})
                        return
                    self._json(200, {"ok": True})
                elif self.path == "/api/pacote/gerar":
                    if gerador is None:
                        self._json(400, {"erro": "gerar pacote so no papel LAB"})
                    elif not gerando.acquire(blocking=False):
                        self._json(409, {"erro": "ja existe uma geracao em andamento"})
                    else:
                        threading.Thread(target=_gerar, daemon=True).start()
                        self._json(202, {"ok": True})
                elif m:
                    magic, acao = int(m.group(1)), m.group(2)
                    if acao == "ligar":
                        ok, motivo = gerente.pedir_ligar(magic)
                    else:
                        gerente.pedir_desligar(magic)
                        ok, motivo = True, ""
                    gerente.ciclo()
                    self._json(200, {"ok": ok, "motivo": motivo})
                elif self.path == "/api/parar":
                    gerente.parar_tudo()
                    self._json(200, {"ok": True})
                elif self.path == "/api/retomar":
                    gerente.retomar()
                    self._json(200, {"ok": True})
                elif self.path == "/api/atualizar":
                    gerente.atualizar()
                    self._json(200, {"ok": True})
                else:
                    self._json(404, {"erro": "nao encontrado"})
            except KeyError:
                self._json(404, {"erro": "robo fora do cadastro"})

    return ThreadingHTTPServer(("127.0.0.1", porta), Handler)
