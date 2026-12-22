//! `qlearn.exe`: treinador offline e ferramentas de arquivo (§6.11, §7.7).
//! Códigos de saída: 0 ok; 1 uso errado ou erro de E/S/formato; 2 hash de configuração diferente.

use qlearn_cerebro::agente::{abrir, Ambiente, ErroAgente};
use qlearn_cerebro::arquivo::{caminho_fonte, chave_valida, gravar_atomico, ler, serializar, ErroArq};
use qlearn_cerebro::fonte::{EstadoFonte, Fonte};
use qlearn_cerebro::pacote::{desempacotar, empacotar, ler_pacote};
use qlearn_cerebro::regime::NOMES_REGIME;
use qlearn_cerebro::config::Config;
use qlearn_cerebro::sim::{carregar, carregar_varias, metricas, rodar_epoca, rodar_epoca_ponderada, Dados, Metricas, ResumoEpoca};
use qlearn_cerebro::politica::Rng;
use qlearn_cerebro::tabela::{combinar, media_ponderada, ACOES, ESTADOS, LADOS};
use std::collections::HashMap;
use std::fs::File;
use std::io::{BufWriter, Write};
use std::path::{Path, PathBuf};
use std::time::{Instant, SystemTime, UNIX_EPOCH};

const USO: &str = "uso:
  qlearn treinar --dados <pasta> --csv <pasta> --chave <k> --epocas <N> [--sementes <K>] [--substituir]
                 [--sem-spread] [--log-decisoes <arq>]
                 (--sementes K>1: treina K tabelas e grava a media; recusa se ja existe o arquivo, salvo --substituir)
  qlearn avaliar --dados <pasta> --csv <pasta> --chave <k> [--eps <x>] [--min-visitas <X>] [--sem-spread]
                 [--log-decisoes <arq>]
  qlearn varrer --csv <pasta> [--csv-aval <pasta>] --chave <k> --epocas <N> --ksl <lista> --ktp <lista>
                --limiares <lista> --tetos <lista> [--sementes <K>] [--min-visitas <X>] [--sem-spread]
                --saida <arq.csv> [--trabalho <pasta> [--continuar]]
                (varrer --continuar SOMA epocas as tabelas existentes)
  qlearn mensal --csv <pasta>[,<pasta>...] --chave <k> --inicio AAAA-MM --fim AAAA-MM --janelas <lista|peso|fixa>
                --epocas <N> --cenarios <arq> [--meia-vida <meses>] [--fixa-ate AAAA-MM] [--epocas-fixa <N>]
                [--sementes <K>] [--min-visitas <X>] [--sem-spread] --saida <arq.csv> [--trabalho <pasta> [--continuar]]
                (mensal --continuar REAPROVEITA as tabelas completas, sem treinar; as incompletas treinam de novo)
  qlearn ruido --csv <pasta>[,<pasta>...] --csv-aval <pasta>[,<pasta>...] --chave <k> --epocas <N> --sementes <K>
               --cenarios <arq> [--min-visitas <lista>] [--sem-spread] --saida <arq.csv> [--trabalho <pasta> [--continuar]]
               (mede quanto o resultado varia de uma semente para outra)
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
    let a = Args::ler(
        args,
        &["--dados", "--csv", "--chave", "--epocas", "--log-decisoes", "--sementes", "--min-visitas"],
        &["--sem-spread", "--substituir"],
    )?;
    let dados = PathBuf::from(a.obr("--dados")?);
    let csv = PathBuf::from(a.obr("--csv")?);
    let chave = a.chave()?;
    let ep = a.obr("--epocas")?;
    let epocas = match ep.parse::<u32>() {
        Ok(n) if n >= 1 => n,
        _ => return Err(uso(format!("valor invalido para --epocas: {}", ep))),
    };
    let sementes = ler_sementes(&a)?;
    // --min-visitas vale so na avaliacao: o treino sempre usa 0 (a regra mudaria o que a tabela aprende)
    let min_visitas = ler_min_visitas(&a)?;
    let mut d = carregar(&csv, chave).map_err(falha)?;
    if a.flag("--sem-spread") {
        d.zerar_spread();
    }
    if min_visitas.is_some_and(|x| x != 0.0) {
        eprintln!("aviso: --min-visitas nao muda o treino (so a avaliacao); treinando com 0");
    }
    d.config.min_visitas = 0.0;

    let c_bt = caminho_fonte(&dados, chave, Fonte::Backtest);
    if sementes > 1 {
        return treinar_varias(&a, &dados, chave, epocas, sementes, &mut d);
    }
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

/// `treinar --sementes K` (K > 1): treina K tabelas numa pasta temporaria e grava so a media em `--dados`.
fn treinar_varias(a: &Args, dados: &Path, chave: &str, epocas: u32, sementes: u32, d: &mut Dados) -> R<()> {
    if a.opc("--log-decisoes").is_some() {
        return Err(uso("--log-decisoes nao vale com --sementes maior que 1"));
    }
    let c_bt = caminho_fonte(dados, chave, Fonte::Backtest);
    if c_bt.exists() {
        if !a.flag("--substituir") {
            return Err(falha(format!(
                "{} ja existe: treinar varias sementes cria uma tabela nova; use --substituir (o antigo vira .bak) ou outra pasta --dados",
                c_bt.display()
            )));
        }
    }
    let ns = SystemTime::now().duration_since(UNIX_EPOCH).map(|x| x.as_nanos()).unwrap_or(0);
    let temp = std::env::temp_dir().join(format!("qlearn_treinar_{}_{}", std::process::id(), ns));
    let c = d.config;
    let r = treinar_tabela(&temp, chave, c, d, epocas, None, sementes).and_then(|_| {
        let bytes = std::fs::read(caminho_fonte(&temp, chave, Fonte::Backtest))
            .map_err(|e| falha(format!("nao foi possivel ler a tabela media: {}", e)))?;
        if c_bt.exists() {
            let bak = c_bt.with_extension("bak");
            let _ = std::fs::remove_file(&bak);
            std::fs::rename(&c_bt, &bak).map_err(|e| falha(format!("nao foi possivel mover {} para .bak: {}", c_bt.display(), e)))?;
            eprintln!("{} anterior guardado em {}", c_bt.display(), bak.display());
        }
        gravar_atomico(&c_bt, &bytes).map_err(falha_arq)
    });
    let _ = std::fs::remove_dir_all(&temp);
    r?;
    println!("tabela media de {} sementes gravada em {}", sementes, c_bt.display());
    Ok(())
}

