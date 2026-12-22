//! `qlearn.exe`: treinador offline e ferramentas de arquivo (§6.11, §7.7).
//! Códigos de saída: 0 ok; 1 uso errado ou erro de E/S/formato; 2 hash de configuração diferente.

use qlearn_cerebro::agente::{abrir, Ambiente, ErroAgente};
use qlearn_cerebro::arquivo::{caminho_fonte, chave_valida, ler, ErroArq};
use qlearn_cerebro::fonte::{EstadoFonte, Fonte};
use qlearn_cerebro::pacote::{desempacotar, empacotar, ler_pacote};
use qlearn_cerebro::regime::NOMES_REGIME;
use qlearn_cerebro::sim::{carregar, metricas, rodar_epoca, Dados, ResumoEpoca};
use qlearn_cerebro::tabela::{combinar, ACOES, ESTADOS, LADOS};
use std::collections::HashMap;
use std::fs::File;
use std::io::{BufWriter, Write};
use std::path::{Path, PathBuf};
use std::time::{SystemTime, UNIX_EPOCH};

const USO: &str = "uso:
  qlearn treinar --dados <pasta> --csv <pasta> --chave <k> --epocas <N> [--sem-spread] [--log-decisoes <arq>]
  qlearn avaliar --dados <pasta> --csv <pasta> --chave <k> [--eps <x>] [--sem-spread] [--log-decisoes <arq>]
  qlearn varrer --csv <pasta> [--csv-aval <pasta>] --chave <k> --epocas <N> --ksl <lista> --ktp <lista>
                --limiares <lista> --tetos <lista> [--sem-spread] --saida <arq.csv> [--trabalho <pasta> [--continuar]]
  qlearn inspecionar --dados <pasta> --chave <k> [--pacote <arq>] [--peso-demo 3] --saida <csv>
  qlearn empacotar --dados <pasta> --chave <k> --destino <pasta>
  qlearn desempacotar --pacote <arq> --dados <pasta> [--substituir]";

struct Falha {
    codigo: i32,
    msg: String,
}

type R<T> = Result<T, Falha>;

fn falha(msg: impl Into<String>) -> Falha {
    Falha { codigo: 1, msg: msg.into() }
}

fn uso(msg: impl Into<String>) -> Falha {
    Falha { codigo: 1, msg: format!("{}\n{}", msg.into(), USO) }
}

fn falha_arq(e: ErroArq) -> Falha {
    let msg = match e {
        ErroArq::Io(s) => s,
        ErroArq::Assinatura => "arquivo sem a assinatura esperada (nao e um arquivo do QLEARN)".to_string(),
        ErroArq::Versao => "versao de arquivo nao suportada".to_string(),
        ErroArq::Checksum => "checksum reprovado: arquivo corrompido ou copiado pela metade".to_string(),
        ErroArq::Hash { arquivo, esperado } => {
            return Falha {
                codigo: 2,
                msg: format!("hash de configuracao diferente (arquivo {:016x}, esperado {:016x})", arquivo, esperado),
            }
        }
        ErroArq::Travado => "arquivo em uso por outro processo (EA ou outro treinador)".to_string(),
        ErroArq::Conteudo(s) => format!("conteudo invalido: {}", s),
    };
    falha(msg)
}

fn falha_agente(e: ErroAgente) -> Falha {
    match e {
        ErroAgente::SemAprendizado => falha("sem aprendizado: arquivo backtest ausente (rode o treinar antes)"),
        ErroAgente::HashDiferente => Falha {
            codigo: 2,
            msg: "o aprendizado existente foi feito com outra configuracao (hash diferente)".to_string(),
        },
        ErroAgente::Arquivo(e) => falha_arq(e),
    }
}

// ---------------------------------------------------------------- argumentos

struct Args {
    valores: HashMap<String, String>,
    flags: Vec<String>,
}

