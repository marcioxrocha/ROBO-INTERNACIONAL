//! Backtest candle a candle com o MESMO pipeline do live:
//! features → decisor → política/risco → execução simulada.
//!
//! Modelo de execução (conservador):
//! - sinal no fechamento do candle j, entrada na abertura de j+1 com derrapagem;
//! - stop e alvo checados pela máxima/mínima; se os dois caberem no mesmo
//!   candle, assume o STOP primeiro;
//! - saída por stop e por horário sofrem derrapagem; alvo (ordem limitada) não;
//! - custos por contrato por lado cobrados na entrada e na saída;
//! - posição zerada no horário `zerar_as` ou no último candle do dia.

use crate::calendario::Calendario;
use crate::config::Config;
use crate::decisor::{Decisor, Vies};
use crate::features;
use crate::model::{Candle, Direcao};
use crate::risk::{self, EstadoDia, Horarios};
use chrono::NaiveDate;
use serde::Serialize;

#[derive(Debug, Clone, Serialize)]
pub struct Trade {
    pub dia: NaiveDate,
    pub entrada_t: i64,
    pub saida_t: i64,
    pub direcao: i32,
    pub contratos: u32,
    pub preco_entrada: f64,
    pub preco_saida: f64,
    pub stop_pts: f64,
    pub alvo_pts: f64,
    pub pontos: f64,
    pub resultado_brl: f64,
    /// Resultado líquido POR CONTRATO dividido pelo risco planejado por contrato.
    pub r_mult: f64,
    pub saida: String,
    pub capital_antes: f64,
}

#[derive(Debug, Clone, Serialize)]
pub struct Dia {
    pub dia: NaiveDate,
    pub capital_fim: f64,
    pub pl: f64,
    pub trades: u32,
    pub bateu_limite: bool,
}

#[derive(Debug, Clone, Default, Serialize)]
pub struct Stats {
    pub pregoes: usize,
    pub capital_inicial: f64,
    pub capital_final: f64,
    pub retorno_pct: f64,
    pub cagr_pct: f64,
    pub max_dd_pct: f64,
    pub trades: usize,
    pub acerto_pct: f64,
    pub profit_factor: f64,
    pub expectativa_brl: f64,
    pub expectativa_r: f64,
    pub trades_por_dia: f64,
    pub dias_limite: usize,
    pub sharpe_anual: f64,
    pub erros_decisor: usize,
    /// Quantas vezes o decisor foi consultado (= chamadas à Jev se decisor = jev/jev_sombra).
    pub decisoes: usize,
    pub custo_jev_usd: f64,
}

pub struct Resultado {
    pub trades: Vec<Trade>,
    pub dias: Vec<Dia>,
    pub stats: Stats,
}

struct Posicao {
    dir: i32,
    n: u32,
    preco: f64,
    sl: f64,
    tp: f64,
    stop_pts: f64,
    alvo_pts: f64,
    t: i64,
    capital_antes: f64,
}

pub const JANELA: usize = 600;

