//! jev-trader — motor de decisão para o WIN com Jev + MetaTrader 5 via arquivos.
//!
//! Comandos:
//!   live            roda ao vivo conversando com o EA JevBridge (use conta DEMO)
//!   simular         backtest no histórico + cenários Monte Carlo (6m, 1a, 5a) → relatório HTML
//!   gerar-sintetico cria histórico falso para testar o sistema sem dados reais
//!   testar-jev      faz 1 chamada à Jev para validar chave e formato
//!   ea-simulado     imita o EA lendo um CSV (testa a ponte sem abrir o MT5)

mod backtest;
mod bridge;
mod calendario;
mod config;
mod data;
mod decisor;
mod ea_simulado;
mod features;
mod filtro;
mod live;
mod model;
mod montecarlo;
mod otimizar;
mod walkforward;
mod report;
mod risk;
mod smc;

use anyhow::{bail, Context, Result};
use clap::{Parser, Subcommand};
use config::Config;
use std::io::Write;
use std::path::PathBuf;

#[derive(Parser)]
#[command(name = "jev-trader", version, about = "WIN + Jev + MetaTrader 5 (ponte por arquivos)")]
struct Cli {
    /// Arquivo de configuração
    #[arg(short, long, default_value = "config.toml", global = true)]
    config: PathBuf,
    /// Pasta da ponte com o EA (sobrepõe ponte.dir do config)
    #[arg(long, global = true)]
    ponte: Option<PathBuf>,
    #[command(subcommand)]
    cmd: Cmd,
}

#[derive(clap::Args, Clone, Default)]
struct Ajustes {
    /// Capital inicial em R$ (sobrepõe o config)
    #[arg(long)]
    capital: Option<f64>,
    /// Risco máximo por trade em % do capital
    #[arg(long)]
    risco: Option<f64>,
    /// Perda máxima diária em % do capital (0 = desliga)
    #[arg(long)]
    perda_diaria: Option<f64>,
    /// Perda máxima diária em R$ (0 = desliga)
    #[arg(long)]
    perda_diaria_brl: Option<f64>,
    /// Máximo de contratos por operação
    #[arg(long)]
    max_contratos: Option<u32>,
    /// Decisor: regras | jev | jev_sombra
    #[arg(long)]
    decisor: Option<String>,
}

#[derive(Subcommand)]
enum Cmd {
    /// Roda ao vivo com o EA (conta demo primeiro!)
    Live {
        #[command(flatten)]
        aj: Ajustes,
    },
    /// Backtest + Monte Carlo + relatório HTML
    Simular {
        #[command(flatten)]
        aj: Ajustes,
        /// Horizontes, ex.: 6m,1a,5a
        #[arg(long, default_value = "6m,1a,5a")]
        periodos: String,
        /// CSV do histórico (padrão: simulacao.historico_csv)
        #[arg(long)]
        historico: Option<PathBuf>,
        /// Número de cenários Monte Carlo
        #[arg(long)]
        rodadas: Option<usize>,
        /// Com decisor=jev: autoriza o custo de API do backtest
        #[arg(long)]
        confirmar_custo: bool,
        /// Com decisor=jev: usa só decisões já em cache (custo zero)
        #[arg(long)]
        apenas_cache: bool,
        /// Pergunta capital, risco e perda diária no terminal
        #[arg(long)]
        interativo: bool,
        /// Tempo gráfico em minutos para montar/reagrupar candles (padrão: ativo.timeframe_min)
        #[arg(long)]
        timeframe: Option<u32>,
        /// Preço usado de arquivos de ticks: last | bid | mid
        #[arg(long)]
        preco_tick: Option<String>,
        /// Simular só a partir desta data (AAAA-MM-DD)
        #[arg(long)]
        desde: Option<String>,
        /// Simular só até esta data (AAAA-MM-DD)
        #[arg(long)]
        ate: Option<String>,
        /// Ignora o viés diário histórico do TradingAgents
        #[arg(long)]
        sem_vies: bool,
        /// Nome desta versão na tabela de comparação
        #[arg(long)]
        rotulo: Option<String>,
        /// Arquivo CSV onde acrescentar uma linha com o resumo
        #[arg(long)]
        comparacao: Option<PathBuf>,
    },
    /// Converte ticks do MT5 (arquivo ou pasta) em CSV de candles, para simular mais rápido
    ConverterTicks {
        /// Arquivo ou pasta com os ticks exportados do MetaTrader
        entrada: PathBuf,
        #[arg(long, default_value = "dados/historico_WIN.csv")]
        saida: PathBuf,
        #[arg(long)]
        timeframe: Option<u32>,
        #[arg(long)]
        preco_tick: Option<String>,
    },
    /// Testa uma grade de configurações com treino/validação fora da amostra
    Otimizar {
        #[command(flatten)]
        aj: Ajustes,
        /// CSV de candles M1 ou arquivo/pasta de ticks
        #[arg(long)]
        historico: Option<PathBuf>,
        /// Fração dos pregões usada no treino (o resto é validação)
        #[arg(long, default_value_t = 0.67)]
        fracao_treino: f64,
        /// Mínimo de trades no treino para uma configuração ser considerada
        #[arg(long, default_value_t = 30)]
        min_trades: usize,
        #[arg(long)]
        preco_tick: Option<String>,
        /// Em vez da grade geral, refina a estratégia atual do config (saídas e filtros)
        #[arg(long)]
        refinar: bool,
        /// Análise walk-forward: otimiza em faixas e junta só os trechos fora da amostra
        #[arg(long)]
        walkforward: bool,
        #[arg(long, default_value_t = 12)]
        treino_meses: u32,
        #[arg(long, default_value_t = 3)]
        teste_meses: u32,
    },
    /// Estratégia SMC (Smart Money Concepts) em candles M1, com a Jev opcional julgando os setups
    Smc {
        /// CSV de candles M1 (padrão: simulacao.historico_csv)
        #[arg(long)]
        historico: Option<PathBuf>,
        #[arg(long)]
        desde: Option<String>,
        #[arg(long)]
        ate: Option<String>,
        /// Usa a Jev para julgar cada setup
        #[arg(long)]
        jev: bool,
        /// Autoriza o custo de API da Jev
        #[arg(long)]
        confirmar_custo: bool,
        /// Walk-forward: otimiza os parâmetros do SMC em faixas (sem Jev) e testa fora da amostra
        #[arg(long)]
        walkforward: bool,
        #[arg(long, default_value_t = 12)]
        treino_meses: u32,
        #[arg(long, default_value_t = 3)]
        teste_meses: u32,
        /// Ignora o viés diário do TradingAgents
        #[arg(long)]
        sem_vies: bool,
        /// Arquivo CSV onde acrescentar o resumo
        #[arg(long)]
        comparacao: Option<PathBuf>,
        #[arg(long)]
        rotulo: Option<String>,
    },
    /// Gera histórico M1 sintético (só para teste!)
    GerarSintetico {
        #[arg(long, default_value_t = 5.5)]
        anos: f64,
        #[arg(long, default_value = "dados/historico_SINTETICO.csv")]
        saida: PathBuf,
        #[arg(long, default_value_t = 7)]
        seed: u64,
    },
    /// Faz uma chamada de teste à Jev
    TestarJev,
    /// Filtro de entrada por arquivo: Jev pontua os sinais gravados pelo EA (sinais_*.csv)
    FiltroPontuar {
        /// Arquivos sinais_<tag>.csv gravados pelo EA (modo 1)
        #[arg(long, num_args = 1.., required = true)]
        sinais: Vec<PathBuf>,
        #[arg(long)]
        saida: PathBuf,
        #[arg(long, default_value = "dados/jev_cache_filtro.jsonl")]
        cache: PathBuf,
        #[arg(long, default_value_t = 8)]
        threads: usize,
        /// Não chama a API: só usa o cache
        #[arg(long)]
        apenas_cache: bool,
    },
    /// Filtro de entrada por arquivo: aplica limiar e grava decisoes (chave;decisao) para o EA (modo 2)
    FiltroDecidir {
        #[arg(long)]
        scores: PathBuf,
        #[arg(long, default_value = "p_lucro")]
        campo: String,
        #[arg(long)]
        limiar: f64,
        #[arg(long)]
        saida: PathBuf,
    },
    /// Imita o EA a partir de um CSV (teste da ponte sem MT5)
    EaSimulado {
        #[arg(long)]
        historico: Option<PathBuf>,
        #[arg(long, default_value_t = 2)]
        pregoes: usize,
        #[arg(long, default_value_t = 400)]
        ms_por_candle: u64,
    },
}

