//! Simulação Monte Carlo de cenários futuros (6 meses, 1 ano, 5 anos).
//!
//! Método: bootstrap por DIA. Sorteia dias de pregão do backtest (com
//! reposição), preservando quantos trades cada dia teve e a sequência deles.
//! Cada trade é reprocessado com o capital do cenário: o tamanho da posição é
//! recalculado pelas regras de risco (risco %, perda diária, margem, teto de
//! contratos), e o resultado é o R-múltiplo histórico × risco em R$.

use crate::backtest::{Dia, Trade};
use crate::config::Config;
use crate::risk::{self, EstadoDia};
use chrono::NaiveDate;
use rand::rngs::StdRng;
use rand::{Rng, SeedableRng};
use serde::Serialize;

#[derive(Debug, Clone, Serialize)]
pub struct Horizonte {
    pub nome: String,
    pub pregoes: usize,
    /// Percentis do capital por dia: [p5, p25, p50, p75, p95]
    pub bandas: Vec<[f64; 5]>,
    pub finais: Vec<f64>,
    pub p_final: [f64; 5],
    pub prob_prejuizo: f64,
    pub prob_perder_20: f64,
    pub prob_parada: f64,
    pub dd_mediano_pct: f64,
    pub dd_p95_pct: f64,
    pub retorno_mediano_pct: f64,
}

pub fn parse_periodos(s: &str) -> Vec<(String, usize)> {
    s.split(',')
        .filter_map(|p| {
            let p = p.trim().to_lowercase();
            match p.as_str() {
                "6m" => Some(("6 meses".into(), 126)),
                "1a" | "1y" | "12m" => Some(("1 ano".into(), 252)),
                "2a" | "2y" => Some(("2 anos".into(), 504)),
                "3a" | "3y" => Some(("3 anos".into(), 756)),
                "5a" | "5y" => Some(("5 anos".into(), 1260)),
                "3m" => Some(("3 meses".into(), 63)),
                _ => None,
            }
        })
        .collect()
}

pub fn simular(dias: &[Dia], trades: &[Trade], cfg: &Config, horizontes: &[(String, usize)], rodadas: usize, seed: u64) -> Vec<Horizonte> {
    // agrupa trades por dia do backtest
    let mut por_dia: Vec<Vec<&Trade>> = Vec::with_capacity(dias.len());
    let mut idx = 0;
    for d in dias {
        let mut v = Vec::new();
        while idx < trades.len() && trades[idx].dia < d.dia {
            idx += 1;
        }
        while idx < trades.len() && trades[idx].dia == d.dia {
            v.push(&trades[idx]);
            idx += 1;
        }
        por_dia.push(v);
    }
    if por_dia.is_empty() {
        return vec![];
    }
    let cap0 = cfg.conta.capital_inicial;
    let parada = cap0 * cfg.conta.parar_se_capital_abaixo_pct / 100.0;
    let dummy = NaiveDate::from_ymd_opt(2000, 1, 1).unwrap();

    horizontes
        .iter()
        .enumerate()
        .map(|(hi, (nome, n))| {
            let mut rng = StdRng::seed_from_u64(seed.wrapping_add(hi as u64 * 7919));
            let mut caminhos: Vec<Vec<f32>> = Vec::with_capacity(rodadas);
            let mut dds = Vec::with_capacity(rodadas);
            let mut parou = 0usize;
            for _ in 0..rodadas {
                let mut cap = cap0;
                let mut pico = cap0;
                let mut dd = 0.0f64;
                let mut cam = Vec::with_capacity(*n);
                let mut parado = false;
                for _ in 0..*n {
                    if !parado && cap < parada {
                        parado = true;
                    }
                    if !parado {
                        let dia = &por_dia[rng.gen_range(0..por_dia.len())];
                        let mut est = EstadoDia::novo(dummy, cap);
                        for t in dia {
                            if est.bloqueado {
                                break;
                            }
                            let q = risk::tamanho(cap, t.stop_pts, est.perda_restante(cfg), cfg);
                            if q == 0 {
                                continue;
                            }
                            let pl = t.r_mult * risk::risco_por_contrato(t.stop_pts, cfg) * q as f64;
                            cap += pl;
                            est.pl_dia += pl;
                            est.checar_limite(cfg);
                        }
                    }
                    pico = pico.max(cap);
                    dd = dd.max((pico - cap) / pico);
                    cam.push(cap as f32);
                }
                if parado {
                    parou += 1;
                }
                dds.push(dd * 100.0);
                caminhos.push(cam);
            }
            // percentis por dia
            let mut bandas = Vec::with_capacity(*n);
            let mut col = vec![0f32; rodadas];
            for d in 0..*n {
                for (k, c) in caminhos.iter().enumerate() {
                    col[k] = c[d];
                }
                col.sort_by(|a, b| a.partial_cmp(b).unwrap());
                bandas.push([pct(&col, 0.05), pct(&col, 0.25), pct(&col, 0.50), pct(&col, 0.75), pct(&col, 0.95)]);
            }
            let mut finais: Vec<f64> = caminhos.iter().map(|c| *c.last().unwrap() as f64).collect();
            finais.sort_by(|a, b| a.partial_cmp(b).unwrap());
            dds.sort_by(|a, b| a.partial_cmp(b).unwrap());
            let p_final = *bandas.last().unwrap();
            Horizonte {
                nome: nome.clone(),
                pregoes: *n,
                bandas,
                prob_prejuizo: finais.iter().filter(|&&x| x < cap0).count() as f64 / rodadas as f64 * 100.0,
                prob_perder_20: finais.iter().filter(|&&x| x < cap0 * 0.8).count() as f64 / rodadas as f64 * 100.0,
                prob_parada: parou as f64 / rodadas as f64 * 100.0,
                dd_mediano_pct: dds[dds.len() / 2],
                dd_p95_pct: dds[((dds.len() as f64 * 0.95) as usize).saturating_sub(1)],
                retorno_mediano_pct: (p_final[2] / cap0 - 1.0) * 100.0,
                p_final,
                finais,
            }
        })
        .collect()
}

fn pct(v: &[f32], p: f64) -> f64 {
    let i = ((v.len() as f64 - 1.0) * p).round() as usize;
    v[i] as f64
}