impl Args {
    fn ler(args: &[String], com_valor: &[&str], flags: &[&str]) -> R<Args> {
        let mut a = Args { valores: HashMap::new(), flags: Vec::new() };
        let mut i = 0;
        while i < args.len() {
            let o = args[i].as_str();
            if com_valor.contains(&o) {
                let v = args.get(i + 1).ok_or_else(|| uso(format!("falta o valor de {}", o)))?;
                a.valores.insert(o.to_string(), v.clone());
                i += 2;
            } else if flags.contains(&o) {
                a.flags.push(o.to_string());
                i += 1;
            } else {
                return Err(uso(format!("opcao desconhecida: {}", o)));
            }
        }
        Ok(a)
    }

    fn opc(&self, k: &str) -> Option<&str> {
        self.valores.get(k).map(String::as_str)
    }

    fn obr(&self, k: &str) -> R<&str> {
        self.opc(k).ok_or_else(|| uso(format!("falta {}", k)))
    }

    fn flag(&self, k: &str) -> bool {
        self.flags.iter().any(|f| f == k)
    }

    fn chave(&self) -> R<&str> {
        let k = self.obr("--chave")?;
        if !chave_valida(k) {
            return Err(falha(format!("chave invalida: {}", k)));
        }
        Ok(k)
    }

    fn numero(&self, k: &str) -> R<Option<f64>> {
        match self.opc(k) {
            None => Ok(None),
            Some(v) => match v.parse::<f64>() {
                Ok(x) if x.is_finite() => Ok(Some(x)),
                _ => Err(uso(format!("valor invalido para {}: {}", k, v))),
            },
        }
    }
}

fn resumo(i: u32, r: &ResumoEpoca) -> String {
    let acerto = if r.trades > 0 { r.ganhos as f64 / r.trades as f64 * 100.0 } else { 0.0 };
    format!("epoca {}: trades {}, soma R {:.2}, acerto {:.1}%", i, r.trades, r.soma_r, acerto)
}

fn abrir_log(caminho: Option<&str>) -> R<Option<BufWriter<File>>> {
    let Some(c) = caminho else { return Ok(None) };
    let f = File::create(c).map_err(|e| falha(format!("nao foi possivel criar {}: {}", c, e)))?;
    let mut w = BufWriter::new(f);
    writeln!(w, "tempo;lado;estado;acao;exploracao").map_err(|e| falha(format!("{}: {}", c, e)))?;
    Ok(Some(w))
}

fn erro_log(e: std::io::Error) -> Falha {
    falha(format!("erro gravando o log de decisoes: {}", e))
}

/// Descarrega o buffer do log (se houver) e confere o erro.
fn descarregar_log(w: &mut Option<BufWriter<File>>) -> R<()> {
    if let Some(w) = w.as_mut() {
        w.flush().map_err(erro_log)?;
    }
    Ok(())
}

// ---------------------------------------------------------------- comandos

/// Hash conferido antes de abrir: o agente em Treino mandaria o arquivo para .bak.
fn conferir_hash(c_bt: &Path, h: u64) -> R<()> {
    if c_bt.exists() {
        let e = ler(c_bt).map_err(|e| {
            let f = falha_arq(e);
            Falha { codigo: f.codigo, msg: format!("{}: {}", c_bt.display(), f.msg) }
        })?;
        if e.hash != h {
            return Err(Falha {
                codigo: 2,
                msg: format!(
                    "{} foi treinado com outra configuracao (hash {:016x}, CSV {:016x}); use outra pasta --dados",
                    c_bt.display(),
                    e.hash,
                    h
                ),
            });
        }
    }
    Ok(())
}

