//! Agente: junta configuração, estado, recompensa, tabela Q, política, arquivos, pausa e
//! pacote num objeto só, com comportamento por ambiente (§6.4, §6.5, §6.12).
//!
//! | Amb        | decide por            | ε                         | aprende em | grava    | pausa              |
//! |------------|-----------------------|---------------------------|------------|----------|--------------------|
//! | Otimizacao | backtest (só leitura) | 0                         | —          | nada     | nunca              |
//! | Aprender   | backtest              | eps_ini, offline+online   | backtest   | fechar() | se `pausa_aprender`|
//! | Treino     | backtest              | eps_ini, offline+online   | backtest   | salvar() | se `pausa_aprender`|
//! | Avaliar    | backtest ou combinada | `eps_forcado` se ≥ 0      | —          | nada     | memória            |
//! | Demo       | combinada             | eps_demo, online da demo  | demo       | demo     | se `pausa_ativa`   |
//! | Real       | combinada do pacote   | 0                         | —          | real     | se `pausa_ativa`   |

use crate::arquivo::{caminho_fonte, chave_valida, com_sufixo, gravar_atomico, io, ler, serializar, travar, ErroArq, Trava};
use crate::config::Config;
use crate::fonte::{EstadoFonte, Fonte, TradeLog};
use crate::pacote::{caminho_pacote, ler_pacote};
use crate::pausa;
use crate::politica::{epsilon, escolher, Rng};
use crate::recompensa::recompensa;
use crate::regime::{estado, regime, Obs, REGIME_CAOS};
use crate::tabela::{combinar, max_valido, Tabela, COMPRAR, MANTER, VENDER};
use std::path::{Path, PathBuf};
use std::time::SystemTime;

#[derive(Clone, Copy, PartialEq, Debug)]
pub enum Ambiente {
    Otimizacao = 0,
    Aprender = 1,
    Avaliar = 2,
    Demo = 3,
    Real = 4,
    /// Só pelo `qlearn treinar`.
    Treino = 5,
}

pub const AVISO_OK: f64 = 0.0;
pub const AVISO_OBS_INVALIDA: f64 = 1.0;
pub const AVISO_PAUSADO: f64 = 2.0;
pub const AVISO_RELEITURA_RECUSADA: f64 = 3.0;
/// Arquivo com hash de configuração diferente foi para `.bak`; o aprendizado começou do zero.
pub const AVISO_RECOMECOU: f64 = 4.0;

/// Cruza a fronteira DLL: só `f64`.
#[repr(C)]
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Decisao {
    pub acao: f64,
    pub regime: f64,
    pub estado: f64,
    pub exploracao: f64,
    pub mult_sl: f64,
    pub mult_tp: f64,
    pub mult_lote: f64,
    pub epsilon: f64,
    pub q_escolhida: f64,
    /// 0 ok, 1 obs inválida, 2 pausado, 3 releitura recusada, 4 recomeçou do zero (hash).
    pub aviso: f64,
}

/// Cruza a fronteira DLL: só `f64`.
#[repr(C)]
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Status {
    pub pausado: f64,
    pub motivo: f64,
    pub episodios_backtest: f64,
    pub episodios_demo: f64,
    pub epsilon: f64,
    pub geracao: f64,
    pub pacote_criado_em: f64,
    pub gravando: f64,
    /// 1 = `liberar_pausa` soltou uma pausa que existia ao abrir (a EA avisa para voltar o input).
    pub pausa_liberada: f64,
}

#[derive(Debug, PartialEq)]
pub enum ErroAgente {
    SemAprendizado,
    HashDiferente,
    Arquivo(ErroArq),
}

impl From<ErroArq> for ErroAgente {
    fn from(e: ErroArq) -> Self {
        ErroAgente::Arquivo(e)
    }
}

pub struct Agente {
    amb: Ambiente,
    c: Config,
    hash: u64,
    chave: String,
    /// Backtest em uso (no Real, o do pacote).
    bt: Option<EstadoFonte>,
    /// Demo em uso (no Real, a do pacote).
    dm: Option<EstadoFonte>,
    /// Só registro de trades e pausa: o `real` (Real) ou um log em memória (Avaliar).
    reg: Option<EstadoFonte>,
    /// Arquivo da fonte que grava (Aprender/Treino: backtest; Demo: demo; Real: real).
    caminho_grava: Option<PathBuf>,
    /// `Some` = esta instância grava.
    trava: Option<Trava>,
    /// Combinada (Avaliar/Demo/Real); refeita só quando `suja`.
    comb: Tabela,
    suja: bool,
    /// RNG dos ambientes que não aprendem.
    rng_mem: Rng,
    /// Passo a creditar na próxima barra: `(lado, estado, acao)`.
    pendente: Option<(u8, u8, u8)>,
    recompensa_pendente: Option<f64>,
    aviso_inicio: bool,
    /// Arquivo relido quando a data de modificação muda (Demo: backtest; Real: pacote).
    releitura: Option<(PathBuf, Option<SystemTime>)>,
    pacote_geracao: u64,
    pacote_criado_em: i64,
    /// `liberar_pausa` soltou uma pausa existente na abertura.
    pausa_liberada: bool,
    /// Contagem diária de entradas (só em memória; a EA reabastece com `definir_trades_hoje`).
    dia_atual: i64,
    entradas_hoje: u32,
    /// A última decisão foi uma entrada contada (para `acao_nao_executada` devolver a vaga).
    ultima_entrada: bool,
    /// Peso da próxima atualização do Q (alfa efetivo = `alfa * peso_aprendizado`); 1 = sem peso.
    peso_aprendizado: f64,
}

fn ligado(v: f64) -> bool {
    v >= 0.5
}

fn data_modificacao(p: &Path) -> Option<SystemTime> {
    std::fs::metadata(p).and_then(|m| m.modified()).ok()
}

fn finito(v: f64) -> f64 {
    if v.is_finite() {
        v
    } else {
        0.0
    }
}

/// Leitura sem trava de um arquivo opcional; hash diferente é erro.
fn ler_somente(caminho: &Path, hash: u64) -> Result<Option<EstadoFonte>, ErroAgente> {
    if !caminho.exists() {
        return Ok(None);
    }
    let e = ler(caminho)?;
    if e.hash != hash {
        return Err(ErroAgente::HashDiferente);
    }
    Ok(Some(e))
}

/// Trava (se livre) e lê a fonte que grava. Ausente → nova. Hash diferente → nova; com a trava,
/// o antigo vai para `.bak` e o terceiro campo é `true` (sem trava nada é renomeado: `false`).
/// Arquivo corrompido → erro (não apaga treino).
fn abrir_gravavel(
    caminho: &Path,
    fonte: Fonte,
    hash: u64,
    chave: &str,
    semente: u64,
) -> Result<(EstadoFonte, Option<Trava>, bool), ErroAgente> {
    let trava = match travar(caminho) {
        Ok(t) => Some(t),
        Err(ErroArq::Travado) => None,
        Err(e) => return Err(e.into()),
    };
    let novo = || EstadoFonte::novo(fonte, hash, chave, semente);
    if !caminho.exists() {
        return Ok((novo(), trava, false));
    }
    let e = ler(caminho)?;
    if e.hash == hash {
        return Ok((e, trava, false));
    }
    if trava.is_some() {
        let bak = com_sufixo(caminho, ".bak");
        if bak.exists() {
            std::fs::remove_file(&bak).map_err(io)?;
        }
        std::fs::rename(caminho, &bak).map_err(io)?;
    }
    let renomeou = trava.is_some();
    Ok((novo(), trava, renomeou))
}

