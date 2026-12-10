//! Indicadores calculados sobre a janela de candles fechados.
//! A MESMA função roda no live e no backtest, garantindo decisões idênticas.

use crate::model::Candle;
use serde::Serialize;

#[derive(Debug, Clone, Serialize, Default)]
pub struct Features {
    pub t: i64,
    pub minuto: u32,
    pub close: f64,
    pub ema9: f64,
    pub ema21: f64,
    pub rsi14: f64,
    pub atr14: f64,
    pub vwap: f64,
    pub dist_vwap_pts: f64,
    pub ret5_pts: f64,
    pub ret15_pts: f64,
    pub abertura_dia: f64,
    pub var_dia_pts: f64,
    pub max_dia: f64,
    pub min_dia: f64,
    /// 0 = na mínima do dia, 1 = na máxima.
    pub pos_range_dia: f64,
    /// Volume dos últimos 5 candles / média dos 60 anteriores.
    pub vol_rel: f64,
    pub candles_no_dia: usize,
}

/// Número mínimo de candles para calcular tudo.
pub const MIN_CANDLES: usize = 30;

pub fn calcular(janela: &[Candle]) -> Option<Features> {
    let n = janela.len();
    if n < MIN_CANDLES {
        return None;
    }
    let last = janela[n - 1];
    let closes: Vec<f64> = janela.iter().map(|c| c.c).collect();

    let ema = |p: usize| -> f64 {
        let k = 2.0 / (p as f64 + 1.0);
        let mut e = closes[0];
        for &c in &closes[1..] {
            e = c * k + e * (1.0 - k);
        }
        e
    };

    // RSI de Wilder
    let per = 14usize;
    let mut ganho = 0.0;
    let mut perda = 0.0;
    for i in 1..=per {
        let d = closes[i] - closes[i - 1];
        if d > 0.0 { ganho += d } else { perda -= d }
    }
    ganho /= per as f64;
    perda /= per as f64;
    for i in per + 1..n {
        let d = closes[i] - closes[i - 1];
        let (g, p) = if d > 0.0 { (d, 0.0) } else { (0.0, -d) };
        ganho = (ganho * (per as f64 - 1.0) + g) / per as f64;
        perda = (perda * (per as f64 - 1.0) + p) / per as f64;
    }
    let rsi = if perda == 0.0 { 100.0 } else { 100.0 - 100.0 / (1.0 + ganho / perda) };

    // ATR de Wilder
    let mut atr = 0.0;
    for i in 1..=per {
        atr += tr(&janela[i], janela[i - 1].c);
    }
    atr /= per as f64;
    for i in per + 1..n {
        atr = (atr * (per as f64 - 1.0) + tr(&janela[i], janela[i - 1].c)) / per as f64;
    }

    // Dados do dia corrente
    let dia = last.dia();
    let ini_dia = janela.iter().rposition(|c| c.dia() != dia).map(|i| i + 1).unwrap_or(0);
    let hoje = &janela[ini_dia..];
    let (mut pv, mut vv) = (0.0, 0.0);
    let mut mx = f64::MIN;
    let mut mn = f64::MAX;
    for c in hoje {
        let tp = (c.h + c.l + c.c) / 3.0;
        let v = c.v.max(1.0);
        pv += tp * v;
        vv += v;
        mx = mx.max(c.h);
        mn = mn.min(c.l);
    }
    let vwap = pv / vv;
    let abertura = hoje[0].o;
    let pos = if mx > mn { (last.c - mn) / (mx - mn) } else { 0.5 };

    let ret = |k: usize| if n > k { last.c - closes[n - 1 - k] } else { 0.0 };

    let vol5: f64 = janela[n.saturating_sub(5)..].iter().map(|c| c.v).sum::<f64>() / 5.0;
    let base = &janela[n.saturating_sub(65)..n.saturating_sub(5)];
    let vol60 = if base.is_empty() { vol5 } else { base.iter().map(|c| c.v).sum::<f64>() / base.len() as f64 };

    Some(Features {
        t: last.t,
        minuto: last.minuto(),
        close: last.c,
        ema9: ema(9),
        ema21: ema(21),
        rsi14: rsi,
        atr14: atr,
        vwap,
        dist_vwap_pts: last.c - vwap,
        ret5_pts: ret(5),
        ret15_pts: ret(15),
        abertura_dia: abertura,
        var_dia_pts: last.c - abertura,
        max_dia: mx,
        min_dia: mn,
        pos_range_dia: pos,
        vol_rel: if vol60 > 0.0 { vol5 / vol60 } else { 1.0 },
        candles_no_dia: hoje.len(),
    })
}

fn tr(c: &Candle, prev_close: f64) -> f64 {
    (c.h - c.l).max((c.h - prev_close).abs()).max((c.l - prev_close).abs())
}

impl Features {
    /// Texto compacto para o `state` da Jev.
    pub fn resumo(&self) -> String {
        format!(
            "Hora {:02}:{:02}. Último {:.0}. Dia: abertura {:.0}, variação {:+.0} pts, máx {:.0}, mín {:.0}, posição no range {:.0}%. \
             VWAP {:.0} (preço {:+.0} pts da VWAP). EMA9 {:.0} vs EMA21 {:.0} ({}). RSI14 {:.1}. ATR14 {:.0} pts. \
             Variação 5 candles {:+.0} pts, 15 candles {:+.0} pts. Volume relativo {:.2}x.",
            self.minuto / 60,
            self.minuto % 60,
            self.close,
            self.abertura_dia,
            self.var_dia_pts,
            self.max_dia,
            self.min_dia,
            self.pos_range_dia * 100.0,
            self.vwap,
            self.dist_vwap_pts,
            self.ema9,
            self.ema21,
            if self.ema9 > self.ema21 { "EMA9 acima" } else { "EMA9 abaixo" },
            self.rsi14,
            self.atr14,
            self.ret5_pts,
            self.ret15_pts,
            self.vol_rel
        )
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn calcula_em_serie_simples() {
        let base = 1_700_000_000i64 - (1_700_000_000i64 % 86400) + 9 * 3600;
        let c: Vec<Candle> = (0..60)
            .map(|i| {
                let p = 100_000.0 + i as f64 * 10.0;
                Candle { t: base + i * 60, o: p, h: p + 10.0, l: p - 5.0, c: p + 5.0, v: 100.0 }
            })
            .collect();
        let f = calcular(&c).unwrap();
        assert!(f.ema9 > f.ema21);
        assert!(f.rsi14 > 70.0);
        assert!(f.atr14 > 0.0);
        assert_eq!(f.candles_no_dia, 60);
    }
}