fn aplicar(cfg: &mut Config, a: &Ajustes) -> Result<()> {
    if let Some(v) = a.capital {
        cfg.conta.capital_inicial = v;
    }
    if let Some(v) = a.risco {
        cfg.conta.risco_por_trade_pct = v;
    }
    if let Some(v) = a.perda_diaria {
        cfg.conta.perda_diaria_max_pct = if v > 0.0 { Some(v) } else { None };
    }
    if let Some(v) = a.perda_diaria_brl {
        cfg.conta.perda_diaria_max_brl = if v > 0.0 { Some(v) } else { None };
    }
    if let Some(v) = a.max_contratos {
        cfg.conta.max_contratos = v;
    }
    if let Some(v) = &a.decisor {
        cfg.estrategia.decisor = v.clone();
    }
    cfg.validar()
}

fn perguntar(msg: &str, padrao: String) -> Result<String> {
    print!("{msg} [{padrao}]: ");
    std::io::stdout().flush()?;
    let mut s = String::new();
    std::io::stdin().read_line(&mut s)?;
    let s = s.trim().replace(',', ".");
    Ok(if s.is_empty() { padrao } else { s })
}

fn interativo(cfg: &mut Config, periodos: &mut String) -> Result<()> {
    println!("=== Parâmetros da simulação (Enter mantém o valor entre colchetes) ===");
    cfg.conta.capital_inicial = perguntar("Capital inicial (R$)", format!("{}", cfg.conta.capital_inicial))?.parse()?;
    cfg.conta.risco_por_trade_pct = perguntar("Risco máximo por trade (% do capital)", format!("{}", cfg.conta.risco_por_trade_pct))?.parse()?;
    let pd = perguntar(
        "Perda máxima diária em % (0 = sem limite)",
        format!("{}", cfg.conta.perda_diaria_max_pct.unwrap_or(0.0)),
    )?
    .parse::<f64>()?;
    cfg.conta.perda_diaria_max_pct = if pd > 0.0 { Some(pd) } else { None };
    let pdb = perguntar(
        "Perda máxima diária em R$ (0 = sem limite)",
        format!("{}", cfg.conta.perda_diaria_max_brl.unwrap_or(0.0)),
    )?
    .parse::<f64>()?;
    cfg.conta.perda_diaria_max_brl = if pdb > 0.0 { Some(pdb) } else { None };
    *periodos = perguntar("Horizontes (ex.: 6m,1a,5a)", periodos.clone())?;
    cfg.validar()
}

fn carregar(cli: &Cli) -> Result<Config> {
    let mut cfg = Config::carregar(&cli.config)?;
    if let Some(p) = &cli.ponte {
        cfg.ponte.dir = p.display().to_string();
    }
    Ok(cfg)
}

