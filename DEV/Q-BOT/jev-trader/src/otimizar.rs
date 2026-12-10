//! Busca de configurações com validação fora da amostra.
//!
//! Divide os pregões em TREINO (início) e VALIDAÇÃO (final, nunca usado na
//! escolha). Testa uma grade de parâmetros no treino, ordena por consistência
//! (estatística t do R médio por trade) e mostra como as melhores se saíram
//! na validação. Uma configuração só merece confiança se for boa nas duas.

use crate::backtest::{self, Stats};
use crate::calendario::Calendario;
use crate::config::Config;
use crate::data;
use crate::decisor::{Regras, Vies};
use crate::model::Candle;
use anyhow::Result;
use serde::Serialize;
use std::path::Path;

#[derive(Debug, Clone, Serialize)]
pub struct Linha {
    pub modo: String,
    pub tf: u32,
    pub stop_atr: f64,
    pub alvo_rr: f64,
    pub conv_min: f64,
    pub prob_min: f64,
    pub treino_trades: usize,
    pub treino_acerto: f64,
    pub treino_pf: f64,
    pub treino_r: f64,
    pub treino_t: f64,
    pub treino_ret: f64,
    pub valid_trades: usize,
    pub valid_acerto: f64,
    pub valid_pf: f64,
    pub valid_r: f64,
    pub valid_ret: f64,
    pub valid_dd: f64,
}

fn t_stat(r: &backtest::Resultado) -> f64 {
    let n = r.trades.len();
    if n < 2 {
        return 0.0;
    }
    let m = r.trades.iter().map(|t| t.r_mult).sum::<f64>() / n as f64;
    let v = r.trades.iter().map(|t| (t.r_mult - m).powi(2)).sum::<f64>() / (n - 1) as f64;
    if v <= 0.0 { 0.0 } else { m / v.sqrt() * (n as f64).sqrt() }
}

fn pf(s: &Stats) -> f64 {
    if s.profit_factor.is_finite() { s.profit_factor } else { 99.0 }
}

/// Separa por dia: primeiros `frac` dos pregões para treino.
fn dividir(c: &[Candle], frac: f64) -> (Vec<Candle>, Vec<Candle>) {
    let n = data::contar_pregoes(c);
    let n_treino = ((n as f64) * frac).round() as usize;
    let valid = data::ultimos_pregoes(c, n - n_treino).to_vec();
    let corte = c.len() - valid.len();
    (c[..corte].to_vec(), valid)
}

