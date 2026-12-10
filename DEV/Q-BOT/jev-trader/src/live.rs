//! Modo ao vivo: lê market.json do EA a cada candle, decide e devolve a
//! posição-alvo em signal.csv. Use SEMPRE em conta demo primeiro.

use crate::bridge::Ponte;
use crate::calendario::Calendario;
use crate::config::Config;
use crate::decisor::{self, Decisor, Jev, Vies};
use crate::features;
use crate::model::{Alvo, Candle, Direcao};
use crate::risk::{self, EstadoDia, Horarios};
use anyhow::Result;
use chrono::NaiveDate;
use serde::{Deserialize, Serialize};
use std::io::Write;
use std::path::Path;
use std::time::Duration;

#[derive(Debug, Serialize, Deserialize, Default)]
struct Persistido {
    capital_virtual: f64,
    dia: Option<NaiveDate>,
    pl_dia: f64,
    trades_hoje: u32,
    cooldown_ate: i64,
    #[serde(default)]
    perdas_seguidas: u32,
    #[serde(default)]
    pl_antes_trade: f64,
}

const ESTADO: &str = "dados/estado_live.json";
const DIARIO: &str = "dados/diario_live.csv";

fn carregar_persistido(cfg: &Config) -> Persistido {
    std::fs::read_to_string(ESTADO)
        .ok()
        .and_then(|t| serde_json::from_str(&t).ok())
        .unwrap_or(Persistido { capital_virtual: cfg.conta.capital_inicial, ..Default::default() })
}

fn salvar_persistido(p: &Persistido) {
    let _ = std::fs::create_dir_all("dados");
    let _ = std::fs::write(ESTADO, serde_json::to_string_pretty(p).unwrap_or_default());
}

fn diario(linha: &str) {
    let _ = std::fs::create_dir_all("dados");
    let novo = !Path::new(DIARIO).exists();
    if let Ok(mut f) = std::fs::OpenOptions::new().create(true).append(true).open(DIARIO) {
        if novo {
            let _ = writeln!(f, "hora_pc;bar_time;posicao;pl_dia;capital;p_alta;p_baixa;p_lateral;conviccao;alinhado;fonte;acao;contratos;sl;tp;motivo;sombra_jev");
        }
        let _ = writeln!(f, "{linha}");
    }
}

