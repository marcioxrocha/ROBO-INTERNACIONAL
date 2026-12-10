//! Estratégia Smart Money Concepts (SMC), com a Jev opcional como juíza dos setups.
//!
//! Tudo roda sobre candles de 1 minuto; o contexto de 15 minutos é montado a
//! partir deles, sem olhar o futuro (um candle M15 só existe depois de fechar).
//!
//! 1. Contexto: PDH/PDL, gap de abertura e vazios de preço (FVG) do M15 viram zonas.
//! 2. Validação: tendência do M15 por quebra de estrutura (BOS) a favor da zona e
//!    liquidez varrida antes do toque (um fundo/topo do M1 entre a zona e o preço
//!    foi rompido).
//! 3. Gatilho: após o toque, CHoCH no M1 (fechamento além do último topo/fundo);
//!    ordem limitada na Fibonacci da perna do CHoCH; stop além do extremo da perna.
//! 4. Gestão: alvo em N× o risco, breakeven, stop de pivô em pivô e barra a barra.
//!    A Jev (opcional) dá nota ao setup antes da ordem ser colocada.

use crate::backtest::{self, Dia, Resultado, Trade};
use crate::calendario::Calendario;
use crate::config::{Config, Smc};
use crate::decisor::{Decisor, Jev, Vies};
use crate::model::Candle;
use crate::risk::{self, EstadoDia, Horarios};
use chrono::NaiveDate;

#[derive(Debug, Clone)]
struct Zona {
    alta: bool,
    topo: f64,
    fundo: f64,
    t: i64,
    tipo: &'static str,
    usada: bool,
}

#[derive(Debug, Clone, Copy)]
struct Pivo {
    t: i64,
    preco: f64,
    varrido: bool,
}

#[derive(Debug, Clone)]
enum Estado {
    Livre,
    Tocado { z: usize, t_toque: i64, ext: f64, t_ext: i64, contra: f64, ref_toque: f64, liq: String },
    Pendente { alta: bool, entrada: f64, sl: f64, tp: f64, expira: i64, stop: f64, n: u32 },
    Posicao { alta: bool, entrada: f64, sl: f64, tp: f64, stop: f64, n: u32, t: i64, cap: f64 },
}

/// Estatísticas extras do SMC.
#[derive(Debug, Clone, Default)]
pub struct Extra {
    pub setups: usize,
    pub rejeitados_jev: usize,
    pub ordens_nao_executadas: usize,
    pub chamadas_jev: usize,
}

fn tick_arred(x: f64, tick: f64) -> f64 {
    (x / tick).round() * tick
}