pub fn rodar(cfg_base: &Config, m1: &[Candle], cal: &Calendario, frac: f64, min_trades: usize, saida: &Path) -> Result<Vec<Linha>> {
    let modos = ["tendencia", "reversao", "rompimento"];
    let tfs = [1u32, 5];
    let stops = [1.0, 1.5, 2.5];
    let rrs = [1.0, 1.5, 2.5];
    let convs = [5.0, 7.0];
    let probs = [0.55, 0.60];

    let mut combos = Vec::new();
    for m in modos {
        for &tf in &tfs {
            for &s in &stops {
                for &r in &rrs {
                    for &cv in &convs {
                        for &p in &probs {
                            combos.push((m.to_string(), tf, s, r, cv, p));
                        }
                    }
                }
            }
        }
    }
    let dados: Vec<(u32, Vec<Candle>, Vec<Candle>)> = tfs
        .iter()
        .map(|&tf| {
            let c = data::reamostrar(m1, tf);
            let (a, b) = dividir(&c, frac);
            (tf, a, b)
        })
        .collect();
    let (ta, va) = (&dados[0].1, &dados[0].2);
    println!(
        "Treino: {} pregões ({} a {}) · Validação: {} pregões ({} a {}) · {} combinações",
        data::contar_pregoes(ta),
        ta.first().map(|c| c.dia().to_string()).unwrap_or_default(),
        ta.last().map(|c| c.dia().to_string()).unwrap_or_default(),
        data::contar_pregoes(va),
        va.first().map(|c| c.dia().to_string()).unwrap_or_default(),
        va.last().map(|c| c.dia().to_string()).unwrap_or_default(),
        combos.len()
    );

    let nthreads = std::thread::available_parallelism().map(|n| n.get()).unwrap_or(2);
    let feitos = std::sync::atomic::AtomicUsize::new(0);
    let total = combos.len();
    let mut linhas: Vec<Linha> = std::thread::scope(|sc| {
        let partes: Vec<_> = combos
            .chunks(total.div_ceil(nthreads))
            .map(|chunk| {
                let dados = &dados;
                let feitos = &feitos;
                sc.spawn(move || {
                    let vies = Vies::default();
                    let mut out = Vec::new();
                    for (modo, tf, s, r, cv, p) in chunk {
                        let mut cfg = cfg_base.clone();
                        cfg.estrategia.modo_regras = modo.clone();
                        cfg.ativo.timeframe_min = *tf;
                        cfg.estrategia.stop_atr_mult = *s;
                        cfg.estrategia.alvo_rr = *r;
                        cfg.estrategia.conviccao_min = *cv;
                        cfg.estrategia.prob_min = *p;
                        cfg.conta.parar_se_capital_abaixo_pct = 0.0;
                        let (_, tr, va) = dados.iter().find(|d| d.0 == *tf).unwrap();
                        let mut d1 = Regras::de(&cfg);
                        let a = backtest::rodar(tr, &cfg, &mut d1, &vies, cal, |_, _, _| {});
                        let mut d2 = Regras::de(&cfg);
                        let b = backtest::rodar(va, &cfg, &mut d2, &vies, cal, |_, _, _| {});
                        out.push(Linha {
                            modo: modo.clone(),
                            tf: *tf,
                            stop_atr: *s,
                            alvo_rr: *r,
                            conv_min: *cv,
                            prob_min: *p,
                            treino_trades: a.stats.trades,
                            treino_acerto: a.stats.acerto_pct,
                            treino_pf: pf(&a.stats),
                            treino_r: a.stats.expectativa_r,
                            treino_t: t_stat(&a),
                            treino_ret: a.stats.retorno_pct,
                            valid_trades: b.stats.trades,
                            valid_acerto: b.stats.acerto_pct,
                            valid_pf: pf(&b.stats),
                            valid_r: b.stats.expectativa_r,
                            valid_ret: b.stats.retorno_pct,
                            valid_dd: b.stats.max_dd_pct,
                        });
                        let k = feitos.fetch_add(1, std::sync::atomic::Ordering::Relaxed) + 1;
                        if k % 20 == 0 {
                            eprint!("\r  {k}/{total}");
                        }
                    }
                    out
                })
            })
            .collect();
        partes.into_iter().flat_map(|h| h.join().unwrap()).collect()
    });
    eprintln!();

    // ordena pelo treino (validação não participa da escolha)
    linhas.sort_by(|a, b| {
        let ka = if a.treino_trades >= min_trades { a.treino_t } else { f64::MIN };
        let kb = if b.treino_trades >= min_trades { b.treino_t } else { f64::MIN };
        kb.partial_cmp(&ka).unwrap()
    });

    if let Some(p) = saida.parent() {
        std::fs::create_dir_all(p)?;
    }
    let mut w = csv::WriterBuilder::new().delimiter(b';').from_path(saida)?;
    for l in &linhas {
        w.serialize(l)?;
    }
    w.flush()?;
    Ok(linhas)
}