fn main() -> Result<()> {
    let cli = Cli::parse();
    let base = Cli { config: cli.config.clone(), ponte: cli.ponte.clone(), cmd: Cmd::TestarJev };
    let cli_cmd = cli.cmd;
    let cli = base;
    match cli_cmd {
        Cmd::GerarSintetico { anos, saida, seed } => {
            println!("Gerando {anos} anos de candles M1 SINTÉTICOS…");
            let c = data::gerar_sintetico(anos, seed);
            data::salvar_csv(&saida, &c)?;
            println!("{} candles salvos em {} (não use para avaliar lucro!)", c.len(), saida.display());
            Ok(())
        }
        Cmd::TestarJev => {
            let cfg = carregar(&cli)?;
            let mut j = decisor::Jev::novo(&cfg)?.com_timeout(cfg.jev.timeout_ms.max(30_000))?;
            if !j.tem_chave() {
                bail!("defina a variável de ambiente {} (chave do OpenRouter)", cfg.jev.api_key_env);
            }
            let hist = data::gerar_sintetico(0.02, 1);
            let f = features::calcular(&hist[hist.len() - 300..]).context("features")?;
            let vies = decisor::Vies::default();
            println!("Estado enviado:\n{}\n", serde_json::to_string_pretty(&j.corpo(&f, 0, &vies))?);
            let t = std::time::Instant::now();
            use decisor::Decisor;
            let v = j.decidir(&f, 0, &vies)?;
            println!("Resposta em {} ms: {:#?}", t.elapsed().as_millis(), v);
            Ok(())
        }
        Cmd::FiltroPontuar { sinais, saida, cache, threads, apenas_cache } => {
            let cfg = carregar(&cli)?;
            filtro::pontuar(&cfg, &sinais, &saida, &cache, threads, apenas_cache)
        }
        Cmd::FiltroDecidir { scores, campo, limiar, saida } => filtro::decidir(&scores, &campo, limiar, &saida),
        Cmd::EaSimulado { historico, pregoes, ms_por_candle } => {
            let cfg = carregar(&cli)?;
            let h = historico.unwrap_or_else(|| PathBuf::from(&cfg.simulacao.historico_csv));
            ea_simulado::rodar(cfg.dir_ponte(), &h, pregoes, ms_por_candle, cfg.ativo.valor_ponto, cfg.conta.max_contratos as i32)
        }
        Cmd::Live { aj } => {
            let mut cfg = carregar(&cli)?;
            aplicar(&mut cfg, &aj)?;
            live::rodar(&cfg)
        }
        Cmd::Otimizar { aj, historico, fracao_treino, min_trades, preco_tick, refinar, walkforward: wf, treino_meses, teste_meses } => {
            let mut cfg = carregar(&cli)?;
            aplicar(&mut cfg, &aj)?;
            if let Some(p) = preco_tick {
                cfg.simulacao.preco_tick = p;
            }
            let path = historico.unwrap_or_else(|| PathBuf::from(&cfg.simulacao.historico_csv));
            println!("Lendo {}…", path.display());
            let (m1, _) = data::carregar_historico(&path, 1, &cfg.simulacao.preco_tick)?;
            let cal_path = PathBuf::from(&cfg.simulacao.calendario_csv);
            let cal = if cal_path.exists() { calendario::Calendario::carregar_csv(&cal_path)? } else { calendario::Calendario::default() };
            let carimbo = chrono::Local::now().format("%Y%m%d_%H%M%S");
            if wf {
                return rodar_walkforward(&cfg, &m1, &cal, treino_meses, teste_meses, min_trades.min(40), &path);
            }
            if refinar {
                let saida = PathBuf::from(&cfg.simulacao.pasta_saida).join(format!("refino_{carimbo}.csv"));
                let ls = otimizar::refinar(&cfg, &m1, &cal, fracao_treino.clamp(0.3, 0.9), &saida)?;
                println!("\nTop 15 pelo TREINO:");
                println!("{:<28}{:>5}{:>4}{:>4}{:>7}{:>6} | {:>6}{:>6}{:>7}{:>6} | {:>6}{:>6}{:>7} | {:>7}{:>6}{:>6}{:>6}{:>6}", "saída", "stop", "tr", "pd", "almoço", "range", "trades", "PF", "R", "t", "trades", "PF", "R", "ret%", "PF", "DD%", "meses", "anos");
                for l in ls.iter().take(15) {
                    println!(
                        "{:<28}{:>5.1}{:>4}{:>4}{:>7}{:>6.0} | {:>6}{:>6.2}{:>7.3}{:>6.2} | {:>6}{:>6.2}{:>7.3} | {:>7.1}{:>6.2}{:>6.1}{:>6}{:>6}",
                        l.saida, l.stop_atr, l.max_trades, l.max_perdas, if l.sem_almoco { "sim" } else { "não" }, l.filtro_range,
                        l.treino_trades, l.treino_pf, l.treino_r, l.treino_t, l.valid_trades, l.valid_pf, l.valid_r,
                        l.total_ret, l.total_pf, l.total_dd, l.meses_positivos, l.anos_positivos
                    );
                }
                println!("Tabela completa: {}", saida.display());
                return Ok(());
            }
            let saida = PathBuf::from(&cfg.simulacao.pasta_saida).join(format!("otimizacao_{carimbo}.csv"));
            let linhas = otimizar::rodar(&cfg, &m1, &cal, fracao_treino.clamp(0.3, 0.9), min_trades, &saida)?;
            println!("\nTop 15 pelo TREINO (a validação não entra na escolha):");
            println!("{:<11}{:>3} {:>5}{:>5}{:>5}{:>6} | {:>6}{:>7}{:>6}{:>7}{:>6} | {:>6}{:>7}{:>6}{:>7}{:>8}", "modo", "tf", "stop", "rr", "conv", "prob", "trades", "acerto", "PF", "R/trd", "t", "trades", "acerto", "PF", "R/trd", "retorno");
            for l in linhas.iter().take(15) {
                println!(
                    "{:<11}{:>3} {:>5.1}{:>5.1}{:>5.0}{:>6.2} | {:>6}{:>6.1}%{:>6.2}{:>7.3}{:>6.2} | {:>6}{:>6.1}%{:>6.2}{:>7.3}{:>7.1}%",
                    l.modo, l.tf, l.stop_atr, l.alvo_rr, l.conv_min, l.prob_min,
                    l.treino_trades, l.treino_acerto, l.treino_pf, l.treino_r, l.treino_t,
                    l.valid_trades, l.valid_acerto, l.valid_pf, l.valid_r, l.valid_ret
                );
            }
            let ok = linhas.iter().filter(|l| l.treino_trades >= min_trades && l.treino_r > 0.0 && l.valid_trades >= 10 && l.valid_r > 0.0).count();
            println!("\nConfigurações positivas no treino E na validação: {ok} de {}", linhas.len());
            println!("Tabela completa: {}", saida.display());
            Ok(())
        }
        Cmd::Smc { historico, desde, ate, jev, confirmar_custo, walkforward: wf, treino_meses, teste_meses, sem_vies, comparacao, rotulo } => {
            let cfg = carregar(&cli)?;
            rodar_smc(&cfg, historico, desde, ate, jev, confirmar_custo, wf, treino_meses, teste_meses, sem_vies, comparacao, rotulo)
        }
        Cmd::ConverterTicks { entrada, saida, timeframe, preco_tick } => {
            let cfg = carregar(&cli)?;
            let tf = timeframe.unwrap_or(cfg.ativo.timeframe_min);
            let pt = preco_tick.unwrap_or(cfg.simulacao.preco_tick.clone());
            println!("Lendo {}…", entrada.display());
            let (c, desc) = data::carregar_historico(&entrada, tf, &pt)?;
            data::salvar_csv(&saida, &c)?;
            println!("{desc}\n{} candles salvos em {}", c.len(), saida.display());
            Ok(())
        }
        Cmd::Simular { aj, mut periodos, historico, rodadas, confirmar_custo, apenas_cache, interativo: inter, timeframe, preco_tick, desde, ate, sem_vies, rotulo, comparacao } => {
            let mut cfg = carregar(&cli)?;
            aplicar(&mut cfg, &aj)?;
            if let Some(tf) = timeframe {
                cfg.ativo.timeframe_min = tf;
            }
            if let Some(p) = preco_tick {
                cfg.simulacao.preco_tick = p;
            }
            cfg.validar()?;
            if inter {
                interativo(&mut cfg, &mut periodos)?;
            }
            if let Some(r) = rodadas {
                cfg.simulacao.monte_carlo_rodadas = r.max(100);
            }
            simular(&cfg, &periodos, historico, confirmar_custo, apenas_cache, desde, ate, sem_vies, rotulo, comparacao)
        }
    }
}