/// `--sementes K` (padrao 1).
fn ler_sementes(a: &Args) -> R<u32> {
    match a.opc("--sementes") {
        None => Ok(1),
        Some(v) => match v.parse::<u32>() {
            Ok(n) if n >= 1 => Ok(n),
            _ => Err(uso(format!("valor invalido para --sementes: {}", v))),
        },
    }
}

/// `--min-visitas X` (>= 0); `None` se nao foi dado.
fn ler_min_visitas(a: &Args) -> R<Option<f64>> {
    let x = a.numero("--min-visitas")?;
    if x.is_some_and(|x| x < 0.0) {
        return Err(uso("--min-visitas precisa ser >= 0"));
    }
    Ok(x)
}

fn avaliar(args: &[String]) -> R<()> {
    let a = Args::ler(args, &["--dados", "--csv", "--chave", "--eps", "--log-decisoes", "--min-visitas"], &["--sem-spread"])?;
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
    if let Some(x) = ler_min_visitas(&a)? {
        c.min_visitas = x;
    }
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

/// Treina (tabela nova, ou somando à que já está em `pasta`) `epocas` épocas de `d` com a config `c`
/// e deixa o arquivo fechado. `peso`: peso de aprendizado por tempo da barra (`None` = 1 em tudo).
/// `sementes` = 1: o treino de sempre, direto em `pasta`. `sementes` = K > 1: treina K tabelas, cada uma do
/// zero em `pasta/s<i>` com `semente = c.semente + i`, e grava em `pasta` a media ponderada pelas visitas
/// (as subpastas ficam).
fn treinar_tabela(
    pasta: &Path,
    chave: &str,
    c: Config,
    d: &mut Dados,
    epocas: u32,
    peso: Option<&dyn Fn(i64) -> f64>,
    sementes: u32,
) -> R<()> {
    if sementes <= 1 {
        return treinar_uma(pasta, chave, c, d, epocas, peso);
    }
    for i in 0..sementes {
        let mut ci = c;
        ci.semente = c.semente + i as f64;
        treinar_uma(&pasta.join(format!("s{}", i)), chave, ci, d, epocas, peso)?;
    }
    let estados: Vec<EstadoFonte> = (0..sementes)
        .map(|i| {
            let p = caminho_fonte(&pasta.join(format!("s{}", i)), chave, Fonte::Backtest);
            ler(&p).map_err(|e| {
                let f = falha_arq(e);
                Falha { codigo: f.codigo, msg: format!("{}: {}", p.display(), f.msg) }
            })
        })
        .collect::<R<_>>()?;
    let refs: Vec<_> = estados.iter().map(|e| &e.tabela).collect();
    let mut m = EstadoFonte::novo(Fonte::Backtest, c.hash(), chave, c.semente as u64);
    m.tabela = media_ponderada(&refs);
    m.episodios_offline = estados.iter().map(|e| e.episodios_offline).sum();
    m.rng = Rng(c.semente as u64);
    d.config = c;
    gravar_atomico(&caminho_fonte(pasta, chave, Fonte::Backtest), &serializar(&m)).map_err(falha_arq)
}

fn treinar_uma(
    pasta: &Path,
    chave: &str,
    c: Config,
    d: &mut Dados,
    epocas: u32,
    peso: Option<&dyn Fn(i64) -> f64>,
) -> R<()> {
    std::fs::create_dir_all(pasta).map_err(|e| falha(format!("{}: {}", pasta.display(), e)))?;
    d.config = c;
    conferir_hash(&caminho_fonte(pasta, chave, Fonte::Backtest), c.hash())?;
    let mut ag = abrir(pasta, pasta, chave, Ambiente::Treino, c).map_err(falha_agente)?;
    if ag.status().gravando != 1.0 {
        return Err(falha(format!("{} em uso por outro processo", pasta.display())));
    }
    for _ in 0..epocas {
        match peso {
            Some(w) => rodar_epoca_ponderada(&mut ag, d, w, None),
            None => rodar_epoca(&mut ag, d, None),
        }
        .map_err(erro_log)?;
        ag.salvar().map_err(falha_arq)?;
    }
    // a tabela precisa estar fechada (arquivo liberado) antes de avaliar
    ag.fechar().map_err(falha_arq)
}

fn varrer(args: &[String]) -> R<()> {
    let a = Args::ler(
        args,
        &["--csv", "--csv-aval", "--chave", "--epocas", "--ksl", "--ktp", "--limiares", "--tetos", "--saida", "--trabalho", "--sementes", "--min-visitas"],
        &["--sem-spread", "--continuar"],
    )?;
    let sementes = ler_sementes(&a)?;
    let min_visitas = ler_min_visitas(&a)?;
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
    let min_visitas = min_visitas.unwrap_or(base.min_visitas);
    let r = varrer_tudo(
        &trabalho, chave, epocas, &ksls, &ktps, &limiares, &tetos, sem, continuar, &mut apr, &mut aval, base, &saida,
        sementes, min_visitas,
    );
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
    sementes: u32,
    min_visitas: f64,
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
            c.min_visitas = 0.0; // so a avaliacao usa o minimo de visitas
            let pasta = trabalho.join(format!("{}_{}", ksl, ktp));
            eprintln!("[{}/{}] ksl {} ktp {}: treinando {} epocas ({} sementes)", n, total, ksl, ktp, epocas, sementes);
            treinar_tabela(&pasta, chave, c, apr, epocas, None, sementes)?;

            for &limiar in limiares {
                for &teto in tetos {
                    let mut cc = c;
                    cc.limiar_entrada = limiar;
                    cc.max_trades_dia = teto;
                    cc.min_visitas = min_visitas;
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

// ---------------------------------------------------------------- datas

/// Dias desde 1970-01-01 do dia civil `a-m-d` (calendário gregoriano; algoritmo de Howard Hinnant).
fn dias_do_civil(a: i64, m: i64, d: i64) -> i64 {
    let a = if m <= 2 { a - 1 } else { a };
    let era = a.div_euclid(400);
    let yoe = a - era * 400;
    let doy = (153 * (if m > 2 { m - 3 } else { m + 9 }) + 2) / 5 + d - 1;
    let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    era * 146_097 + doe - 719_468
}

/// Inverso de `dias_do_civil`: (ano, mês, dia).
fn civil_dos_dias(z: i64) -> (i64, i64, i64) {
    let z = z + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z - era * 146_097;
    let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let m = if mp < 10 { mp + 3 } else { mp - 9 };
    (yoe + era * 400 + if m <= 2 { 1 } else { 0 }, m, d)
}

/// Segundos Unix do dia 1 do mês, às 00:00.
fn inicio_do_mes(ano: i64, mes: i64) -> i64 {
    dias_do_civil(ano, mes, 1) * 86_400
}

/// (ano, mês) do instante `tempo` (segundos Unix).
fn mes_de(tempo: i64) -> (i64, i64) {
    let (a, m, _) = civil_dos_dias(tempo.div_euclid(86_400));
    (a, m)
}

/// Soma `n` meses (pode ser negativo) a (ano, mês).
fn somar_meses(ano: i64, mes: i64, n: i64) -> (i64, i64) {
    let t = ano * 12 + (mes - 1) + n;
    (t.div_euclid(12), t.rem_euclid(12) + 1)
}

/// `AAAA-MM` → (ano, mês).
fn ler_mes(txt: &str, opcao: &str) -> R<(i64, i64)> {
    let ruim = || uso(format!("valor invalido para {}: '{}' (esperado AAAA-MM)", opcao, txt));
    let (a, m) = txt.trim().split_once('-').ok_or_else(ruim)?;
    if a.len() != 4 || m.len() != 2 {
        return Err(ruim());
    }
    match (a.parse::<i64>(), m.parse::<i64>()) {
        (Ok(a), Ok(m)) if (1970..=2200).contains(&a) && (1..=12).contains(&m) => Ok((a, m)),
        _ => Err(ruim()),
    }
}

fn nome_mes((a, m): (i64, i64)) -> String {
    format!("{:04}-{:02}", a, m)
}

// ---------------------------------------------------------------- mensal

const CABECALHO_MENSAL: &str =
    "janela;cenario;mes;custo;trades;dias;trades_dia;soma_r;pf;acerto;max_perdas;meses_janela;pct_meses_positivos;meses_avaliados";

/// Peso de uma barra de `tempo` para um mês que começa em `t_ini`: 0,5^(idade em meses / meia-vida).
fn peso_idade(tempo: i64, t_ini: i64, meia_vida: f64) -> f64 {
    let idade = (t_ini - tempo) as f64 / SEGUNDOS_MES_MEDIO;
    0.5f64.powf(idade / meia_vida)
}

/// Segundos de um mês médio (30,4375 dias), a unidade de idade do `peso`.
const SEGUNDOS_MES_MEDIO: f64 = 30.4375 * 86_400.0;

#[derive(Clone, Copy, PartialEq)]
enum Janela {
    Meses(u32),
    Peso,
    Fixa,
}

impl Janela {
    fn nome(&self) -> String {
        match self {
            Janela::Meses(n) => n.to_string(),
            Janela::Peso => "peso".to_string(),
            Janela::Fixa => "fixa".to_string(),
        }
    }
}

struct Cenario {
    nome: String,
    ksl: f64,
    ktp: f64,
    limiar: f64,
    teto: f64,
}

fn ler_janelas(txt: &str) -> R<Vec<Janela>> {
    let mut out: Vec<Janela> = Vec::new();
    for x in txt.split(',') {
        let x = x.trim();
        let j = match x {
            "peso" => Janela::Peso,
            "fixa" => Janela::Fixa,
            _ => match x.parse::<u32>() {
                Ok(n) if n >= 1 => Janela::Meses(n),
                _ => return Err(uso(format!("--janelas: '{}' nao e um inteiro >= 1, 'peso' ou 'fixa'", x))),
            },
        };
        if out.contains(&j) {
            return Err(uso(format!("--janelas tem valores repetidos: '{}'", x)));
        }
        out.push(j);
    }
    Ok(out)
}

/// CSV `nome;ksl;ktp;limiar;teto` com cabeçalho.
fn ler_cenarios(caminho: &str) -> R<Vec<Cenario>> {
    let txt = std::fs::read_to_string(caminho).map_err(|e| falha(format!("nao foi possivel ler {}: {}", caminho, e)))?;
    let mut linhas = txt.trim_start_matches('\u{feff}').lines().enumerate().map(|(i, l)| (i + 1, l.trim())).filter(|(_, l)| !l.is_empty());
    match linhas.next() {
        Some((_, c)) if c == "nome;ksl;ktp;limiar;teto" => {}
        _ => return Err(falha(format!("{}: o cabecalho precisa ser 'nome;ksl;ktp;limiar;teto'", caminho))),
    }
    let mut out: Vec<Cenario> = Vec::new();
    for (n, l) in linhas {
        let ruim = |m: &str| falha(format!("{} linha {}: {}", caminho, n, m));
        let c: Vec<&str> = l.split(';').map(str::trim).collect();
        if c.len() != 5 {
            return Err(ruim("esperadas 5 colunas (nome;ksl;ktp;limiar;teto)"));
        }
        let num = |i: usize| c[i].parse::<f64>().ok().filter(|x| x.is_finite()).ok_or_else(|| ruim(&format!("numero invalido: '{}'", c[i])));
        let (ksl, ktp, limiar, teto) = (num(1)?, num(2)?, num(3)?, num(4)?);
        if c[0].is_empty() || out.iter().any(|o| o.nome == c[0]) {
            return Err(ruim("nome vazio ou repetido"));
        }
        if ksl <= 0.0 || ktp <= 0.0 {
            return Err(ruim("ksl e ktp precisam ser > 0"));
        }
        if teto < 0.0 || teto.fract() != 0.0 {
            return Err(ruim("teto precisa ser inteiro >= 0"));
        }
        out.push(Cenario { nome: c[0].to_string(), ksl, ktp, limiar, teto });
    }
    if out.is_empty() {
        return Err(falha(format!("{}: nenhum cenario", caminho)));
    }
    Ok(out)
}

/// Pares (ksl, ktp) distintos, na ordem dos cenários: cenários iguais nesses dois compartilham a tabela.
fn pares_ksl_ktp(cen: &[Cenario]) -> Vec<(f64, f64)> {
    let mut v: Vec<(f64, f64)> = Vec::new();
    for c in cen {
        if !v.contains(&(c.ksl, c.ktp)) {
            v.push((c.ksl, c.ktp));
        }
    }
    v
}

/// Meses de calendário (do servidor) que têm ao menos uma barra.
fn meses_cobertos(d: &Dados) -> u32 {
    let mut n = 0;
    let mut ant = None;
    for b in &d.barras {
        let m = mes_de(b.tempo);
        if ant != Some(m) {
            n += 1;
            ant = Some(m);
        }
    }
    n
}

/// Resultado acumulado dos meses de uma janela × cenário × custo.
#[derive(Default)]
struct Acumulado {
    trades_r: Vec<(i64, f64)>,
    dias: Vec<i64>,
    meses: u32,
    positivos: u32,
}

fn linha_mensal(janela: &str, cenario: &str, mes: &str, custo: &str, m: &Metricas, extra: (String, String, String)) -> String {
    format!(
        "{};{};{};{};{};{};{};{};{};{};{};{};{};{}",
        janela,
        cenario,
        mes,
        custo,
        m.trades,
        m.dias,
        num4(m.trades_por_dia),
        num4(m.soma_r),
        num4(m.pf),
        num4(m.acerto),
        m.max_perdas_seguidas,
        extra.0,
        extra.1,
        extra.2
    )
}

fn mensal(args: &[String]) -> R<()> {
    let a = Args::ler(
        args,
        &[
            "--csv", "--chave", "--inicio", "--fim", "--janelas", "--epocas", "--cenarios", "--meia-vida", "--fixa-ate",
            "--epocas-fixa", "--saida", "--trabalho", "--sementes", "--min-visitas",
        ],
        &["--sem-spread", "--continuar"],
    )?;
    let pastas: Vec<PathBuf> = a.obr("--csv")?.split(',').map(|p| PathBuf::from(p.trim())).collect();
    let chave = a.chave()?;
    let inteiro = |k: &str, padrao: Option<u32>| -> R<u32> {
        match a.opc(k) {
            None => padrao.ok_or_else(|| uso(format!("falta {}", k))),
            Some(v) => match v.parse::<u32>() {
                Ok(n) if n >= 1 => Ok(n),
                _ => Err(uso(format!("valor invalido para {}: {}", k, v))),
            },
        }
    };
    let epocas = inteiro("--epocas", None)?;
    let sementes = ler_sementes(&a)?;
    let min_visitas = ler_min_visitas(&a)?;
    let epocas_fixa = inteiro("--epocas-fixa", Some(50))?;
    let inicio = ler_mes(a.obr("--inicio")?, "--inicio")?;
    let fim = ler_mes(a.obr("--fim")?, "--fim")?;
    if inicio > fim {
        return Err(uso("--inicio precisa ser anterior ou igual a --fim"));
    }
    let fixa_ate = ler_mes(a.opc("--fixa-ate").unwrap_or("2025-01"), "--fixa-ate")?;
    let meia_vida = a.numero("--meia-vida")?.unwrap_or(6.0);
    if meia_vida <= 0.0 {
        return Err(uso("--meia-vida precisa ser > 0"));
    }
    let janelas = ler_janelas(a.obr("--janelas")?)?;
    let cenarios = ler_cenarios(a.obr("--cenarios")?)?;
    let pares = pares_ksl_ktp(&cenarios);
    let saida = PathBuf::from(a.obr("--saida")?);
    let sem_treino = a.flag("--sem-spread");
    let continuar = a.flag("--continuar");

    let refs: Vec<&Path> = pastas.iter().map(PathBuf::as_path).collect();
    let dados = carregar_varias(&refs, chave).map_err(falha)?;
    let base = dados.config;
    if base.limiar_entrada != 0.0 || base.max_trades_dia != 0.0 {
        eprintln!(
            "aviso: limiar {} e teto {} do #config do CSV ignorados (treino com limiar 0 e sem teto; a avaliacao usa os do cenario)",
            base.limiar_entrada, base.max_trades_dia
        );
    }
    let (trabalho, apagar) = match a.opc("--trabalho") {
        Some(t) => (PathBuf::from(t), false),
        None => {
            let ns = SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_nanos()).unwrap_or(0);
            (std::env::temp_dir().join(format!("qlearn_mensal_{}_{}", std::process::id(), ns)), true)
        }
    };
    let min_visitas = min_visitas.unwrap_or(base.min_visitas);
    let cfg = ConfigMensal { chave, epocas, epocas_fixa, inicio, fim, fixa_ate, meia_vida, sem_treino, continuar, sementes, min_visitas };
    let r = mensal_tudo(&cfg, &janelas, &cenarios, &pares, &trabalho, dados, base, &saida);
    if apagar {
        let _ = std::fs::remove_dir_all(&trabalho);
    }
    r
}

struct ConfigMensal<'a> {
    chave: &'a str,
    epocas: u32,
    epocas_fixa: u32,
    inicio: (i64, i64),
    fim: (i64, i64),
    fixa_ate: (i64, i64),
    meia_vida: f64,
    sem_treino: bool,
    continuar: bool,
    sementes: u32,
    min_visitas: f64,
}

fn treinar_ou_reaproveitar(
    cfg: &ConfigMensal,
    pasta: &Path,
    c: Config,
    d: &mut Dados,
    epocas: u32,
    peso: Option<&dyn Fn(i64) -> f64>,
) -> R<()> {
    reaproveitar_ou_treinar(cfg.continuar, cfg.chave, cfg.sementes, pasta, c, d, epocas, peso)
}

/// Com `continuar` e a marca `completo`, reaproveita a tabela de `pasta`; senao treina do zero
/// (apagando antes a tabela, a marca e as tabelas das sementes de uma tentativa interrompida).
#[allow(clippy::too_many_arguments)]
fn reaproveitar_ou_treinar(
    continuar: bool,
    chave: &str,
    sementes: u32,
    pasta: &Path,
    c: Config,
    d: &mut Dados,
    epocas: u32,
    peso: Option<&dyn Fn(i64) -> f64>,
) -> R<()> {
    let bt = caminho_fonte(pasta, chave, Fonte::Backtest);
    let marca = pasta.join(MARCA_COMPLETA);
    if continuar && bt.exists() {
        if marca.exists() {
            eprintln!("{}: tabela reaproveitada", pasta.display());
            return Ok(());
        }
        // o treino grava a cada época: sem a marca, a tabela parou no meio e não pode ser somada
        eprintln!("{}: tabela incompleta (sem a marca '{}'): treinada de novo do zero", pasta.display(), MARCA_COMPLETA);
        std::fs::remove_file(&bt).map_err(|e| falha(format!("nao foi possivel apagar {}: {}", bt.display(), e)))?;
    }
    if marca.exists() {
        std::fs::remove_file(&marca).map_err(|e| falha(format!("nao foi possivel apagar {}: {}", marca.display(), e)))?;
    }
    for i in 0..sementes.max(1) {
        let sub = caminho_fonte(&pasta.join(format!("s{}", i)), chave, Fonte::Backtest);
        if sementes > 1 && sub.exists() {
            std::fs::remove_file(&sub).map_err(|e| falha(format!("nao foi possivel apagar {}: {}", sub.display(), e)))?;
        }
    }
    treinar_tabela(pasta, chave, c, d, epocas, peso, sementes)?;
    std::fs::write(&marca, format!("{} epocas\n", epocas)).map_err(|e| falha(format!("erro gravando {}: {}", marca.display(), e)))
}

/// Arquivo gravado na pasta da tabela do `mensal` só depois da última época: `--continuar` só reaproveita
/// tabelas com ele.
const MARCA_COMPLETA: &str = "completo";

#[allow(clippy::too_many_arguments)]
fn mensal_tudo(
    cfg: &ConfigMensal,
    janelas: &[Janela],
    cenarios: &[Cenario],
    pares: &[(f64, f64)],
    trabalho: &Path,
    com: Dados,
    base: Config,
    saida: &Path,
) -> R<()> {
    let chave = cfg.chave;
    // meses a avaliar, do --inicio ao --fim (inclusive)
    let mut meses: Vec<(i64, i64)> = Vec::new();
    let mut m = cfg.inicio;
    while m <= cfg.fim {
        meses.push(m);
        m = somar_meses(m.0, m.1, 1);
    }
    let pasta_par = |j: &Janela, ksl: f64, ktp: f64| trabalho.join(j.nome()).join(format!("{}_{}", ksl, ktp));
    let pasta_mes = |j: &Janela, ksl: f64, ktp: f64, mes: (i64, i64)| pasta_par(j, ksl, ktp).join(nome_mes(mes));

    if !cfg.continuar {
        for j in janelas {
            for &(ksl, ktp) in pares {
                let candidatas: Vec<PathBuf> = if *j == Janela::Fixa {
                    vec![pasta_par(j, ksl, ktp)]
                } else {
                    meses.iter().map(|&mes| pasta_mes(j, ksl, ktp, mes)).collect()
                };
                for p in candidatas {
                    let bt = caminho_fonte(&p, chave, Fonte::Backtest);
                    if bt.exists() {
                        return Err(falha(format!(
                            "{} ja existe: o treino seria somado ao antigo (misturando epocas, CSV ou --sem-spread); use outra --trabalho ou --continuar",
                            bt.display()
                        )));
                    }
                }
            }
        }
    }

    // custo zero: cópia única; o treino usa ela com --sem-spread, a avaliação `custo=sem` sempre
    let mut sem = com.clone();
    sem.zerar_spread();
    let treino_base: &Dados = if cfg.sem_treino { &sem } else { &com };
    if com.barras.is_empty() {
        return Err(falha("os CSVs nao tem barras"));
    }

    let erro_s = |e: std::io::Error| falha(format!("erro gravando {}: {}", saida.display(), e));
    let mut w = BufWriter::new(File::create(saida).map_err(erro_s)?);
    writeln!(w, "{}", CABECALHO_MENSAL).map_err(erro_s)?;

    let config_treino = |ksl: f64, ktp: f64| {
        let mut c = base;
        c.k_sl = ksl;
        c.k_tp = ktp;
        c.pausa_ativa = 0.0;
        c.pausa_aprender = 0.0;
        c.limiar_entrada = 0.0;
        c.max_trades_dia = 0.0;
        c.min_visitas = 0.0; // so a avaliacao usa o minimo de visitas
        c
    };

    // `fixa`: uma tabela por (ksl, ktp), treinada uma vez em [início do histórico, --fixa-ate)
    let mut meses_fixa = 0u32;
    if janelas.contains(&Janela::Fixa) {
        let corte = inicio_do_mes(cfg.fixa_ate.0, cfg.fixa_ate.1);
        let mut d = treino_base.recortar(i64::MIN, corte);
        if d.barras.len() < 2 {
            return Err(falha(format!("a janela fixa nao tem barras antes de {}", nome_mes(cfg.fixa_ate))));
        }
        meses_fixa = meses_cobertos(&d);
        if inicio_do_mes(cfg.inicio.0, cfg.inicio.1) < corte {
            eprintln!(
                "aviso: a tabela fixa treina ate {} e a avaliacao comeca em {}: os primeiros meses avaliados fazem parte do treino",
                nome_mes(cfg.fixa_ate),
                nome_mes(cfg.inicio)
            );
        }
        for &(ksl, ktp) in pares {
            let t = Instant::now();
            treinar_ou_reaproveitar(cfg, &pasta_par(&Janela::Fixa, ksl, ktp), config_treino(ksl, ktp), &mut d, cfg.epocas_fixa, None)?;
            eprintln!("fixa ksl {} ktp {}: treinada em {:.1}s ({} epocas)", ksl, ktp, t.elapsed().as_secs_f64(), cfg.epocas_fixa);
        }
    }

    // [janela][cenário][custo: 0 sem, 1 com]
    let mut acum: Vec<Acumulado> = (0..janelas.len() * cenarios.len() * 2).map(|_| Acumulado::default()).collect();
    let idx = |j: usize, c: usize, k: usize| (j * cenarios.len() + c) * 2 + k;

    for &mes in &meses {
        let (t_ini, t_fim) = {
            let p = somar_meses(mes.0, mes.1, 1);
            (inicio_do_mes(mes.0, mes.1), inicio_do_mes(p.0, p.1))
        };
        let mut aval_com = com.recortar(t_ini, t_fim);
        if aval_com.barras.len() < 2 {
            eprintln!("aviso: {} sem barras: mes pulado", nome_mes(mes));
            continue;
        }
        let mut aval_sem = sem.recortar(t_ini, t_fim);
        let mut dias_mes: Vec<i64> = aval_com.barras.iter().map(|b| b.tempo.div_euclid(86_400)).collect();
        dias_mes.dedup();

        for (ji, j) in janelas.iter().enumerate() {
            let t = Instant::now();
            let meses_janela = match j {
                Janela::Fixa => meses_fixa,
                _ => {
                    let ini = match j {
                        Janela::Meses(n) => {
                            let p = somar_meses(mes.0, mes.1, -(*n as i64));
                            inicio_do_mes(p.0, p.1)
                        }
                        _ => i64::MIN,
                    };
                    let mut tr = treino_base.recortar(ini, t_ini);
                    if tr.barras.len() < 2 {
                        eprintln!("aviso: {} janela {} sem barras de treino antes do mes: pulada", nome_mes(mes), j.nome());
                        continue;
                    }
                    let peso = |tempo: i64| peso_idade(tempo, t_ini, cfg.meia_vida);
                    for &(ksl, ktp) in pares {
                        let p = if *j == Janela::Peso { Some(&peso as &dyn Fn(i64) -> f64) } else { None };
                        treinar_ou_reaproveitar(cfg, &pasta_mes(j, ksl, ktp, mes), config_treino(ksl, ktp), &mut tr, cfg.epocas, p)?;
                    }
                    meses_cobertos(&tr)
                }
            };
            for (ci, c) in cenarios.iter().enumerate() {
                let pasta = if *j == Janela::Fixa { pasta_par(j, c.ksl, c.ktp) } else { pasta_mes(j, c.ksl, c.ktp, mes) };
                let mut cc = config_treino(c.ksl, c.ktp);
                cc.limiar_entrada = c.limiar;
                cc.max_trades_dia = c.teto;
                cc.min_visitas = cfg.min_visitas;
                for (k, (nome_custo, d)) in [("sem", &mut aval_sem), ("com", &mut aval_com)].into_iter().enumerate() {
                    d.config = cc;
                    let r = avaliar_cenario(&pasta, chave, d)?;
                    let met = metricas(&r, d);
                    writeln!(
                        w,
                        "{}",
                        linha_mensal(&j.nome(), &c.nome, &nome_mes(mes), nome_custo, &met, (meses_janela.to_string(), String::new(), String::new()))
                    )
                    .map_err(erro_s)?;
                    let ac = &mut acum[idx(ji, ci, k)];
                    ac.trades_r.extend_from_slice(&r.trades_r);
                    ac.dias.extend_from_slice(&dias_mes);
                    ac.meses += 1;
                    if met.soma_r > 0.0 {
                        ac.positivos += 1;
                    }
                }
            }
            w.flush().map_err(erro_s)?;
            eprintln!("{} janela {}: {:.1}s", nome_mes(mes), j.nome(), t.elapsed().as_secs_f64());
        }
    }

    // TOTAL: todos os trades dos meses avaliados juntos; `dias` = soma dos dias avaliados
    let molde = com.barras[0];
    for (ji, j) in janelas.iter().enumerate() {
        for (ci, c) in cenarios.iter().enumerate() {
            for (k, nome_custo) in ["sem", "com"].into_iter().enumerate() {
                let ac = &acum[idx(ji, ci, k)];
                if ac.meses == 0 {
                    continue;
                }
                let barras = ac.dias.iter().map(|&dia| qlearn_cerebro::sim::Barra { tempo: dia * 86_400, ..molde }).collect();
                let d = Dados { config: base, ponto: com.ponto, stops_pts: com.stops_pts, barras, m1: Vec::new() };
                let r = ResumoEpoca { trades_r: ac.trades_r.clone(), ..ResumoEpoca::default() };
                let met = metricas(&r, &d);
                let pct = ac.positivos as f64 / ac.meses as f64 * 100.0;
                writeln!(
                    w,
                    "{}",
                    linha_mensal(&j.nome(), &c.nome, "TOTAL", nome_custo, &met, (String::new(), num4(pct), ac.meses.to_string()))
                )
                .map_err(erro_s)?;
            }
        }
    }
    if acum.iter().all(|a| a.meses == 0) {
        eprintln!("aviso: nenhum mes foi avaliado (sem barras no periodo ou nas janelas): so o cabecalho foi gravado");
    }
    eprintln!("teste mes a mes concluido: {}", saida.display());
    w.flush().map_err(erro_s)
}

// ---------------------------------------------------------------- ruido

const CABECALHO_RUIDO: &str =
    "cenario;min_visitas;tabela;custo;trades;trades_dia;soma_r;pf;acerto;pf_media;pf_desvio;pf_min;pf_max;td_media;td_desvio;pf_inf";

/// Media, desvio-padrao amostral (0 com menos de 2 valores), minimo e maximo; `None` sem valores.
fn estatisticas(v: &[f64]) -> Option<(f64, f64, f64, f64)> {
    if v.is_empty() {
        return None;
    }
    let n = v.len() as f64;
    let media = v.iter().sum::<f64>() / n;
    let desvio = if v.len() < 2 { 0.0 } else { (v.iter().map(|x| (x - media).powi(2)).sum::<f64>() / (n - 1.0)).sqrt() };
    let min = v.iter().cloned().fold(f64::INFINITY, f64::min);
    let max = v.iter().cloned().fold(f64::NEG_INFINITY, f64::max);
    Some((media, desvio, min, max))
}

fn pastas_csv(a: &Args, k: &str) -> R<Vec<PathBuf>> {
    Ok(a.obr(k)?.split(',').map(|p| PathBuf::from(p.trim())).collect())
}

fn ruido(args: &[String]) -> R<()> {
    let a = Args::ler(
        args,
        &["--csv", "--csv-aval", "--chave", "--epocas", "--sementes", "--cenarios", "--min-visitas", "--saida", "--trabalho"],
        &["--sem-spread", "--continuar"],
    )?;
    let chave = a.chave()?;
    let ep = a.obr("--epocas")?;
    let epocas = match ep.parse::<u32>() {
        Ok(n) if n >= 1 => n,
        _ => return Err(uso(format!("valor invalido para --epocas: {}", ep))),
    };
    let sementes = ler_sementes(&a)?;
    let mut minimos: Vec<f64> = Vec::new();
    match a.opc("--min-visitas") {
        None => minimos.push(0.0),
        Some(v) => {
            for x in v.split(',') {
                match x.trim().parse::<f64>() {
                    Ok(n) if n.is_finite() && n >= 0.0 => minimos.push(n),
                    _ => return Err(uso(format!("valor invalido em --min-visitas: '{}'", x))),
                }
            }
        }
    }
    let cenarios = ler_cenarios(a.obr("--cenarios")?)?;
    let pares = pares_ksl_ktp(&cenarios);
    let saida = PathBuf::from(a.obr("--saida")?);
    let continuar = a.flag("--continuar");
    let (pt, pa) = (pastas_csv(&a, "--csv")?, pastas_csv(&a, "--csv-aval")?);
    let rt: Vec<&Path> = pt.iter().map(PathBuf::as_path).collect();
    let ra: Vec<&Path> = pa.iter().map(PathBuf::as_path).collect();
    let mut treino = carregar_varias(&rt, chave).map_err(falha)?;
    if a.flag("--sem-spread") {
        treino.zerar_spread();
    }
    let com = carregar_varias(&ra, chave).map_err(falha)?;
    let mut sem = com.clone();
    sem.zerar_spread();
    if treino.barras.len() < 2 || com.barras.len() < 2 {
        return Err(falha("os CSVs nao tem barras"));
    }
    let base = treino.config;
    let (trabalho, apagar) = match a.opc("--trabalho") {
        Some(t) => (PathBuf::from(t), false),
        None => {
            let ns = SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_nanos()).unwrap_or(0);
            (std::env::temp_dir().join(format!("qlearn_ruido_{}_{}", std::process::id(), ns)), true)
        }
    };
    let r = ruido_tudo(
        &trabalho, chave, epocas, sementes, &minimos, &cenarios, &pares, continuar, treino, sem, com, base, &saida,
    );
    if apagar {
        let _ = std::fs::remove_dir_all(&trabalho);
    }
    r
}

#[allow(clippy::too_many_arguments)]
fn ruido_tudo(
    trabalho: &Path,
    chave: &str,
    epocas: u32,
    sementes: u32,
    minimos: &[f64],
    cenarios: &[Cenario],
    pares: &[(f64, f64)],
    continuar: bool,
    mut treino: Dados,
    mut aval_sem: Dados,
    mut aval_com: Dados,
    base: Config,
    saida: &Path,
) -> R<()> {
    let pasta_par = |ksl: f64, ktp: f64| trabalho.join(format!("{}_{}", ksl, ktp));
    if !continuar {
        for &(ksl, ktp) in pares {
            let bt = caminho_fonte(&pasta_par(ksl, ktp), chave, Fonte::Backtest);
            if bt.exists() {
                return Err(falha(format!(
                    "{} ja existe: o treino seria somado ao antigo; use outra --trabalho ou --continuar",
                    bt.display()
                )));
            }
        }
    }
    let config_treino = |ksl: f64, ktp: f64| {
        let mut c = base;
        c.k_sl = ksl;
        c.k_tp = ktp;
        c.pausa_ativa = 0.0;
        c.pausa_aprender = 0.0;
        c.limiar_entrada = 0.0;
        c.max_trades_dia = 0.0;
        c.min_visitas = 0.0; // o treino nao muda com o minimo de visitas: treina uma vez so
        c
    };
    let erro_s = |e: std::io::Error| falha(format!("erro gravando {}: {}", saida.display(), e));
    let mut w = BufWriter::new(File::create(saida).map_err(erro_s)?);
    writeln!(w, "{}", CABECALHO_RUIDO).map_err(erro_s)?;
    let vazias = ";;;;;"; // trades, trades_dia, soma_r, pf, acerto
    for &(ksl, ktp) in pares {
        let t = Instant::now();
        let pasta = pasta_par(ksl, ktp);
        reaproveitar_ou_treinar(continuar, chave, sementes, &pasta, config_treino(ksl, ktp), &mut treino, epocas, None)?;
        eprintln!("ksl {} ktp {}: {} sementes treinadas em {:.1}s ({} epocas)", ksl, ktp, sementes, t.elapsed().as_secs_f64(), epocas);
        // K = 1: a tabela unica esta na propria pasta
        let tabelas: Vec<(String, PathBuf)> = if sementes > 1 {
            (0..sementes).map(|i| (format!("s{}", i), pasta.join(format!("s{}", i)))).collect()
        } else {
            vec![("s0".to_string(), pasta.clone())]
        };
        for c in cenarios.iter().filter(|c| c.ksl == ksl && c.ktp == ktp) {
            for &minv in minimos {
                let mut cc = config_treino(ksl, ktp);
                cc.limiar_entrada = c.limiar;
                cc.max_trades_dia = c.teto;
                cc.min_visitas = minv;
                for (nome_custo, d) in [("sem", &mut aval_sem), ("com", &mut aval_com)] {
                    d.config = cc;
                    let mut pfs: Vec<f64> = Vec::new();
                    let mut tds: Vec<f64> = Vec::new();
                    let mut pf_inf = 0u32;
                    let linha = |rotulo: &str, met: &Metricas| {
                        format!(
                            "{};{};{};{};{};{};{};{};{};;;;;;;",
                            c.nome,
                            minv,
                            rotulo,
                            nome_custo,
                            met.trades,
                            num4(met.trades_por_dia),
                            num4(met.soma_r),
                            num4(met.pf),
                            num4(met.acerto)
                        )
                    };
                    for (rotulo, p) in &tabelas {
                        let r = avaliar_cenario(p, chave, d)?;
                        let met = metricas(&r, d);
                        if met.pf.is_finite() {
                            pfs.push(met.pf);
                        } else {
                            pf_inf += 1;
                        }
                        tds.push(met.trades_por_dia);
                        writeln!(w, "{}", linha(rotulo, &met)).map_err(erro_s)?;
                    }
                    let r = avaliar_cenario(&pasta, chave, d)?;
                    writeln!(w, "{}", linha("media", &metricas(&r, d))).map_err(erro_s)?;
                    let st = |v: &[f64]| match estatisticas(v) {
                        Some((m, dv, mn, mx)) => (num4(m), num4(dv), num4(mn), num4(mx)),
                        None => Default::default(),
                    };
                    let (pm, pd, pmin, pmax) = st(&pfs);
                    let (tm, td, _, _) = st(&tds);
                    writeln!(w, "{};{};resumo;{}{};{};{};{};{};{};{};{}", c.nome, minv, nome_custo, vazias, pm, pd, pmin, pmax, tm, td, pf_inf)
                        .map_err(erro_s)?;
                }
            }
        }
        w.flush().map_err(erro_s)?;
    }
    eprintln!("medicao de ruido concluida: {}", saida.display());
    w.flush().map_err(erro_s)
}

#[cfg(test)]
mod testes {
    use super::*;

    #[test]
    fn datas_conhecidas() {
        assert_eq!(inicio_do_mes(1970, 1), 0);
        assert_eq!(inicio_do_mes(2025, 1), 1_735_689_600);
        assert_eq!(inicio_do_mes(2024, 10), 1_727_740_800);
        assert_eq!(inicio_do_mes(2000, 3) - inicio_do_mes(2000, 2), 29 * 86_400); // 2000 é bissexto
        assert_eq!(inicio_do_mes(2100, 3) - inicio_do_mes(2100, 2), 28 * 86_400); // 2100 não é
        assert_eq!(inicio_do_mes(2024, 3) - inicio_do_mes(2024, 2), 29 * 86_400);
        assert_eq!(inicio_do_mes(2025, 3) - inicio_do_mes(2025, 2), 28 * 86_400);
    }

    #[test]
    fn mes_de_ida_e_volta() {
        for a in [1970, 1999, 2000, 2024, 2025, 2026, 2100] {
            for m in 1..=12 {
                let t = inicio_do_mes(a, m);
                assert_eq!(mes_de(t), (a, m));
                assert_eq!(mes_de(t + 86_399), (a, m));
                let (pa, pm) = somar_meses(a, m, -1);
                assert_eq!(mes_de(t - 1), (pa, pm), "{}-{}", a, m);
            }
        }
        assert_eq!(mes_de(1_735_689_600 + 15 * 86_400 + 3_600), (2025, 1));
        assert_eq!(mes_de(-1), (1969, 12));
    }

    #[test]
    fn somar_meses_vira_o_ano() {
        assert_eq!(somar_meses(2025, 1, -1), (2024, 12));
        assert_eq!(somar_meses(2025, 1, -12), (2024, 1));
        assert_eq!(somar_meses(2025, 12, 1), (2026, 1));
        assert_eq!(somar_meses(2025, 6, 0), (2025, 6));
        assert_eq!(somar_meses(2025, 3, -15), (2023, 12));
    }

    #[test]
    fn ler_mes_valida() {
        assert_eq!(ler_mes("2025-01", "--inicio").ok(), Some((2025, 1)));
        assert_eq!(ler_mes("2026-12", "--fim").ok(), Some((2026, 12)));
        for ruim in ["2025", "2025-13", "2025-00", "25-01", "2025-1", "abcd-ef", "2025/01", ""] {
            assert!(ler_mes(ruim, "--inicio").is_err(), "{}", ruim);
        }
    }

    #[test]
    fn peso_idade_meia_vida() {
        let t_ini = 1_735_689_600;
        let mes = (30.4375 * 86_400.0) as i64;
        assert_eq!(peso_idade(t_ini, t_ini, 6.0), 1.0);
        assert!((peso_idade(t_ini - 6 * mes, t_ini, 6.0) - 0.5).abs() < 1e-6);
        assert!((peso_idade(t_ini - 12 * mes, t_ini, 6.0) - 0.25).abs() < 1e-6);
        assert!((peso_idade(t_ini - 3 * mes, t_ini, 3.0) - 0.5).abs() < 1e-6);
    }

    #[test]
    fn janelas_validas() {
        assert!(ler_janelas("3,6,12,peso,fixa").is_ok());
        for ruim in ["0", "-3", "x", "3,3", "peso,peso", "3,"] {
            assert!(ler_janelas(ruim).is_err(), "{}", ruim);
        }
    }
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
        Some("mensal") => mensal(resto),
        Some("ruido") => ruido(resto),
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
