//! Tipos compartilhados entre live, backtest e simulação.

use chrono::{DateTime, NaiveDate, NaiveDateTime, Timelike};
use serde::{Deserialize, Serialize};

/// Candle. `t` = segundos desde 1970 no horário do servidor da corretora
/// (horário de Brasília nas corretoras B3), tratado como horário "de parede".
#[derive(Debug, Clone, Copy, Serialize, Deserialize, PartialEq)]
pub struct Candle {
    pub t: i64,
    pub o: f64,
    pub h: f64,
    pub l: f64,
    pub c: f64,
    #[serde(default)]
    pub v: f64,
}

impl Candle {
    pub fn dt(&self) -> NaiveDateTime {
        DateTime::from_timestamp(self.t, 0)
            .map(|d| d.naive_utc())
            .unwrap_or_default()
    }
    pub fn dia(&self) -> NaiveDate {
        self.dt().date()
    }
    /// Minutos desde meia-noite.
    pub fn minuto(&self) -> u32 {
        let d = self.dt();
        d.hour() * 60 + d.minute()
    }
}

/// Retrato do mercado escrito pelo EA em `market.json`.
#[derive(Debug, Clone, Deserialize, Serialize)]
pub struct Market {
    pub symbol: String,
    pub bar_time: i64,
    #[serde(default)]
    pub server_time: i64,
    pub bid: f64,
    pub ask: f64,
    /// Posição atual em contratos: +n comprado, -n vendido.
    pub position: i32,
    #[serde(default)]
    pub position_price: f64,
    #[serde(default)]
    pub equity: f64,
    #[serde(default)]
    pub balance: f64,
    /// Resultado do dia (realizado + aberto) em R$, calculado pelo EA.
    #[serde(default)]
    pub pl_dia: f64,
    /// true se o EA bloqueou o dia (perda diária de backup ou STOP).
    #[serde(default)]
    pub ea_bloqueado: bool,
    pub candles: Vec<Candle>,
}

/// Resposta do decisor (Jev ou regras), sempre no mesmo formato.
#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct Verdict {
    pub p_alta: f64,
    pub p_baixa: f64,
    pub p_lateral: f64,
    /// Convicção na escala 0–10.
    pub conviccao: f64,
    /// Probabilidade de o sinal estar alinhado ao viés e sem evento próximo.
    pub alinhado: f64,
    pub fonte: String,
    #[serde(default)]
    pub custo_usd: f64,
}

/// Direção pedida pela política.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
pub enum Direcao {
    Compra,
    Venda,
    Fora,
}

impl Direcao {
    pub fn sinal(&self) -> i32 {
        match self {
            Direcao::Compra => 1,
            Direcao::Venda => -1,
            Direcao::Fora => 0,
        }
    }
}

/// Ordem final (posição-alvo) enviada ao EA.
#[derive(Debug, Clone, Serialize)]
pub struct Alvo {
    pub id: i64,
    pub bar_time: i64,
    /// Contratos com sinal: +2 = comprado 2, -1 = vendido 1, 0 = zerado.
    pub contratos: i32,
    pub sl_pts: f64,
    pub tp_pts: f64,
    /// Breakeven e stop móvel (múltiplos do risco inicial; 0 = desliga), executados pelo EA.
    pub be_r: f64,
    pub trail_r: f64,
    pub motivo: String,
}

impl Alvo {
    pub fn linha_csv(&self) -> String {
        format!(
            "{};{};{};{:.0};{:.0};{:.2};{:.2}",
            self.id, self.bar_time, self.contratos, self.sl_pts, self.tp_pts, self.be_r, self.trail_r
        )
    }
}