#[allow(clippy::too_many_arguments)]
fn simular(cfg: &Config, periodos: &str, historico: Option<PathBuf>, confirmar_custo: bool, apenas_cache: bool, desde: Option<String>, ate: Option<String>, sem_vies: bool, rotulo: Option<String>, comparacao: Option<PathBuf>) -> Result<()> {
    let path = historico.unwrap_or_else(|| PathBuf::from(&cfg.simulacao.historico_csv));
    println!("Lendo {}…", path.display());
    let (mut candles, mut fonte_desc) = data::carregar_historico(&path, cfg.ativo.timeframe_min, &cfg.simulacao.preco_tick)?;
    let data_arg = |s: &Option<String>| -> Result<Option<chrono::NaiveDate>> {
        Ok(match s { Some(x) => Some(chrono::NaiveDate::parse_from_str(x, "%Y-%m-%d").with_context(|| format!("data inválida: {x} (use AAAA-MM-DD)"))?), None => None })
    };
    let (d0, d1) = (data_arg(&desde)?, data_arg(&ate)?);
    if d0.is_some() || d1.is_some() {
        candles.retain(|c| d0.map_or(true, |d| c.dia() >= d) && d1.map_or(true, |d| c.dia() <= d));
        if candles.is_empty() {
            bail!("nenhum candle no período pedido");
        }
        fonte_desc.push_str(&format!(" · período {} a {}", candles[0].dia(), candles.last().unwrap().dia()));
    }
    let sintetico = path.to_string_lossy().to_uppercase().contains("SINTETICO");
    let npreg = data::contar_pregoes(&candles);
    let horizontes = montecarlo::parse_periodos(periodos);
    if horizontes.is_empty() {
        bail!("períodos inválidos: {periodos} (use 3m, 6m, 1a, 2a, 3a, 5a)");
    }
    println!(
        "Histórico: {} candles, {} pregões ({} a {}){}",
        candles.len(),
        npreg,
        candles[0].dia(),
        candles.last().unwrap().dia(),
        if sintetico { " — SINTÉTICO" } else { "" }
    );

    // decisor
    let usa_jev = cfg.estrategia.decisor == "jev";
    let mut dec: Box<dyn decisor::Decisor> = if usa_jev {
        let mut j = decisor::Jev::novo(cfg)?;
        j.apenas_cache = apenas_cache;
        if !apenas_cache {
            // estimativa grosseira: ~1 chamada por candle dentro do horário de entradas
            let hor = risk::Horarios::de(cfg);
            let n = candles.iter().filter(|c| hor.pode_entrar(c.minuto())).count();
            let custo = n as f64 * 700.0 / 1e6 * 0.042;
            println!("Backtest com a Jev: até ~{n} chamadas, custo estimado ~US$ {custo:.2} (tokens de entrada a US$ 0,042/milhão).");
            if !confirmar_custo {
                bail!("rode de novo com --confirmar-custo para autorizar, ou use --apenas-cache / --decisor regras");
            }
            if !j.tem_chave() {
                bail!("defina {} com sua chave do OpenRouter", cfg.jev.api_key_env);
            }
        }
        Box::new(j)
    } else {
        Box::new(decisor::Regras::de(cfg))
    };
    let mut vies = decisor::Vies::default();
    let pv = PathBuf::from(&cfg.simulacao.pasta_vies_historico);
    let mut dias_vies = 0usize;
    if pv.is_dir() && !sem_vies {
        let mut mapa = std::collections::HashMap::new();
        for e in std::fs::read_dir(&pv)?.flatten() {
            let v = decisor::Vies::carregar(&e.path());
            if !v.data.is_empty() {
                mapa.insert(v.data.clone(), v);
            }
        }
        if !mapa.is_empty() {
            let dentro = candles.iter().map(|c| c.dia().format("%Y-%m-%d").to_string()).collect::<std::collections::BTreeSet<_>>().iter().filter(|d| mapa.contains_key(*d)).count();
            println!("Viés diário histórico (TradingAgents): {} dias em {}, {} dentro do período simulado", mapa.len(), pv.display(), dentro);
            dias_vies = dentro;
            vies.historico = Some(std::sync::Arc::new(mapa));
        }
    }
    let cal_path = PathBuf::from(&cfg.simulacao.calendario_csv);
    let cal = if cal_path.exists() {
        let c = calendario::Calendario::carregar_csv(&cal_path)?;
        println!("Calendário econômico: {} eventos ({}) — entradas bloqueadas {} min antes / {} min depois de eventos de importância ≥ {}", c.eventos.len(), cal_path.display(), cfg.estrategia.evento_min_antes, cfg.estrategia.evento_min_depois, cfg.estrategia.evento_importancia_min);
        c
    } else {
        println!("Sem calendário histórico ({}): backtest sem bloqueio por eventos.", cal_path.display());
        calendario::Calendario::default()
    };

    let inicio_bt = std::cell::Cell::new(std::time::Instant::now());
    let prog = |i: usize, n: usize, extra: &str| {
        if i == 0 {
            inicio_bt.set(std::time::Instant::now());
        }
        let frac = i as f64 / n.max(1) as f64;
        let seg = inicio_bt.get().elapsed().as_secs_f64();
        let resta = if frac > 0.0 && frac < 1.0 { format!(" · faltam ~{:.0} min", seg / frac * (1.0 - frac) / 60.0) } else { String::new() };
        print!("\r  backtest {:>5.1}% · {:.0}s{}{}{}          ", frac * 100.0, seg, resta, if extra.is_empty() { "" } else { " · " }, extra);
        let _ = std::io::stdout().flush();
    };
    println!("Rodando backtest completo…");
    let completo = backtest::rodar(&candles, cfg, dec.as_mut(), &vies, &cal, prog);
    println!();
    let s = &completo.stats;
    println!(
        "  capital final R$ {:.2} ({:+.1}%), queda máx {:.1}%, {} trades, acerto {:.1}%, PF {:.2}",
        s.capital_final, s.retorno_pct, s.max_dd_pct, s.trades, s.acerto_pct, s.profit_factor
    );

    // janelas históricas (últimos N pregões), cada uma um backtest independente
    let mut res_janelas = Vec::new();
    for (nome, n) in &horizontes {
        if npreg as f64 >= *n as f64 * 0.9 {
            let fatia = data::ultimos_pregoes(&candles, *n);
            println!("Backtest dos últimos {nome}…");
            let r = backtest::rodar(fatia, cfg, dec.as_mut(), &vies, &cal, prog);
            println!();
            res_janelas.push((nome.clone(), *n, Some(r)));
        } else {
            println!("Últimos {nome}: histórico insuficiente ({npreg} de ~{n} pregões) — só Monte Carlo.");
            res_janelas.push((nome.clone(), *n, None));
        }
    }

    println!("Monte Carlo: {} cenários por horizonte…", cfg.simulacao.monte_carlo_rodadas);
    let mc = montecarlo::simular(&completo.dias, &completo.trades, cfg, &horizontes, cfg.simulacao.monte_carlo_rodadas, cfg.simulacao.seed);
    for h in &mc {
        println!(
            "  {:>8}: mediana R$ {:.0} | 5% R$ {:.0} | 95% R$ {:.0} | P(prejuízo) {:.1}% | DD mediano {:.1}%",
            h.nome, h.p_final[2], h.p_final[0], h.p_final[4], h.prob_prejuizo, h.dd_mediano_pct
        );
    }

    // saída
    let pasta = PathBuf::from(&cfg.simulacao.pasta_saida);
    std::fs::create_dir_all(&pasta)?;
    let carimbo = chrono::Local::now().format("%Y%m%d_%H%M%S");
    let janelas: Vec<report::Janela> = res_janelas
        .iter()
        .map(|(n, p, r)| report::Janela { nome: n.clone(), pregoes_pedidos: *p, resultado: r.as_ref() })
        .collect();
    let custo = estimar_custo(cfg, &candles, &completo);
    let html = report::gerar(cfg, &fonte_desc, sintetico, &completo, &janelas, &mc, &custo);
    let rel = pasta.join(format!("relatorio_{carimbo}.html"));
    std::fs::write(&rel, html)?;
    let mut w = csv::WriterBuilder::new().delimiter(b';').from_path(pasta.join(format!("trades_{carimbo}.csv")))?;
    for t in &completo.trades {
        w.serialize(t)?;
    }
    w.flush()?;
    let mut w = csv::WriterBuilder::new().delimiter(b';').from_path(pasta.join(format!("dias_{carimbo}.csv")))?;
    for d in &completo.dias {
        w.serialize(d)?;
    }
    w.flush()?;
    println!("Relatório: {}", rel.display());
    if let Some(arq) = comparacao {
        let novo = !arq.exists();
        if let Some(p) = arq.parent() {
            std::fs::create_dir_all(p)?;
        }
        let mut f = std::fs::OpenOptions::new().create(true).append(true).open(&arq)?;
        if novo {
            writeln!(f, "versao;inicio;fim;decisor;dias_com_vies;trades;acerto_pct;fator_lucro;retorno_pct;queda_max_pct;custo_jev_usd;relatorio")?;
        }
        let s = &completo.stats;
        writeln!(
            f,
            "{};{};{};{};{};{};{:.1};{:.2};{:.1};{:.1};{:.4};{}",
            rotulo.unwrap_or_else(|| cfg.estrategia.decisor.clone()),
            candles.first().map(|c| c.dia().to_string()).unwrap_or_default(),
            candles.last().map(|c| c.dia().to_string()).unwrap_or_default(),
            cfg.estrategia.decisor,
            dias_vies,
            s.trades,
            s.acerto_pct,
            if s.profit_factor.is_finite() { s.profit_factor } else { 99.0 },
            s.retorno_pct,
            s.max_dd_pct,
            s.custo_jev_usd,
            rel.display()
        )?;
        println!("Resumo acrescentado em {}", arq.display());
    }
    Ok(())
}