fn treinar(args: &[String]) -> R<()> {
    let a = Args::ler(args, &["--dados", "--csv", "--chave", "--epocas", "--log-decisoes"], &["--sem-spread"])?;
    let dados = PathBuf::from(a.obr("--dados")?);
    let csv = PathBuf::from(a.obr("--csv")?);
    let chave = a.chave()?;
    let ep = a.obr("--epocas")?;
    let epocas = match ep.parse::<u32>() {
        Ok(n) if n >= 1 => n,
        _ => return Err(uso(format!("valor invalido para --epocas: {}", ep))),
    };
    let mut d = carregar(&csv, chave).map_err(falha)?;
    if a.flag("--sem-spread") {
        d.zerar_spread();
    }

    let c_bt = caminho_fonte(&dados, chave, Fonte::Backtest);
    conferir_hash(&c_bt, d.config.hash())?;

    let mut ag = abrir(&dados, &dados, chave, Ambiente::Treino, d.config).map_err(falha_agente)?;
    if ag.status().gravando != 1.0 {
        return Err(falha(format!("{} em uso por outro processo (EA ou outro treinador)", c_bt.display())));
    }
    let mut log = abrir_log(a.opc("--log-decisoes"))?;
    for i in 1..=epocas {
        // erro no log: sai com 1 sem gravar esta época (as anteriores já foram gravadas)
        let r = rodar_epoca(&mut ag, &d, log.as_mut().map(|w| w as &mut dyn Write)).map_err(erro_log)?;
        descarregar_log(&mut log)?;
        println!("{}", resumo(i, &r));
        ag.salvar().map_err(falha_arq)?;
    }
    ag.fechar().map_err(falha_arq)
}

fn avaliar(args: &[String]) -> R<()> {
    let a = Args::ler(args, &["--dados", "--csv", "--chave", "--eps", "--log-decisoes"], &["--sem-spread"])?;
    let dados = PathBuf::from(a.obr("--dados")?);
    let csv = PathBuf::from(a.obr("--csv")?);
    let chave = a.chave()?;
    let eps = a.numero("--eps")?;
    if eps.is_some_and(|e| !(0.0..=1.0).contains(&e)) {
        return Err(uso("--eps precisa estar entre 0 e 1"));
    }
    let mut d = carregar(&csv, chave).map_err(falha)?;
    if a.flag("--sem-spread") {
        d.zerar_spread();
    }
    let mut c = d.config;
    c.eps_forcado = eps.unwrap_or(-1.0);
    let mut ag = abrir(&dados, &dados, chave, Ambiente::Avaliar, c).map_err(falha_agente)?;
    let mut log = abrir_log(a.opc("--log-decisoes"))?;
    let r = rodar_epoca(&mut ag, &d, log.as_mut().map(|w| w as &mut dyn Write)).map_err(erro_log)?;
    descarregar_log(&mut log)?;
    println!("{}", resumo(1, &r));
    // Avaliar não grava: só solta o agente
    drop(ag);
    Ok(())
}

// ---------------------------------------------------------------- varrer

const CABECALHO_VARREDURA: &str = "ksl;ktp;limiar;teto;periodo;custo;trades;dias;trades_dia;pct_dias;soma_r;pf;acerto;max_perdas";

fn lista(a: &Args, k: &str) -> R<Vec<f64>> {
    let v = a.obr(k)?;
    let mut out = Vec::new();
    for x in v.split(',') {
        match x.trim().parse::<f64>() {
            Ok(n) if n.is_finite() => out.push(n),
            _ => return Err(uso(format!("valor invalido em {}: '{}'", k, x))),
        }
    }
    Ok(out)
}

fn num4(x: f64) -> String {
    if x.is_infinite() {
        "inf".to_string()
    } else {
        format!("{:.4}", x + 0.0)
    }
}

/// Avalia (ε 0, sem gravar) a tabela treinada em `pasta`, com o `d.config` já ajustado.
fn avaliar_cenario(pasta: &Path, chave: &str, d: &Dados) -> R<ResumoEpoca> {
    let mut c = d.config;
    c.eps_forcado = -1.0;
    c.tabela_avaliar = 0.0;
    let mut ag = abrir(pasta, pasta, chave, Ambiente::Avaliar, c).map_err(falha_agente)?;
    rodar_epoca(&mut ag, d, None).map_err(erro_log)
}

