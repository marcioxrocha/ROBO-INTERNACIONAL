# Gerenciador de robôs — Fase 1 (base segura, sem IA) — Plano de implementação

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Robôs da HOMOLOG copiados para GERENCIAVEIS com trava de entrada por arquivo, stop diário que conta o resultado aberto e arquivo de status; um serviço MQL5 que exporta a conta; e um gerenciador Python com tela local que liga/desliga robôs manualmente, tem Parar tudo, limita o número de robôs e garante a regra dos 55%.

**Architecture:** Toda troca robô↔Python é por arquivos em `Common\Files\GERENCIADOR\<login>\` (escrita atômica). No MQL5, um include único (`gerenciavel.mqh`) concentra a lógica; a BASE chama a trava antes de enviar qualquer ordem de entrada, e os dois robôs que enviam ordem fora da BASE (DELTA, TANGO) chamam a trava direto. O Python é um pacote sem dependências externas (stdlib + `tomllib`), com o núcleo puro e testável (`risco`, `controle`, `estado`, `gerente`) e um servidor `http.server` que serve o painel.

**Tech Stack:** MQL5 (MetaEditor build do terminal, compilação por CLI no PowerShell), Python 3.13 (stdlib, `pytest` para testes), HTML/JS puro no painel.

**Spec:** `docs/superpowers/specs/2026-10-28-gerenciador-robos-design.md` (seções 3, 5, 9.1, 10, 12 e fase 1 da seção 14).

## Global Constraints

- Idioma de código/comentários/mensagens: português, sem acentos nos `.mq5/.mqh` e `.ps1` (o PS 5.1 e o MetaEditor quebram com não-ASCII sem BOM); acentos permitidos no Python e no HTML (UTF-8).
- Pasta de troca: `%APPDATA%\MetaQuotes\Terminal\Common\Files\GERENCIADOR\<login>\` (no MQL5: `FILE_COMMON`, caminho relativo `GERENCIADOR\<login>\`).
- Arquivos: `ctl_<magic>.txt`, `STOP`, `heartbeat.txt` (Python→robô); `status_<magic>.json` (robô→Python); `conta.json`, `calendario.json`, `d1.json` (serviço→Python). Escrita sempre atômica (`.tmp` + renomear).
- Robôs gerenciados e stop diário (`InpStopDiarioGerente`): CCI v24 magic 3024 → 100; DELTA v23 4023 → 250; DELTA v24 4024 → 250; QUEN v34 16034 → 130; ROMEO v13 17013 → 109; TANGO v3 2003 → 250. `InpStopDiarioGerente = 0` desliga o stop do gerente.
- Magics, sets e parâmetros iguais aos da HOMOLOG; HOMOLOG não é alterada.
- Regra B: soma das perdas máximas do dia dos ligados ≤ `risco_max_pct × capital` = 0,55 × 2600 = R$1.430. `max_robos` padrão 4.
- Falha fechada ao vivo: sem `ctl`, `ctl` de outro dia, `STOP` presente, heartbeat com mais de 600 s ou `estado=DESLIGADO` → sem entrada nova. No Strategy Tester (`MQL_TESTER`) a trava é ignorada; o stop diário vale.
- Desligar (inclui Parar tudo): cancela pendentes do magic, mantém posições. Stop diário atingido: cancela pendentes, zera posições do magic, bloqueia até o fim do dia.
- Parar tudo = impedir novas entradas (não zera posições).
- Horários de robô continuam `ENUM_TIMES` + `retornaData()`; OnTester composto não é alterado.
- Compilar sempre pelo PowerShell: `& "C:\Program Files\MetaTrader 5\metaeditor64.exe" /compile:"<arquivo>" /log:"<log>"` com o MetaEditor fechado; binário novo só é visto pelo tester após reiniciar o terminal (pedir ao usuário).
- Commits só com autorização do usuário; autorizado, um commit por tarefa com os arquivos listados.

## Review Focus

1. **Python cai no meio do pregão** → em até 600 s os robôs param de abrir entradas (heartbeat velho). Teste: `TesteGerenciavel` caso `heartbeat_velho` (Task 6).
2. **Virada do dia com o Python aberto desde ontem** → às 00:00 locais o Python regrava todos os `ctl` com a data nova, mantendo a última escolha manual (usa a última informação disponível); robôs nunca ficam presos no `ctl` de ontem nem ligados por engano. Teste: `test_virada_de_dia_regrava_ctl_com_ultima_escolha` (Task 4).
3. **Arquivo lido no meio da escrita / corrompido** → `ctl` malformado = sem controle (bloqueia); `status` malformado = robô "sem status" (não conta como ligável, alarme), sem exceção. Testes: `test_status_malformado_vira_none`, `TesteGerenciavel` caso `ctl_lixo` (Tasks 2 e 6).
4. **Robô desligado com posição aberta perdendo** → a perda dele continua contando no orçamento até a posição fechar; desligar não "libera" risco. Teste: `test_desligado_com_posicao_ainda_conta_perda` (Task 3).
5. **Versão HOMOLOG e GERENCIAVEIS do mesmo magic juntas, ou set errado** → status com caminho fora de `\GERENCIAVEIS\` ou stop diferente do cadastro marca o robô inválido, `ctl` DESLIGADO e alarme; negócio/posição de magic cadastrado sem status válido gera alarme "instância fora do gerenciador". Testes: `test_validar_caminho_fora_de_gerenciaveis`, `test_validar_stop_divergente`, `test_alarme_magic_sem_status` (Tasks 2 e 4).

---

## Estrutura de arquivos

```
ROBOS/ferramentas/gerenciador/
  config.exemplo.toml          cadastro + parâmetros
  gerente/__init__.py
  gerente/__main__.py          python -m gerente --config <arquivo>
  gerente/config.py            Config, Robo, carregar_config
  gerente/controle.py          escrita atômica, ctl, STOP, heartbeat
  gerente/estado.py            StatusRobo, Conta, leitura e validação
  gerente/risco.py             regra B (puro)
  gerente/nucleo.py            classe Gerente (ciclo, pedidos, persistência)
  gerente/servidor.py          http.server + API JSON
  gerente/web/painel.html      tela (painel único v2, só o que a fase 1 tem)
  tests/test_config.py  test_controle.py  test_estado.py  test_risco.py  test_nucleo.py  test_servidor.py
  instalar_tarefa.ps1          cria tarefa no Agendador do Windows (logon)