pub fn rodar(cfg: &Config) -> Result<()> {
    let mut ponte = Ponte::nova(cfg.dir_ponte())?;
    let hor = Horarios::de(cfg);
    let mut dec: Box<dyn Decisor> = decisor::criar(cfg)?;
    let mut sombra: Option<Jev> = if cfg.estrategia.decisor == "jev_sombra" { Some(Jev::novo(cfg)?) } else { None };
    if cfg.estrategia.decisor == "jev" || sombra.is_some() {
        let j = Jev::novo(cfg)?;
        if !j.tem_chave() {
            anyhow::bail!("defina a variável de ambiente {} com sua chave do OpenRouter", cfg.jev.api_key_env);
        }
    }
    let mut p = carregar_persistido(cfg);
    let mut est: Option<EstadoDia> = None;
    let mut ultimo_bar = 0i64;
    let mut pos_ant = 0i32;
    let mut aviso_parado = false;
    let mut aviso_vies = false;
    let mut seq: i64 = chrono::Utc::now().timestamp_millis();

    println!("jev-trader LIVE · decisor={} · pasta da ponte: {}", cfg.estrategia.decisor, ponte.dir.display());
    println!(
        "capital {} ({}), risco/trade {:.2}%, perda diária {:?}% / R$ {:?}",
        p.capital_virtual, cfg.conta.capital_fonte, cfg.conta.risco_por_trade_pct, cfg.conta.perda_diaria_max_pct, cfg.conta.perda_diaria_max_brl
    );
    println!("Aguardando market.json do EA… (Ctrl+C para sair)");

    loop {
        ponte.heartbeat();
        for a in ponte.novos_acks() {
            println!("  ← EA: {a}");
        }
        let Some((m, idade)) = ponte.ler_market() else {
            std::thread::sleep(Duration::from_millis(cfg.ponte.poll_ms));
            continue;
        };
        if idade > cfg.ponte.max_idade_s {
            if !aviso_parado {
                println!("! market.json parado há {idade}s — EA fora do ar ou mercado fechado");
                aviso_parado = true;
            }
            std::thread::sleep(Duration::from_millis(cfg.ponte.poll_ms));
            continue;
        }
        aviso_parado = false;
        if m.bar_time == ultimo_bar {
            std::thread::sleep(Duration::from_millis(cfg.ponte.poll_ms));
            continue;
        }
        ultimo_bar = m.bar_time;
        let bar = Candle { t: m.bar_time, o: 0.0, h: 0.0, l: 0.0, c: 0.0, v: 0.0 };
        let dia = bar.dia();
        let minuto = bar.minuto();

        // virada de dia: incorpora o resultado do dia anterior ao capital virtual
        if p.dia != Some(dia) {
            if p.dia.is_some() {
                p.capital_virtual += p.pl_dia;
                println!("== novo dia {dia} · capital virtual R$ {:.2}", p.capital_virtual);
            }
            p.dia = Some(dia);
            p.pl_dia = 0.0;
            p.trades_hoje = 0;
            p.cooldown_ate = 0;
            p.perdas_seguidas = 0;
            est = None;
            aviso_vies = false;
        }
        let capital = if cfg.conta.capital_fonte == "mt5" && m.equity > 0.0 { m.equity } else { p.capital_virtual + m.pl_dia };
        let e = est.get_or_insert_with(|| {
            let cap_ini = if cfg.conta.capital_fonte == "mt5" && m.equity > 0.0 { m.equity - m.pl_dia } else { p.capital_virtual };
            EstadoDia::novo(dia, cap_ini)
        });
        e.pl_dia = m.pl_dia;
        p.pl_dia = m.pl_dia;
        // trades e cooldown observando a posição
        if pos_ant == 0 && m.position != 0 {
            p.trades_hoje += 1;
            p.pl_antes_trade = m.pl_dia;
        }
        if pos_ant != 0 && m.position == 0 {
            p.perdas_seguidas = if m.pl_dia < p.pl_antes_trade { p.perdas_seguidas + 1 } else { 0 };
            p.cooldown_ate = m.bar_time + cfg.estrategia.cooldown_candles as i64 * 60 * cfg.ativo.timeframe_min as i64;
        }
        pos_ant = m.position;
        e.trades = p.trades_hoje;
        e.cooldown_ate = p.cooldown_ate;
        e.perdas_seguidas = p.perdas_seguidas;
        e.checar_limite(cfg);
        if m.ea_bloqueado && !e.bloqueado {
            e.bloqueado = true;
            e.motivo_bloqueio = "EA bloqueou o dia".into();
        }

        let mut acao = "nada".to_string();
        let mut alvo: Option<Alvo> = None;
        let mut vd = crate::model::Verdict::default();
        let motivo: String;
        let mut sombra_txt = String::new();

        if ponte.stop_ativo() {
            motivo = "STOP presente: EA zera e ignora sinais".into();
        } else if m.position != 0 {
            if hor.deve_zerar(minuto) || e.bloqueado {
                seq += 1;
                alvo = Some(Alvo { id: seq, bar_time: m.bar_time, contratos: 0, sl_pts: 0.0, tp_pts: 0.0, be_r: 0.0, trail_r: 0.0, motivo: "zerar".into() });
                acao = "zerar".into();
                motivo = if e.bloqueado { e.motivo_bloqueio.clone() } else { "horário de zerar".into() };
            } else {
                motivo = "posição aberta: stop/alvo no servidor".into();
            }
        } else if let Some(ev) = Calendario::carregar_json(&ponte.caminho("calendario.json")).bloqueio(m.bar_time, cfg).cloned() {
            let dm = (ev.t - m.bar_time) / 60;
            motivo = format!("evento {} {} ({} min): sem novas entradas", ev.pais, ev.evento, dm);
        } else if let Some(f) = features::calcular(&m.candles) {
            let mut vies = Vies::carregar(Path::new(&cfg.estrategia.arquivo_vies));
            let hoje = dia.format("%Y-%m-%d").to_string();
            if !vies.data.is_empty() && vies.data != hoje {
                if !aviso_vies {
                    println!("! vies.json é de {} (hoje é {hoje}): ignorado. Rode camada_lenta\\gerar_vies.bat.", vies.data);
                    aviso_vies = true;
                }
                vies = Vies::default();
            }
            vies.agenda_agora = Calendario::carregar_json(&ponte.caminho("calendario.json")).agenda(m.bar_time, 60, cfg);
            match dec.decidir(&f, m.position, &vies) {
                Ok(v) => {
                    vd = v.clone();
                    if let Some(j) = sombra.as_mut() {
                        match j.decidir(&f, m.position, &vies) {
                            Ok(s) => sombra_txt = format!("alta={:.2} baixa={:.2} conv={:.1} alinh={:.2}", s.p_alta, s.p_baixa, s.conviccao, s.alinhado),
                            Err(er) => sombra_txt = format!("erro: {er}"),
                        }
                    }
                    let ent = risk::avaliar_entrada(&v, &f, capital, e, &hor, cfg);
                    motivo = ent.motivo.clone();
                    if ent.direcao != Direcao::Fora {
                        seq += 1;
                        let a = Alvo {
                            id: seq,
                            bar_time: m.bar_time,
                            contratos: ent.direcao.sinal() * ent.contratos as i32,
                            sl_pts: ent.sl_pts,
                            tp_pts: ent.tp_pts,
                            be_r: cfg.estrategia.breakeven_r,
                            trail_r: cfg.estrategia.trailing_r,
                            motivo: ent.motivo.clone(),
                        };
                        acao = if a.contratos > 0 { "comprar".into() } else { "vender".into() };
                        alvo = Some(a);
                    }
                }
                Err(er) => {
                    motivo = format!("decisor falhou, fica fora: {er}");
                }
            }
        } else {
            motivo = "candles insuficientes".into();
        }

        if let Some(a) = &alvo {
            ponte.enviar(a)?;
            println!(
                "{} → {} {} contrato(s) sl {:.0} tp {:.0} · {}",
                bar.dt().format("%H:%M"),
                acao,
                a.contratos.abs(),
                a.sl_pts,
                a.tp_pts,
                motivo
            );
        } else {
            println!("{} pos {:+} · dia R$ {:+.2} · {}", bar.dt().format("%H:%M"), m.position, m.pl_dia, motivo);
        }
        diario(&format!(
            "{};{};{};{:.2};{:.2};{:.3};{:.3};{:.3};{:.2};{:.3};{};{};{};{};{};{};{}",
            chrono::Local::now().format("%Y-%m-%d %H:%M:%S"),
            m.bar_time,
            m.position,
            m.pl_dia,
            capital,
            vd.p_alta,
            vd.p_baixa,
            vd.p_lateral,
            vd.conviccao,
            vd.alinhado,
            vd.fonte,
            acao,
            alvo.as_ref().map(|a| a.contratos).unwrap_or(0),
            alvo.as_ref().map(|a| a.sl_pts).unwrap_or(0.0),
            alvo.as_ref().map(|a| a.tp_pts).unwrap_or(0.0),
            motivo.replace(';', ","),
            sombra_txt.replace(';', ",")
        ));
        salvar_persistido(&p);
        std::thread::sleep(Duration::from_millis(cfg.ponte.poll_ms));
    }
}