/// Refino da estratégia atual do config: testa gestão de saída e filtros
/// (breakeven, stop móvel, alvo, perdas seguidas, almoço, trades/dia, range).
pub fn refinar(cfg_base: &Config, m1: &[Candle], cal: &Calendario, frac: f64, saida: &Path) -> Result<Vec<LinhaRefino>> {
    let tf = cfg_base.ativo.timeframe_min;
    let c = data::reamostrar(m1, tf);
    let (tr, va) = dividir(&c, frac);
    // saídas: (nome, alvo_rr, breakeven_r, trailing_r)
    let saidas: [(&str, f64, f64, f64); 6] = [
        ("alvo 2,5R", 2.5, 0.0, 0.0),
        ("alvo 2,5R + BE 1R", 2.5, 1.0, 0.0),
        ("alvo 4R + trail 2R", 4.0, 0.0, 2.0),
        ("sem alvo + trail 1,5R", 0.0, 0.0, 1.5),
        ("sem alvo + trail 2R", 0.0, 0.0, 2.0),
        ("sem alvo + BE 1R + trail 2R", 0.0, 1.0, 2.0),
    ];
    let stops = [1.0, 1.5, 2.0];
    let max_trades = [6u32];
    let perdas = [0u32];
    let almoco = [false, true];
    let ranges = [0.0, 4.0, 6.0, 8.0, 10.0, 12.0];
    let mut combos = Vec::new();
    for s in &saidas {
        for &st in &stops {
            for &mt in &max_trades {
                for &pe in &perdas {
                    for &al in &almoco {
                        for &rg in &ranges {
                            combos.push((*s, st, mt, pe, al, rg));
                        }
                    }
                }
            }
        }
    }
    let meses: Vec<String> = {
        let mut v: Vec<String> = c.iter().map(|x| x.dia().format("%Y-%m").to_string()).collect();
        v.dedup();
        v
    };
    println!(
        "Refino de {} (tf {} min): treino {} pregões, validação {} pregões, {} combinações",
        cfg_base.estrategia.modo_regras,
        tf,
        data::contar_pregoes(&tr),
        data::contar_pregoes(&va),
        combos.len()
    );
    let nthreads = std::thread::available_parallelism().map(|n| n.get()).unwrap_or(2);
    let total = combos.len();
    let mut linhas: Vec<LinhaRefino> = std::thread::scope(|sc| {
        let hs: Vec<_> = combos
            .chunks(total.div_ceil(nthreads))
            .map(|chunk| {
                let (tr, va, c, meses) = (&tr, &va, &c, &meses);
                sc.spawn(move || {
                    let vies = Vies::default();
                    let mut out = Vec::new();
                    for ((nome, rr, be, tl), st, mt, pe, al, rg) in chunk {
                        let mut cfg = cfg_base.clone();
                        cfg.conta.parar_se_capital_abaixo_pct = 0.0;
                        let e = &mut cfg.estrategia;
                        e.alvo_rr = *rr;
                        e.breakeven_r = *be;
                        e.trailing_r = *tl;
                        e.stop_atr_mult = *st;
                        e.max_trades_dia = *mt;
                        e.max_perdas_seguidas = *pe;
                        e.filtro_range_dia_atr = *rg;
                        if *al {
                            e.janelas_bloqueadas.push("12:00-13:30".into());
                        }
                        let a = backtest::rodar(tr, &cfg, &mut Regras::de(&cfg), &vies, cal, |_, _, _| {});
                        let b = backtest::rodar(va, &cfg, &mut Regras::de(&cfg), &vies, cal, |_, _, _| {});
                        let full = backtest::rodar(c, &cfg, &mut Regras::de(&cfg), &vies, cal, |_, _, _| {});
                        let meses_pos = meses
                            .iter()
                            .filter(|m| full.trades.iter().filter(|t| t.dia.format("%Y-%m").to_string() == **m).map(|t| t.resultado_brl).sum::<f64>() > 0.0)
                            .count();
                        out.push(LinhaRefino {
                            saida: nome.to_string(),
                            stop_atr: *st,
                            max_trades: *mt,
                            max_perdas: *pe,
                            sem_almoco: *al,
                            filtro_range: *rg,
                            treino_trades: a.stats.trades,
                            treino_pf: pf(&a.stats),
                            treino_r: a.stats.expectativa_r,
                            treino_t: t_stat(&a),
                            valid_trades: b.stats.trades,
                            valid_pf: pf(&b.stats),
                            valid_r: b.stats.expectativa_r,
                            total_ret: full.stats.retorno_pct,
                            total_pf: pf(&full.stats),
                            total_dd: full.stats.max_dd_pct,
                            meses_positivos: format!("{}/{}", meses_pos, meses.len()),
                            anos_positivos: {
                                let mut anos: Vec<i32> = full.trades.iter().map(|t| t.dia.format("%Y").to_string().parse().unwrap_or(0)).collect();
                                anos.dedup();
                                let pos = anos.iter().filter(|a| full.trades.iter().filter(|t| t.dia.format("%Y").to_string().parse::<i32>().unwrap_or(0) == **a).map(|t| t.resultado_brl).sum::<f64>() > 0.0).count();
                                format!("{}/{}", pos, anos.len())
                            },
                        });
                    }
                    out
                })
            })
            .collect();
        hs.into_iter().flat_map(|h| h.join().unwrap()).collect()
    });
    linhas.sort_by(|a, b| {
        let ka = if a.treino_trades >= 30 { a.treino_t } else { f64::MIN };
        let kb = if b.treino_trades >= 30 { b.treino_t } else { f64::MIN };
        kb.partial_cmp(&ka).unwrap()
    });
    if let Some(p) = saida.parent() {
        std::fs::create_dir_all(p)?;
    }
    let mut w = csv::WriterBuilder::new().delimiter(b';').from_path(saida)?;
    for l in &linhas {
        w.serialize(l)?;
    }
    w.flush()?;
    Ok(linhas)
}

#[derive(Debug, Clone, Serialize)]
pub struct LinhaRefino {
    pub saida: String,
    pub stop_atr: f64,
    pub max_trades: u32,
    pub max_perdas: u32,
    pub sem_almoco: bool,
    pub filtro_range: f64,
    pub treino_trades: usize,
    pub treino_pf: f64,
    pub treino_r: f64,
    pub treino_t: f64,
    pub valid_trades: usize,
    pub valid_pf: f64,
    pub valid_r: f64,
    pub total_ret: f64,
    pub total_pf: f64,
    pub total_dd: f64,
    pub meses_positivos: String,
    pub anos_positivos: String,
}