ROBOS/GERENCIAVEIS/
  BASE/            cópia de HOMOLOG/BASE + hook
  INCLUDES/        cópia de HOMOLOG/INCLUDES + gerenciavel.mqh (novo)
  CCI - v24/ DELTA - v23/ DELTA - v24/ QUEN - v34/ ROMEO - v13/   cópias + hooks
  TANGO - v3/      cópia (com a BASE própria dele) + hooks
MQL5/Services/ROBOS/GerenteExportador.mq5
MQL5/Scripts/ROBOS_testes/TesteGerenciavel.mq5
```

Rodar testes Python: `cd ROBOS/ferramentas/gerenciador; python -m pytest -q` (sem `-I`).

---

### Task 1: Configuração e cadastro (Python)

**Files:**
- Create: `ferramentas/gerenciador/gerente/__init__.py` (vazio), `gerente/config.py`, `config.exemplo.toml`
- Test: `ferramentas/gerenciador/tests/test_config.py`

**Interfaces:**
- Produces:
  - `@dataclass(frozen=True) class Robo: nome: str; magic: int; stop_diario: float`
  - `@dataclass(frozen=True) class Config: papel: str; login: int; capital: float; risco_max_pct: float; max_robos: int; porta: int; pasta_common: Path; pasta_dados: Path; heartbeat_intervalo_s: int; status_max_idade_s: int; robos: tuple[Robo, ...]` com propriedades `pasta_troca -> Path` (= `pasta_common / "GERENCIADOR" / str(login)`) e `limite_risco -> float` (= `capital * risco_max_pct`).
  - `def carregar_config(caminho: Path) -> Config`

- [ ] **Step 1: Write the failing tests**

```python
def test_carrega_exemplo_com_seis_robos(tmp_path):
    cfg = carregar_config(Path("config.exemplo.toml"))
    assert [r.magic for r in cfg.robos] == [3024, 4023, 4024, 16034, 17013, 2003]
    assert {r.magic: r.stop_diario for r in cfg.robos}[17013] == 109
    assert cfg.limite_risco == pytest.approx(1430.0)
    assert cfg.max_robos == 4 and cfg.papel == "LAB"

def test_pasta_common_vazia_usa_appdata(tmp_path, monkeypatch):
    monkeypatch.setenv("APPDATA", str(tmp_path))
    cfg = carregar_config(_toml(tmp_path, pasta_common=""))
    assert cfg.pasta_troca == tmp_path / "MetaQuotes/Terminal/Common/Files/GERENCIADOR" / str(cfg.login)

def test_magic_duplicado_falha(tmp_path):
    with pytest.raises(ValueError, match="magic duplicado"):
        carregar_config(_toml(tmp_path, robos=[("A", 1, 100), ("B", 1, 100)]))

def test_papel_invalido_falha(tmp_path):
    with pytest.raises(ValueError, match="papel"):
        carregar_config(_toml(tmp_path, papel="XYZ"))
