//! Recompensa de um trade (§6.7). Função pura: resultado e risco em pontos.

use crate::config::Config;

/// Recompensa de um trade a partir do resultado e do risco, em pontos.
///
/// `R = resultado_pts / risco_pts`. Com `R >= 0` a recompensa é `sqrt(R)`,
/// multiplicada por `bonus_rr_mult` quando `R > bonus_rr_limiar`. Com `R < 0`
/// é `-peso_perda * sqrt(|R|)`. Retorna `None` se `risco_pts <= 0` ou se
/// qualquer entrada não for finita.
pub fn recompensa(resultado_pts: f64, risco_pts: f64, c: &Config) -> Option<f64> {
    if !resultado_pts.is_finite() || !risco_pts.is_finite() || risco_pts <= 0.0 {
        return None;
    }
    let r = resultado_pts / risco_pts;
    if r >= 0.0 {
        let base = r.sqrt();
        if r > c.bonus_rr_limiar {
            Some(base * c.bonus_rr_mult)
        } else {
            Some(base)
        }
    } else {
        Some(-c.peso_perda * (-r).sqrt())
    }
}

#[cfg(test)]
mod testes {
    use super::*;

    fn perto(a: f64, b: f64) -> bool {
        (a - b).abs() < 1e-12
    }

    #[test]
    fn ganho_1r() {
        let c = Config::default();
        assert!(perto(recompensa(100.0, 100.0, &c).unwrap(), 1.0));
    }

    #[test]
    fn ganho_4r_com_bonus() {
        let c = Config::default();
        assert!(perto(recompensa(400.0, 100.0, &c).unwrap(), 2.5));
    }

    #[test]
    fn ganho_1_5r_sem_bonus() {
        let c = Config::default();
        assert!(perto(recompensa(150.0, 100.0, &c).unwrap(), 1.5_f64.sqrt()));
    }

    #[test]
    fn perda_1r() {
        let c = Config::default();
        assert!(perto(recompensa(-100.0, 100.0, &c).unwrap(), -1.5));
    }

    #[test]
    fn perda_4r() {
        let c = Config::default();
        assert!(perto(recompensa(-400.0, 100.0, &c).unwrap(), -3.0));
    }

    #[test]
    fn zero() {
        let c = Config::default();
        assert!(perto(recompensa(0.0, 100.0, &c).unwrap(), 0.0));
    }

    #[test]
    fn risco_zero() {
        let c = Config::default();
        assert!(recompensa(100.0, 0.0, &c).is_none());
        assert!(recompensa(100.0, -5.0, &c).is_none());
    }

    #[test]
    fn entrada_nao_finita() {
        let c = Config::default();
        assert!(recompensa(f64::NAN, 100.0, &c).is_none());
        assert!(recompensa(100.0, f64::INFINITY, &c).is_none());
        assert!(recompensa(f64::NEG_INFINITY, 100.0, &c).is_none());
        assert!(recompensa(100.0, f64::NAN, &c).is_none());
    }
}
