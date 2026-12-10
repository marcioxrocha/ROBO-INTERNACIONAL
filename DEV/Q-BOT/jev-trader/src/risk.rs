//! Política (probabilidades → direção) e gestão de risco (tamanho, perda diária,
//! horários). Nada aqui usa IA: são as regras que a IA não pode furar.

use crate::config::{hhmm, Config};
use crate::features::Features;
use crate::model::{Direcao, Verdict};
use chrono::NaiveDate;

/// Converte o veredito em direção usando os limiares do config.
pub fn politica(v: &Verdict, cfg: &Config) -> Direcao {
    let e = &cfg.estrategia;
    if v.conviccao < e.conviccao_min || v.alinhado < e.alinhado_min {
        return Direcao::Fora;
    }
    if v.p_alta >= e.prob_min && v.p_alta > v.p_baixa {
        Direcao::Compra
    } else if v.p_baixa >= e.prob_min && v.p_baixa > v.p_alta {
        Direcao::Venda
    } else {
        Direcao::Fora
    }
}

/// Stop em pontos, proporcional ao ATR e arredondado para cima no tick.
pub fn stop_pts(f: &Features, cfg: &Config) -> f64 {
    let e = &cfg.estrategia;
    let raw = (f.atr14 * e.stop_atr_mult).clamp(e.stop_min_pts, e.stop_max_pts);
    arred_tick_cima(raw, cfg.ativo.tick)
}

/// Alvo em pontos; 0 = sem alvo fixo (saída por stop, stop móvel ou horário).
pub fn alvo_pts(stop: f64, cfg: &Config) -> f64 {
    if cfg.estrategia.alvo_rr <= 0.0 {
        return 0.0;
    }
    arred_tick_cima(stop * cfg.estrategia.alvo_rr, cfg.ativo.tick)
}

/// Novo stop depois do fechamento de um candle (breakeven e stop móvel).
/// Nunca afasta o stop: só aproxima a favor da posição.
pub fn ajustar_stop(dir: i32, preco: f64, risco_pts: f64, sl: f64, close: f64, be_r: f64, trail_r: f64, tick: f64) -> f64 {
    if risco_pts <= 0.0 || dir == 0 {
        return sl;
    }
    let d = dir as f64;
    let fav = (close - preco) * d;
    let mut novo = sl;
    let melhor = |a: f64, b: f64| if d > 0.0 { a.max(b) } else { a.min(b) };
    if be_r > 0.0 && fav >= be_r * risco_pts {
        novo = melhor(novo, preco);
    }
    if trail_r > 0.0 {
        let cand = close - d * trail_r * risco_pts;
        // arredonda no tick, sempre para o lado conservador (mais longe do preço)
        let cand = if d > 0.0 { (cand / tick).floor() * tick } else { (cand / tick).ceil() * tick };
        if (cand - preco) * d > -risco_pts {
            novo = melhor(novo, cand);
        }
    }
    novo
}

pub fn arred_tick_cima(x: f64, tick: f64) -> f64 {
    (x / tick).ceil() * tick
}

/// Risco em R$ de 1 contrato se o stop for atingido (inclui custos e derrapagem).
pub fn risco_por_contrato(stop: f64, cfg: &Config) -> f64 {
    let c = &cfg.conta;
    let vp = cfg.ativo.valor_ponto;
    stop * vp + 2.0 * c.custo_por_contrato_brl + 2.0 * c.slippage_pts * vp
}

/// Limite de perda do dia em R$ (None = sem limite).
pub fn limite_diario(capital_inicio_dia: f64, cfg: &Config) -> Option<f64> {
    let c = &cfg.conta;
    let a = c.perda_diaria_max_pct.map(|p| capital_inicio_dia * p / 100.0);
    match (a, c.perda_diaria_max_brl) {
        (Some(x), Some(y)) => Some(x.min(y)),
        (Some(x), None) => Some(x),
        (None, Some(y)) => Some(y),
        (None, None) => None,
    }
}