```
(`_toml` é helper do próprio teste que grava um TOML mínimo.)

- [ ] **Step 2:** `python -m pytest tests/test_config.py -q` → FAIL (módulo inexistente).
- [ ] **Step 3: Implement `carregar_config` and `config.exemplo.toml`.** `tomllib`; chaves do TOML com os mesmos nomes dos campos; robôs em `[[robo]]` (`nome`, `magic`, `stop_diario`). Exemplo: `papel="LAB"`, `login=516479991`, `capital=2600.0`, `risco_max_pct=0.55`, `max_robos=4`, `porta=8765`, `pasta_common=""`, `pasta_dados="dados"` (relativo ao arquivo de config), `heartbeat_intervalo_s=5`, `status_max_idade_s=180`, e os 6 robôs das Global Constraints com nomes "CCI v24", "DELTA v23", "DELTA v24", "QUEN v34", "ROMEO v13", "TANGO v3". Erros: `papel` ∉ {LAB, PROD}, magic duplicado, `stop_diario < 0`, `max_robos < 1`, `0 < risco_max_pct <= 1`.
- [ ] **Step 4:** `python -m pytest tests/test_config.py -q` → PASS.
- [ ] **Step 5: Commit** `feat(gerenciador): config e cadastro de robos`.

---

### Task 2: Arquivos de troca — controle e leitura de status/conta (Python)

**Files:**
- Create: `gerente/controle.py`, `gerente/estado.py`
- Test: `tests/test_controle.py`, `tests/test_estado.py`

**Interfaces:**
- Consumes: `Robo`, `Config` (Task 1).
- Produces (`controle.py`):
  - `def escrever_atomico(caminho: Path, texto: str) -> None` (ASCII; grava `<nome>.tmp` e `os.replace`)
  - `def escrever_ctl(pasta: Path, magic: int, ligado: bool, motivo: str, seq: int, hoje: date, agora_utc: float) -> None`
  - `def definir_stop(pasta: Path, ativo: bool) -> None`; `def stop_ativo(pasta: Path) -> bool`
  - `def escrever_heartbeat(pasta: Path, agora_utc: float) -> None`
- Produces (`estado.py`):
  - `@dataclass class StatusRobo: magic: int; programa: str; caminho: str; stop_diario: float; pl_realizado: float; pl_aberto: float; posicoes: int; pendentes: int; pode_entrar: bool; motivo_bloqueio: str; stop_atingido: bool; ts: float` com propriedade `pl_dia = pl_realizado + pl_aberto`
  - `@dataclass class Conta: login: int; saldo: float; patrimonio: float; margem: float; ts: float; pl_dia_por_magic: dict[int, float]; magics_com_posicao: set[int]`
  - `def ler_status(pasta: Path, magic: int) -> StatusRobo | None`
  - `def ler_conta(pasta: Path) -> Conta | None`
  - `def validar(robo: Robo, st: StatusRobo | None, agora_utc: float, max_idade_s: int) -> tuple[bool, str]` — motivos: `"sem status"`, `"status velho"`, `"fora de GERENCIAVEIS"`, `"stop diferente do cadastro"`, `""` quando válido.

Formatos exatos:
- `ctl_<magic>.txt`: linhas `data=AAAA-MM-DD`, `estado=LIGADO|DESLIGADO`, `motivo=<texto ASCII sem quebra de linha>`, `seq=<int>`, `ts=<epoch utc int>`.
- `heartbeat.txt`: `<epoch utc int>`.
- `status_<magic>.json`: `{"magic","programa","caminho","stop_diario","pl_realizado","pl_aberto","posicoes","pendentes","pode_entrar","motivo_bloqueio","stop_atingido","ts"}`.
- `conta.json`: `{"login","servidor","saldo","patrimonio","margem","ts","posicoes":[{"magic","simbolo","tipo","volume","lucro"}],"deals_hoje":[{"magic","lucro","hora"}]}`; `pl_dia_por_magic` = soma dos `lucro` de `deals_hoje` + `posicoes` por magic.

- [ ] **Step 1: Write the failing tests**

```python
def test_ctl_formato_exato(tmp_path):
    escrever_ctl(tmp_path, 3024, True, "manual", 7, date(2026, 10, 29), 1793260000.4)
    assert (tmp_path / "ctl_3024.txt").read_text() == \
        "data=2026-10-29\nestado=LIGADO\nmotivo=manual\nseq=7\nts=1793260000\n"
    assert not list(tmp_path.glob("*.tmp"))

def test_motivo_com_quebra_e_acento_vira_ascii_uma_linha(tmp_path):
    escrever_ctl(tmp_path, 1, False, "risco\nacima 55% é", 1, date(2026, 10, 29), 0)
    assert "motivo=risco acima 55% e\n" in (tmp_path / "ctl_1.txt").read_text()

def test_stop_liga_e_desliga(tmp_path):
    definir_stop(tmp_path, True); assert stop_ativo(tmp_path)
    definir_stop(tmp_path, False); assert not stop_ativo(tmp_path)

def test_status_malformado_vira_none(tmp_path):
    (tmp_path / "status_3024.json").write_text('{"magic": 3024, "pl_rea')
    assert ler_status(tmp_path, 3024) is None

def test_conta_soma_pl_por_magic(tmp_path):  # deals_hoje -30 e +10, posição aberta -5 do 3024
    assert ler_conta(tmp_path).pl_dia_por_magic[3024] == pytest.approx(-25.0)

def test_validar_caminho_fora_de_gerenciaveis():
    st = _status(caminho=r"...\ROBOS\HOMOLOG\CCI - v24\estrategia\CCI.ex5")
    assert validar(Robo("CCI v24", 3024, 100), st, st.ts, 180) == (False, "fora de GERENCIAVEIS")

def test_validar_stop_divergente():
    st = _status(stop_diario=250)
    assert validar(Robo("CCI v24", 3024, 100), st, st.ts, 180) == (False, "stop diferente do cadastro")

def test_validar_status_velho():
    st = _status(ts=1000)
    assert validar(Robo("CCI v24", 3024, 100), st, 1000 + 181, 180) == (False, "status velho")