fn varrer(args: &[String]) -> R<()> {
    let a = Args::ler(
        args,
        &["--csv", "--csv-aval", "--chave", "--epocas", "--ksl", "--ktp", "--limiares", "--tetos", "--saida", "--trabalho"],
        &["--sem-spread", "--continuar"],
    )?;
    let csv = PathBuf::from(a.obr("--csv")?);
    let chave = a.chave()?;
    let ep = a.obr("--epocas")?;
    let epocas = match ep.parse::<u32>() {
        Ok(n) if n >= 1 => n,
        _ => return Err(uso(format!("valor invalido para --epocas: {}", ep))),
    };
    let (ksls, ktps, limiares, tetos) = (lista(&a, "--ksl")?, lista(&a, "--ktp")?, lista(&a, "--limiares")?, lista(&a, "--tetos")?);
    for (nome, l) in [("--ksl", &ksls), ("--ktp", &ktps)] {
        if l.iter().any(|&x| x <= 0.0) {
            return Err(uso(format!("{} precisa ter so valores > 0", nome)));
        }
        if l.iter().enumerate().any(|(i, x)| l[..i].contains(x)) {
            return Err(uso(format!("{} tem valores repetidos", nome)));
        }
    }
    if tetos.iter().any(|&t| t < 0.0 || t.fract() != 0.0) {
        return Err(uso("--tetos precisa ter so inteiros >= 0"));
    }
    let saida = PathBuf::from(a.obr("--saida")?);
    let sem = a.flag("--sem-spread");
    let continuar = a.flag("--continuar");

    // cada CSV é lido uma vez; a cópia sem spread é só uma cópia zerada
    let mut apr = carregar(&csv, chave).map_err(falha)?;
    if sem {
        apr.zerar_spread();
    }
    let mut aval: Option<(Dados, Dados)> = match a.opc("--csv-aval") {
        Some(p) => {
            let com = carregar(Path::new(p), chave).map_err(falha)?;
            let mut sem_c = com.clone();
            sem_c.zerar_spread();
            Some((sem_c, com))
        }
        None => None,
    };
    let base = apr.config;
    // o #config de um CSV exportado com inputs de teste não pode limitar o treino (varrer_tudo zera os dois)
    if base.limiar_entrada != 0.0 || base.max_trades_dia != 0.0 {
        eprintln!(
            "aviso: limiar {} e teto {} do #config do CSV ignorados no treino (treino com limiar 0 e sem teto)",
            base.limiar_entrada, base.max_trades_dia
        );
    }

    let (trabalho, apagar) = match a.opc("--trabalho") {
        Some(t) => (PathBuf::from(t), false),
        None => {
            let ns = SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_nanos()).unwrap_or(0);
            (std::env::temp_dir().join(format!("qlearn_varrer_{}_{}", std::process::id(), ns)), true)
        }
    };
    let r = varrer_tudo(&trabalho, chave, epocas, &ksls, &ktps, &limiares, &tetos, sem, continuar, &mut apr, &mut aval, base, &saida);
    if apagar {
        let _ = std::fs::remove_dir_all(&trabalho);
    }
    r
}