pub fn abrir(pasta_dados: &Path, pasta_pacote: &Path, chave: &str, amb: Ambiente, c: Config) -> Result<Agente, ErroAgente> {
    if !chave_valida(chave) {
        return Err(ErroAgente::Arquivo(ErroArq::Conteudo(format!("chave invalida: {}", chave))));
    }
    let hash = c.hash();
    let semente = c.semente as u64;
    let mut ag = Agente {
        amb,
        c,
        hash,
        chave: chave.to_string(),
        bt: None,
        dm: None,
        reg: None,
        caminho_grava: None,
        trava: None,
        comb: Tabela::nova(),
        suja: true,
        rng_mem: Rng(semente),
        pendente: None,
        recompensa_pendente: None,
        aviso_inicio: false,
        releitura: None,
        pacote_geracao: 0,
        pacote_criado_em: 0,
        pausa_liberada: false,
        dia_atual: -1,
        entradas_hoje: 0,
        ultima_entrada: false,
        peso_aprendizado: 1.0,
    };
    let c_bt = caminho_fonte(pasta_dados, chave, Fonte::Backtest);
    let c_dm = caminho_fonte(pasta_dados, chave, Fonte::Demo);
    let c_rl = caminho_fonte(pasta_dados, chave, Fonte::Real);
    match amb {
        Ambiente::Otimizacao | Ambiente::Avaliar => {
            ag.bt = Some(ler_somente(&c_bt, hash)?.ok_or(ErroAgente::SemAprendizado)?);
            if amb == Ambiente::Avaliar {
                if ligado(c.tabela_avaliar) {
                    ag.dm = ler_somente(&c_dm, hash)?;
                }
                // log de trades e pausa só em memória
                ag.reg = Some(EstadoFonte::novo(Fonte::Backtest, hash, chave, semente));
            }
        }
        Ambiente::Aprender | Ambiente::Treino => {
            let (e, trava, recomecou) = abrir_gravavel(&c_bt, Fonte::Backtest, hash, chave, semente)?;
            ag.bt = Some(e);
            ag.trava = trava;
            ag.aviso_inicio = recomecou;
            ag.caminho_grava = Some(c_bt);
        }
        Ambiente::Demo => {
            let data = data_modificacao(&c_bt);
            ag.bt = ler_somente(&c_bt, hash)?;
            ag.releitura = Some((c_bt, data));
            let (e, trava, recomecou) = abrir_gravavel(&c_dm, Fonte::Demo, hash, chave, semente)?;
            ag.dm = Some(e);
            ag.trava = trava;
            ag.aviso_inicio = recomecou;
            ag.caminho_grava = Some(c_dm);
        }
        Ambiente::Real => {
            let pasta = if pasta_pacote.as_os_str().is_empty() { pasta_dados } else { pasta_pacote };
            let c_pk = caminho_pacote(pasta, chave);
            let data = data_modificacao(&c_pk);
            let p = ler_pacote(&c_pk).map_err(|_| ErroAgente::SemAprendizado)?;
            if p.chave != chave {
                return Err(ErroAgente::SemAprendizado);
            }
            if p.hash != hash {
                return Err(ErroAgente::HashDiferente);
            }
            ag.bt = Some(p.backtest);
            ag.dm = p.demo;
            ag.pacote_geracao = p.geracao;
            ag.pacote_criado_em = p.criado_em;
            ag.releitura = Some((c_pk, data));
            let (e, trava, recomecou) = abrir_gravavel(&c_rl, Fonte::Real, hash, chave, semente)?;
            ag.reg = Some(e);
            ag.trava = trava;
            ag.aviso_inicio = recomecou;
            ag.caminho_grava = Some(c_rl);
        }
    }
    if ligado(c.liberar_pausa) {
        if let Some(r) = ag.registro_mut() {
            // o log fica (auditoria); a pausa passa a olhar só os trades depois daqui
            let liberou = r.pausado;
            r.pausado = false;
            r.motivo_pausa = pausa::MOTIVO_NENHUM;
            r.trades_desde_liberacao = 0;
            ag.pausa_liberada = liberou;
        }
    }
    ag.refazer_combinada();
    Ok(ag)
}

impl Agente {
    /// Peso `w` da atualização do Q (crédito do passo anterior) feita na próxima `decidir`, e nas seguintes até nova chamada:
    /// alfa efetivo = `alfa * w`. `w` não finito ou fora de (0, 1] vale 1. Só afeta quem aprende.
    pub fn definir_peso_aprendizado(&mut self, w: f64) {
        self.peso_aprendizado = if w.is_finite() && w > 0.0 && w <= 1.0 { w } else { 1.0 };
    }

    fn aprende(&self) -> bool {
        matches!(self.amb, Ambiente::Aprender | Ambiente::Treino | Ambiente::Demo)
    }

    fn usa_combinada(&self) -> bool {
        matches!(self.amb, Ambiente::Avaliar | Ambiente::Demo | Ambiente::Real)
    }

    fn pausa_ligada(&self) -> bool {
        match self.amb {
            Ambiente::Otimizacao => false,
            Ambiente::Aprender | Ambiente::Treino => ligado(self.c.pausa_aprender),
            Ambiente::Avaliar | Ambiente::Demo | Ambiente::Real => ligado(self.c.pausa_ativa),
        }
    }

    /// Fonte do log de trades e da pausa (e, se há trava, a que é gravada).
    fn registro(&self) -> Option<&EstadoFonte> {
        match self.amb {
            Ambiente::Aprender | Ambiente::Treino => self.bt.as_ref(),
            Ambiente::Demo => self.dm.as_ref(),
            Ambiente::Avaliar | Ambiente::Real => self.reg.as_ref(),
            Ambiente::Otimizacao => None,
        }
    }

    fn registro_mut(&mut self) -> Option<&mut EstadoFonte> {
        match self.amb {
            Ambiente::Aprender | Ambiente::Treino => self.bt.as_mut(),
            Ambiente::Demo => self.dm.as_mut(),
            Ambiente::Avaliar | Ambiente::Real => self.reg.as_mut(),
            Ambiente::Otimizacao => None,
        }
    }

    /// Fonte cuja tabela aprende (Aprender/Treino: backtest; Demo: demo).
    fn aprendiz_mut(&mut self) -> Option<&mut EstadoFonte> {
        match self.amb {
            Ambiente::Aprender | Ambiente::Treino => self.bt.as_mut(),
            Ambiente::Demo => self.dm.as_mut(),
            _ => None,
        }
    }

    /// Tabela que decide e que dá o bootstrap.
    fn tabela_decisao(&self) -> &Tabela {
        if self.usa_combinada() {
            return &self.comb;
        }
        self.bt.as_ref().map(|e| &e.tabela).unwrap_or(&self.comb)
    }

    fn rng(&self) -> Rng {
        match self.amb {
            Ambiente::Aprender | Ambiente::Treino => self.bt.as_ref().map_or(self.rng_mem, |e| e.rng),
            Ambiente::Demo => self.dm.as_ref().map_or(self.rng_mem, |e| e.rng),
            _ => self.rng_mem,
        }
    }

    fn guardar_rng(&mut self, r: Rng) {
        let amb = self.amb;
        match amb {
            Ambiente::Aprender | Ambiente::Treino | Ambiente::Demo => {
                if let Some(e) = self.aprendiz_mut() {
                    e.rng = r;
                }
            }
            _ => self.rng_mem = r,
        }
    }

    fn eps_efetivo(&self) -> f64 {
        let c = &self.c;
        match self.amb {
            Ambiente::Aprender | Ambiente::Treino => self.bt.as_ref().map_or(0.0, |e| {
                epsilon(c.eps_ini, c.eps_min, c.eps_decai, e.episodios_offline.saturating_add(e.episodios_online))
            }),
            Ambiente::Demo => {
                self.dm.as_ref().map_or(0.0, |e| epsilon(c.eps_demo, c.eps_min, c.eps_decai, e.episodios_online))
            }
            Ambiente::Avaliar => {
                if c.eps_forcado >= 0.0 {
                    c.eps_forcado
                } else {
                    0.0
                }
            }
            Ambiente::Otimizacao | Ambiente::Real => 0.0,
        }
    }

    fn refazer_combinada(&mut self) {
        if !self.suja || !self.usa_combinada() {
            return;
        }
        let peso = self.c.peso_demo;
        self.comb = match (&self.bt, &self.dm) {
            (Some(b), d) => combinar(&b.tabela, d.as_ref().map(|x| &x.tabela), peso),
            (None, Some(d)) => d.tabela.clone(),
            (None, None) => Tabela::nova(),
        };
        self.suja = false;
    }

    /// Relê o arquivo vigiado se a data mudou. Devolve `true` se a releitura foi recusada
    /// (o anterior fica; só tenta de novo quando a data mudar outra vez).
    fn reler_se_mudou(&mut self) -> bool {
        let caminho = match &self.releitura {
            Some((p, ultima)) => {
                let agora = data_modificacao(p);
                if agora == *ultima {
                    return false;
                }
                let p = p.clone();
                self.releitura = Some((p.clone(), agora));
                p
            }
            None => return false,
        };
        match self.amb {
            Ambiente::Demo => match ler(&caminho) {
                Ok(e) if e.hash == self.hash => {
                    self.bt = Some(e);
                    self.suja = true;
                    false
                }
                _ => true,
            },
            Ambiente::Real => match ler_pacote(&caminho) {
                Ok(p) if p.hash == self.hash && p.chave == self.chave => {
                    self.bt = Some(p.backtest);
                    self.dm = p.demo;
                    self.pacote_geracao = p.geracao;
                    self.pacote_criado_em = p.criado_em;
                    self.suja = true;
                    false
                }
                _ => true,
            },
            _ => false,
        }
    }