```

- [ ] **Step 2:** `python -m pytest tests/test_controle.py tests/test_estado.py -q` → FAIL.
- [ ] **Step 3: Implement `controle.py` and `estado.py`.** Motivo: `unicodedata.normalize("NFKD")` + descartar não-ASCII + trocar `\r\n` por espaço. Caminho válido = contém `\GERENCIAVEIS\` (case-insensitive). Leitura de JSON tolerante: qualquer exceção → `None`. Criar a pasta de troca se não existir.
- [ ] **Step 4:** mesmos testes → PASS.
- [ ] **Step 5: Commit** `feat(gerenciador): arquivos de troca`.

---

### Task 3: Regra de risco B (Python, puro)

**Files:**
- Create: `gerente/risco.py`
- Test: `tests/test_risco.py`

**Interfaces:**
- Consumes: `Config` (Task 1).
- Produces:
  - `@dataclass(frozen=True) class ItemRisco: magic: int; ligado: bool; stop: float; pl_dia: float`
  - `def orcamento_usado(itens: list[ItemRisco]) -> float`
  - `def pode_ligar(itens: list[ItemRisco], magic: int, cfg: Config) -> tuple[bool, str]` — motivos `"maximo de robos"`, `"risco acima de 55%"`.
  - `def quem_desligar(itens: list[ItemRisco], ordem_ligacao: list[int], cfg: Config) -> list[int]`

Fórmula (spec seção 10): `perda_i = max(0, -pl_dia_i)`. Ligado contribui `max(stop_i, perda_i)`; desligado contribui `perda_i`. `orcamento_usado = soma`. `pode_ligar`: nº de ligados < `max_robos` e `orcamento_usado` com o robô como ligado ≤ `cfg.limite_risco`. `quem_desligar`: enquanto o orçamento > limite, desliga o ligado mais recente de `ordem_ligacao` (na fase 1 não há score); devolve na ordem em que desligou.

- [ ] **Step 1: Write the failing tests**

```python
def test_seis_ligados_sem_perda_soma_stops():
    itens = [ItemRisco(m, True, s, 0) for m, s in STOPS]  # 100,250,250,130,109,250
    assert orcamento_usado(itens) == pytest.approx(1089.0)

def test_desligado_com_posicao_ainda_conta_perda():
    itens = [ItemRisco(1, False, 250, -300.0), ItemRisco(2, True, 250, 0)]
    assert orcamento_usado(itens) == pytest.approx(550.0)

def test_lucro_de_um_nao_compensa_perda_de_outro():
    itens = [ItemRisco(1, True, 100, +500.0), ItemRisco(2, True, 100, -150.0)]
    assert orcamento_usado(itens) == pytest.approx(250.0)

def test_pode_ligar_recusa_quinto_com_max_4(cfg):
    itens = [ItemRisco(m, True, 100, 0) for m in (1, 2, 3, 4)] + [ItemRisco(5, False, 100, 0)]
    assert pode_ligar(itens, 5, cfg) == (False, "maximo de robos")

def test_pode_ligar_recusa_acima_de_1430(cfg):
    itens = [ItemRisco(1, True, 250, -1200.0), ItemRisco(2, False, 250, 0)]
    assert pode_ligar(itens, 2, cfg) == (False, "risco acima de 55%")

def test_quem_desligar_tira_o_mais_recente_ate_caber(cfg):
    itens = [ItemRisco(1, True, 250, -900.0), ItemRisco(2, True, 250, 0), ItemRisco(3, True, 250, 0)]
    assert quem_desligar(itens, [1, 2, 3], cfg) == [3]
```

- [ ] **Step 2:** `python -m pytest tests/test_risco.py -q` → FAIL.
- [ ] **Step 3: Implement `risco.py`.**
- [ ] **Step 4:** → PASS.
- [ ] **Step 5: Commit** `feat(gerenciador): regra de risco B`.

---

### Task 4: Núcleo do gerenciador (Python)

**Files:**
- Create: `gerente/nucleo.py`
- Test: `tests/test_nucleo.py`

**Interfaces:**
- Consumes: Tasks 1–3.
- Produces:
  - `class Gerente:`
    - `__init__(self, cfg: Config, relogio: Callable[[], datetime] = datetime.now, relogio_utc: Callable[[], float] = time.time)`
    - `ciclo(self) -> None` — lê `conta.json` e status, valida, aplica risco, escreve `ctl_*`, heartbeat, atualiza alarmes; regrava todos os `ctl` quando a data local muda.
    - `pedir_ligar(self, magic: int) -> tuple[bool, str]`; `pedir_desligar(self, magic: int) -> None`
    - `parar_tudo(self) -> None`; `retomar(self) -> None`
    - `atualizar(self) -> None` (fase 1: executa `ciclo()` na hora)
    - `instantaneo(self) -> dict` com chaves `agora`, `parado`, `limite`, `usado`, `max_robos`, `ligados`, `robos` (lista de `{nome, magic, desejado, efetivo, valido, motivo, stop, pl_dia, posicoes, pendentes, stop_atingido}`), `alarmes` (lista de str), `conta` (saldo/patrimônio/ts ou None).
- Persistência em `cfg.pasta_dados / "estado_gerente.json"`: `{"desejado": {"<magic>": bool}, "ordem": [magics], "seq": int}`. Ao iniciar, carrega; arquivo ausente ou corrompido = todos desligados. Parar tudo persiste via arquivo `STOP` (sobrevive a reinício).

Regras do ciclo:
0. `ItemRisco` de cada robô do cadastro: `stop` = `Robo.stop_diario`; `pl_dia` = `StatusRobo.pl_dia` se o status for válido, senão `Conta.pl_dia_por_magic.get(magic, 0.0)` (sem conta: 0.0); `ligado` = efetivo do ciclo anterior.
1. Robô efetivamente ligado = desejado **e** válido (`validar`) **e** não `stop_atingido` **e** cabe no risco (aplica `quem_desligar`; os desligados pelo risco viram `desejado=False` com motivo `"risco acima de 55%"`).
2. Escreve `ctl` para todos os robôs do cadastro em todo ciclo em que algo mudar e, obrigatoriamente, na primeira execução do dia (data local ≠ data do último `ctl` escrito), mantendo a última escolha (`desejado`).
3. Heartbeat a cada `heartbeat_intervalo_s`.
4. Alarmes: robô desejado e inválido (com o motivo); magic do cadastro com posição em `conta.json` e sem status válido → `"instancia fora do gerenciador: <magic>"`; `conta.json` ausente ou com `ts` mais velho que `status_max_idade_s` → `"exportador parado"`.

- [ ] **Step 1: Write the failing tests** (usam `tmp_path` como `pasta_common`/`pasta_dados`, relógios injetados e status/conta falsos escritos por helper)

```python
def test_ligar_valido_escreve_ctl_ligado(g): ...
    # pedir_ligar(3024) -> (True, ""), ciclo(); ctl_3024 tem estado=LIGADO