/// Quantos contratos operar.
/// Regra: risco do trade ≤ capital × risco_por_trade_pct, e ≤ o que ainda
/// resta do limite diário; também limitado por margem e por max_contratos.
pub fn tamanho(capital: f64, stop: f64, perda_restante: Option<f64>, cfg: &Config) -> u32 {
    let c = &cfg.conta;
    let rc = risco_por_contrato(stop, cfg);
    if rc <= 0.0 || capital <= 0.0 {
        return 0;
    }
    let mut n = (capital * c.risco_por_trade_pct / 100.0 / rc).floor();
    if let Some(r) = perda_restante {
        n = n.min((r.max(0.0) / rc).floor());
    }
    n = n.min((capital / c.margem_por_contrato_brl).floor());
    n = n.min(c.max_contratos as f64);
    n.max(0.0) as u32
}

/// Estado do dia usado pelos vetos.
#[derive(Debug, Clone)]
pub struct EstadoDia {
    pub dia: NaiveDate,
    pub capital_inicio_dia: f64,
    pub pl_dia: f64,
    pub trades: u32,
    pub bloqueado: bool,
    pub motivo_bloqueio: String,
    /// Horário (t do candle) até quando não abrir nova operação.
    pub cooldown_ate: i64,
    /// Perdas seguidas no dia.
    pub perdas_seguidas: u32,
}

impl EstadoDia {
    pub fn novo(dia: NaiveDate, capital: f64) -> Self {
        Self {
            dia,
            capital_inicio_dia: capital,
            pl_dia: 0.0,
            trades: 0,
            bloqueado: false,
            motivo_bloqueio: String::new(),
            cooldown_ate: 0,
            perdas_seguidas: 0,
        }
    }

    pub fn perda_restante(&self, cfg: &Config) -> Option<f64> {
        limite_diario(self.capital_inicio_dia, cfg).map(|l| l + self.pl_dia.min(0.0))
    }

    /// Atualiza o bloqueio se o limite diário foi atingido.
    pub fn checar_limite(&mut self, cfg: &Config) {
        if let Some(l) = limite_diario(self.capital_inicio_dia, cfg) {
            if self.pl_dia <= -l && !self.bloqueado {
                self.bloqueado = true;
                self.motivo_bloqueio = format!("perda diária de R$ {:.2} atingiu o limite de R$ {:.2}", -self.pl_dia, l);
            }
        }
    }
}

pub struct Horarios {
    pub inicio: u32,
    pub fim: u32,
    pub zerar: u32,
    pub janelas: Vec<(u32, u32)>,
}

impl Horarios {
    pub fn de(cfg: &Config) -> Self {
        let e = &cfg.estrategia;
        Self {
            inicio: hhmm(&e.inicio_entradas).unwrap_or(555),
            fim: hhmm(&e.fim_entradas).unwrap_or(1050),
            zerar: hhmm(&e.zerar_as).unwrap_or(1070),
            janelas: e
                .janelas_bloqueadas
                .iter()
                .filter_map(|j| {
                    let (a, b) = j.split_once('-')?;
                    Some((hhmm(a).ok()?, hhmm(b).ok()?))
                })
                .collect(),
        }
    }
    pub fn pode_entrar(&self, minuto: u32) -> bool {
        minuto >= self.inicio && minuto < self.fim && !self.janelas.iter().any(|(a, b)| minuto >= *a && minuto < *b)
    }
    pub fn deve_zerar(&self, minuto: u32) -> bool {
        minuto >= self.zerar
    }
}

/// Resultado da avaliação de uma nova entrada.
#[derive(Debug, Clone)]
pub struct Entrada {
    pub direcao: Direcao,
    pub contratos: u32,
    pub sl_pts: f64,
    pub tp_pts: f64,
    pub motivo: String,
}