pub fn rodar(c: &[Candle], cfg: &Config, dec: &mut dyn Decisor, vies: &Vies, cal: &Calendario, mut progresso: impl FnMut(usize, usize, &str)) -> Resultado {
    let hor = Horarios::de(cfg);
    let vp = cfg.ativo.valor_ponto;
    let slip = cfg.conta.slippage_pts;
    let custo = cfg.conta.custo_por_contrato_brl;
    let mut capital = cfg.conta.capital_inicial;
    let mut trades = Vec::new();
    let mut dias = Vec::new();
    let mut pos: Option<Posicao> = None;
    let mut pendente: Option<risk::Entrada> = None;
    let mut erros = 0usize;
    let mut decisoes = 0usize;
    let mut custo_jev = 0.0;
    if c.is_empty() {
        return Resultado { trades, dias, stats: Stats::default() };
    }
    let mut est = EstadoDia::novo(c[0].dia(), capital);
    let vies_vazio = Vies::default();

    let fechar = |p: &Posicao, preco: f64, t: i64, motivo: &str, dia: NaiveDate| -> Trade {
        let pontos = (preco - p.preco) * p.dir as f64;
        let bruto = pontos * vp * p.n as f64;
        let liq = bruto - 2.0 * custo * p.n as f64;
        let rpc = risk::risco_por_contrato(p.stop_pts, cfg);
        Trade {
            dia,
            entrada_t: p.t,
            saida_t: t,
            direcao: p.dir,
            contratos: p.n,
            preco_entrada: p.preco,
            preco_saida: preco,
            stop_pts: p.stop_pts,
            alvo_pts: p.alvo_pts,
            pontos,
            resultado_brl: liq,
            r_mult: (liq / p.n as f64) / rpc,
            saida: motivo.into(),
            capital_antes: p.capital_antes,
        }
    };

    let total = c.len();
    let mut ultimo_aviso = std::time::Instant::now();
    progresso(0, total, "");
    for j in 0..total {
        if ultimo_aviso.elapsed().as_millis() >= 1000 {
            progresso(j, total, &dec.andamento());
            ultimo_aviso = std::time::Instant::now();
        }
        let bar = c[j];
        let dia = bar.dia();

        // virada de dia
        if dia != est.dia {
            if let Some(p) = pos.take() {
                // não deveria acontecer (zeramos no fim do dia), mas por segurança
                let prev = c[j - 1];
                let px = prev.c - slip * p.dir as f64;
                let tr = fechar(&p, px, prev.t, "fim do dia", est.dia);
                capital += tr.resultado_brl;
                est.pl_dia += tr.resultado_brl;
                trades.push(tr);
            }
            pendente = None;
            dias.push(Dia { dia: est.dia, capital_fim: capital, pl: est.pl_dia, trades: est.trades, bateu_limite: est.bloqueado && est.motivo_bloqueio.starts_with("perda") });
            est = EstadoDia::novo(dia, capital);
        }

        // 1) entrada pendente na abertura
        if let Some(e) = pendente.take() {
            if pos.is_none() && !hor.deve_zerar(bar.minuto()) {
                let dir = e.direcao.sinal();
                let preco = bar.o + slip * dir as f64;
                pos = Some(Posicao {
                    dir,
                    n: e.contratos,
                    preco,
                    sl: preco - e.sl_pts * dir as f64,
                    tp: preco + e.tp_pts * dir as f64,
                    stop_pts: e.sl_pts,
                    alvo_pts: e.tp_pts,
                    t: bar.t,
                    capital_antes: capital,
                });
                est.trades += 1;
            }
        }

        // 2) gestão da posição dentro do candle
        let ultimo_do_dia = j + 1 >= total || c[j + 1].dia() != dia;
        if let Some(p) = &pos {
            let mut saida: Option<(f64, &str)> = None;
            if hor.deve_zerar(bar.minuto()) {
                saida = Some((bar.o - slip * p.dir as f64, "horário"));
            } else {
                let bate_sl = if p.dir > 0 { bar.l <= p.sl } else { bar.h >= p.sl };
                let bate_tp = p.alvo_pts > 0.0 && if p.dir > 0 { bar.h >= p.tp } else { bar.l <= p.tp };
                if bate_sl {
                    // gap além do stop: sai na abertura
                    let base = if p.dir > 0 { p.sl.min(bar.o) } else { p.sl.max(bar.o) };
                    let inicial = p.preco - p.stop_pts * p.dir as f64;
                    let rotulo = if (p.sl - inicial).abs() > 0.1 { "stop móvel" } else { "stop" };
                    saida = Some((base - slip * p.dir as f64, rotulo));
                } else if bate_tp {
                    let base = if p.dir > 0 { p.tp.max(bar.o) } else { p.tp.min(bar.o) };
                    saida = Some((base, "alvo"));
                } else if ultimo_do_dia {
                    saida = Some((bar.c - slip * p.dir as f64, "fim do dia"));
                }
            }
            if let Some((px, m)) = saida {
                let tr = fechar(p, px, bar.t, m, dia);
                capital += tr.resultado_brl;
                est.pl_dia += tr.resultado_brl;
                est.cooldown_ate = bar.t + cfg.estrategia.cooldown_candles as i64 * 60 * cfg.ativo.timeframe_min as i64;
                est.perdas_seguidas = if tr.resultado_brl < 0.0 { est.perdas_seguidas + 1 } else { 0 };
                est.checar_limite(cfg);
                trades.push(tr);
                pos = None;
            }
        }
        // 2b) breakeven / stop móvel no fechamento do candle (igual ao EA)
        if let Some(p) = pos.as_mut() {
            let e = &cfg.estrategia;
            if e.breakeven_r > 0.0 || e.trailing_r > 0.0 {
                p.sl = risk::ajustar_stop(p.dir, p.preco, p.stop_pts, p.sl, bar.c, e.breakeven_r, e.trailing_r, cfg.ativo.tick);
            }
        }

        // 3) decisão no fechamento do candle
        if pos.is_none() && !ultimo_do_dia && !est.bloqueado && hor.pode_entrar(bar.minuto()) && bar.t >= est.cooldown_ate && bar.t >= cfg.estrategia.operar_a_partir_de && cal.bloqueio(bar.t, cfg).is_none() {
            let ini = (j + 1).saturating_sub(JANELA);
            if let Some(f) = features::calcular(&c[ini..=j]) {
                if f.candles_no_dia >= 5 {
                    let vies_do_dia: &Vies = match &vies.historico {
                        Some(h) => h.get(&dia.format("%Y-%m-%d").to_string()).unwrap_or(&vies_vazio),
                        None => vies,
                    };
                    let vies_bar;
                    let vies_usado = if cal.eventos.is_empty() {
                        vies_do_dia
                    } else {
                        let mut v2 = vies_do_dia.clone();
                        v2.agenda_agora = cal.agenda(bar.t, 60, cfg);
                        vies_bar = v2;
                        &vies_bar
                    };
                    decisoes += 1;
                    match dec.decidir(&f, 0, vies_usado) {
                        Ok(v) => {
                            custo_jev += v.custo_usd;
                            let e = risk::avaliar_entrada(&v, &f, capital, &est, &hor, cfg);
                            if e.direcao != Direcao::Fora {
                                pendente = Some(e);
                            }
                        }
                        Err(_) => erros += 1,
                    }
                }
            }
        }
    }
    dias.push(Dia { dia: est.dia, capital_fim: capital, pl: est.pl_dia, trades: est.trades, bateu_limite: est.bloqueado && est.motivo_bloqueio.starts_with("perda") });
    progresso(total, total, &dec.andamento());

    let mut stats = calcular_stats(cfg.conta.capital_inicial, &trades, &dias, erros, custo_jev);
    stats.decisoes = decisoes;
    Resultado { trades, dias, stats }
}