def test_ligar_robo_sem_status_fica_desligado_com_alarme(g): ...
    # pedir_ligar ok, mas efetivo False, ctl DESLIGADO, alarme contém "sem status"
def test_parar_tudo_cria_stop_e_retomar_remove(g): ...
def test_risco_estoura_desliga_mais_recente(g): ...
    # 3 ligados de 250; status do primeiro com pl -900 -> último ligado vira DESLIGADO, motivo "risco acima de 55%"
def test_virada_de_dia_regrava_ctl_com_ultima_escolha(g): ...
    # relógio 28/10 23:59 -> ciclo; relógio 29/10 00:00 -> ciclo; ctl_3024 tem data=2026-10-29 e estado=LIGADO
def test_escolha_sobrevive_reinicio(tmp_path): ...
    # Gerente A liga 3024; Gerente B novo com mesma config -> desejado[3024] True
def test_estado_corrompido_comeca_tudo_desligado(tmp_path): ...
def test_alarme_magic_sem_status(g): ...
    # conta.json com posição magic 4023 e sem status_4023 -> "instancia fora do gerenciador: 4023"
def test_stop_atingido_nao_religa(g): ...
    # status 3024 stop_atingido True -> efetivo False mesmo com desejado True
```

- [ ] **Step 2:** `python -m pytest tests/test_nucleo.py -q` → FAIL.
- [ ] **Step 3: Implement `Gerente` in `nucleo.py`.** Um `threading.Lock` interno protege todos os métodos públicos (o servidor e o laço chamam de threads diferentes).
- [ ] **Step 4:** → PASS; rodar a suíte toda `python -m pytest -q` → PASS.
- [ ] **Step 5: Commit** `feat(gerenciador): nucleo com ciclo, pedidos e persistencia`.

---

### Task 5: Servidor, painel e inicialização (Python)

**Files:**
- Create: `gerente/servidor.py`, `gerente/web/painel.html`, `gerente/__main__.py`, `instalar_tarefa.ps1`
- Test: `tests/test_servidor.py`

**Interfaces:**
- Consumes: `Gerente` (Task 4).
- Produces:
  - `def criar_servidor(gerente: Gerente, porta: int) -> ThreadingHTTPServer` (escuta só em `127.0.0.1`)
  - API: `GET /` → painel; `GET /api/estado` → `gerente.instantaneo()`; `POST /api/robo/<magic>/ligar` → `{"ok": bool, "motivo": str}`; `POST /api/robo/<magic>/desligar`; `POST /api/parar`; `POST /api/retomar`; `POST /api/atualizar`. Magic fora do cadastro → 404.
  - `__main__`: `python -m gerente --config <toml>`; carrega config, cria `Gerente`, thread com `ciclo()` a cada 2 s (exceção no ciclo é registrada em log e o laço continua), sobe o servidor, abre o navegador em `http://127.0.0.1:<porta>/`. Log em `pasta_dados/gerente.log`.

Painel (modelo aprovado `tela-principal-v2.html`, só o que a fase 1 tem): cabeçalho com data/hora, **⟳ Atualizar decisão**, **■ Parar tudo** (vira **▶ Retomar** quando parado, com faixa vermelha "PARADO — nenhuma entrada nova"); barra de risco `usado / limite` com robôs ligados `n / max`; tabela de robôs (nome, estado efetivo, motivo, stop, P/L do dia, posições, botão Ligar/Desligar); lista de alarmes em vermelho; bloco "📦 Pacote" visível com o texto "fase 2" e botões desabilitados. Atualiza via `fetch('/api/estado')` a cada 2 s. Recusa de `ligar` mostra o motivo.

- [ ] **Step 1: Write the failing tests** (servidor em thread com porta 0 e `Gerente` sobre `tmp_path`)

```python
def test_estado_responde_json_com_seis_robos(srv): assert len(get("/api/estado")["robos"]) == 6
def test_ligar_magic_desconhecido_404(srv): assert post("/api/robo/999/ligar").status == 404
def test_parar_e_retomar(srv): post("/api/parar"); assert get("/api/estado")["parado"] is True
def test_painel_html_tem_botoes(srv): html = get_text("/"); assert "Parar tudo" in html and "Atualizar" in html
def test_so_escuta_localhost(srv): assert srv.server_address[0] == "127.0.0.1"
```

- [ ] **Step 2:** `python -m pytest tests/test_servidor.py -q` → FAIL.
- [ ] **Step 3: Implement servidor, painel, `__main__` e `instalar_tarefa.ps1`.** O `.ps1` (ASCII) registra com `Register-ScheduledTask` uma tarefa "GerenciadorRobos" no logon do usuário executando `pythonw -m gerente --config <caminho absoluto>` com diretório de trabalho `ferramentas\gerenciador`.
- [ ] **Step 4:** → PASS; suíte toda → PASS. Rodar `python -m gerente --config config.exemplo.toml` e abrir o painel: carrega, mostra os 6 robôs "sem status" e o alarme "exportador parado".
- [ ] **Step 5: Commit** `feat(gerenciador): servidor e painel`.

---