/// Estima o tamanho das chamadas à Jev montando o corpo real da requisição.
fn estimar_custo(cfg: &Config, candles: &[model::Candle], r: &backtest::Resultado) -> report::CustoIA {
    let chamadas = if r.stats.pregoes > 0 { r.stats.decisoes as f64 / r.stats.pregoes as f64 } else { 0.0 };
    let ini = candles.len().saturating_sub(backtest::JANELA);
    let (mut com, mut sem) = (900.0, 600.0);
    if let (Some(f), Ok(j)) = (features::calcular(&candles[ini..]), decisor::Jev::novo(cfg)) {
        let vazio = decisor::Vies::default();
        let cheio = decisor::Vies {
            data: String::new(),
            vies: "alta".into(),
            resumo: "x".repeat(600),
            tese_touro: "x".repeat(1500),
            tese_urso: "x".repeat(1500),
            agenda_dia: "x".repeat(300),
            agenda_agora: "x".repeat(150),
            historico: None,
        };
        // ~3,5 caracteres por token em português
        sem = j.corpo(&f, 0, &vazio).to_string().chars().count() as f64 / 3.5;
        com = j.corpo(&f, 0, &cheio).to_string().chars().count() as f64 / 3.5;
    }
    report::CustoIA { jev_chamadas_pregao: chamadas, jev_tokens_chamada: com, jev_tokens_sem_vies: sem }
}

