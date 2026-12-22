//! Estado de aprendizado de uma fonte (backtest / demo / real).

use crate::politica::Rng;
use crate::tabela::Tabela;

pub const LOG_MAX: usize = 200;

#[derive(Clone, Copy, PartialEq, Debug)]
pub enum Fonte {
    Backtest = 0,
    Demo = 1,
    Real = 2,
}

impl Fonte {
    pub fn sufixo(&self) -> &str {
        match self {
            Fonte::Backtest => "backtest",
            Fonte::Demo => "demo",
            Fonte::Real => "real",
        }
    }
}

#[derive(Clone, Copy, PartialEq, Debug)]
pub struct TradeLog {
    pub tempo: i64,
    pub r_mult: f64,
    pub pts: f64,
    pub dinheiro: f64,
    pub saldo: f64,
}

#[derive(Clone, PartialEq, Debug)]
pub struct EstadoFonte {
    pub fonte: Fonte,
    pub hash: u64,
    pub geracao: u64,
    pub chave: String,
    pub tabela: Tabela,
    pub episodios_offline: u64,
    pub episodios_online: u64,
    pub recompensa_acum: f64,
    pub rng: Rng,
    pub pausado: bool,
    pub motivo_pausa: u8,
    /// Trades registrados desde a ultima liberacao da pausa (a pausa so olha estes).
    pub trades_desde_liberacao: u32,
    pub log: Vec<TradeLog>,
}

impl EstadoFonte {
    pub fn novo(fonte: Fonte, hash: u64, chave: &str, semente: u64) -> Self {
        EstadoFonte {
            fonte,
            hash,
            geracao: 0,
            chave: chave.to_string(),
            tabela: Tabela::nova(),
            episodios_offline: 0,
            episodios_online: 0,
            recompensa_acum: 0.0,
            rng: Rng(semente),
            pausado: false,
            motivo_pausa: 0,
            trades_desde_liberacao: 0,
            log: Vec::new(),
        }
    }

    /// Acrescenta ao log; mantem no maximo `LOG_MAX`, descartando o mais antigo.
    /// Conta o trade em `trades_desde_liberacao` (saturando).
    pub fn registrar(&mut self, t: TradeLog) {
        if self.log.len() >= LOG_MAX {
            self.log.remove(0);
        }
        self.log.push(t);
        self.trades_desde_liberacao = self.trades_desde_liberacao.saturating_add(1);
    }
}
