//! EA SIMULADO: imita o JevBridge.mq5 lendo um CSV histórico, para testar a
//! ponte ponta a ponta sem abrir o MetaTrader. Escreve market.json, lê
//! signal.csv, executa na hora com o fechamento do candle e grava ack.csv.

use crate::bridge::escrever_atomico;
use crate::data;
use crate::model::{Candle, Market};
use anyhow::Result;
use std::io::Write;
use std::path::{Path, PathBuf};
use std::time::Duration;

pub fn rodar(dir: PathBuf, csv: &Path, pregoes: usize, ms_por_candle: u64, valor_ponto: f64, max_contratos: i32) -> Result<()> {
    std::fs::create_dir_all(&dir)?;
    let (todos, _) = data::carregar_historico(csv, 1, "last")?;
    let c = data::ultimos_pregoes(&todos, pregoes + 1);
    // começa no primeiro candle do 2º dia (o 1º serve de aquecimento)
    let d0 = c[0].dia();
    let ini = c.iter().position(|x| x.dia() != d0).unwrap_or(0);
    let _ = std::fs::remove_file(dir.join("ack.csv"));
    let _ = std::fs::remove_file(dir.join("signal.csv"));
    println!("EA simulado: {} candles, pasta {}", c.len() - ini, dir.display());

    let mut pos: i32 = 0;
    let mut preco_pos = 0.0;
    let mut sl = 0.0;
    let mut tp = 0.0;
    let mut pl_realizado_dia = 0.0;
    let mut dia = c[ini].dia();
    let mut ultimo_id: i64 = 0;
    let mut n_ordens = 0;

    for i in ini..c.len() {
        let bar = c[i];
        if bar.dia() != dia {
            dia = bar.dia();
            pl_realizado_dia = 0.0;
        }
        // stop/alvo no servidor
        if pos != 0 {
            let dir_ = pos.signum() as f64;
            let bate_sl = if pos > 0 { bar.l <= sl } else { bar.h >= sl };
            let bate_tp = if pos > 0 { bar.h >= tp } else { bar.l <= tp };
            let saida = if bate_sl { Some(sl) } else if bate_tp { Some(tp) } else { None };
            if let Some(px) = saida {
                pl_realizado_dia += (px - preco_pos) * dir_ * valor_ponto * pos.abs() as f64;
                pos = 0;
            }
        }
        let aberto = if pos != 0 { (bar.c - preco_pos) * pos as f64 * valor_ponto } else { 0.0 };
        let janela: Vec<Candle> = c[(i + 1).saturating_sub(600)..=i].to_vec();
        let m = Market {
            symbol: "WIN$".into(),
            bar_time: bar.t,
            server_time: bar.t + 60,
            bid: bar.c,
            ask: bar.c + 5.0,
            position: pos,
            position_price: preco_pos,
            equity: 0.0,
            balance: 0.0,
            pl_dia: pl_realizado_dia + aberto,
            ea_bloqueado: false,
            candles: janela,
        };
        escrever_atomico(&dir.join("market.json"), &serde_json::to_string(&m)?)?;

        // espera o motor responder
        let fim = std::time::Instant::now() + Duration::from_millis(ms_por_candle);
        while std::time::Instant::now() < fim {
            let sp = dir.join("signal.csv");
            if let Ok(linha) = std::fs::read_to_string(&sp) {
                let _ = std::fs::remove_file(&sp);
                let f: Vec<&str> = linha.trim().split(';').collect();
                let ack = if f.len() != 5 && f.len() != 7 {
                    format!("0;REJECT;formato")
                } else {
                    let id: i64 = f[0].parse().unwrap_or(0);
                    let bt: i64 = f[1].parse().unwrap_or(0);
                    let alvo: i32 = f[2].parse::<i32>().unwrap_or(0).clamp(-max_contratos, max_contratos);
                    let slp: f64 = f[3].parse().unwrap_or(0.0);
                    let tpp: f64 = f[4].parse().unwrap_or(0.0);
                    if id <= ultimo_id {
                        format!("{id};REJECT;duplicado")
                    } else if bt != bar.t {
                        ultimo_id = id;
                        format!("{id};REJECT;candle vencido")
                    } else if alvo != 0 && slp <= 0.0 {
                        ultimo_id = id;
                        format!("{id};REJECT;sem stop")
                    } else {
                        ultimo_id = id;
                        // zera o que houver e abre o alvo, ao preço de fechamento
                        if pos != 0 {
                            pl_realizado_dia += (bar.c - preco_pos) * pos as f64 * valor_ponto;
                            pos = 0;
                        }
                        if alvo != 0 {
                            pos = alvo;
                            preco_pos = bar.c;
                            sl = preco_pos - slp * alvo.signum() as f64;
                            tp = preco_pos + tpp * alvo.signum() as f64;
                        }
                        n_ordens += 1;
                        format!("{id};OK;alvo {alvo} a {:.0}", bar.c)
                    }
                };
                if let Ok(mut fa) = std::fs::OpenOptions::new().create(true).append(true).open(dir.join("ack.csv")) {
                    let _ = writeln!(fa, "{ack}");
                }
            }
            std::thread::sleep(Duration::from_millis(10));
        }
    }
    println!("EA simulado terminou: {n_ordens} ordens executadas");
    Ok(())
}