fn rodar_walkforward(cfg: &Config, m1: &[model::Candle], cal: &calendario::Calendario, tm: u32, vm: u32, min_trades: usize, path: &std::path::Path) -> Result<()> {
    let g = walkforward::grade();
    println!("Walk-forward: treino {tm} meses → teste {vm} meses, andando {vm} meses; {} configurações por faixa", g.len());
    let (r, faixas) = walkforward::rodar(cfg, m1, cal, tm, vm, min_trades);
    let s = &r.stats;
    println!(
        "\nFORA DA AMOSTRA (só trechos de teste): {} pregões, capital R$ {:.0} → R$ {:.0} ({:+.1}%), PF {:.2}, queda máx {:.1}%, {} trades, acerto {:.1}%",
        s.pregoes, s.capital_inicial, s.capital_final, s.retorno_pct, s.profit_factor, s.max_dd_pct, s.trades, s.acerto_pct
    );
    let positivas = faixas.iter().filter(|f| f.teste_resultado > 0.0).count();
    println!("Faixas de teste positivas: {positivas} de {}", faixas.len());
    let pasta = PathBuf::from(&cfg.simulacao.pasta_saida);
    std::fs::create_dir_all(&pasta)?;
    let carimbo = chrono::Local::now().format("%Y%m%d_%H%M%S");
    let mut w = csv::WriterBuilder::new().delimiter(b';').from_path(pasta.join(format!("walkforward_{carimbo}.csv")))?;
    for f in &faixas {
        w.serialize(f)?;
    }
    w.flush()?;
    // relatório: mesmo formato, com a curva fora da amostra + tabela de faixas
    let horizontes = montecarlo::parse_periodos("6m,1a,5a");
    let mc = montecarlo::simular(&r.dias, &r.trades, cfg, &horizontes, cfg.simulacao.monte_carlo_rodadas, cfg.simulacao.seed);
    let custo = estimar_custo(cfg, m1, &r);
    let desc = format!("{} — WALK-FORWARD fora da amostra (treino {tm}m / teste {vm}m)", path.display());
    let mut html = report::gerar(cfg, &desc, false, &r, &[], &mc, &custo);
    let mut tab = String::from(r#"<h2>Faixas do walk-forward</h2><p class="nota">Cada linha: parâmetros escolhidos SÓ com o treino e aplicados no período de teste seguinte.</p><section class="card tbl"><table><thead><tr><th>Teste</th><th>Configuração escolhida no treino</th><th>PF treino</th><th>Trades teste</th><th>PF teste</th><th>Resultado teste</th><th>Capital</th></tr></thead><tbody>"#);
    for f in &faixas {
        tab.push_str(&format!(
            "<tr><td>{} a {}</td><td>{}</td><td>{:.2}</td><td>{}</td><td>{:.2}</td><td>R$ {:+.0}</td><td>R$ {:.0}</td></tr>",
            f.teste_ini.format("%m/%Y"), f.teste_fim.format("%m/%Y"), f.escolhida, f.treino_pf, f.teste_trades, f.teste_pf, f.teste_resultado, f.capital_fim
        ));
    }
    tab.push_str("</tbody></table></section>");
    html = html.replacen("<h2>2. Cenários futuros", &format!("{tab}<h2>2. Cenários futuros"), 1);
    let rel = pasta.join(format!("walkforward_{carimbo}.html"));
    std::fs::write(&rel, html)?;
    println!("Relatório: {}", rel.display());
    Ok(())
}

fn carregar_vies_hist(cfg: &Config) -> decisor::Vies {
    let mut vies = decisor::Vies::default();
    let pv = PathBuf::from(&cfg.simulacao.pasta_vies_historico);
    if let Ok(rd) = std::fs::read_dir(&pv) {
        let mut mapa = std::collections::HashMap::new();
        for e in rd.flatten() {
            let v = decisor::Vies::carregar(&e.path());
            if !v.data.is_empty() {
                mapa.insert(v.data.clone(), v);
            }
        }
        if !mapa.is_empty() {
            println!("Viés diário histórico (TradingAgents): {} dias", mapa.len());
            vies.historico = Some(std::sync::Arc::new(mapa));
        }
    }
    vies
}

#[allow(clippy::too_many_arguments)]
fn rodar_smc(cfg: &Config, historico: Option<PathBuf>, desde: Option<String>, ate: Option<String>, usar_jev: bool, confirmar: bool, wf: bool, tm: u32, vm: u32, sem_vies: bool, comparacao: Option<PathBuf>, rotulo: Option<String>) -> Result<()> {
    let path = historico.unwrap_or_else(|| PathBuf::from(&cfg.simulacao.historico_csv));
    println!("Lendo {}…", path.display());
    let (mut m1, mut desc) = data::carregar_historico(&path, 1, &cfg.simulacao.preco_tick)?;
    let d = |s: &Option<String>| -> Result<Option<chrono::NaiveDate>> {
        Ok(match s { Some(x) => Some(chrono::NaiveDate::parse_from_str(x, "%Y-%m-%d").with_context(|| format!("data inválida: {x}"))?), None => None })
    };
    let (d0, d1) = (d(&desde)?, d(&ate)?);
    if d0.is_some() || d1.is_some() {
        m1.retain(|c| d0.map_or(true, |x| c.dia() >= x) && d1.map_or(true, |x| c.dia() <= x));
        if m1.is_empty() {
            bail!("nenhum candle no período");
        }
    }
    desc.push_str(&format!(" · SMC M1/M15 · {} a {}", m1[0].dia(), m1.last().unwrap().dia()));
    println!("Histórico: {} candles M1, {} pregões", m1.len(), data::contar_pregoes(&m1));
    let vies = if sem_vies { decisor::Vies::default() } else { carregar_vies_hist(cfg) };
    let cal_path = PathBuf::from(&cfg.simulacao.calendario_csv);
    let cal = if cal_path.exists() { calendario::Calendario::carregar_csv(&cal_path)? } else { calendario::Calendario::default() };
    let mut jev = if usar_jev || cfg.smc.usar_jev {
        let j = decisor::Jev::novo(cfg)?;
        if !j.tem_chave() {
            bail!("defina {} para usar a Jev", cfg.jev.api_key_env);
        }
        if !confirmar {
            bail!("com a Jev, rode com --confirmar-custo (cada setup novo é uma chamada de ~US$ 0,00005; setups repetidos vêm do cache)");
        }
        Some(j)
    } else {
        None
    };

    if wf {
        return smc_walkforward(cfg, &m1, &cal, &vies, jev.as_mut(), tm, vm, &desc);
    }
    let (r, x) = smc::rodar(&m1, cfg, jev.as_mut(), &vies, &cal, 0);
    let s = &r.stats;
    println!(
        "SMC{}: {} setups, {} recusados pela Jev, {} ordens não executadas → {} trades, acerto {:.1}%, PF {:.2}, retorno {:+.1}%, queda máx {:.1}%",
        if jev.is_some() { " + Jev" } else { "" }, x.setups, x.rejeitados_jev, x.ordens_nao_executadas, s.trades, s.acerto_pct, s.profit_factor, s.retorno_pct, s.max_dd_pct
    );
    if let Some(j) = &jev {
        println!("Jev: {} chamadas novas, custo real US$ {:.4} (o resto veio do cache)", j.chamadas, j.custo_total_usd);
    }
    let pasta = PathBuf::from(&cfg.simulacao.pasta_saida);
    std::fs::create_dir_all(&pasta)?;
    let carimbo = chrono::Local::now().format("%Y%m%d_%H%M%S");
    let horiz = montecarlo::parse_periodos("6m,1a,5a");
    let mc = montecarlo::simular(&r.dias, &r.trades, cfg, &horiz, cfg.simulacao.monte_carlo_rodadas, cfg.simulacao.seed);
    let custo = report::CustoIA { jev_chamadas_pregao: x.chamadas_jev as f64 / s.pregoes.max(1) as f64, jev_tokens_chamada: 700.0, jev_tokens_sem_vies: 600.0 };
    let html = report::gerar(cfg, &desc, false, &r, &[], &mc, &custo);
    let rel = pasta.join(format!("smc_{carimbo}.html"));
    std::fs::write(&rel, html)?;
    let mut w = csv::WriterBuilder::new().delimiter(b';').from_path(pasta.join(format!("smc_trades_{carimbo}.csv")))?;
    for t in &r.trades {
        w.serialize(t)?;
    }
    w.flush()?;
    println!("Relatório: {}", rel.display());
    if let Some(arq) = comparacao {
        let novo = !arq.exists();
        let mut f = std::fs::OpenOptions::new().create(true).append(true).open(&arq)?;
        if novo {
            writeln!(f, "versao;inicio;fim;decisor;dias_com_vies;trades;acerto_pct;fator_lucro;retorno_pct;queda_max_pct;custo_jev_usd;relatorio")?;
        }
        writeln!(f, "{};{};{};smc{};-;{};{:.1};{:.2};{:.1};{:.1};{:.4};{}", rotulo.unwrap_or_else(|| "SMC".into()), m1[0].dia(), m1.last().unwrap().dia(), if jev.is_some() { "+jev" } else { "" }, s.trades, s.acerto_pct, if s.profit_factor.is_finite() { s.profit_factor } else { 99.0 }, s.retorno_pct, s.max_dd_pct, jev.as_ref().map(|j| j.custo_total_usd).unwrap_or(0.0), rel.display())?;
    }
    Ok(())
}

#[allow(clippy::too_many_arguments)]
fn smc_walkforward(cfg: &Config, m1: &[model::Candle], cal: &calendario::Calendario, vies: &decisor::Vies, mut jev: Option<&mut decisor::Jev>, tm: u32, vm: u32, desc: &str) -> Result<()> {
    use chrono::Datelike;
    // grade de parâmetros do SMC (escolha só no treino, sem Jev)
    let mut grade = Vec::new();
    for pv in [2usize, 3] {
        for fvg in [40.0, 80.0] {
            for fib in [0.5, 0.618] {
                for rr in [2.0, 3.0] {
                    for liq in [true, false] {
                        grade.push((pv, fvg, fib, rr, liq));
                    }
                }
            }
        }
    }
    let aplicar = |c: &mut Config, g: &(usize, f64, f64, f64, bool)| {
        c.smc.pivo_m1 = g.0;
        c.smc.fvg_min_pts = g.1;
        c.smc.fib_entrada = g.2;
        c.smc.rr = g.3;
        c.smc.exigir_liquidez = g.4;
        c.conta.parar_se_capital_abaixo_pct = 0.0;
    };
    let mes = |d: chrono::NaiveDate, m: u32| {
        let t = d.year() * 12 + d.month0() as i32 + m as i32;
        chrono::NaiveDate::from_ymd_opt(t / 12, (t % 12) as u32 + 1, 1).unwrap()
    };
    let fatia = |a: chrono::NaiveDate, b: chrono::NaiveDate| {
        let i = m1.partition_point(|x| x.dia() < a);
        let j = m1.partition_point(|x| x.dia() < b);
        &m1[i..j]
    };
    let t_stat = |r: &backtest::Resultado| {
        let n = r.trades.len();
        if n < 2 {
            return 0.0;
        }
        let m = r.trades.iter().map(|t| t.r_mult).sum::<f64>() / n as f64;
        let v = r.trades.iter().map(|t| (t.r_mult - m).powi(2)).sum::<f64>() / (n - 1) as f64;
        if v > 0.0 { m / v.sqrt() * (n as f64).sqrt() } else { 0.0 }
    };
    let primeiro = m1[0].dia();
    let ultimo = m1.last().unwrap().dia();
    let mut ini = chrono::NaiveDate::from_ymd_opt(primeiro.year(), primeiro.month(), 1).unwrap();
    let com_jev = jev.is_some();
    let mut cap = [cfg.conta.capital_inicial; 2];
    let mut trades: [Vec<backtest::Trade>; 2] = [Vec::new(), Vec::new()];
    let mut dias: [Vec<backtest::Dia>; 2] = [Vec::new(), Vec::new()];
    let mut linhas = Vec::new();
    let nthreads = std::thread::available_parallelism().map(|n| n.get()).unwrap_or(2);
    println!("Walk-forward SMC: treino {tm}m → teste {vm}m; {} configurações por faixa{}", grade.len(), if com_jev { "; teste com e sem a Jev" } else { "" });
    loop {
        let t_fim = mes(ini, tm);
        let v_fim = mes(t_fim, vm);
        if t_fim > ultimo {
            break;
        }
        let treino = fatia(ini, t_fim);
        let aquec = t_fim - chrono::Duration::days(7);
        let teste = fatia(aquec, v_fim);
        let res: Vec<(usize, usize, f64)> = std::thread::scope(|sc| {
            let hs: Vec<_> = grade
                .chunks(grade.len().div_ceil(nthreads))
                .enumerate()
                .map(|(k, ch)| {
                    let base = k * grade.len().div_ceil(nthreads);
                    sc.spawn(move || {
                        ch.iter()
                            .enumerate()
                            .map(|(i, g)| {
                                let mut c = cfg.clone();
                                aplicar(&mut c, g);
                                let (r, _) = smc::rodar(treino, &c, None, vies, cal, 0);
                                (base + i, r.stats.trades, t_stat(&r))
                            })
                            .collect::<Vec<_>>()
                    })
                })
                .collect();
            hs.into_iter().flat_map(|h| h.join().unwrap()).collect()
        });
        let melhor = res.iter().filter(|r| r.1 >= 15 && r.2 > 0.0).max_by(|a, b| a.2.partial_cmp(&b.2).unwrap());
        let inicio_teste = t_fim.and_hms_opt(0, 0, 0).unwrap().and_utc().timestamp();
        let mut linha = format!("{} a {}", t_fim.format("%m/%Y"), v_fim.pred_opt().unwrap().min(ultimo).format("%m/%Y"));
        match melhor {
            Some(&(gi, _, t)) => {
                let g = grade[gi];
                linha.push_str(&format!(" | pivô {} FVG≥{} fib {} alvo {}× liq {} (t treino {:.2})", g.0, g.1, g.2, g.3, if g.4 { "sim" } else { "não" }, t));
                for v in 0..if com_jev { 2 } else { 1 } {
                    let mut c = cfg.clone();
                    aplicar(&mut c, &g);
                    c.conta.capital_inicial = cap[v];
                    let jj = if v == 1 { jev.as_deref_mut() } else { None };
                    let (r, x) = smc::rodar(teste, &c, jj, vies, cal, inicio_teste);
                    let tr: Vec<_> = r.trades.into_iter().filter(|t| t.dia >= t_fim).collect();
                    let ds: Vec<_> = r.dias.into_iter().filter(|d| d.dia >= t_fim).collect();
                    let res: f64 = tr.iter().map(|t| t.resultado_brl).sum();
                    cap[v] += res;
                    linha.push_str(&format!(" | {}: {} trades R$ {:+.0}{}", if v == 0 { "puro" } else { "Jev" }, tr.len(), res, if v == 1 { format!(" ({} recusados)", x.rejeitados_jev) } else { String::new() }));
                    trades[v].extend(tr);
                    dias[v].extend(ds);
                }
            }
            None => {
                linha.push_str(" | nenhuma configuração positiva no treino: fica fora");
                let mut v: Vec<_> = fatia(t_fim, v_fim).iter().map(|x| x.dia()).collect();
                v.dedup();
                for k in 0..2 {
                    for d in &v {
                        dias[k].push(backtest::Dia { dia: *d, capital_fim: cap[k], pl: 0.0, trades: 0, bateu_limite: false });
                    }
                }
            }
        }
        println!("  {linha}");
        linhas.push(linha);
        ini = mes(ini, vm);
        if mes(ini, tm) > ultimo {
            break;
        }
    }
    let pasta = PathBuf::from(&cfg.simulacao.pasta_saida);
    std::fs::create_dir_all(&pasta)?;
    let carimbo = chrono::Local::now().format("%Y%m%d_%H%M%S");
    let horiz = montecarlo::parse_periodos("6m,1a,5a");
    for v in 0..if com_jev { 2 } else { 1 } {
        let st = backtest::calcular_stats(cfg.conta.capital_inicial, &trades[v], &dias[v], 0, 0.0);
        println!(
            "\nFORA DA AMOSTRA — SMC {}: {} pregões, R$ {:.0} → R$ {:.0} ({:+.1}%), PF {:.2}, queda máx {:.1}%, {} trades, acerto {:.1}%",
            if v == 0 { "puro" } else { "+ Jev" }, st.pregoes, st.capital_inicial, st.capital_final, st.retorno_pct, st.profit_factor, st.max_dd_pct, st.trades, st.acerto_pct
        );
        let r = backtest::Resultado { trades: trades[v].clone(), dias: dias[v].clone(), stats: st };
        let mc = montecarlo::simular(&r.dias, &r.trades, cfg, &horiz, cfg.simulacao.monte_carlo_rodadas, cfg.simulacao.seed);
        let custo = report::CustoIA { jev_chamadas_pregao: 0.3, jev_tokens_chamada: 700.0, jev_tokens_sem_vies: 600.0 };
        let mut html = report::gerar(cfg, &format!("{desc} — WALK-FORWARD SMC {} (treino {tm}m / teste {vm}m)", if v == 0 { "puro" } else { "+ Jev" }), false, &r, &[], &mc, &custo);
        let mut tab = String::from("<h2>Faixas do walk-forward SMC</h2><section class=\"card tbl\"><table><tbody>");
        for l in &linhas {
            tab.push_str(&format!("<tr><td>{}</td></tr>", l.replace(" | ", "</td><td>")));
        }
        tab.push_str("</tbody></table></section>");
        html = html.replacen("<h2>2. Cenários futuros", &format!("{tab}<h2>2. Cenários futuros"), 1);
        let rel = pasta.join(format!("smc_walkforward_{}_{carimbo}.html", if v == 0 { "puro" } else { "jev" }));
        std::fs::write(&rel, html)?;
        println!("Relatório: {}", rel.display());
    }
    if let Some(j) = &jev {
        println!("Jev: {} chamadas novas, custo real US$ {:.4}", j.chamadas, j.custo_total_usd);
    }
    Ok(())
}