    /// Decide na abertura da barra. `lado` = posição agora (0 sem, 1 comprado, 2 vendido).
    pub fn decidir(&mut self, o: &Obs, lado: u8) -> Decisao {
        let eps = self.eps_efetivo();
        if lado > 2 || !o.valida() {
            // não aplica o pendente nem consome a recompensa: ficam para a próxima barra válida
            return Decisao { aviso: AVISO_OBS_INVALIDA, epsilon: eps, ..Decisao::default() };
        }
        self.ultima_entrada = false;
        let dia = o.dia as i64;
        if dia != self.dia_atual {
            self.dia_atual = dia;
            self.entradas_hoje = 0;
        }
        let releitura_recusada = self.reler_se_mudou();
        self.refazer_combinada();
        let reg = regime(o, &self.c);
        let s = estado(o, &self.c);

        // 1. credita o passo anterior com a recompensa do trade que fechou (se houver)
        let fechou_trade = self.recompensa_pendente.is_some();
        let r = self.recompensa_pendente.take().unwrap_or(0.0);
        if let Some((l0, s0, a0)) = self.pendente.take() {
            let max_prox = max_valido(self.tabela_decisao(), lado, s);
            let (alfa, gama) = (self.c.alfa * self.peso_aprendizado, self.c.gama);
            if let Some(e) = self.aprendiz_mut() {
                e.tabela.atualizar(l0, s0, a0, r, max_prox, alfa, gama);
            }
            self.suja = true;
            self.refazer_combinada();
            // Demo grava no fechamento do trade, mas a recompensa só entra aqui: grava de novo para
            // uma queda não perder a atualização. Falha de E/S fica para a próxima gravação (o
            // próximo fechamento ou o `fechar()`), que reescreve o arquivo inteiro.
            if fechou_trade && self.amb == Ambiente::Demo {
                let _ = self.salvar();
            }
        }

        let r_idx = reg as usize;
        let base = Decisao {
            regime: reg as f64,
            estado: s as f64,
            mult_sl: self.c.mult_sl[r_idx],
            mult_tp: self.c.mult_tp[r_idx],
            mult_lote: self.c.mult_lote[r_idx],
            epsilon: eps,
            ..Decisao::default()
        };
        let aviso_releitura = if releitura_recusada { Some(AVISO_RELEITURA_RECUSADA) } else { None };

        // 2. pausa: nada novo é escolhido
        if self.pausa_ligada() && self.registro().is_some_and(|e| e.pausado) {
            return Decisao { acao: MANTER as f64, aviso: aviso_releitura.unwrap_or(AVISO_PAUSADO), ..base };
        }

        // 3. escolhe
        let mut rng = self.rng();
        let t = self.tabela_decisao();
        let limiar = if reg == REGIME_CAOS { self.c.limiar_entrada.max(self.c.margem_caos) } else { self.c.limiar_entrada };
        let pode_entrar = self.c.max_trades_dia < 0.5 || self.entradas_hoje < self.c.max_trades_dia as u32;
        let (mut a, exploracao) = escolher(t, lado, s, eps, limiar, pode_entrar, &mut rng);
        // entrada pela tabela (não por exploração) numa célula com poucas visitas: fica de fora
        let x = self.c.min_visitas;
        if !exploracao
            && (a == COMPRAR || a == VENDER)
            && x.is_finite()
            && x >= 0.5
            && t.n[0][s as usize][a as usize] < x.round() as u32
        {
            a = MANTER;
        }
        let q = t.q[lado as usize][s as usize][a as usize];
        self.guardar_rng(rng);
        if a == COMPRAR || a == VENDER {
            self.entradas_hoje = self.entradas_hoje.saturating_add(1);
            self.ultima_entrada = true;
        }
        if self.aprende() {
            self.pendente = Some((lado, s, a));
        }
        let aviso = match aviso_releitura {
            Some(v) => v,
            None if self.aviso_inicio => {
                self.aviso_inicio = false;
                AVISO_RECOMECOU
            }
            None => AVISO_OK,
        };
        Decisao {
            acao: a as f64,
            exploracao: if exploracao { 1.0 } else { 0.0 },
            q_escolhida: q,
            aviso,
            ..base
        }
    }

    /// Trade fechado: guarda a recompensa para o próximo `decidir`, conta o episódio,
    /// registra no log e reavalia a pausa. Grava na hora só em Demo e Real (se esta instância
    /// grava); Aprender grava no `fechar()` e Treino quando o treinador chama `salvar()`.
    pub fn trade_fechado(&mut self, resultado_pts: f64, risco_pts: f64, dinheiro: f64, saldo: f64, tempo: i64) -> Result<(), ErroArq> {
        if self.amb == Ambiente::Otimizacao {
            return Ok(());
        }
        let r = recompensa(resultado_pts, risco_pts, &self.c).filter(|v| v.is_finite()).unwrap_or(0.0);
        let amb = self.amb;
        if self.aprende() {
            self.recompensa_pendente = Some(self.recompensa_pendente.unwrap_or(0.0) + r);
        }
        if let Some(e) = self.aprendiz_mut() {
            e.recompensa_acum = finito(e.recompensa_acum + r);
            if amb == Ambiente::Treino {
                e.episodios_offline = e.episodios_offline.saturating_add(1);
            } else {
                e.episodios_online = e.episodios_online.saturating_add(1);
            }
        }
        let r_mult = if risco_pts > 0.0 { finito(resultado_pts / risco_pts) } else { 0.0 };
        let t = TradeLog { tempo, r_mult, pts: finito(resultado_pts), dinheiro: finito(dinheiro), saldo: finito(saldo) };
        let pausa_ligada = self.pausa_ligada();
        let c = self.c;
        if let Some(e) = self.registro_mut() {
            e.registrar(t);
            // pausa é pegajosa: só sai com `liberar_pausa`
            if pausa_ligada && !e.pausado {
                let n = (e.trades_desde_liberacao as usize).min(e.log.len());
                let motivo = pausa::avaliar(&e.log[e.log.len() - n..], &c);
                if motivo != pausa::MOTIVO_NENHUM {
                    e.pausado = true;
                    e.motivo_pausa = motivo;
                }
            }
        }
        match amb {
            Ambiente::Demo | Ambiente::Real => self.salvar(),
            _ => Ok(()),
        }
    }

    /// A ação decidida não foi executada (lote mínimo, recusa): o passo pendente vira "manter".
    pub fn acao_nao_executada(&mut self) {
        if self.ultima_entrada {
            self.entradas_hoje = self.entradas_hoje.saturating_sub(1);
            self.ultima_entrada = false;
        }
        if let Some(p) = self.pendente.as_mut() {
            p.2 = MANTER;
        }
    }

    /// Informa quantas entradas já houve no dia `dia` (a EA chama no `OnInit`, depois de contar
    /// o histórico), para o teto diário valer após um reinício no meio do dia.
    pub fn definir_trades_hoje(&mut self, dia: i64, n: u32) {
        self.dia_atual = dia;
        self.entradas_hoje = n;
        self.ultima_entrada = false;
    }

    /// Fim de episódio (época do treinador): descarta passo e recompensa pendentes.
    pub fn fim_de_episodio(&mut self) {
        self.pendente = None;
        self.recompensa_pendente = None;
    }

    pub fn status(&self) -> Status {
        let (pausado, motivo) = match self.registro() {
            Some(e) if self.pausa_ligada() && e.pausado => (1.0, e.motivo_pausa as f64),
            _ => (0.0, 0.0),
        };
        let geracao = if self.amb == Ambiente::Real {
            self.pacote_geracao
        } else {
            self.registro().map_or(0, |e| e.geracao)
        };
        Status {
            pausado,
            motivo,
            episodios_backtest: self
                .bt
                .as_ref()
                .map_or(0.0, |e| e.episodios_offline.saturating_add(e.episodios_online) as f64),
            episodios_demo: self.dm.as_ref().map_or(0.0, |e| e.episodios_online as f64),
            epsilon: self.eps_efetivo(),
            geracao: geracao as f64,
            pacote_criado_em: if self.amb == Ambiente::Real { self.pacote_criado_em as f64 } else { 0.0 },
            gravando: if self.trava.is_some() { 1.0 } else { 0.0 },
            pausa_liberada: if self.pausa_liberada { 1.0 } else { 0.0 },
        }
    }

    /// Grava a fonte que grava (só com a trava); senão não faz nada.
    pub fn salvar(&mut self) -> Result<(), ErroArq> {
        if self.trava.is_none() {
            return Ok(());
        }
        match (&self.caminho_grava, self.registro()) {
            (Some(caminho), Some(e)) => gravar_atomico(caminho, &serializar(e)),
            _ => Ok(()),
        }
    }

    /// Salva (se grava) e solta a trava.
    pub fn fechar(mut self) -> Result<(), ErroArq> {
        let r = self.salvar();
        drop(self.trava.take());
        r
    }
}

#[cfg(test)]
mod testes {
    use super::*;
    use crate::arquivo::{caminho_fonte, com_sufixo, gravar_atomico, ler, serializar};
    use crate::fonte::{Fonte, TradeLog};
    use crate::pacote::{caminho_pacote, empacotar};
    use crate::pausa::MOTIVO_ACERTO;
    use crate::regime::estado;
    use crate::tabela::{COMPRAR, FECHAR, MANTER, VENDER};
    use std::time::Duration;

    const K: &str = "BTCUSD_M15_T";

    fn pasta(nome: &str) -> PathBuf {
        let p = std::env::temp_dir().join(format!("qlearn_t8_{}_{}", nome, std::process::id()));
        let _ = std::fs::remove_dir_all(&p);
        std::fs::create_dir_all(&p).unwrap();
        p
    }

    /// Config com ε zerado em todos os ambientes (decisões determinísticas).
    fn c0() -> Config {
        Config { eps_ini: 0.0, eps_min: 0.0, eps_demo: 0.0, ..Config::default() }
    }

    /// Observação válida que cai exatamente no estado `s` com a config padrão.
    fn obs(s: u8) -> Obs {
        let reg = s / 10;
        let faixa = s % 10;
        // fech 100, atr 1 -> natr 1%; razao = 1 / natr_media
        let razao = match reg {
            0 | 3 | 6 => 0.5,
            1 | 4 | 9 => 1.0,
            2 | 5 | 7 => 1.5,
            _ => 2.0,
        };
        let adx = match reg {
            0..=5 => 30.0,
            6..=8 => 10.0,
            _ => 22.0,
        };
        let (er, el) = match reg {
            0..=2 => (101.0, 99.0),
            3..=5 => (99.0, 101.0),
            _ => (100.0, 100.0),
        };
        let o = Obs {
            ema_rapida: er,
            ema_lenta: el,
            fechamento: 100.0,
            adx,
            atr: 1.0,
            natr_media: 1.0 / razao,
            rsi: faixa as f64 * 10.0 + 5.0,
            bb_sup: 105.0,
            bb_inf: 95.0,
            dia: 20000.0,
        };
        assert_eq!(estado(&o, &Config::default()), s);
        o
    }

    fn grava_fonte(d: &Path, f: Fonte, c: &Config, ajuste: impl FnOnce(&mut EstadoFonte)) -> EstadoFonte {
        let mut e = EstadoFonte::novo(f, c.hash(), K, 7);
        ajuste(&mut e);
        gravar_atomico(&caminho_fonte(d, K, f), &serializar(&e)).unwrap();
        e
    }