#[allow(clippy::too_many_arguments)]
fn varrer_tudo(
    trabalho: &Path,
    chave: &str,
    epocas: u32,
    ksls: &[f64],
    ktps: &[f64],
    limiares: &[f64],
    tetos: &[f64],
    sem: bool,
    continuar: bool,
    apr: &mut Dados,
    aval: &mut Option<(Dados, Dados)>,
    base: qlearn_cerebro::config::Config,
    saida: &Path,
) -> R<()> {
    if !continuar {
        for &ksl in ksls {
            for &ktp in ktps {
                let bt = caminho_fonte(&trabalho.join(format!("{}_{}", ksl, ktp)), chave, Fonte::Backtest);
                if bt.exists() {
                    return Err(falha(format!(
                        "{} ja existe: o treino seria somado ao antigo (misturando epocas, CSV ou --sem-spread); use outra --trabalho ou --continuar",
                        bt.display()
                    )));
                }
            }
        }
    }
    let erro_s = |e: std::io::Error| falha(format!("erro gravando {}: {}", saida.display(), e));
    let mut w = BufWriter::new(File::create(saida).map_err(erro_s)?);
    writeln!(w, "{}", CABECALHO_VARREDURA).map_err(erro_s)?;
    let total = ksls.len() * ktps.len();
    let mut n = 0;
    for &ksl in ksls {
        for &ktp in ktps {
            n += 1;
            let mut c = base;
            c.k_sl = ksl;
            c.k_tp = ktp;
            c.pausa_ativa = 0.0;
            c.pausa_aprender = 0.0;
            c.limiar_entrada = 0.0;
            c.max_trades_dia = 0.0;
            let pasta = trabalho.join(format!("{}_{}", ksl, ktp));
            std::fs::create_dir_all(&pasta).map_err(|e| falha(format!("{}: {}", pasta.display(), e)))?;
            eprintln!("[{}/{}] ksl {} ktp {}: treinando {} epocas", n, total, ksl, ktp, epocas);
            apr.config = c;
            conferir_hash(&caminho_fonte(&pasta, chave, Fonte::Backtest), c.hash())?;
            let mut ag = abrir(&pasta, &pasta, chave, Ambiente::Treino, c).map_err(falha_agente)?;
            if ag.status().gravando != 1.0 {
                return Err(falha(format!("{} em uso por outro processo", pasta.display())));
            }
            for _ in 0..epocas {
                rodar_epoca(&mut ag, apr, None).map_err(erro_log)?;
                ag.salvar().map_err(falha_arq)?;
            }
            // a tabela precisa estar fechada (arquivo liberado) antes de avaliar
            ag.fechar().map_err(falha_arq)?;

            for &limiar in limiares {
                for &teto in tetos {
                    let mut cc = c;
                    cc.limiar_entrada = limiar;
                    cc.max_trades_dia = teto;
                    let mut periodos: Vec<(&str, &str, &mut Dados)> =
                        vec![("aprendizado", if sem { "sem" } else { "com" }, &mut *apr)];
                    if let Some((sem_c, com)) = aval.as_mut() {
                        periodos.push(("avaliacao", "sem", sem_c));
                        periodos.push(("avaliacao", "com", com));
                    }
                    for (periodo, custo, d) in periodos {
                        d.config = cc;
                        let r = avaliar_cenario(&pasta, chave, d)?;
                        let m = metricas(&r, d);
                        writeln!(
                            w,
                            "{};{};{};{};{};{};{};{};{};{};{};{};{};{}",
                            ksl,
                            ktp,
                            limiar,
                            teto,
                            periodo,
                            custo,
                            m.trades,
                            m.dias,
                            num4(m.trades_por_dia),
                            num4(m.pct_dias_com_trade),
                            num4(m.soma_r),
                            num4(m.pf),
                            num4(m.acerto),
                            m.max_perdas_seguidas
                        )
                        .map_err(erro_s)?;
                    }
                }
            }
            w.flush().map_err(erro_s)?;
        }
    }
    eprintln!("varredura concluida: {}", saida.display());
    w.flush().map_err(erro_s)
}

fn ler_fonte(p: &Path) -> R<EstadoFonte> {
    ler(p).map_err(|e| {
        let f = falha_arq(e);
        Falha { codigo: f.codigo, msg: format!("{}: {}", p.display(), f.msg) }
    })
}

