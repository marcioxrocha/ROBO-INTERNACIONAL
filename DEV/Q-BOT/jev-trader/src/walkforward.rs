//! Análise walk-forward (otimização em faixas).
//!
//! Para cada faixa: otimiza os parâmetros em `treino_meses` meses, aplica a
//! melhor configuração nos `teste_meses` meses seguintes (que a otimização não
//! viu) e anda a janela `teste_meses` para frente. O resultado final junta SÓ
//! os trechos fora da amostra, com o capital passando de um trecho para o
//! outro. É o teste mais honesto de "como o método de otimização se sairia".

use crate::backtest::{self, Dia, Resultado, Trade};
use crate::calendario::Calendario;
use crate::config::Config;
use crate::data;
use crate::decisor::{Regras, Vies};
use crate::model::Candle;
use chrono::{Datelike, NaiveDate};
use serde::Serialize;

#[derive(Debug, Clone, Serialize)]
pub struct Params {
    pub modo: String,
    pub stop_atr: f64,
    pub filtro_range: f64,
    pub saida: String,
    pub alvo_rr: f64,
    pub trailing_r: f64,
}

impl Params {
    fn aplicar(&self, cfg: &mut Config) {
        let e = &mut cfg.estrategia;
        e.modo_regras = self.modo.clone();
        e.stop_atr_mult = self.stop_atr;
        e.filtro_range_dia_atr = self.filtro_range;
        e.alvo_rr = self.alvo_rr;
        e.trailing_r = self.trailing_r;
        e.breakeven_r = 0.0;
    }
    pub fn texto(&self) -> String {
        format!("{} · stop {}×ATR · range ≥{} · {}", self.modo, self.stop_atr, self.filtro_range, self.saida)
    }
}

#[derive(Debug, Clone, Serialize)]
pub struct Faixa {
    pub treino_ini: NaiveDate,
    pub treino_fim: NaiveDate,
    pub teste_ini: NaiveDate,
    pub teste_fim: NaiveDate,
    pub escolhida: String,
    pub treino_trades: usize,
    pub treino_pf: f64,
    pub treino_t: f64,
    pub teste_trades: usize,
    pub teste_pf: f64,
    pub teste_resultado: f64,
    pub capital_fim: f64,
}

pub fn grade() -> Vec<Params> {
    let mut v = Vec::new();
    for modo in ["tendencia", "rompimento"] {
        for stop in [1.5, 2.0, 2.5] {
            for rg in [0.0, 6.0, 8.0, 10.0, 12.0] {
                for (nome, rr, tr) in [("alvo 2,5R", 2.5, 0.0), ("sem alvo + trail 2R", 0.0, 2.0), ("alvo 4R + trail 2R", 4.0, 2.0)] {
                    v.push(Params { modo: modo.into(), stop_atr: stop, filtro_range: rg, saida: nome.into(), alvo_rr: rr, trailing_r: tr });
                }
            }
        }
    }
    v
}

fn somar_meses(d: NaiveDate, m: u32) -> NaiveDate {
    let total = d.year() * 12 + d.month0() as i32 + m as i32;
    NaiveDate::from_ymd_opt(total / 12, (total % 12) as u32 + 1, 1).unwrap()
}

fn fatia(c: &[Candle], ini: NaiveDate, fim: NaiveDate) -> &[Candle] {
    let a = c.partition_point(|x| x.dia() < ini);
    let b = c.partition_point(|x| x.dia() < fim);
    &c[a..b]
}

fn t_stat(r: &Resultado) -> f64 {
    let n = r.trades.len();
    if n < 2 {
        return 0.0;
    }
    let m = r.trades.iter().map(|t| t.r_mult).sum::<f64>() / n as f64;
    let v = r.trades.iter().map(|t| (t.r_mult - m).powi(2)).sum::<f64>() / (n - 1) as f64;
    if v <= 0.0 { 0.0 } else { m / v.sqrt() * (n as f64).sqrt() }
}

fn pf(r: &Resultado) -> f64 {
    let s = &r.stats;
    if s.profit_factor.is_finite() { s.profit_factor } else { 99.0 }
}