    fn avanca_mtime(p: &Path, segs: u64) {
        let f = std::fs::OpenOptions::new().write(true).open(p).unwrap();
        f.set_modified(SystemTime::now() + Duration::from_secs(segs)).unwrap();
    }

    fn bytes(p: &Path) -> Vec<u8> {
        std::fs::read(p).unwrap()
    }

    fn bt(ag: &Agente) -> &EstadoFonte {
        ag.bt.as_ref().unwrap()
    }

    fn dm(ag: &Agente) -> &EstadoFonte {
        ag.dm.as_ref().unwrap()
    }

    #[test]
    fn structs_da_fronteira_so_f64() {
        assert_eq!(std::mem::size_of::<Decisao>(), 10 * 8);
        assert_eq!(std::mem::size_of::<Status>(), 9 * 8);
    }

    /// A thread de uma EA no MT5 pode ter pilha pequena: as tabelas ficam no heap.
    #[test]
    fn agente_cabe_na_pilha() {
        assert!(std::mem::size_of::<Agente>() < 4096, "Agente tem {} bytes", std::mem::size_of::<Agente>());
    }

    #[test]
    fn helper_obs_cobre_todos_os_estados() {
        for s in 0..100 {
            assert!(obs(s).valida());
        }
    }

    #[test]
    fn chave_invalida_falha() {
        let d = pasta("chave");
        let r = abrir(&d, &d, "../x", Ambiente::Aprender, c0());
        assert!(matches!(r, Err(ErroAgente::Arquivo(ErroArq::Conteudo(_)))));
        assert_eq!(std::fs::read_dir(&d).unwrap().count(), 0);
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn otimizacao_sem_backtest_falha() {
        let d = pasta("otim_sem");
        let r = abrir(&d, &d, K, Ambiente::Otimizacao, c0());
        assert!(matches!(r, Err(ErroAgente::SemAprendizado)));
        assert_eq!(std::fs::read_dir(&d).unwrap().count(), 0);
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn otimizacao_nao_grava() {
        let d = pasta("otim_nao_grava");
        let c = Config { eps_ini: 1.0, eps_min: 1.0, ..Config::default() };
        grava_fonte(&d, Fonte::Backtest, &c, |e| e.tabela.q[0][37][1] = 1.0);
        let p = caminho_fonte(&d, K, Fonte::Backtest);
        let antes = bytes(&p);
        let mtime = std::fs::metadata(&p).unwrap().modified().unwrap();
        let mut ag = abrir(&d, &d, K, Ambiente::Otimizacao, c).unwrap();
        assert_eq!(ag.status().gravando, 0.0);
        let dec = ag.decidir(&obs(37), 0);
        assert_eq!(dec.acao, 1.0);
        assert_eq!(dec.epsilon, 0.0);
        assert_eq!(dec.exploracao, 0.0);
        ag.trade_fechado(-100.0, 100.0, -10.0, 1000.0, 1).unwrap();
        ag.decidir(&obs(12), 0);
        ag.salvar().unwrap();
        ag.fechar().unwrap();
        assert_eq!(bytes(&p), antes);
        assert_eq!(std::fs::metadata(&p).unwrap().modified().unwrap(), mtime);
        // nem trava, nem temporário
        assert_eq!(std::fs::read_dir(&d).unwrap().count(), 1);
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn otimizacao_hash_diferente_falha() {
        let d = pasta("otim_hash");
        grava_fonte(&d, Fonte::Backtest, &Config { adx_tendencia: 25.0, ..c0() }, |_| {});
        let r = abrir(&d, &d, K, Ambiente::Otimizacao, Config { adx_tendencia: 26.0, ..c0() });
        assert!(matches!(r, Err(ErroAgente::HashDiferente)));
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn aprender_cria_e_grava() {
        let d = pasta("aprender_cria");
        let c = c0();
        let mut ag = abrir(&d, &d, K, Ambiente::Aprender, c).unwrap();
        assert_eq!(ag.status().gravando, 1.0);
        ag.decidir(&obs(37), 0);
        ag.decidir(&obs(12), 0);
        ag.decidir(&obs(55), 0);
        ag.trade_fechado(50.0, 100.0, 5.0, 1000.0, 10).unwrap();
        assert_eq!(ag.status().episodios_backtest, 1.0);
        ag.fechar().unwrap();
        let p = caminho_fonte(&d, K, Fonte::Backtest);
        assert!(p.exists());
        let e = ler(&p).unwrap();
        assert_eq!(e.episodios_online, 1);
        assert_eq!(e.episodios_offline, 0);
        assert_eq!(e.hash, c.hash());
        assert_eq!(e.log.len(), 1);
        assert_eq!(e.log[0].r_mult, 0.5);
        assert!((e.recompensa_acum - 0.5f64.sqrt()).abs() < 1e-12);
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn aprender_so_grava_ao_fechar() {
        let d = pasta("aprender_fechar");
        let p = caminho_fonte(&d, K, Fonte::Backtest);
        let mut ag = abrir(&d, &d, K, Ambiente::Aprender, c0()).unwrap();
        ag.decidir(&obs(37), 0);
        ag.trade_fechado(50.0, 100.0, 5.0, 1000.0, 10).unwrap();
        assert!(!p.exists());
        ag.fechar().unwrap();
        assert_eq!(ler(&p).unwrap().log.len(), 1);
        // com arquivo existente: o trade não muda o disco até o fechar
        let antes = bytes(&p);
        let mut ag = abrir(&d, &d, K, Ambiente::Aprender, c0()).unwrap();
        ag.decidir(&obs(37), 0);
        ag.trade_fechado(-50.0, 100.0, -5.0, 995.0, 11).unwrap();
        assert_eq!(bytes(&p), antes);
        ag.fechar().unwrap();
        let e = ler(&p).unwrap();
        assert_eq!(e.log.len(), 2);
        assert_eq!(e.episodios_online, 2);
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn treino_grava_so_no_salvar() {
        let d = pasta("treino_salvar");
        let p = caminho_fonte(&d, K, Fonte::Backtest);
        let mut ag = abrir(&d, &d, K, Ambiente::Treino, c0()).unwrap();
        ag.decidir(&obs(37), 0);
        ag.trade_fechado(50.0, 100.0, 0.5, 0.0, 10).unwrap();
        assert!(!p.exists());
        ag.salvar().unwrap();
        assert_eq!(ler(&p).unwrap().episodios_offline, 1);
        let antes = bytes(&p);
        ag.trade_fechado(50.0, 100.0, 0.5, 0.0, 11).unwrap();
        assert_eq!(bytes(&p), antes);
        ag.fechar().unwrap();
        assert_eq!(ler(&p).unwrap().episodios_offline, 2);
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn trava_ocupada_e_hash_diferente_sem_aviso_4() {
        let d = pasta("trava_hash");
        grava_fonte(&d, Fonte::Backtest, &Config { adx_tendencia: 26.0, ..c0() }, |e| e.episodios_online = 9);
        let p = caminho_fonte(&d, K, Fonte::Backtest);
        let antes = bytes(&p);
        let _outra = crate::arquivo::travar(&p).unwrap();
        let mut ag = abrir(&d, &d, K, Ambiente::Aprender, c0()).unwrap();
        assert_eq!(ag.status().gravando, 0.0);
        assert_eq!(ag.status().episodios_backtest, 0.0);
        assert_eq!(ag.decidir(&obs(37), 0).aviso, 0.0);
        ag.fechar().unwrap();
        assert!(!com_sufixo(&p, ".bak").exists());
        assert_eq!(bytes(&p), antes);
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn aprende_com_troca_de_lado() {
        let d = pasta("troca_lado");
        grava_fonte(&d, Fonte::Backtest, &c0(), |e| {
            e.tabela.q[0][37][COMPRAR as usize] = 5.0;
            e.tabela.q[1][12][FECHAR as usize] = 0.6;
            e.tabela.q[1][12][MANTER as usize] = 0.2;
            // lado 0 no estado 12 teria max 9: não pode ser usado
            e.tabela.q[0][12][VENDER as usize] = 9.0;
        });
        let mut ag = abrir(&d, &d, K, Ambiente::Aprender, c0()).unwrap();
        assert_eq!(ag.decidir(&obs(37), 0).acao, COMPRAR as f64);
        ag.decidir(&obs(12), 1);
        let t = &bt(&ag).tabela;
        let esperado = 5.0 + 0.1 * (0.0 + 0.95 * 0.6 - 5.0);
        assert!((t.q[0][37][COMPRAR as usize] - esperado).abs() < 1e-12);
        assert_eq!(t.n[0][37][COMPRAR as usize], 1);
        ag.fechar().unwrap();
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn aprender_hash_diferente_vira_bak() {
        let d = pasta("aprender_bak");
        grava_fonte(&d, Fonte::Backtest, &c0(), |e| {
            e.tabela.q[0][37][1] = 3.0;
            e.episodios_online = 9;
        });
        let c_novo = Config { adx_tendencia: 26.0, ..c0() };
        let mut ag = abrir(&d, &d, K, Ambiente::Aprender, c_novo).unwrap();
        let p = caminho_fonte(&d, K, Fonte::Backtest);
        let bak = com_sufixo(&p, ".bak");
        assert!(bak.exists());
        assert_eq!(ler(&bak).unwrap().episodios_online, 9);
        assert_eq!(ag.status().episodios_backtest, 0.0);
        assert_eq!(bt(&ag).tabela, Tabela::nova());
        assert_eq!(ag.decidir(&obs(37), 0).aviso, 4.0);
        assert_eq!(ag.decidir(&obs(37), 0).aviso, 0.0);
        ag.fechar().unwrap();
        let e = ler(&p).unwrap();
        assert_eq!(e.hash, c_novo.hash());
        assert_eq!(e.episodios_online, 0);
        assert_eq!(e.tabela.q, Tabela::nova().q);
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn aprender_credita_passo_anterior() {
        let d = pasta("aprender_credita");
        let c = c0();
        grava_fonte(&d, Fonte::Backtest, &c, |e| {
            e.tabela.q[0][37][1] = 5.0;
            e.tabela.q[0][12][2] = 0.7;
        });
        let mut ag = abrir(&d, &d, K, Ambiente::Aprender, c).unwrap();
        let d1 = ag.decidir(&obs(37), 0);
        assert_eq!(d1.acao, COMPRAR as f64);
        assert_eq!(d1.q_escolhida, 5.0);
        assert_eq!(d1.regime, 3.0);
        assert_eq!(d1.estado, 37.0);
        assert_eq!(d1.mult_sl, c.mult_sl[3]);
        assert_eq!(d1.mult_tp, c.mult_tp[3]);
        assert_eq!(d1.mult_lote, c.mult_lote[3]);
        ag.trade_fechado(100.0, 100.0, 10.0, 1000.0, 1).unwrap();
        ag.decidir(&obs(12), 0);
        let esperado = 5.0 + 0.1 * (1.0 + 0.95 * 0.7 - 5.0);
        assert!((bt(&ag).tabela.q[0][37][1] - esperado).abs() < 1e-12);
        assert_eq!(bt(&ag).tabela.n[0][37][1], 1);
        ag.fechar().unwrap();
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn avaliar_eps_forcado_um_explora() {
        let d = pasta("avaliar_eps");
        grava_fonte(&d, Fonte::Backtest, &c0(), |e| e.tabela.q[0][37][1] = 1.0);
        let p = caminho_fonte(&d, K, Fonte::Backtest);
        let antes = bytes(&p);
        let mut ag = abrir(&d, &d, K, Ambiente::Avaliar, Config { eps_forcado: 1.0, ..c0() }).unwrap();
        assert_eq!(ag.status().epsilon, 1.0);
        for i in 0..20u8 {
            let dec = ag.decidir(&obs(i * 5), 0);
            assert_eq!(dec.exploracao, 1.0);
            assert_eq!(dec.epsilon, 1.0);
        }
        ag.fechar().unwrap();
        // padrão (eps_forcado = -1): nunca explora, mesmo com eps_ini alto
        let c = Config { eps_ini: 1.0, eps_min: 1.0, ..Config::default() };
        let mut ag = abrir(&d, &d, K, Ambiente::Avaliar, c).unwrap();
        for i in 0..20u8 {
            let dec = ag.decidir(&obs(i * 5), 0);
            assert_eq!(dec.exploracao, 0.0);
            assert_eq!(dec.epsilon, 0.0);
        }
        assert_eq!(ag.status().gravando, 0.0);
        ag.fechar().unwrap();
        assert_eq!(bytes(&p), antes);
        assert_eq!(std::fs::read_dir(&d).unwrap().count(), 1);
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn avaliar_padrao_usa_so_backtest() {
        let d = pasta("avaliar_padrao");
        grava_fonte(&d, Fonte::Backtest, &c0(), |e| {
            e.tabela.q[0][37][COMPRAR as usize] = 1.0;
            e.tabela.n[0][37][COMPRAR as usize] = 1;
        });
        grava_fonte(&d, Fonte::Demo, &c0(), |e| {
            e.tabela.q[0][37][VENDER as usize] = 10.0;
            e.tabela.n[0][37][VENDER as usize] = 100;
        });
        let mut ag = abrir(&d, &d, K, Ambiente::Avaliar, c0()).unwrap();
        assert_eq!(ag.decidir(&obs(37), 0).acao, COMPRAR as f64);
        assert_eq!(ag.status().episodios_demo, 0.0);
        ag.fechar().unwrap();
        // tabela_avaliar = 1 → combinada: a demo pesa
        let mut ag = abrir(&d, &d, K, Ambiente::Avaliar, Config { tabela_avaliar: 1.0, ..c0() }).unwrap();
        assert_eq!(ag.decidir(&obs(37), 0).acao, VENDER as f64);
        ag.fechar().unwrap();
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn avaliar_demo_hash_diferente_falha() {
        let d = pasta("avaliar_demo_hash");
        grava_fonte(&d, Fonte::Backtest, &c0(), |_| {});
        grava_fonte(&d, Fonte::Demo, &Config { adx_tendencia: 26.0, ..c0() }, |_| {});
        assert!(abrir(&d, &d, K, Ambiente::Avaliar, c0()).is_ok());
        let r = abrir(&d, &d, K, Ambiente::Avaliar, Config { tabela_avaliar: 1.0, ..c0() });
        assert!(matches!(r, Err(ErroAgente::HashDiferente)));
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn avaliar_pausa_em_memoria() {
        let d = pasta("avaliar_pausa");
        grava_fonte(&d, Fonte::Backtest, &c0(), |e| {
            e.tabela.q[0][37][1] = 1.0;
            e.tabela.n[0][37][1] = 1;
        });
        let p = caminho_fonte(&d, K, Fonte::Backtest);
        let antes = bytes(&p);
        let mut ag = abrir(&d, &d, K, Ambiente::Avaliar, c0()).unwrap();
        for i in 0..25 {
            ag.trade_fechado(-100.0, 100.0, -10.0, 1000.0, i).unwrap();
        }
        assert_eq!(ag.status().pausado, 1.0);
        let dec = ag.decidir(&obs(37), 0);
        assert_eq!((dec.acao, dec.aviso), (0.0, 2.0));
        ag.fechar().unwrap();
        assert_eq!(bytes(&p), antes);
        assert_eq!(std::fs::read_dir(&d).unwrap().count(), 1);
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn demo_aprende_so_na_demo() {
        let d = pasta("demo_so_demo");
        grava_fonte(&d, Fonte::Backtest, &c0(), |e| {
            e.tabela.q[0][37][1] = 1.0;
            e.tabela.n[0][37][1] = 1;
        });
        let p_bt = caminho_fonte(&d, K, Fonte::Backtest);
        let antes = bytes(&p_bt);
        let mut ag = abrir(&d, &d, K, Ambiente::Demo, c0()).unwrap();
        assert_eq!(ag.status().gravando, 1.0);
        assert_eq!(ag.decidir(&obs(37), 0).acao, COMPRAR as f64);
        ag.trade_fechado(100.0, 100.0, 10.0, 1000.0, 1).unwrap();
        ag.decidir(&obs(12), 0);
        ag.fechar().unwrap();
        assert_eq!(bytes(&p_bt), antes);
        let e = ler(&caminho_fonte(&d, K, Fonte::Demo)).unwrap();
        assert_eq!(e.tabela.n[0][37][1], 1);
        assert_eq!(e.episodios_online, 1);
        assert_eq!(e.log.len(), 1);
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn demo_bootstrap_da_combinada() {
        let d = pasta("demo_bootstrap");
        grava_fonte(&d, Fonte::Backtest, &c0(), |e| {
            e.tabela.q[0][37][1] = 1.0;
            e.tabela.n[0][37][1] = 1;
            e.tabela.q[0][12][1] = 2.0;
            e.tabela.n[0][12][1] = 1;
        });
        let mut ag = abrir(&d, &d, K, Ambiente::Demo, c0()).unwrap();
        assert_eq!(ag.decidir(&obs(37), 0).acao, COMPRAR as f64);
        ag.trade_fechado(100.0, 100.0, 10.0, 1000.0, 1).unwrap();
        ag.decidir(&obs(12), 0);
        // Qd antigo 0, r = 1, max_prox da combinada = 2
        let esperado = 0.1 * (1.0 + 0.95 * 2.0);
        assert!((dm(&ag).tabela.q[0][37][1] - esperado).abs() < 1e-12);
        assert_eq!(bt(&ag).tabela.q[0][37][1], 1.0);
        ag.fechar().unwrap();
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn demo_backtest_hash_diferente_falha() {
        let d = pasta("demo_bt_hash");
        grava_fonte(&d, Fonte::Backtest, &Config { adx_tendencia: 26.0, ..c0() }, |_| {});
        let r = abrir(&d, &d, K, Ambiente::Demo, c0());
        assert!(matches!(r, Err(ErroAgente::HashDiferente)));
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn demo_rele_backtest_novo() {
        let d = pasta("demo_rele");
        grava_fonte(&d, Fonte::Backtest, &c0(), |e| {
            e.tabela.q[0][37][1] = 1.0;
            e.tabela.n[0][37][1] = 1;
        });
        let p = caminho_fonte(&d, K, Fonte::Backtest);
        let mut ag = abrir(&d, &d, K, Ambiente::Demo, c0()).unwrap();
        assert_eq!(ag.decidir(&obs(37), 0).acao, COMPRAR as f64);
        ag.fim_de_episodio();
        grava_fonte(&d, Fonte::Backtest, &c0(), |e| {
            e.tabela.q[0][37][2] = 5.0;
            e.tabela.n[0][37][2] = 10;
        });
        avanca_mtime(&p, 2);
        let dec = ag.decidir(&obs(37), 0);
        assert_eq!((dec.acao, dec.aviso), (VENDER as f64, 0.0));
        // backtest truncado: mantém o anterior e avisa uma vez
        let b = bytes(&p);
        std::fs::write(&p, &b[..b.len() / 2]).unwrap();
        avanca_mtime(&p, 4);
        let dec = ag.decidir(&obs(37), 0);
        assert_eq!((dec.acao, dec.aviso), (VENDER as f64, 3.0));
        let dec = ag.decidir(&obs(37), 0);
        assert_eq!((dec.acao, dec.aviso), (VENDER as f64, 0.0));
        ag.fechar().unwrap();
        let _ = std::fs::remove_dir_all(&d);
    }

    /// Grava backtest e demo e empacota em `d/pk`; devolve o caminho do pacote.
    fn monta_pacote(d: &Path, geracao: u64, q_compra: f64, q_venda: f64) -> PathBuf {
        grava_fonte(d, Fonte::Backtest, &c0(), |e| {
            e.geracao = geracao;
            e.tabela.q[0][37][1] = q_compra;
            e.tabela.n[0][37][1] = 1;
            e.tabela.q[0][37][2] = q_venda;
            e.tabela.n[0][37][2] = 10;
            e.tabela.q[1][55][3] = 0.4;
            e.tabela.n[1][55][3] = 3;
        });
        grava_fonte(d, Fonte::Demo, &c0(), |e| {
            e.tabela.q[2][12][3] = -0.3;
            e.tabela.n[2][12][3] = 2;
        });
        empacotar(d, K, &d.join("pk"), 777).unwrap()
    }

    #[test]
    fn real_eps_zero_e_nao_muda_tabela() {
        let d = pasta("real_eps");
        let pk = monta_pacote(&d, 0, 1.0, 0.0);
        let p_bt = caminho_fonte(&d, K, Fonte::Backtest);
        let p_dm = caminho_fonte(&d, K, Fonte::Demo);
        let (a_pk, a_bt, a_dm) = (bytes(&pk), bytes(&p_bt), bytes(&p_dm));
        let c = Config { eps_ini: 1.0, eps_min: 1.0, eps_demo: 1.0, pausa_ativa: 0.0, ..Config::default() };
        let mut ag = abrir(&d, &d.join("pk"), K, Ambiente::Real, c).unwrap();
        let (bt0, dm0) = (ag.bt.clone(), ag.dm.clone());
        assert_eq!(ag.status().gravando, 1.0);
        assert_eq!(ag.status().geracao, 1.0);
        assert_eq!(ag.status().pacote_criado_em, 777.0);
        let mut trades = 0;
        for i in 0..50u8 {
            let dec = ag.decidir(&obs(((i as u32 * 7) % 100) as u8), i % 3);
            assert_eq!(dec.epsilon, 0.0);
            assert_eq!(dec.exploracao, 0.0);
            if i % 5 == 0 {
                let pts = if i % 2 == 0 { 80.0 } else { -100.0 };
                ag.trade_fechado(pts, 100.0, pts / 10.0, 1000.0 + i as f64, i as i64).unwrap();
                trades += 1;
            }
        }
        assert_eq!(ag.bt, bt0);
        assert_eq!(ag.dm, dm0);
        ag.fechar().unwrap();
        assert_eq!(bytes(&pk), a_pk);
        assert_eq!(bytes(&p_bt), a_bt);
        assert_eq!(bytes(&p_dm), a_dm);
        let r = ler(&caminho_fonte(&d, K, Fonte::Real)).unwrap();
        assert_eq!(r.log.len(), trades);
        assert_eq!(r.tabela, Tabela::nova());
        assert_eq!((r.episodios_offline, r.episodios_online), (0, 0));
        assert_eq!(r.recompensa_acum, 0.0);
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn real_sem_pacote_falha() {
        let d = pasta("real_sem");
        grava_fonte(&d, Fonte::Backtest, &c0(), |_| {});
        let r = abrir(&d, &d, K, Ambiente::Real, c0());
        assert!(matches!(r, Err(ErroAgente::SemAprendizado)));
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn real_usa_demo_do_pacote() {
        let d = pasta("real_demo_pacote");
        grava_fonte(&d, Fonte::Backtest, &c0(), |e| {
            e.tabela.q[0][37][COMPRAR as usize] = 1.0;
            e.tabela.n[0][37][COMPRAR as usize] = 1;
        });
        grava_fonte(&d, Fonte::Demo, &c0(), |e| {
            e.tabela.q[0][37][VENDER as usize] = 3.0;
            e.tabela.n[0][37][VENDER as usize] = 10;
        });
        empacotar(&d, K, &d.join("pk"), 1).unwrap();
        let mut ag = abrir(&d, &d.join("pk"), K, Ambiente::Real, c0()).unwrap();
        // combinada: comprar = 1; vender = (0 + 3·10·3)/(0 + 3·10) = 3
        let dec = ag.decidir(&obs(37), 0);
        assert_eq!(dec.acao, VENDER as f64);
        assert_eq!(dec.q_escolhida, 3.0);
        assert_eq!(ag.status().episodios_demo, 0.0);
        ag.fechar().unwrap();
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn real_pacote_invalido_ou_hash_diferente_falha() {
        let d = pasta("real_invalido");
        let pk = monta_pacote(&d, 0, 1.0, 0.0);
        let r = abrir(&d, &d.join("pk"), K, Ambiente::Real, Config { adx_tendencia: 26.0, ..c0() });
        assert!(matches!(r, Err(ErroAgente::HashDiferente)));
        let b = bytes(&pk);
        std::fs::write(&pk, &b[..b.len() - 3]).unwrap();
        let r = abrir(&d, &d.join("pk"), K, Ambiente::Real, c0());
        assert!(matches!(r, Err(ErroAgente::SemAprendizado)));
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn real_pasta_pacote_vazia_usa_pasta_dados() {
        let d = pasta("real_pasta_vazia");
        monta_pacote(&d, 0, 1.0, 0.0);
        std::fs::copy(caminho_pacote(&d.join("pk"), K), caminho_pacote(&d, K)).unwrap();
        let ag = abrir(&d, Path::new(""), K, Ambiente::Real, c0()).unwrap();
        ag.fechar().unwrap();
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn real_mantem_pacote_anterior_se_novo_truncado() {
        let d = pasta("real_truncado");
        let pk = monta_pacote(&d, 0, 1.0, 0.0);
        let mut ag = abrir(&d, &d.join("pk"), K, Ambiente::Real, c0()).unwrap();
        let d1 = ag.decidir(&obs(37), 0);
        assert_eq!((d1.acao, d1.aviso), (COMPRAR as f64, 0.0));
        let b = bytes(&pk);
        std::fs::write(&pk, &b[..b.len() / 2]).unwrap();
        avanca_mtime(&pk, 2);
        let d2 = ag.decidir(&obs(37), 0);
        assert_eq!((d2.acao, d2.aviso), (COMPRAR as f64, 3.0));
        assert_eq!(d2.q_escolhida, d1.q_escolhida);
        let d3 = ag.decidir(&obs(37), 0);
        assert_eq!((d3.acao, d3.aviso), (COMPRAR as f64, 0.0));
        assert_eq!(ag.status().geracao, 1.0);
        ag.fechar().unwrap();
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn real_rele_pacote_novo() {
        let d = pasta("real_rele");
        let pk = monta_pacote(&d, 0, 1.0, 0.0);
        let mut ag = abrir(&d, &d.join("pk"), K, Ambiente::Real, c0()).unwrap();
        assert_eq!(ag.decidir(&obs(37), 0).acao, COMPRAR as f64);
        assert_eq!(ag.status().geracao, 1.0);
        monta_pacote(&d, 1, 1.0, 5.0);
        avanca_mtime(&pk, 2);
        let dec = ag.decidir(&obs(37), 0);
        assert_eq!((dec.acao, dec.aviso), (VENDER as f64, 0.0));
        assert_eq!(ag.status().geracao, 2.0);
        ag.fechar().unwrap();
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn segunda_instancia_nao_grava() {
        let d = pasta("segunda");
        let mut a1 = abrir(&d, &d, K, Ambiente::Aprender, c0()).unwrap();
        let mut a2 = abrir(&d, &d, K, Ambiente::Aprender, c0()).unwrap();
        assert_eq!(a1.status().gravando, 1.0);
        assert_eq!(a2.status().gravando, 0.0);
        a1.salvar().unwrap();
        let p = caminho_fonte(&d, K, Fonte::Backtest);
        let antes = bytes(&p);
        a2.decidir(&obs(37), 0);
        a2.trade_fechado(100.0, 100.0, 10.0, 1000.0, 1).unwrap();
        a2.salvar().unwrap();
        a2.fechar().unwrap();
        assert_eq!(bytes(&p), antes);
        a1.fechar().unwrap();
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn pausa_bloqueia_entradas() {
        let d = pasta("pausa_bloqueia");
        grava_fonte(&d, Fonte::Backtest, &c0(), |e| {
            e.tabela.q[0][37][1] = 1.0;
            e.tabela.n[0][37][1] = 1;
        });
        let mut ag = abrir(&d, &d, K, Ambiente::Demo, c0()).unwrap();
        for i in 0..25 {
            ag.trade_fechado(-100.0, 100.0, -10.0, 1000.0, i).unwrap();
        }
        let st = ag.status();
        assert_eq!((st.pausado, st.motivo), (1.0, MOTIVO_ACERTO as f64));
        let dec = ag.decidir(&obs(37), 0);
        assert_eq!((dec.acao, dec.aviso), (0.0, 2.0));
        // ganhos depois da pausa não a soltam sozinhos
        for i in 0..25 {
            ag.trade_fechado(300.0, 100.0, 30.0, 1000.0, 100 + i).unwrap();
        }
        assert_eq!(ag.status().pausado, 1.0);
        ag.fechar().unwrap();
        let e = ler(&caminho_fonte(&d, K, Fonte::Demo)).unwrap();
        assert!(e.pausado);
        assert_eq!(e.motivo_pausa, MOTIVO_ACERTO);
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn pausa_credita_o_passo_antes_de_bloquear() {
        let d = pasta("pausa_credita");
        grava_fonte(&d, Fonte::Backtest, &c0(), |e| {
            e.tabela.q[0][37][1] = 1.0;
            e.tabela.n[0][37][1] = 1;
        });
        grava_fonte(&d, Fonte::Demo, &c0(), |e| {
            for i in 0..24 {
                e.registrar(TradeLog { tempo: i, r_mult: -1.0, pts: -100.0, dinheiro: -10.0, saldo: 1000.0 });
            }
        });
        let mut ag = abrir(&d, &d, K, Ambiente::Demo, c0()).unwrap();
        assert_eq!(ag.decidir(&obs(37), 0).acao, COMPRAR as f64);
        ag.trade_fechado(-100.0, 100.0, -10.0, 1000.0, 99).unwrap();
        assert_eq!(ag.status().pausado, 1.0);
        let dec = ag.decidir(&obs(12), 0);
        assert_eq!((dec.acao, dec.aviso), (0.0, 2.0));
        // r = -1.5 (peso_perda), max_prox = 0
        assert!((dm(&ag).tabela.q[0][37][1] - 0.1 * -1.5).abs() < 1e-12);
        assert_eq!(dm(&ag).tabela.n[0][37][1], 1);
        // pendente zerado: a barra seguinte não atualiza nada
        let antes = dm(&ag).tabela.clone();
        ag.decidir(&obs(12), 0);
        assert_eq!(dm(&ag).tabela, antes);
        ag.fechar().unwrap();
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn liberar_pausa_zera() {
        let d = pasta("liberar");
        grava_fonte(&d, Fonte::Backtest, &c0(), |e| {
            e.tabela.q[0][37][1] = 1.0;
            e.tabela.n[0][37][1] = 1;
        });
        grava_fonte(&d, Fonte::Demo, &c0(), |e| {
            e.pausado = true;
            e.motivo_pausa = MOTIVO_ACERTO;
        });
        let mut ag = abrir(&d, &d, K, Ambiente::Demo, c0()).unwrap();
        assert_eq!(ag.status().pausado, 1.0);
        assert_eq!(ag.decidir(&obs(37), 0).aviso, 2.0);
        assert_eq!(ag.status().pausa_liberada, 0.0);
        ag.fechar().unwrap();
        let mut ag = abrir(&d, &d, K, Ambiente::Demo, Config { liberar_pausa: 1.0, ..c0() }).unwrap();
        let st = ag.status();
        assert_eq!((st.pausado, st.motivo), (0.0, 0.0));
        // a pausa existia e foi solta: a EA avisa (e lembra de voltar o input para false)
        assert_eq!(st.pausa_liberada, 1.0);
        let dec = ag.decidir(&obs(37), 0);
        assert_eq!((dec.acao, dec.aviso), (COMPRAR as f64, 0.0));
        ag.fechar().unwrap();
        let e = ler(&caminho_fonte(&d, K, Fonte::Demo)).unwrap();
        assert!(!e.pausado);
        assert_eq!(e.motivo_pausa, 0);
        assert_eq!(e.trades_desde_liberacao, 0);
        // input esquecido em true sem pausa a soltar: nada a avisar
        let ag = abrir(&d, &d, K, Ambiente::Demo, Config { liberar_pausa: 1.0, ..c0() }).unwrap();
        assert_eq!(ag.status().pausa_liberada, 0.0);
        ag.fechar().unwrap();
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn demo_grava_ao_creditar_recompensa() {
        let d = pasta("demo_grava_credito");
        grava_fonte(&d, Fonte::Backtest, &c0(), |e| {
            e.tabela.q[0][37][1] = 1.0;
            e.tabela.n[0][37][1] = 1;
        });
        let p_dm = caminho_fonte(&d, K, Fonte::Demo);
        let mut ag = abrir(&d, &d, K, Ambiente::Demo, c0()).unwrap();
        assert_eq!(ag.decidir(&obs(37), 0).acao, COMPRAR as f64);
        // o fechamento grava (log e episódio), mas a recompensa só entra na tabela no decidir seguinte
        ag.trade_fechado(100.0, 100.0, 10.0, 1000.0, 1).unwrap();
        assert_eq!(ler(&p_dm).unwrap().tabela.n[0][37][1], 0);
        ag.decidir(&obs(12), 0);
        // sem fechar(): uma queda agora não perde a atualização
        let e = ler(&p_dm).unwrap();
        assert_eq!(e.tabela.n[0][37][1], 1);
        assert!(e.tabela.q[0][37][1] > 0.0);
        // barra sem trade fechado: não regrava
        let antes = data_modificacao(&p_dm);
        std::thread::sleep(Duration::from_millis(30));
        ag.decidir(&obs(12), 0);
        assert_eq!(data_modificacao(&p_dm), antes);
        drop(ag);
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn liberar_pausa_dura() {
        let d = pasta("liberar_dura");
        grava_fonte(&d, Fonte::Backtest, &c0(), |e| {
            e.tabela.q[0][37][1] = 1.0;
            e.tabela.n[0][37][1] = 1;
        });
        let mut ag = abrir(&d, &d, K, Ambiente::Demo, c0()).unwrap();
        for i in 0..25 {
            ag.trade_fechado(-100.0, 100.0, -10.0, 1000.0, i).unwrap();
        }
        assert_eq!(ag.status().pausado, 1.0);
        ag.fechar().unwrap();
        let mut ag = abrir(&d, &d, K, Ambiente::Demo, Config { liberar_pausa: 1.0, ..c0() }).unwrap();
        ag.trade_fechado(-100.0, 100.0, -10.0, 1000.0, 100).unwrap();
        assert_eq!(ag.status().pausado, 0.0);
        let dec = ag.decidir(&obs(37), 0);
        assert_eq!((dec.acao, dec.aviso), (COMPRAR as f64, 0.0));
        let e = ler(&caminho_fonte(&d, K, Fonte::Demo)).unwrap();
        assert!(!e.pausado);
        assert_eq!(e.log.len(), 26); // o log antigo fica para auditoria
        assert_eq!(e.trades_desde_liberacao, 1);
        // a pausa volta quando os trades depois da liberação justificarem (min_trades_pausa = 20)
        for i in 1..19 {
            ag.trade_fechado(-100.0, 100.0, -10.0, 1000.0, 100 + i).unwrap();
        }
        assert_eq!(ag.status().pausado, 0.0);
        ag.trade_fechado(-100.0, 100.0, -10.0, 1000.0, 200).unwrap();
        let st = ag.status();
        assert_eq!((st.pausado, st.motivo), (1.0, MOTIVO_ACERTO as f64));
        ag.fechar().unwrap();
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn treino_nao_pausa_por_padrao() {
        let d = pasta("treino_pausa");
        let mut ag = abrir(&d, &d, K, Ambiente::Treino, c0()).unwrap();
        for i in 0..40 {
            ag.trade_fechado(-100.0, 100.0, -10.0, 1000.0 - 20.0 * i as f64, i).unwrap();
        }
        assert_eq!(ag.status().pausado, 0.0);
        let dec = ag.decidir(&obs(37), 0);
        assert_ne!(dec.aviso, 2.0);
        ag.fechar().unwrap();
        let e = ler(&caminho_fonte(&d, K, Fonte::Backtest)).unwrap();
        assert!(!e.pausado);
        assert_eq!(e.motivo_pausa, 0);
        assert_eq!((e.episodios_offline, e.episodios_online), (40, 0));
        assert_eq!(e.log.len(), 40);
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn aprender_pausa_so_se_pedido() {
        let d = pasta("aprender_pausa");
        let mut ag = abrir(&d, &d, K, Ambiente::Aprender, Config { pausa_aprender: 1.0, ..c0() }).unwrap();
        for i in 0..25 {
            ag.trade_fechado(-100.0, 100.0, -10.0, 1000.0, i).unwrap();
        }
        assert_eq!(ag.status().pausado, 1.0);
        assert_eq!(ag.decidir(&obs(37), 0).aviso, 2.0);
        ag.fechar().unwrap();
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn obs_invalida_devolve_manter_sem_aprender() {
        let d = pasta("obs_invalida");
        grava_fonte(&d, Fonte::Backtest, &c0(), |e| e.tabela.q[0][37][1] = 5.0);
        let mut ag = abrir(&d, &d, K, Ambiente::Aprender, c0()).unwrap();
        assert_eq!(ag.decidir(&obs(37), 0).acao, COMPRAR as f64);
        ag.trade_fechado(100.0, 100.0, 10.0, 1000.0, 1).unwrap();
        let antes = bt(&ag).tabela.clone();
        let mut ruins = Vec::new();
        let mut o = obs(12);
        o.atr = 0.0;
        ruins.push((o, 0u8));
        let mut o = obs(12);
        o.fechamento = 0.0;
        ruins.push((o, 0));
        let mut o = obs(12);
        o.rsi = f64::NAN;
        ruins.push((o, 0));
        ruins.push((obs(12), 3));
        for (o, lado) in ruins {
            let dec = ag.decidir(&o, lado);
            assert_eq!((dec.acao, dec.aviso), (0.0, 1.0));
            assert_eq!(bt(&ag).tabela, antes);
        }
        // a próxima barra válida aplica o passo pendente com a recompensa guardada
        ag.decidir(&obs(12), 0);
        let esperado = 5.0 + 0.1 * (1.0 + 0.0 - 5.0);
        assert!((bt(&ag).tabela.q[0][37][1] - esperado).abs() < 1e-12);
        ag.fechar().unwrap();
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn acao_nao_executada_vira_manter() {
        let d = pasta("nao_executada");
        grava_fonte(&d, Fonte::Backtest, &c0(), |e| e.tabela.q[0][37][1] = 5.0);
        let mut ag = abrir(&d, &d, K, Ambiente::Aprender, c0()).unwrap();
        assert_eq!(ag.decidir(&obs(37), 0).acao, COMPRAR as f64);
        ag.acao_nao_executada();
        ag.decidir(&obs(12), 0);
        let t = &bt(&ag).tabela;
        assert_eq!(t.n[0][37][MANTER as usize], 1);
        assert_eq!(t.n[0][37][COMPRAR as usize], 0);
        assert_eq!(t.q[0][37][COMPRAR as usize], 5.0);
        ag.fechar().unwrap();
        let _ = std::fs::remove_dir_all(&d);
    }

    fn obs_dia(s: u8, dia: f64) -> Obs {
        Obs { dia, ..obs(s) }
    }

    /// Config sem exploracao, entra sempre (limiar muito negativo) e com teto.
    fn c_teto(teto: f64) -> Config {
        Config { limiar_entrada: -1e9, max_trades_dia: teto, ..c0() }
    }

    #[test]
    fn teto_diario_limita_entradas() {
        let d = pasta("teto");
        let mut ag = abrir(&d, &d, K, Ambiente::Treino, c_teto(2.0)).unwrap();
        let mut entradas = 0;
        for _ in 0..10 {
            // alterna: sem posicao, depois "fechou" e volta a ficar sem posicao
            let dec = ag.decidir(&obs_dia(37, 20000.0), 0);
            if dec.acao == COMPRAR as f64 || dec.acao == VENDER as f64 {
                entradas += 1;
            }
        }
        assert_eq!(entradas, 2);
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn sem_teto_entra_sempre() {
        let d = pasta("sem_teto");
        let mut ag = abrir(&d, &d, K, Ambiente::Treino, c_teto(0.0)).unwrap();
        for _ in 0..10 {
            let a = ag.decidir(&obs_dia(37, 20000.0), 0).acao;
            assert!(a == COMPRAR as f64 || a == VENDER as f64);
        }
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn teto_reinicia_no_dia_seguinte() {
        let d = pasta("teto_dia");
        let mut ag = abrir(&d, &d, K, Ambiente::Treino, c_teto(1.0)).unwrap();
        assert_ne!(ag.decidir(&obs_dia(37, 20000.0), 0).acao, MANTER as f64);
        assert_eq!(ag.decidir(&obs_dia(37, 20000.0), 0).acao, MANTER as f64);
        assert_ne!(ag.decidir(&obs_dia(37, 20001.0), 0).acao, MANTER as f64);
        assert_eq!(ag.decidir(&obs_dia(37, 20001.0), 0).acao, MANTER as f64);
        // tempo andando para tras: apenas reinicia no novo dia, sem panico
        assert_ne!(ag.decidir(&obs_dia(37, 19999.0), 0).acao, MANTER as f64);
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn acao_nao_executada_devolve_vaga() {
        let d = pasta("devolve_vaga");
        let mut ag = abrir(&d, &d, K, Ambiente::Treino, c_teto(1.0)).unwrap();
        assert_ne!(ag.decidir(&obs_dia(37, 20000.0), 0).acao, MANTER as f64);
        ag.acao_nao_executada();
        // a vaga voltou: pode entrar de novo
        assert_ne!(ag.decidir(&obs_dia(37, 20000.0), 0).acao, MANTER as f64);
        // chamar de novo sem nova entrada nao devolve duas vezes
        ag.acao_nao_executada();
        ag.acao_nao_executada();
        assert_ne!(ag.decidir(&obs_dia(37, 20000.0), 0).acao, MANTER as f64);
        assert_eq!(ag.decidir(&obs_dia(37, 20000.0), 0).acao, MANTER as f64);
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn acao_nao_executada_devolve_vaga_sem_aprender() {
        // Otimizacao nao guarda passo pendente, mas a vaga tambem volta
        let d = pasta("devolve_vaga_otim");
        grava_fonte(&d, Fonte::Backtest, &c_teto(1.0), |_| {});
        let mut ag = abrir(&d, &d, K, Ambiente::Otimizacao, c_teto(1.0)).unwrap();
        assert_ne!(ag.decidir(&obs_dia(37, 20000.0), 0).acao, MANTER as f64);
        ag.acao_nao_executada();
        assert_ne!(ag.decidir(&obs_dia(37, 20000.0), 0).acao, MANTER as f64);
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn definir_trades_hoje_respeita_teto() {
        let d = pasta("trades_hoje");
        let mut ag = abrir(&d, &d, K, Ambiente::Treino, c_teto(2.0)).unwrap();
        ag.definir_trades_hoje(20000, 2);
        assert_eq!(ag.decidir(&obs_dia(37, 20000.0), 0).acao, MANTER as f64);
        // no dia seguinte volta a operar
        assert_ne!(ag.decidir(&obs_dia(37, 20001.0), 0).acao, MANTER as f64);
        let _ = std::fs::remove_dir_all(&d);
    }

    fn c_minv(minv: f64) -> Config {
        Config { limiar_entrada: -0.5, min_visitas: minv, ..c0() }
    }

    #[test]
    fn min_visitas_bloqueia_estado_nunca_visto() {
        let d = pasta("minv_bloqueia");
        // Q(comprar) = 0 = Q(manter): com limiar -0,5 entraria; sem visitas, nao
        let mut ag = abrir(&d, &d, K, Ambiente::Treino, c_minv(1.0)).unwrap();
        assert_eq!(ag.decidir(&obs(37), 0).acao, MANTER as f64);
        let _ = std::fs::remove_dir_all(&d);
        // sem a regra entra
        let d = pasta("minv_sem_regra");
        let mut ag = abrir(&d, &d, K, Ambiente::Treino, c_minv(0.0)).unwrap();
        assert_ne!(ag.decidir(&obs(37), 0).acao, MANTER as f64);
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn min_visitas_libera_com_visitas_suficientes() {
        let d = pasta("minv_libera");
        let mut ag = abrir(&d, &d, K, Ambiente::Treino, c_minv(3.0)).unwrap();
        ag.bt.as_mut().unwrap().tabela.n[0][37][COMPRAR as usize] = 2;
        assert_eq!(ag.decidir(&obs(37), 0).acao, MANTER as f64);
        ag.bt.as_mut().unwrap().tabela.n[0][37][COMPRAR as usize] = 3;
        assert_eq!(ag.decidir(&obs(37), 0).acao, COMPRAR as f64);
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn min_visitas_nao_afeta_exploracao() {
        let d = pasta("minv_explora");
        let c = Config { eps_ini: 1.0, eps_min: 1.0, ..c_minv(100.0) };
        let mut ag = abrir(&d, &d, K, Ambiente::Treino, c).unwrap();
        let mut entradas = 0;
        for _ in 0..40 {
            let dec = ag.decidir(&obs(37), 0);
            if dec.acao == COMPRAR as f64 || dec.acao == VENDER as f64 {
                assert_eq!(dec.exploracao, 1.0);
                entradas += 1;
            }
        }
        assert!(entradas > 0);
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn min_visitas_nao_conta_no_teto() {
        let d = pasta("minv_teto");
        let c = Config { max_trades_dia: 1.0, ..c_minv(1.0) };
        let mut ag = abrir(&d, &d, K, Ambiente::Treino, c).unwrap();
        for _ in 0..5 {
            assert_eq!(ag.decidir(&obs_dia(37, 20000.0), 0).acao, MANTER as f64);
        }
        // a celula ganha visitas: a vaga do dia continua livre
        ag.bt.as_mut().unwrap().tabela.n[0][37][COMPRAR as usize] = 1;
        assert_eq!(ag.decidir(&obs_dia(37, 20000.0), 0).acao, COMPRAR as f64);
        assert_eq!(ag.decidir(&obs_dia(37, 20000.0), 0).acao, MANTER as f64);
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn min_visitas_arredonda_e_ignora_invalidos() {
        for (x, bloqueia) in [(0.4, false), (0.5, true), (f64::NAN, false), (f64::INFINITY, false), (-3.0, false)] {
            let d = pasta("minv_valores");
            let mut ag = abrir(&d, &d, K, Ambiente::Treino, c_minv(x)).unwrap();
            let a = ag.decidir(&obs(37), 0).acao;
            assert_eq!(a == MANTER as f64, bloqueia, "min_visitas = {}", x);
            let _ = std::fs::remove_dir_all(&d);
        }
    }

    #[test]
    fn fim_de_episodio_zera_pendente() {
        let d = pasta("fim_episodio");
        let mut ag = abrir(&d, &d, K, Ambiente::Treino, c0()).unwrap();
        ag.decidir(&obs(37), 0);
        ag.trade_fechado(100.0, 100.0, 1.0, 0.0, 1).unwrap();
        ag.fim_de_episodio();
        ag.decidir(&obs(12), 0);
        assert_eq!(bt(&ag).tabela, Tabela::nova());
        ag.fechar().unwrap();
        let _ = std::fs::remove_dir_all(&d);
    }
}