### Task 5b: Conta pelo MCP do MetaTrader + cache (Python) — acrescentada em 28/10 a pedido do usuário

O usuário pediu que os dados da conta (demo e produção) também venham do servidor MCP nativo do MT5 (`http://127.0.0.1:22346/mcp`, JSON-RPC com `Authorization: Bearer`). Ordem das fontes da conta: **MCP → `conta.json` do exportador → último valor do cache** (cache permanente, nunca expira).

**Files:**
- Create: `gerente/fonte_mcp.py`, `gerente/cache.py`
- Modify: `gerente/config.py` (+ `mcp_url: str`, `mcp_token_env: str`, padrões `"http://127.0.0.1:22346/mcp"` e `"MT5_MCP_TOKEN"`; `mcp_url=""` desliga), `gerente/nucleo.py` (parâmetro `fonte_conta`), `gerente/__main__.py`, `config.exemplo.toml`
- Test: `tests/test_fonte_mcp.py`, `tests/test_cache.py`, ajustes em `tests/test_nucleo.py`

**Interfaces:**
- `FERRAMENTAS_LEITURA = {"get_trading_account_info", "get_trading_open_positions", "get_trading_history_orders", "economic_calendar_list_values", "economic_calendar_get_event_by_id", "get_chart_history"}`
- `class ClienteMcp: __init__(self, url: str, token: str, timeout_s: float = 5.0)`; `chamar(self, nome: str, args: dict) -> dict` — recusa (`ValueError`) qualquer ferramenta fora de `FERRAMENTAS_LEITURA` (o gerenciador nunca envia ordens pelo MCP); devolve o JSON de `content[0].text`.
- `def conta_de_respostas(info: dict, abertas: dict, historico: dict, ts: float) -> Conta` (puro): `login` de `account.login`, `saldo`=`balance`, `patrimonio`=`equity`, `margem`=`margin`; `pl_dia_por_magic` = soma de `profit` dos `deals` + `profit` das `positions` por `magic_number`; `magics_com_posicao` = magics das `positions`.
- `def conta_via_mcp(cliente: ClienteMcp, agora_local: datetime, agora_utc: float) -> Conta` — deals de hoje 00:00 até agora (horário local do terminal, sem fuso).
- `class Cache: __init__(self, pasta: Path)`; `gravar(self, fonte: str, valor: dict, ts: float) -> None`; `ler(self, fonte: str) -> tuple[dict, float] | None` (arquivo `pasta/cache_<fonte>.json`, atômico, sem expiração).
- `Gerente(..., fonte_conta: Callable[[], Conta | None] | None = None)`: no ciclo, conta = `fonte_conta()` (exceção = None) → senão `ler_conta(pasta_troca)` (se `ts` recente) → senão cache; conta obtida de fonte viva é gravada no cache. `instantaneo()["conta"]` ganha `fonte` (`"mcp"`, `"exportador"`, `"cache"`) e `idade_s`. Alarme `"conta sem dados recentes"` quando a conta veio do cache ou não existe (substitui `"exportador parado"`).

- [ ] Testes: `test_recusa_ferramenta_de_ordem` (`trade_send_market_order` → ValueError sem fazer requisição); `test_conta_de_respostas_soma_deals_e_posicoes` (fixture com o formato real: deals 16033 in 0 / out −40, posição 4022 +56); `test_cache_grava_e_le_sem_expirar`; `test_cache_corrompido_vira_none`; `test_nucleo_usa_mcp_primeiro`; `test_nucleo_cai_para_exportador_quando_mcp_falha`; `test_nucleo_usa_cache_quando_tudo_falha` (alarme "conta sem dados recentes", fonte "cache").
- [ ] Rodar → FAIL; implementar; rodar suíte → PASS.
- [ ] Smoke real: `ClienteMcp` contra o terminal desta máquina devolve `login=516479991` e magics da demo.

---

### Task 6: `gerenciavel.mqh` — funções puras e teste (MQL5)

**Files:**
- Create: `GERENCIAVEIS/INCLUDES/gerenciavel.mqh` (pasta GERENCIAVEIS criada aqui; `INCLUDES/` copiada da HOMOLOG)
- Test: `MQL5/Scripts/ROBOS_testes/TesteGerenciavel.mq5` (padrão do `TesteMarkov.mq5`: `Checa(bool ok, string nome)` imprime PASS/FAIL e conta falhas; no fim `TESTE_GERENCIAVEL falhas=N`)

**Interfaces:**
- Produces:
  - `struct GerCtl { string data; bool ligado; string motivo; long seq; long ts; };`
  - `bool GerParseCtl(const string conteudo, GerCtl &ctl)` — exige `data` (formato AAAA-MM-DD) e `estado` (LIGADO|DESLIGADO); senão `false`.
  - `bool GerDecidePodeEntrar(const bool ctlOk, const GerCtl &ctl, const string hoje, const long agoraUtc, const long heartbeatUtc, const bool stopGlobal, const bool stopDiario, const bool emTester, string &motivo)` — ordem: `stopDiario` → false `"stop_diario"`; `emTester` → true; `stopGlobal` → `"parar_tudo"`; `!ctlOk` → `"sem_controle"`; `ctl.data != hoje` → `"controle_de_outro_dia"`; `agoraUtc - heartbeatUtc > 600` → `"gerente_parado"`; `!ctl.ligado` → `"desligado"`; senão true com motivo `""`.
  - `bool GerStopAtingido(const double plRealizado, const double plAberto, const double limite)` — `limite <= 0` → false; senão `plRealizado + plAberto <= -limite`.