fn inspecionar(args: &[String]) -> R<()> {
    let a = Args::ler(args, &["--dados", "--chave", "--pacote", "--peso-demo", "--saida"], &[])?;
    let chave = a.chave()?;
    let saida = PathBuf::from(a.obr("--saida")?);
    let peso = a.numero("--peso-demo")?.unwrap_or(3.0);
    if peso < 0.0 {
        return Err(uso("--peso-demo precisa ser >= 0"));
    }
    let (bt, dm) = match a.opc("--pacote") {
        Some(pk) => {
            let p = ler_pacote(Path::new(pk)).map_err(|e| {
                let f = falha_arq(e);
                Falha { codigo: f.codigo, msg: format!("{}: {}", pk, f.msg) }
            })?;
            if p.chave != chave {
                return Err(falha(format!("o pacote {} e da chave {}, nao de {}", pk, p.chave, chave)));
            }
            (p.backtest, p.demo)
        }
        None => {
            let dados = PathBuf::from(a.obr("--dados")?);
            let c_bt = caminho_fonte(&dados, chave, Fonte::Backtest);
            if !c_bt.exists() {
                return Err(falha(format!("sem arquivo backtest {}", c_bt.display())));
            }
            let bt = ler_fonte(&c_bt)?;
            let c_dm = caminho_fonte(&dados, chave, Fonte::Demo);
            let dm = if c_dm.exists() { Some(ler_fonte(&c_dm)?) } else { None };
            if let Some(d) = &dm {
                if d.hash != bt.hash {
                    return Err(Falha {
                        codigo: 2,
                        msg: format!("{} tem hash diferente do backtest: as tabelas nao se misturam", c_dm.display()),
                    });
                }
            }
            (bt, dm)
        }
    };
    let comb = combinar(&bt.tabela, dm.as_ref().map(|d| &d.tabela), peso);
    let erro = |e: std::io::Error| falha(format!("erro gravando {}: {}", saida.display(), e));
    let f = File::create(&saida).map_err(erro)?;
    let mut w = BufWriter::new(f);
    writeln!(w, "lado;estado;regime;regime_nome;faixa_rsi;acao;q_backtest;n_backtest;q_demo;n_demo;q_combinada")
        .map_err(erro)?;
    let mut linhas = 0;
    for l in 0..LADOS {
        for s in 0..ESTADOS {
            for ac in 0..ACOES {
                let (qd, nd) = dm.as_ref().map_or((0.0, 0), |d| (d.tabela.q[l][s][ac], d.tabela.n[l][s][ac]));
                writeln!(
                    w,
                    "{};{};{};{};{};{};{};{};{};{};{}",
                    l,
                    s,
                    s / 10,
                    NOMES_REGIME[s / 10],
                    s % 10,
                    ac,
                    bt.tabela.q[l][s][ac],
                    bt.tabela.n[l][s][ac],
                    qd,
                    nd,
                    comb.q[l][s][ac]
                )
                .map_err(erro)?;
                linhas += 1;
            }
        }
    }
    w.flush().map_err(erro)?;
    println!("{} linhas gravadas em {}", linhas, saida.display());
    Ok(())
}

fn cmd_empacotar(args: &[String]) -> R<()> {
    let a = Args::ler(args, &["--dados", "--chave", "--destino"], &[])?;
    let dados = PathBuf::from(a.obr("--dados")?);
    let chave = a.chave()?;
    let destino = PathBuf::from(a.obr("--destino")?);
    let agora = SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_secs() as i64).unwrap_or(0);
    let p = empacotar(&dados, chave, &destino, agora).map_err(falha_arq)?;
    println!("pacote gravado: {}", p.display());
    Ok(())
}

fn cmd_desempacotar(args: &[String]) -> R<()> {
    let a = Args::ler(args, &["--pacote", "--dados"], &["--substituir"])?;
    let pk = PathBuf::from(a.obr("--pacote")?);
    let dados = PathBuf::from(a.obr("--dados")?);
    let p = ler_pacote(&pk).map_err(falha_arq)?;
    desempacotar(&pk, &dados, a.flag("--substituir")).map_err(falha_arq)?;
    println!(
        "backtest gravado: {} (geracao {})",
        caminho_fonte(&dados, &p.chave, Fonte::Backtest).display(),
        p.geracao
    );
    if p.demo.is_some() {
        println!("demo gravado: {}", caminho_fonte(&dados, &p.chave, Fonte::Demo).display());
    }
    Ok(())
}

fn executar(args: Vec<String>) -> R<()> {
    let resto = args.get(1..).unwrap_or(&[]);
    match args.first().map(String::as_str) {
        Some("treinar") => treinar(resto),
        Some("avaliar") => avaliar(resto),
        Some("varrer") => varrer(resto),
        Some("inspecionar") => inspecionar(resto),
        Some("empacotar") => cmd_empacotar(resto),
        Some("desempacotar") => cmd_desempacotar(resto),
        Some("-h") | Some("--help") | Some("ajuda") => {
            println!("{}", USO);
            Ok(())
        }
        Some(c) => Err(uso(format!("comando desconhecido: {}", c))),
        None => Err(uso("falta o comando")),
    }
}

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    // As tabelas Q ficam no heap: roda direto na thread principal (pilha de 1 MB no Windows).
    if let Err(f) = executar(args) {
        eprintln!("erro: {}", f.msg);
        std::process::exit(f.codigo);
    }
}
