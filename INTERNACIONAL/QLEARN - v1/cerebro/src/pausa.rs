//! Pausa automática: decide, a partir do log recente de trades, se o robô deve pausar.

use crate::config::Config;
use crate::fonte::TradeLog;

pub const MOTIVO_NENHUM: u8 = 0;
pub const MOTIVO_DD: u8 = 1;
pub const MOTIVO_ACERTO: u8 = 2;
pub const MOTIVO_PF: u8 = 3;

/// Retorna o motivo da pausa (0 = nenhum) sobre os últimos `janela_pausa` trades.
/// Ordem: DD, acerto, PF; a primeira condição que dispara vence.
pub fn avaliar(log: &[TradeLog], c: &Config) -> u8 {
    let n_janela = c.janela_pausa as usize;
    let inicio = log.len().saturating_sub(n_janela);
    let janela = &log[inicio..];
    if janela.is_empty() {
        return MOTIVO_NENHUM;
    }

    // 1. Drawdown sobre o saldo (ignorado se algum saldo <= 0).
    if janela.iter().all(|t| t.saldo > 0.0) {
        let mut pico = janela[0].saldo;
        let mut dd_max = 0.0_f64;
        for t in janela {
            if t.saldo > pico {
                pico = t.saldo;
            }
            let dd = (pico - t.saldo) / pico * 100.0;
            if dd > dd_max {
                dd_max = dd;
            }
        }
        if dd_max > c.dd_max_pct {
            return MOTIVO_DD;
        }
    }

    let n = janela.len();
    if (n as f64) >= c.min_trades_pausa {
        // 2. Taxa de acerto: r_mult > 0 conta como ganho.
        let ganhos = janela.iter().filter(|t| t.r_mult > 0.0).count();
        let acerto = ganhos as f64 / n as f64;
        if acerto < c.acerto_min {
            return MOTIVO_ACERTO;
        }

        // 3. Profit factor: soma positiva / |soma negativa| (sem negativos = infinito).
        let soma_pos: f64 = janela.iter().map(|t| t.r_mult).filter(|r| *r > 0.0).sum();
        let soma_neg: f64 = janela.iter().map(|t| t.r_mult).filter(|r| *r < 0.0).sum();
        if soma_neg != 0.0 {
            let pf = soma_pos / soma_neg.abs();
            if pf < c.pf_min {
                return MOTIVO_PF;
            }
        }
    }

    MOTIVO_NENHUM
}

#[cfg(test)]
mod testes {
    use super::*;

    fn trade(r: f64, saldo: f64) -> TradeLog {
        TradeLog {
            tempo: 0,
            r_mult: r,
            pts: 0.0,
            dinheiro: 0.0,
            saldo,
        }
    }

    /// Log de `ganhos` trades +1R seguidos de `perdas` trades -1R, saldo 0 (DD ignorado).
    fn log_rs(ganhos: usize, perdas: usize) -> Vec<TradeLog> {
        let mut v = Vec::new();
        for _ in 0..ganhos {
            v.push(trade(1.0, 0.0));
        }
        for _ in 0..perdas {
            v.push(trade(-1.0, 0.0));
        }
        v
    }

    #[test]
    fn sem_trades() {
        let c = Config::default();
        assert_eq!(avaliar(&[], &c), MOTIVO_NENHUM);
    }

    #[test]
    fn dd_dispara() {
        let c = Config::default();
        let log = vec![trade(0.0, 10000.0), trade(0.0, 9500.0), trade(0.0, 8900.0)];
        assert_eq!(avaliar(&log, &c), MOTIVO_DD);
    }

    #[test]
    fn acerto_baixo() {
        let c = Config::default();
        // 20 trades, 5 ganhos: acerto 0.25 < 0.30
        let log = log_rs(5, 15);
        assert_eq!(avaliar(&log, &c), MOTIVO_ACERTO);
    }

    #[test]
    fn acerto_ignorado_com_poucos_trades() {
        let c = Config::default();
        // 10 trades, 1 ganho: acerto baixo, mas abaixo de min_trades_pausa (20)
        let log = log_rs(1, 9);
        assert_eq!(avaliar(&log, &c), MOTIVO_NENHUM);
    }

    #[test]
    fn pf_baixo() {
        let c = Config::default();
        // 20 trades: acerto 0.4 >= 0.30; PF = 8 / 12 = 0.667 < 0.9
        let log = log_rs(8, 12);
        assert_eq!(avaliar(&log, &c), MOTIVO_PF);
    }

    #[test]
    fn saldo_zero_ignora_dd() {
        let c = Config::default();
        // saldo 0 nao entra no DD; sem trades suficientes para acerto/PF
        let log = vec![trade(0.0, 10000.0), trade(0.0, 0.0), trade(0.0, 1.0)];
        assert_eq!(avaliar(&log, &c), MOTIVO_NENHUM);
    }

    #[test]
    fn janela_so_ultimos() {
        let c = Config::default();
        // 40 perdas antigas seguidas de 30 trades bons: a janela de 30 so ve os bons
        let mut log = log_rs(0, 40);
        log.extend(log_rs(30, 0));
        assert_eq!(avaliar(&log, &c), MOTIVO_NENHUM);
    }
}