- [ ] **Step 1: Write the failing test** `TesteGerenciavel.mq5` com os casos: `ctl_ok` (texto exato do formato da Task 2 → ligado, data, seq 7); `ctl_lixo` (`"xx"` → false); `ctl_sem_estado`; `decide_ligado` (tudo ok → true); `stop_diario_vence_tester` (stopDiario + emTester → false); `tester_ignora_ctl` (ctlOk=false, emTester → true); `parar_tudo`; `sem_controle`; `outro_dia`; `heartbeat_velho` (agora − hb = 601 → `"gerente_parado"`); `heartbeat_600_ok`; `desligado`; `stop_0_desliga` (limite 0 → false); `stop_exato` (−100 com limite 100 → true); `stop_conta_aberto` (realizado −60, aberto −41, limite 100 → true).
- [ ] **Step 2:** compilar o script (PowerShell, CLI) → erro de include inexistente.
- [ ] **Step 3: Implement as três funções e a struct em `gerenciavel.mqh`.**
- [ ] **Step 4:** compilar sem erros; executar o script num gráfico (ou pelo MCP, se houver ferramenta de script) e conferir no log Experts `TESTE_GERENCIAVEL falhas=0`.
- [ ] **Step 5: Commit** `feat(gerenciaveis): funcoes puras da trava e do stop`.

---

### Task 7: `CGerente` em tempo de execução (MQL5)

**Files:**
- Modify: `GERENCIAVEIS/INCLUDES/gerenciavel.mqh`

**Interfaces:**
- Consumes: funções da Task 6; formatos de arquivo da Task 2.
- Produces (globais usados pelas Tasks 8–9):
  - `void GerenteInit(const ulong magic, const double stopDiario, const string nome)`
  - `void GerenteOnTick()` — chamado no início do `OnTick` e no `OnTimer` de cada robô.
  - `bool GerentePodeEntrar()` — sem `GerenteInit`: `true` no tester, `false` ao vivo (com log `[GERENTE] nao inicializado`).

Comportamento:
- Reavalia no máximo 1×/s: lê `ctl_<magic>.txt`, `STOP`, `heartbeat.txt` (FILE_COMMON, `FILE_TXT|FILE_ANSI|FILE_SHARE_READ|FILE_SHARE_WRITE`), data local `TimeLocal()` como `AAAA-MM-DD`, `agoraUtc = TimeGMT()`.
- P/L do dia do magic: `HistorySelect(início do dia local, agora)` somando `DEAL_PROFIT + DEAL_SWAP + DEAL_COMMISSION` dos deals do magic; aberto = soma de `POSITION_PROFIT + POSITION_SWAP` das posições do magic.
- Stop atingido (primeira vez no dia): log `[GERENTE] stop diario atingido`, cancela pendentes do magic, fecha posições do magic (CTrade próprio com o magic), mantém bloqueado até a data local mudar.
- Transição de "pode" para "não pode" (qualquer motivo) e enquanto bloqueado: cancela pendentes do magic; não mexe em posições (exceto no stop).
- Status a cada 10 s, só ao vivo: `status_<magic>.json` atômico com os campos da Task 2; `caminho = MQLInfoString(MQL_PROGRAM_PATH)`, `programa = nome`.
- Tester: não lê nem grava arquivos; só aplica o stop diário.

- [ ] **Step 1: Implementar `CGerente` e as três funções globais.** A parte de tempo de execução depende de conta, arquivos e tester; ela é verificada pela compilação aqui e pelo smoke da Task 10 (Step 4), não por script.
- [ ] **Step 2:** compilar o `TesteGerenciavel.mq5` de novo (inclui o arquivo inteiro) → 0 erros e `TESTE_GERENCIAVEL falhas=0`.
- [ ] **Step 3: Commit** `feat(gerenciaveis): CGerente com stop, pendentes e status`.

---

### Task 8: Cópias em GERENCIAVEIS com os hooks (MQL5)

**Files:**
- Create (cópias da HOMOLOG): `GERENCIAVEIS/BASE/*`, `GERENCIAVEIS/{CCI - v24, DELTA - v23, DELTA - v24, QUEN - v34, ROMEO - v13, TANGO - v3}/**` (inclui `TANGO - v3/BASE/`, `CCI - v24/estrategia/filtro_externo.mqh`, `configs/`)
- Modify: `GERENCIAVEIS/BASE/base.bot.mqh` e `GERENCIAVEIS/TANGO - v3/BASE/base.bot.mqh` — `#include` do `gerenciavel.mqh` (`"./../INCLUDES/gerenciavel.mqh"` e `"./../../INCLUDES/gerenciavel.mqh"`) e, na primeira linha de `novaCompra`, `novaVenda`, `novaCompraStop`, `novaVendaStop`: `if(!GerentePodeEntrar()) return 0;`
- Modify: `GERENCIAVEIS/DELTA - v2{3,4}/estrategia/DELTA.mq5` — antes de montar o `MqlTradeRequest` do `TRADE_ACTION_PENDING` (~linha 296): `if(!GerentePodeEntrar()) return;`
- Modify: `GERENCIAVEIS/TANGO - v3/estrategia/TANGO.mq5` — junto dos dois `if(m_bot.pulaOrdem()) return;` antes de `m_trade.Buy/Sell` (~linhas 590 e 647): `if(!GerentePodeEntrar()) return;`
- Modify: os 6 `.mq5` — input `input double InpStopDiarioGerente = <stop da Global Constraints>; // Gerenciador: stop diario em R$ contando resultado aberto (0 = desliga)`; no `OnInit`, depois de criar `m_bot`: `GerenteInit(<magic do robô>, InpStopDiarioGerente, "<NOME vXX>");`; primeira linha do `OnTick` e do `OnTimer`: `GerenteOnTick();` (no ROMEO, antes do `if(calculaContratos)`).
- Modify: os 6 `configs/1/config.set` — linha `InpStopDiarioGerente=<valor>`, preservando a codificação original do arquivo (UTF-8 com CRLF).