/// Roda o SMC em candles M1. `jev` = Some para julgar setups; `operar_desde` = t mínimo para abrir.
pub fn rodar(c: &[Candle], cfg: &Config, mut jev: Option<&mut Jev>, vies: &Vies, cal: &Calendario, operar_desde: i64) -> (Resultado, Extra) {
    let s: &Smc = &cfg.smc;
    let tick = cfg.ativo.tick;
    let vp = cfg.ativo.valor_ponto;
    let slip = cfg.conta.slippage_pts;
    let custo = cfg.conta.custo_por_contrato_brl;
    let hor = Horarios::de(cfg);
    let mut extra = Extra::default();
    let mut capital = cfg.conta.capital_inicial;
    let mut trades: Vec<Trade> = Vec::new();
    let mut dias: Vec<Dia> = Vec::new();
    if c.is_empty() {
        let st = backtest::calcular_stats(capital, &trades, &dias, 0, 0.0);
        return (Resultado { trades, dias, stats: st }, extra);
    }
    let vies_vazio = Vies::default();
    let mut est = EstadoDia::novo(c[0].dia(), capital);
    let mut estado = Estado::Livre;

    // estado do dia
    let mut zonas: Vec<Zona> = Vec::new();
    let mut piv_alto: Vec<Pivo> = Vec::new();
    let mut piv_baixo: Vec<Pivo> = Vec::new();
    let (mut pdh, mut pdl, mut prev_close) = (f64::NAN, f64::NAN, f64::NAN);
    let (mut dia_h, mut dia_l, mut dia_o) = (f64::MIN, f64::MAX, 0.0);
    let mut ini_dia = 0usize;
    // M15
    let mut m15: Vec<Candle> = Vec::new();
    let mut m15_atual: Option<Candle> = None;
    let mut sw_alto: Option<(f64, bool)> = None; // (preço, rompido)
    let mut sw_baixo: Option<(f64, bool)> = None;
    let mut tendencia: i32 = 0;
    // ATR M1 (Wilder) só para descrever o setup
    let mut atr = 0.0f64;

    let fechar = |alta: bool, n: u32, entrada: f64, stop: f64, tp: f64, px: f64, t0: i64, t1: i64, motivo: &str, dia: NaiveDate, cap: f64| -> Trade {
        let d = if alta { 1.0 } else { -1.0 };
        let pontos = (px - entrada) * d;
        let liq = pontos * vp * n as f64 - 2.0 * custo * n as f64;
        let rpc = stop * vp + 2.0 * custo + 2.0 * slip * vp;
        Trade {
            dia,
            entrada_t: t0,
            saida_t: t1,
            direcao: d as i32,
            contratos: n,
            preco_entrada: entrada,
            preco_saida: px,
            stop_pts: stop,
            alvo_pts: (tp - entrada).abs(),
            pontos,
            resultado_brl: liq,
            r_mult: (liq / n as f64) / rpc,
            saida: motivo.into(),
            capital_antes: cap,
        }
    };

    let mut ultimo_aviso = std::time::Instant::now();
    let inicio = std::time::Instant::now();
    let n1 = s.pivo_m1.max(1);
    let n15 = s.pivo_m15.max(1);
    for j in 0..c.len() {
        let bar = c[j];
        let dia = bar.dia();
        let min = bar.minuto();
        if let Some(jj) = jev.as_deref() {
            if ultimo_aviso.elapsed().as_millis() >= 1000 {
                use std::io::Write;
                let frac = j as f64 / c.len() as f64;
                let seg = inicio.elapsed().as_secs_f64();
                let resta = if frac > 0.0 { format!(" · faltam ~{:.0} min", seg / frac * (1.0 - frac) / 60.0) } else { String::new() };
                print!("\r    SMC {:>5.1}% ({}) · {:.0}s{} · setups {} · {}          ", frac * 100.0, dia, seg, resta, extra.setups, jj.andamento());
                let _ = std::io::stdout().flush();
                ultimo_aviso = std::time::Instant::now();
            }
        }

        // ---------------- virada de dia
        if j == 0 || dia != est.dia {
            if j > 0 {
                dias.push(Dia { dia: est.dia, capital_fim: capital, pl: est.pl_dia, trades: est.trades, bateu_limite: est.bloqueado && est.motivo_bloqueio.starts_with("perda") });
                pdh = dia_h;
                pdl = dia_l;
                prev_close = c[j - 1].c;
            }
            est = EstadoDia::novo(dia, capital);
            estado = Estado::Livre;
            zonas.clear();
            piv_alto.clear();
            piv_baixo.clear();
            dia_h = f64::MIN;
            dia_l = f64::MAX;
            dia_o = bar.o;
            ini_dia = j;
            // gap de abertura vira zona
            if prev_close.is_finite() && (bar.o - prev_close).abs() >= s.gap_min_pts {
                let alta = bar.o > prev_close; // gap de alta = suporte abaixo
                zonas.push(Zona { alta, topo: bar.o.max(prev_close), fundo: bar.o.min(prev_close), t: bar.t, tipo: "gap de abertura", usada: false });
            }
        }
        dia_h = dia_h.max(bar.h);
        dia_l = dia_l.min(bar.l);
        if j > 0 {
            let tr = (bar.h - bar.l).max((bar.h - c[j - 1].c).abs()).max((bar.l - c[j - 1].c).abs());
            atr = if atr == 0.0 { tr } else { (atr * 13.0 + tr) / 14.0 };
        }

        // ---------------- M15: agrega e processa candles fechados
        let b15 = bar.t - bar.t.rem_euclid(900);
        match m15_atual.as_mut() {
            Some(k) if k.t == b15 => {
                k.h = k.h.max(bar.h);
                k.l = k.l.min(bar.l);
                k.c = bar.c;
                k.v += bar.v;
            }
            _ => {
                if let Some(fechado) = m15_atual.take() {
                    m15.push(fechado);
                    if m15.len() > 400 {
                        m15.drain(0..100);
                    }
                    let n = m15.len();
                    // BOS: fechamento além do último topo/fundo
                    if let Some((p, false)) = sw_alto {
                        if fechado.c > p {
                            tendencia = 1;
                            sw_alto = Some((p, true));
                        }
                    }
                    if let Some((p, false)) = sw_baixo {
                        if fechado.c < p {
                            tendencia = -1;
                            sw_baixo = Some((p, true));
                        }
                    }
                    // fractal confirmado em k = n-1-n15
                    if n > 2 * n15 {
                        let k = n - 1 - n15;
                        let hk = m15[k].h;
                        let lk = m15[k].l;
                        if (1..=n15).all(|i| hk > m15[k - i].h && hk > m15[k + i].h) {
                            sw_alto = Some((hk, false));
                        }
                        if (1..=n15).all(|i| lk < m15[k - i].l && lk < m15[k + i].l) {
                            sw_baixo = Some((lk, false));
                        }
                    }
                    // FVG no M15 (só com os 3 candles de hoje)
                    if n >= 3 && m15[n - 3].dia() == dia && m15[n - 1].dia() == dia {
                        let (a, z) = (m15[n - 3], m15[n - 1]);
                        if z.l - a.h >= s.fvg_min_pts {
                            zonas.push(Zona { alta: true, topo: z.l, fundo: a.h, t: bar.t, tipo: "FVG de alta no M15", usada: false });
                        } else if a.l - z.h >= s.fvg_min_pts {
                            zonas.push(Zona { alta: false, topo: a.l, fundo: z.h, t: bar.t, tipo: "FVG de baixa no M15", usada: false });
                        }
                    }
                }
                m15_atual = Some(Candle { t: b15, ..bar });
            }
        }

        // ---------------- pivôs M1 confirmados (fractal) e liquidez varrida
        if j >= ini_dia + 2 * n1 {
            let k = j - n1;
            let hk = c[k].h;
            let lk = c[k].l;
            if (1..=n1).all(|i| hk > c[k - i].h && hk > c[k + i].h) {
                piv_alto.push(Pivo { t: c[k].t, preco: hk, varrido: false });
            }
            if (1..=n1).all(|i| lk < c[k - i].l && lk < c[k + i].l) {
                piv_baixo.push(Pivo { t: c[k].t, preco: lk, varrido: false });
            }
        }
        for p in piv_baixo.iter_mut().filter(|p| !p.varrido && p.t < bar.t) {
            if bar.l < p.preco {
                p.varrido = true;
            }
        }
        for p in piv_alto.iter_mut().filter(|p| !p.varrido && p.t < bar.t) {
            if bar.h > p.preco {
                p.varrido = true;
            }
        }

        let ultimo_do_dia = j + 1 >= c.len() || c[j + 1].dia() != dia;
        let vies_dia: &Vies = match &vies.historico {
            Some(h) => h.get(&dia.format("%Y-%m-%d").to_string()).unwrap_or(&vies_vazio),
            None => vies,
        };
        let dir_vies = match vies_dia.vies.to_lowercase().as_str() {
            "alta" => 1,
            "baixa" => -1,
            _ => 0,
        };

        // ---------------- máquina de estados
        let mut novo: Option<Estado> = None;
        match &estado {
            Estado::Posicao { alta, entrada, sl, tp, stop, n, t, cap } => {
                let (alta, entrada, mut sl, tp, stop, n, t0, cap) = (*alta, *entrada, *sl, *tp, *stop, *n, *t, *cap);
                let d = if alta { 1.0 } else { -1.0 };
                let mut saida: Option<(f64, &str)> = None;
                if hor.deve_zerar(min) {
                    saida = Some((bar.o - slip * d, "horário"));
                } else if (alta && bar.l <= sl) || (!alta && bar.h >= sl) {
                    let base = if alta { sl.min(bar.o) } else { sl.max(bar.o) };
                    let rot = if (sl - entrada) * d >= 0.0 { "stop móvel" } else { "stop" };
                    saida = Some((base - slip * d, rot));
                } else if (alta && bar.h >= tp) || (!alta && bar.l <= tp) {
                    let base = if alta { tp.max(bar.o) } else { tp.min(bar.o) };
                    saida = Some((base, "alvo"));
                } else if ultimo_do_dia {
                    saida = Some((bar.c - slip * d, "fim do dia"));
                }
                if let Some((px, m)) = saida {
                    let tr = fechar(alta, n, entrada, stop, tp, px, t0, bar.t, m, dia, cap);
                    capital += tr.resultado_brl;
                    est.pl_dia += tr.resultado_brl;
                    est.checar_limite(cfg);
                    trades.push(tr);
                    novo = Some(Estado::Livre);
                } else {
                    // gestão no fechamento do candle
                    let fav = (bar.c - entrada) * d;
                    let melhor = |a: f64, b: f64| if alta { a.max(b) } else { a.min(b) };
                    if s.breakeven_r > 0.0 && fav >= s.breakeven_r * stop {
                        sl = melhor(sl, entrada);
                    }
                    if s.trailing_pivo && (sl - entrada) * d >= 0.0 {
                        let piv = if alta { piv_baixo.iter().rev().find(|p| p.t > t0 && p.preco < bar.c) } else { piv_alto.iter().rev().find(|p| p.t > t0 && p.preco > bar.c) };
                        if let Some(p) = piv {
                            sl = melhor(sl, p.preco - tick * d);
                        }
                    }
                    if s.barra_a_barra_r > 0.0 && fav >= s.barra_a_barra_r * stop {
                        sl = melhor(sl, if alta { bar.l - tick } else { bar.h + tick });
                    }
                    novo = Some(Estado::Posicao { alta, entrada, sl, tp, stop, n, t: t0, cap });
                }
            }
            Estado::Pendente { alta, entrada, sl, tp, expira, stop, n } => {
                let (alta, entrada, sl, tp, expira, stop, n) = (*alta, *entrada, *sl, *tp, *expira, *stop, *n);
                let d = if alta { 1.0 } else { -1.0 };
                let preenche = if alta { bar.l <= entrada } else { bar.h >= entrada };
                let fugiu = if alta { bar.h >= tp } else { bar.l <= tp };
                if bar.t > expira || hor.deve_zerar(min) || ultimo_do_dia || (fugiu && !preenche) {
                    extra.ordens_nao_executadas += 1;
                    novo = Some(Estado::Livre);
                } else if preenche {
                    let px = if alta { entrada.min(bar.o) } else { entrada.max(bar.o) };
                    est.trades += 1;
                    // stop no mesmo candle da execução (conservador)
                    if (alta && bar.l <= sl) || (!alta && bar.h >= sl) {
                        let tr = fechar(alta, n, px, stop, tp, sl - slip * d, bar.t, bar.t, "stop", dia, capital);
                        capital += tr.resultado_brl;
                        est.pl_dia += tr.resultado_brl;
                        est.checar_limite(cfg);
                        trades.push(tr);
                        novo = Some(Estado::Livre);
                    } else {
                        novo = Some(Estado::Posicao { alta, entrada: px, sl, tp, stop, n, t: bar.t, cap: capital });
                    }
                }
            }
            Estado::Tocado { z, t_toque, ext, t_ext, contra, ref_toque, liq } => {
                let (zi, t_toque, mut ext, mut t_ext, mut contra, ref_toque, liq) = (*z, *t_toque, *ext, *t_ext, *contra, *ref_toque, liq.clone());
                let zona = zonas[zi].clone();
                let alta = zona.alta;
                // extremo da perna (mínimo para compra) e o máximo desde ele
                if (alta && bar.l < ext) || (!alta && bar.h > ext) {
                    ext = if alta { bar.l } else { bar.h };
                    t_ext = bar.t;
                    contra = if alta { bar.h } else { bar.l };
                } else {
                    contra = if alta { contra.max(bar.h) } else { contra.min(bar.l) };
                }
                let invalida = if alta { bar.c < zona.fundo - tick } else { bar.c > zona.topo + tick };
                if invalida || bar.t - t_toque > s.max_espera_toque_min * 60 {
                    novo = Some(Estado::Livre);
                } else {
                    // referência do CHoCH: último topo (compra) / fundo (venda) do M1 perto do toque
                    let refp = if alta {
                        piv_alto.iter().rev().find(|p| p.t >= t_toque - 900).map(|p| p.preco).unwrap_or(ref_toque)
                    } else {
                        piv_baixo.iter().rev().find(|p| p.t >= t_toque - 900).map(|p| p.preco).unwrap_or(ref_toque)
                    };
                    let choch = bar.t > t_toque && if alta { bar.c > refp } else { bar.c < refp };
                    if choch {
                        novo = Some(Estado::Livre);
                        let (l0, h0) = if alta { (ext, contra.max(bar.h)) } else { (contra.min(bar.l), ext) };
                        let perna = h0 - l0;
                        let entrada = tick_arred(if alta { h0 - s.fib_entrada * perna } else { l0 + s.fib_entrada * perna }, tick);
                        let sl = if alta { ext - tick } else { ext + tick };
                        let stop = (entrada - sl).abs();
                        let ok_hor = hor.pode_entrar(min) && bar.t >= operar_desde && !est.bloqueado && est.trades < cfg.estrategia.max_trades_dia && cal.bloqueio(bar.t, cfg).is_none();
                        let ok_vies = !s.usar_vies || dir_vies == 0 || (dir_vies == 1) == alta;
                        if ok_hor && ok_vies && stop >= s.stop_min_pts && stop <= s.stop_max_pts {
                            let tp = tick_arred(if alta { entrada + s.rr * stop } else { entrada - s.rr * stop }, tick);
                            let n = risk::tamanho(capital, stop, est.perda_restante(cfg), cfg);
                            if n > 0 {
                                extra.setups += 1;
                                let mut aceito = true;
                                if let Some(j) = jev.as_deref_mut() {
                                    let liq_op = if alta { pdh } else { pdl };
                                    let descr = format!(
                                        "{} na zona '{}' de {:.0} a {:.0} ({:.0} pts, {:.1}× ATR do M1). Tendência do M15 por quebra de estrutura: {}. \
                                         Liquidez antes do toque: {}. CHoCH no M1 às {:02}:{:02}: perna de {:.0} pts ({:.1}× ATR), {} min após o toque. \
                                         Entrada limitada em {:.0} (Fibonacci {:.0}%), stop {:.0} pts, alvo {:.0} pts ({}×). \
                                         Dia: abertura {:.0}, máx {:.0}, mín {:.0}, preço {:.0}. Máxima/mínima do dia anterior: {:.0}/{:.0}; liquidez oposta a {:.0} pts da entrada.",
                                        if alta { "COMPRA" } else { "VENDA" },
                                        zona.tipo, zona.fundo, zona.topo, zona.topo - zona.fundo, (zona.topo - zona.fundo) / atr.max(1.0),
                                        if tendencia == 1 { "alta" } else if tendencia == -1 { "baixa" } else { "indefinida" },
                                        liq, min / 60, min % 60, perna, perna / atr.max(1.0), (bar.t - t_toque) / 60,
                                        entrada, s.fib_entrada * 100.0, stop, s.rr * stop, s.rr,
                                        dia_o, dia_h, dia_l, bar.c, pdh, pdl, (liq_op - entrada).abs()
                                    );
                                    extra.chamadas_jev += 1;
                                    match j.julgar_setup(&descr, s.rr, vies_dia) {
                                        Ok((q, p)) => {
                                            aceito = q >= s.jev_qualidade_min && p >= s.jev_prob_min;
                                        }
                                        Err(_) => aceito = false,
                                    }
                                    if !aceito {
                                        extra.rejeitados_jev += 1;
                                    }
                                }
                                if aceito {
                                    novo = Some(Estado::Pendente { alta, entrada, sl, tp, expira: bar.t + s.validade_ordem_min * 60, stop, n });
                                }
                            }
                        }
                    } else {
                        novo = Some(Estado::Tocado { z: zi, t_toque, ext, t_ext, contra, ref_toque, liq });
                    }
                }
            }
            Estado::Livre => {}
        }
        if let Some(e) = novo {
            estado = e;
        }

        // ---------------- procura toque em zona (só quando livre)
        if matches!(estado, Estado::Livre) && !ultimo_do_dia {
            // invalida zonas rompidas
            for z in zonas.iter_mut().filter(|z| !z.usada && z.t < bar.t) {
                if (z.alta && bar.c < z.fundo - tick) || (!z.alta && bar.c > z.topo + tick) {
                    z.usada = true;
                }
            }
            let achou = zonas.iter().enumerate().rev().find(|(_, z)| {
                !z.usada && z.t < bar.t && ((z.alta && tendencia == 1 && bar.l <= z.topo) || (!z.alta && tendencia == -1 && bar.h >= z.fundo))
            });
            if let Some((zi, z)) = achou {
                let z = z.clone();
                zonas[zi].usada = true;
                // liquidez: pivô entre a zona e o preço, formado depois da zona e já rompido
                let liq = if z.alta {
                    piv_baixo.iter().rev().find(|p| p.t > z.t && p.preco > z.topo && p.varrido).map(|p| format!("fundo do M1 em {:.0} rompido", p.preco))
                } else {
                    piv_alto.iter().rev().find(|p| p.t > z.t && p.preco < z.fundo && p.varrido).map(|p| format!("topo do M1 em {:.0} rompido", p.preco))
                };
                if liq.is_some() || !s.exigir_liquidez {
                    let ext = if z.alta { bar.l } else { bar.h };
                    let contra = if z.alta { bar.h } else { bar.l };
                    estado = Estado::Tocado {
                        z: zi,
                        t_toque: bar.t,
                        ext,
                        t_ext: bar.t,
                        contra,
                        ref_toque: if z.alta { bar.h } else { bar.l },
                        liq: liq.unwrap_or_else(|| "não exigida".into()),
                    };
                }
            }
        }
    }
    dias.push(Dia { dia: est.dia, capital_fim: capital, pl: est.pl_dia, trades: est.trades, bateu_limite: est.bloqueado && est.motivo_bloqueio.starts_with("perda") });
    if jev.is_some() && inicio.elapsed().as_millis() >= 1000 {
        println!();
    }
    let _ = (pdh, pdl);
    let mut st = backtest::calcular_stats(cfg.conta.capital_inicial, &trades, &dias, 0, 0.0);
    st.decisoes = extra.chamadas_jev;
    (Resultado { trades, dias, stats: st }, extra)
}