/// Aplica política + vetos para decidir se abre posição agora.
pub fn avaliar_entrada(
    v: &Verdict,
    f: &Features,
    capital: f64,
    estado: &EstadoDia,
    hor: &Horarios,
    cfg: &Config,
) -> Entrada {
    let fora = |m: String| Entrada { direcao: Direcao::Fora, contratos: 0, sl_pts: 0.0, tp_pts: 0.0, motivo: m };
    if capital < cfg.conta.capital_inicial * cfg.conta.parar_se_capital_abaixo_pct / 100.0 {
        return fora(format!("capital abaixo de {}% do inicial", cfg.conta.parar_se_capital_abaixo_pct));
    }
    if estado.bloqueado {
        return fora(format!("dia bloqueado: {}", estado.motivo_bloqueio));
    }
    if !hor.pode_entrar(f.minuto) {
        return fora("fora do horário de entradas".into());
    }
    if estado.trades >= cfg.estrategia.max_trades_dia {
        return fora("máximo de trades do dia".into());
    }
    if f.t < estado.cooldown_ate {
        return fora("cooldown".into());
    }
    let e = &cfg.estrategia;
    if e.max_perdas_seguidas > 0 && estado.perdas_seguidas >= e.max_perdas_seguidas {
        return fora(format!("{} perdas seguidas hoje", estado.perdas_seguidas));
    }
    if e.filtro_range_dia_atr > 0.0 && (f.max_dia - f.min_dia) / f.atr14.max(1.0) < e.filtro_range_dia_atr {
        return fora("dia sem amplitude (filtro de range)".into());
    }
    let d = politica(v, cfg);
    if d == Direcao::Fora {
        return fora(format!(
            "sem sinal (alta {:.2} baixa {:.2} conv {:.1} alinh {:.2})",
            v.p_alta, v.p_baixa, v.conviccao, v.alinhado
        ));
    }
    let sl = stop_pts(f, cfg);
    let tp = alvo_pts(sl, cfg);
    let n = tamanho(capital, sl, estado.perda_restante(cfg), cfg);
    if n == 0 {
        return fora(format!(
            "capital/risco insuficiente para 1 contrato (risco de 1 contrato R$ {:.2})",
            risco_por_contrato(sl, cfg)
        ));
    }
    Entrada {
        direcao: d,
        contratos: n,
        sl_pts: sl,
        tp_pts: tp,
        motivo: format!("{:?} p={:.2}/{:.2} conv {:.1} alinh {:.2}", d, v.p_alta, v.p_baixa, v.conviccao, v.alinhado),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn cfg(cap: f64, risco: f64, diario: Option<f64>) -> Config {
        let t = format!(
            r#"
[conta]
capital_inicial = {cap}
risco_por_trade_pct = {risco}
{}
max_contratos = 50
margem_por_contrato_brl = 100
custo_por_contrato_brl = 0.5
slippage_pts = 5
[ativo]
[estrategia]
"#,
            diario.map(|d| format!("perda_diaria_max_pct = {d}")).unwrap_or_default()
        );
        toml::from_str(&t).unwrap()
    }

    #[test]
    fn tamanho_por_risco() {
        // capital 10k, 1% = R$100; stop 150 pts = R$30 + custos 1 + slip 2 = R$33 → 3 contratos
        let c = cfg(10_000.0, 1.0, None);
        assert_eq!(tamanho(10_000.0, 150.0, None, &c), 3);
        // capital 2k, 1% = R$20 < R$33 → 0 (não opera)
        assert_eq!(tamanho(2_000.0, 150.0, None, &c), 0);
    }

    #[test]
    fn stop_movel_e_breakeven() {
        // comprado a 1000, risco 100: preço a 1100 (1R) → breakeven leva o stop a 1000
        assert_eq!(ajustar_stop(1, 1000.0, 100.0, 900.0, 1100.0, 1.0, 0.0, 5.0), 1000.0);
        // trailing 1,5R a 1200 → 1200 - 150 = 1050
        assert_eq!(ajustar_stop(1, 1000.0, 100.0, 1000.0, 1200.0, 1.0, 1.5, 5.0), 1050.0);
        // nunca afasta: preço voltou a 1080 → mantém 1050
        assert_eq!(ajustar_stop(1, 1000.0, 100.0, 1050.0, 1080.0, 1.0, 1.5, 5.0), 1050.0);
        // vendido a 1000, preço a 850, trailing 1R → 950
        assert_eq!(ajustar_stop(-1, 1000.0, 100.0, 1100.0, 850.0, 0.0, 1.0, 5.0), 950.0);
    }

    #[test]
    fn limite_diario_corta_tamanho() {
        let c = cfg(10_000.0, 2.0, Some(1.0)); // risco 200, limite diário 100
        let mut e = EstadoDia::novo(NaiveDate::from_ymd_opt(2026, 9, 1).unwrap(), 10_000.0);
        assert_eq!(tamanho(10_000.0, 150.0, e.perda_restante(&c), &c), 3);
        e.pl_dia = -60.0;
        assert_eq!(tamanho(10_000.0, 150.0, e.perda_restante(&c), &c), 1);
        e.pl_dia = -100.0;
        e.checar_limite(&c);
        assert!(e.bloqueado);
    }
}