- [ ] **Step 1:** Copiar as pastas; conferir que os `.mq5` copiados são idênticos aos da HOMOLOG (hash) antes de editar.
- [ ] **Step 2:** Aplicar os hooks e inputs.
- [ ] **Step 3: Verificação de cobertura das entradas.** `rg -n "OrderSend\(|m_trade\.(Buy|Sell|BuyLimit|SellLimit|BuyStop|SellStop|OrderOpen|PositionOpen)\(" GERENCIAVEIS` → toda ocorrência que abre posição/pendente tem `GerentePodeEntrar()` no mesmo bloco ou está dentro das 4 funções da BASE. Listar o resultado no relatório da tarefa.
- [ ] **Step 4:** Compilar os 6 robôs pelo PowerShell → 0 erros, 0 warnings novos em relação à HOMOLOG.
- [ ] **Step 5: Commit** `feat(gerenciaveis): copias da HOMOLOG com trava e stop do gerente`.

---

### Task 9: Serviço exportador (MQL5)

**Files:**
- Create: `MQL5/Services/ROBOS/GerenteExportador.mq5` (`#property service`)

**Interfaces:**
- Produces: `conta.json` (formato da Task 2) a cada 2 s; `calendario.json` a cada 5 min: `{"ts", "eventos":[{"hora_local","moeda","importancia","nome"}]}` com eventos de hoje e amanhã, moedas BRL e USD, importância média e alta (`CalendarValueHistory` + `CalendarEventById`); `d1.json` a cada 5 min: `{"ts","WIN":[{"data","abertura","maxima","minima","fechamento"}],"WDO":[...]}` com as últimas 30 barras D1. Inputs: `InpSimboloWIN = "WIN$"`, `InpSimboloWDO = "WDO$"`. Pasta = `GERENCIADOR\<login>\` (FILE_COMMON), escrita atômica.

- [ ] **Step 1:** Implementar o serviço.
- [ ] **Step 2:** Compilar → 0 erros. Iniciar o serviço no terminal (Navegador → Serviços → Adicionar); conferir em 10 s que `conta.json` existe, `login` = 516479991 e `posicoes`/`deals_hoje` trazem os magics da demo; `calendario.json` e `d1.json` em até 5 min.
- [ ] **Step 3:** Com o Python (Task 5) rodando, o alarme "exportador parado" some.
- [ ] **Step 4: Commit** `feat(gerenciaveis): servico exportador de conta, calendario e D1`.

---

### Task 10: Regressão e smoke na demo

**Files:**
- Create: `GERENCIAVEIS/ferramentas/regressao_gerenciaveis.ps1` (ASCII; usa `c:\tmp\mt5mcp\mcp_call.ps1`), `GERENCIAVEIS/ferramentas/RESULTADO_REGRESSAO.txt`

- [ ] **Step 1:** Pedir ao usuário para reiniciar o terminal (binários novos em caminhos novos). Conferir com `get_expert_advisor_parameters` que o `size` de cada `.ex5` bate com o disco.
- [ ] **Step 2: Regressão.** Para cada robô, rodar HOMOLOG e GERENCIAVEIS com o mesmo set, `InpStopDiarioGerente=0`, depósito 2600: (a) WIN$ `m1 ohlc` 2026-01-02 → 2026-10-27; (b) WIN@R `real ticks` 2026-06-18 → 2026-10-27, conferindo `"symbol": "WIN@R"` no JSON. Critério: mesmo nº de deals e mesmo lucro líquido nas duas versões. Se o MCP recusar algum `.ex5`, rodar aquele caso no Strategy Tester manualmente e anotar.
- [ ] **Step 3: Efeito do stop.** Repetir (a) e (b) com o stop da Global Constraints e registrar a diferença de lucro, DD e nº de dias stopados em `RESULTADO_REGRESSAO.txt` (informativo, sem critério).
- [ ] **Step 4: Smoke ao vivo na demo, com magic de teste.** Adicionar ao cadastro de um config de teste o robô "CCI v24 SMOKE" magic 93024 stop 100; anexar o CCI v24 de GERENCIAVEIS num gráfico WIN com `magic_number=93024` (nunca 3024: a outra máquina roda o 3024 na mesma conta). Conferir, com o Python rodando: status aparece; Ligar → `ctl` LIGADO e `pode_entrar=true`; Desligar → pendentes do 93024 canceladas; Parar tudo → `motivo_bloqueio="parar_tudo"`; fechar o Python → em ≤ 600 s `motivo_bloqueio="gerente_parado"`. Registrar no `RESULTADO_REGRESSAO.txt`.
- [ ] **Step 5: Commit** `test(gerenciaveis): regressao e smoke da fase 1`.

---

## Fora desta fase (vão nos planos das fases 2–4)

Pacote (gerar/exportar/importar), classes de dia e decisão automática, cache permanente de todas as fontes (pacote, mercado, notícias, IA, `calendario.json`, `d1.json`, usando sempre a última informação disponível), internet, DeepSeek, bloqueio de evento, diário PROD→LAB e medição de vetos.