/// Roda o walk-forward. Devolve o resultado combinado fora da amostra e as faixas.
pub fn rodar(cfg_base: &Config, m1: &[Candle], cal: &Calendario, treino_meses: u32, teste_meses: u32, min_trades: usize) -> (Resultado, Vec<Faixa>) {
    let c = data::reamostrar(m1, cfg_base.ativo.timeframe_min);
    let grade = grade();
    let primeiro = c.first().unwrap().dia();
    let ultimo = c.last().unwrap().dia();
    let mut inicio = NaiveDate::from_ymd_opt(primeiro.year(), primeiro.month(), 1).unwrap();
    let mut capital = cfg_base.conta.capital_inicial;
    let mut faixas = Vec::new();
    let mut trades: Vec<Trade> = Vec::new();
    let mut dias: Vec<Dia> = Vec::new();
    let vies = Vies::default();
    let mut decisoes = 0usize;
    let nthreads = std::thread::available_parallelism().map(|n| n.get()).unwrap_or(2);

    loop {
        let t_ini = inicio;
        let t_fim = somar_meses(inicio, treino_meses);
        let v_fim = somar_meses(t_fim, teste_meses);
        if t_fim > ultimo {
            break;
        }
        let treino = fatia(&c, t_ini, t_fim);
        // teste com ~2 meses de aquecimento dos indicadores (sem operar)
        let aquec = somar_meses(t_fim, 0).checked_sub_signed(chrono::Duration::days(60)).unwrap_or(t_fim);
        let teste = fatia(&c, aquec, v_fim);

        // 1) otimiza no treino
        let resultados: Vec<(usize, usize, f64, f64)> = std::thread::scope(|sc| {
            let hs: Vec<_> = grade
                .chunks(grade.len().div_ceil(nthreads))
                .enumerate()
                .map(|(k, chunk)| {
                    let base = k * grade.len().div_ceil(nthreads);
                    let vies = &vies;
                    sc.spawn(move || {
                        chunk
                            .iter()
                            .enumerate()
                            .map(|(i, p)| {
                                let mut cfg = cfg_base.clone();
                                cfg.conta.parar_se_capital_abaixo_pct = 0.0;
                                p.aplicar(&mut cfg);
                                let r = backtest::rodar(treino, &cfg, &mut Regras::de(&cfg), vies, cal, |_, _, _| {});
                                (base + i, r.stats.trades, t_stat(&r), pf(&r))
                            })
                            .collect::<Vec<_>>()
                    })
                })
                .collect();
            hs.into_iter().flat_map(|h| h.join().unwrap()).collect()
        });
        let melhor = resultados
            .iter()
            .filter(|r| r.1 >= min_trades && r.2 > 0.0)
            .max_by(|a, b| a.2.partial_cmp(&b.2).unwrap());

        // 2) aplica no teste
        let mut faixa = Faixa {
            treino_ini: t_ini,
            treino_fim: t_fim.pred_opt().unwrap(),
            teste_ini: t_fim,
            teste_fim: v_fim.pred_opt().unwrap().min(ultimo),
            escolhida: "nenhuma positiva no treino: fica fora".into(),
            treino_trades: 0,
            treino_pf: 0.0,
            treino_t: 0.0,
            teste_trades: 0,
            teste_pf: 0.0,
            teste_resultado: 0.0,
            capital_fim: capital,
        };
        if let Some(&(idx, n, t, p)) = melhor {
            let par = &grade[idx];
            let mut cfg = cfg_base.clone();
            cfg.conta.parar_se_capital_abaixo_pct = 0.0;
            cfg.conta.capital_inicial = capital;
            par.aplicar(&mut cfg);
            cfg.estrategia.operar_a_partir_de = t_fim.and_hms_opt(0, 0, 0).unwrap().and_utc().timestamp();
            let r = backtest::rodar(teste, &cfg, &mut Regras::de(&cfg), &vies, cal, |_, _, _| {});
            decisoes += r.stats.decisoes;
            let tr: Vec<Trade> = r.trades.into_iter().filter(|x| x.dia >= t_fim).collect();
            let ds: Vec<Dia> = r.dias.into_iter().filter(|x| x.dia >= t_fim).collect();
            let res: f64 = tr.iter().map(|x| x.resultado_brl).sum();
            let g: f64 = tr.iter().filter(|x| x.resultado_brl > 0.0).map(|x| x.resultado_brl).sum();
            let l: f64 = -tr.iter().filter(|x| x.resultado_brl < 0.0).map(|x| x.resultado_brl).sum::<f64>();
            capital += res;
            faixa.escolhida = par.texto();
            faixa.treino_trades = n;
            faixa.treino_t = t;
            faixa.treino_pf = p;
            faixa.teste_trades = tr.len();
            faixa.teste_pf = if l > 0.0 { g / l } else if g > 0.0 { 99.0 } else { 0.0 };
            faixa.teste_resultado = res;
            faixa.capital_fim = capital;
            trades.extend(tr);
            dias.extend(ds);
        } else {
            // sem operação: registra os dias com capital parado
            for d in {
                let mut v: Vec<NaiveDate> = fatia(&c, t_fim, v_fim).iter().map(|x| x.dia()).collect();
                v.dedup();
                v
            } {
                dias.push(Dia { dia: d, capital_fim: capital, pl: 0.0, trades: 0, bateu_limite: false });
            }
        }
        eprintln!(
            "  teste {} a {}: {} → {} trades, PF {:.2}, R$ {:+.0} (capital R$ {:.0})",
            faixa.teste_ini, faixa.teste_fim, faixa.escolhida, faixa.teste_trades, faixa.teste_pf, faixa.teste_resultado, faixa.capital_fim
        );
        faixas.push(faixa);
        inicio = somar_meses(inicio, teste_meses);
        if somar_meses(inicio, treino_meses) > ultimo {
            break;
        }
    }
    let mut stats = backtest::calcular_stats(cfg_base.conta.capital_inicial, &trades, &dias, 0, 0.0);
    stats.decisoes = decisoes;
    (Resultado { trades, dias, stats }, faixas)
}