pub fn calcular_stats(cap0: f64, trades: &[Trade], dias: &[Dia], erros: usize, custo_jev: f64) -> Stats {
    let capf = dias.last().map(|d| d.capital_fim).unwrap_or(cap0);
    let n = trades.len();
    let ganhos: f64 = trades.iter().filter(|t| t.resultado_brl > 0.0).map(|t| t.resultado_brl).sum();
    let perdas: f64 = -trades.iter().filter(|t| t.resultado_brl < 0.0).map(|t| t.resultado_brl).sum::<f64>();
    let wins = trades.iter().filter(|t| t.resultado_brl > 0.0).count();
    let mut pico = cap0;
    let mut dd = 0.0f64;
    for d in dias {
        pico = pico.max(d.capital_fim);
        dd = dd.max((pico - d.capital_fim) / pico);
    }
    let rets: Vec<f64> = {
        let mut prev = cap0;
        dias.iter()
            .map(|d| {
                let r = if prev > 0.0 { d.capital_fim / prev - 1.0 } else { 0.0 };
                prev = d.capital_fim;
                r
            })
            .collect()
    };
    let media = rets.iter().sum::<f64>() / rets.len().max(1) as f64;
    let var = rets.iter().map(|r| (r - media).powi(2)).sum::<f64>() / rets.len().max(2).saturating_sub(1) as f64;
    let anos = dias.len() as f64 / 252.0;
    Stats {
        pregoes: dias.len(),
        capital_inicial: cap0,
        capital_final: capf,
        retorno_pct: (capf / cap0 - 1.0) * 100.0,
        cagr_pct: if anos > 0.0 && capf > 0.0 { ((capf / cap0).powf(1.0 / anos) - 1.0) * 100.0 } else { 0.0 },
        max_dd_pct: dd * 100.0,
        trades: n,
        acerto_pct: if n > 0 { wins as f64 / n as f64 * 100.0 } else { 0.0 },
        profit_factor: if perdas > 0.0 { ganhos / perdas } else if ganhos > 0.0 { f64::INFINITY } else { 0.0 },
        expectativa_brl: if n > 0 { (ganhos - perdas) / n as f64 } else { 0.0 },
        expectativa_r: if n > 0 { trades.iter().map(|t| t.r_mult).sum::<f64>() / n as f64 } else { 0.0 },
        trades_por_dia: if dias.is_empty() { 0.0 } else { n as f64 / dias.len() as f64 },
        dias_limite: dias.iter().filter(|d| d.bateu_limite).count(),
        sharpe_anual: if var > 0.0 { media / var.sqrt() * 252f64.sqrt() } else { 0.0 },
        erros_decisor: erros,
        decisoes: 0,
        custo_jev_usd: custo_jev,
    }
}
