//! Testes do `qlearn.exe` com CSV sintético gerado na hora.

use qlearn_cerebro::arquivo::{caminho_fonte, ler};
use qlearn_cerebro::config::Config;
use qlearn_cerebro::fonte::{EstadoFonte, Fonte};
use qlearn_cerebro::pacote::caminho_pacote;
use qlearn_cerebro::politica::Rng;
use std::fmt::Write as _;
use std::path::{Path, PathBuf};
use std::process::{Command, Output};

const K: &str = "BTCUSD_M15_CLI";
/// Tempo da primeira barra (múltiplo de 900).
const T0: i64 = 1_700_000_100;

fn pasta(nome: &str) -> PathBuf {
    let p = std::env::temp_dir().join(format!("qlearn_t9_{}_{}", nome, std::process::id()));
    let _ = std::fs::remove_dir_all(&p);
    std::fs::create_dir_all(&p).unwrap();
    p
}

fn s(p: &Path) -> &str {
    p.to_str().unwrap()
}

fn qlearn(args: &[&str]) -> Output {
    Command::new(env!("CARGO_BIN_EXE_qlearn")).args(args).output().unwrap()
}

fn saida(o: &Output) -> String {
    String::from_utf8_lossy(&o.stdout).into_owned()
}

fn erro(o: &Output) -> String {
    String::from_utf8_lossy(&o.stderr).into_owned()
}

fn ok(o: &Output) {
    assert_eq!(o.status.code(), Some(0), "stdout: {}\nstderr: {}", saida(o), erro(o));
}

/// Gera `<chave>_barras.csv` e `<chave>_m1.csv`: passeio aleatório em torno de 100, 15 M1 por
/// barra (algumas barras sem M1), indicadores válidos variados (cobrem vários regimes).
fn gerar_csv(dir: &Path, c: &Config, n: usize) {
    gerar_csv_passo(dir, c, n, T0, 900);
}

/// Como `gerar_csv`, com o tempo da primeira barra e o intervalo entre barras à escolha.
fn gerar_csv_passo(dir: &Path, c: &Config, n: usize, t0: i64, passo: i64) {
    std::fs::create_dir_all(dir).unwrap();
    let mut r = Rng(42);
    let v: Vec<String> = c.para_vec().iter().map(|x| format!("{}", x)).collect();
    let mut barras = format!("#config={}\n#ponto=0.01\n", v.join(";"));
    let mut m1 = String::new();
    let mut p = 100.0_f64;
    for i in 0..n {
        let t = t0 + i as i64 * passo;
        let (o, mut h, mut l) = (p, p, p);
        let spread = 5.0 + (r.proximo_u64() % 10) as f64;
        let sem_m1 = i % 37 == 5;
        for j in 0..15 {
            let mo = p;
            let mc = p + (r.uniforme() - 0.5) * 0.6;
            let mh = mo.max(mc) + r.uniforme() * 0.2;
            let ml = mo.min(mc) - r.uniforme() * 0.2;
            if !sem_m1 {
                writeln!(m1, "{};{:.5};{:.5};{:.5};{:.5};{}", t + 60 * j, mo, mh, ml, mc, spread).unwrap();
            }
            h = h.max(mh);
            l = l.min(ml);
            p = mc;
        }
        let f = p;
        let mut u = || r.uniforme();
        writeln!(
            barras,
            "{};{:.5};{:.5};{:.5};{:.5};{};{:.5};{:.5};{:.3};{:.5};{:.5};{:.3};{:.5};{:.5}",
            t,
            o,
            h,
            l,
            f,
            spread,
            f + (u() - 0.5) * 2.0,
            f + (u() - 0.5) * 2.0,
            10.0 + u() * 30.0,
            0.5 + u(),
            0.5 + u(),
            u() * 100.0,
            f + u() * 2.0,
            f - u() * 2.0
        )
        .unwrap();
    }
    std::fs::write(dir.join(format!("{}_barras.csv", K)), barras).unwrap();
    std::fs::write(dir.join(format!("{}_m1.csv", K)), m1).unwrap();
}

fn treinar(dados: &Path, csv: &Path, epocas: u32) -> Output {
    qlearn(&["treinar", "--dados", s(dados), "--csv", s(csv), "--chave", K, "--epocas", &epocas.to_string()])
}

fn bin(dados: &Path) -> PathBuf {
    caminho_fonte(dados, K, Fonte::Backtest)
}

fn estado(dados: &Path) -> EstadoFonte {
    ler(&bin(dados)).unwrap()
}

/// Linhas `epoca i: ...` → só a parte depois do `:`.
fn resumos(o: &Output, n: usize) -> Vec<String> {
    let t = saida(o);
    let linhas: Vec<&str> = t.lines().collect();
    assert_eq!(linhas.len(), n, "{}", t);
    linhas
        .iter()
        .map(|l| {
            assert!(l.starts_with("epoca "), "{}", l);
            let resto = l.split_once(": ").unwrap().1;
            assert!(resto.starts_with("trades ") && resto.contains(", soma R ") && resto.ends_with('%'), "{}", l);
            resto.to_string()
        })
        .collect()
}

#[test]
fn continuar_em_outra_maquina_identico() {
    let raiz = pasta("continuar");
    let csv = raiz.join("csv");
    gerar_csv(&csv, &Config::default(), 300);
    let (a, b, c, pk) = (raiz.join("A"), raiz.join("B"), raiz.join("C"), raiz.join("pk"));

    // máquina 1: 2 épocas e empacota
    let oa = treinar(&a, &csv, 2);
    ok(&oa);
    let ra = resumos(&oa, 2);
    let o = qlearn(&["empacotar", "--dados", s(&a), "--chave", K, "--destino", s(&pk)]);
    ok(&o);
    let arq = caminho_pacote(&pk, K);
    assert!(saida(&o).contains(s(&arq)), "{}", saida(&o));

    // máquina 2: desempacota e treina mais 2
    let o = qlearn(&["desempacotar", "--pacote", s(&arq), "--dados", s(&b)]);
    ok(&o);
    assert!(!saida(&o).trim().is_empty());
    let ob = treinar(&b, &csv, 2);
    ok(&ob);
    let rb = resumos(&ob, 2);

    // direto: 4 épocas
    let oc = treinar(&c, &csv, 4);
    ok(&oc);
    let rc = resumos(&oc, 4);
    assert_eq!([ra, rb].concat(), rc);

    let (eb, ec) = (estado(&b), estado(&c));
    assert!(ec.episodios_offline > 0);
    assert_ne!(ec.rng, Rng(Config::default().semente as u64));
    assert_eq!(eb.tabela, ec.tabela);
    assert_eq!(eb.rng, ec.rng);
    assert_eq!(eb.episodios_offline, ec.episodios_offline);
    assert_eq!(eb.episodios_online, ec.episodios_online);
    assert_eq!(eb.recompensa_acum, ec.recompensa_acum);
    assert_eq!(eb.log, ec.log);
    // o pacote marcou a geração (diferença legítima)
    assert_eq!(eb.geracao, 1);
    assert_eq!(ec.geracao, 0);
    let _ = std::fs::remove_dir_all(&raiz);
}

#[test]
fn treinar_recusa_hash_diferente() {
    let raiz = pasta("hash");
    let (csv, dados) = (raiz.join("csv"), raiz.join("dados"));
    gerar_csv(&csv, &Config::default(), 300);
    ok(&treinar(&dados, &csv, 1));
    let p = bin(&dados);
    let antes = std::fs::read(&p).unwrap();
    let mtime = std::fs::metadata(&p).unwrap().modified().unwrap();
    let n1 = estado(&dados).episodios_offline;
    assert!(n1 > 0);

    // muda um campo do hash
    gerar_csv(&csv, &Config { adx_tendencia: 26.0, ..Config::default() }, 300);
    let o = treinar(&dados, &csv, 1);
    assert_eq!(o.status.code(), Some(2), "stderr: {}", erro(&o));
    assert!(!erro(&o).trim().is_empty());
    assert!(saida(&o).is_empty());
    assert_eq!(std::fs::read(&p).unwrap(), antes);
    assert_eq!(std::fs::metadata(&p).unwrap().modified().unwrap(), mtime);
    assert!(!dados.join(format!("{}_backtest.bin.bak", K)).exists());

    // campo fora do hash: continua treinando
    gerar_csv(&csv, &Config { alfa: 0.2, ..Config::default() }, 300);
    ok(&treinar(&dados, &csv, 1));
    assert!(estado(&dados).episodios_offline > n1);
    let _ = std::fs::remove_dir_all(&raiz);
}

#[test]
fn avaliar_nao_altera_arquivo() {
    let raiz = pasta("avaliar");
    let (csv, dados) = (raiz.join("csv"), raiz.join("dados"));
    gerar_csv(&csv, &Config::default(), 300);

    // sem backtest: erro 1
    let o = qlearn(&["avaliar", "--dados", s(&dados), "--csv", s(&csv), "--chave", K]);
    assert_eq!(o.status.code(), Some(1), "stderr: {}", erro(&o));

    ok(&treinar(&dados, &csv, 1));
    let p = bin(&dados);
    let antes = std::fs::read(&p).unwrap();
    let mtime = std::fs::metadata(&p).unwrap().modified().unwrap();
    let arquivos = std::fs::read_dir(&dados).unwrap().count();

    let log = raiz.join("decisoes.csv");
    let o = qlearn(&[
        "avaliar", "--dados", s(&dados), "--csv", s(&csv), "--chave", K, "--eps", "0.3", "--log-decisoes", s(&log),
    ]);
    ok(&o);
    let r = resumos(&o, 1);
    assert!(saida(&o).starts_with("epoca 1: "), "{:?}", r);
    let o2 = qlearn(&["avaliar", "--dados", s(&dados), "--csv", s(&csv), "--chave", K]);
    ok(&o2);
    resumos(&o2, 1);

    assert_eq!(std::fs::read(&p).unwrap(), antes);
    assert_eq!(std::fs::metadata(&p).unwrap().modified().unwrap(), mtime);
    assert_eq!(std::fs::read_dir(&dados).unwrap().count(), arquivos);

    // uma decisão por barra a partir da segunda
    let t = std::fs::read_to_string(&log).unwrap();
    let linhas: Vec<&str> = t.lines().collect();
    assert_eq!(linhas[0], "tempo;lado;estado;acao;exploracao");
    assert_eq!(linhas.len(), 1 + 299);
    let campos: Vec<&str> = linhas[1].split(';').collect();
    assert_eq!(campos.len(), 5);
    assert_eq!(campos[0], (T0 + 900).to_string());
    assert_eq!(campos[1], "0");
    assert!(t.lines().skip(1).any(|l| l.ends_with(";1")), "nenhuma exploracao com eps 0.3");

    // config com hash diferente: código 2
    gerar_csv(&csv, &Config { adx_tendencia: 26.0, ..Config::default() }, 300);
    let o = qlearn(&["avaliar", "--dados", s(&dados), "--csv", s(&csv), "--chave", K]);
    assert_eq!(o.status.code(), Some(2), "stderr: {}", erro(&o));
    assert_eq!(std::fs::read(&p).unwrap(), antes);
    let _ = std::fs::remove_dir_all(&raiz);
}

#[test]
fn inspecionar_gera_1200_linhas() {
    let raiz = pasta("inspecionar");
    let (csv, dados) = (raiz.join("csv"), raiz.join("dados"));
    gerar_csv(&csv, &Config::default(), 300);

    // sem backtest: erro 1
    let out = raiz.join("tabela.csv");
    let o = qlearn(&["inspecionar", "--dados", s(&dados), "--chave", K, "--saida", s(&out)]);
    assert_eq!(o.status.code(), Some(1), "stderr: {}", erro(&o));

    ok(&treinar(&dados, &csv, 1));
    ok(&qlearn(&["inspecionar", "--dados", s(&dados), "--chave", K, "--saida", s(&out)]));
    let t = std::fs::read_to_string(&out).unwrap();
    let linhas: Vec<&str> = t.lines().collect();
    assert_eq!(linhas.len(), 1201);
    assert_eq!(
        linhas[0],
        "lado;estado;regime;regime_nome;faixa_rsi;acao;q_backtest;n_backtest;q_demo;n_demo;q_combinada"
    );
    assert!(linhas[1].starts_with("0;0;0;alta calma;0;0;"), "{}", linhas[1]);
    let e = estado(&dados);
    for (i, l) in linhas[1..].iter().enumerate() {
        let (lado, est, acao) = (i / 400, (i / 4) % 100, i % 4);
        let c: Vec<&str> = l.split(';').collect();
        assert_eq!(c.len(), 11, "{}", l);
        assert_eq!(c[0], lado.to_string());
        assert_eq!(c[1], est.to_string());
        assert_eq!(c[2], (est / 10).to_string());
        assert_eq!(c[4], (est % 10).to_string());
        assert_eq!(c[5], acao.to_string());
        assert_eq!(c[6].parse::<f64>().unwrap(), e.tabela.q[lado][est][acao], "{}", l);
        assert_eq!(c[7].parse::<u32>().unwrap(), e.tabela.n[lado][est][acao], "{}", l);
        // sem demo: combinada = backtest
        assert_eq!(c[9], "0");
        assert_eq!(c[10], c[6]);
    }
    assert!(linhas.iter().skip(1).any(|l| l.split(';').nth(7) != Some("0")), "tabela sem visitas");

    // pelo pacote: mesmo conteúdo
    let pk = raiz.join("pk");
    ok(&qlearn(&["empacotar", "--dados", s(&dados), "--chave", K, "--destino", s(&pk)]));
    let out2 = raiz.join("tabela2.csv");
    ok(&qlearn(&[
        "inspecionar", "--chave", K, "--pacote", s(&caminho_pacote(&pk, K)), "--peso-demo", "3", "--saida", s(&out2),
    ]));
    assert_eq!(std::fs::read_to_string(&out2).unwrap(), t);
    let _ = std::fs::remove_dir_all(&raiz);
}

#[test]
fn uso_errado_sai_com_1() {
    let raiz = pasta("uso");
    assert_eq!(qlearn(&[]).status.code(), Some(1));
    assert_eq!(qlearn(&["voar"]).status.code(), Some(1));
    // falta --chave
    assert_eq!(qlearn(&["treinar", "--dados", s(&raiz), "--csv", s(&raiz), "--epocas", "1"]).status.code(), Some(1));
    // épocas inválidas
    let o = qlearn(&["treinar", "--dados", s(&raiz), "--csv", s(&raiz), "--chave", K, "--epocas", "x"]);
    assert_eq!(o.status.code(), Some(1));
    // opção desconhecida
    let o = qlearn(&["empacotar", "--dados", s(&raiz), "--chave", K, "--destino", s(&raiz), "--xyz", "1"]);
    assert_eq!(o.status.code(), Some(1));
    // CSV ausente
    let o = qlearn(&["treinar", "--dados", s(&raiz), "--csv", s(&raiz), "--chave", K, "--epocas", "1"]);
    assert_eq!(o.status.code(), Some(1));
    assert!(!erro(&o).trim().is_empty());
    // pacote ausente
    let o = qlearn(&["desempacotar", "--pacote", s(&raiz.join("nada.qpack")), "--dados", s(&raiz)]);
    assert_eq!(o.status.code(), Some(1));
    let _ = std::fs::remove_dir_all(&raiz);
}

#[test]
fn varrer_gera_linhas() {
    let raiz = pasta("varrer");
    let (csv, aval) = (raiz.join("aprender"), raiz.join("avaliar"));
    gerar_csv(&csv, &Config::default(), 300);
    gerar_csv(&aval, &Config::default(), 200);
    let saida_csv = raiz.join("varredura.csv");
    let trabalho = raiz.join("trabalho");
    let base = [
        "varrer", "--csv", s(&csv), "--csv-aval", s(&aval), "--chave", K, "--epocas", "1", "--ksl", "1,1.5", "--ktp",
        "2", "--limiares", "0,0.5", "--tetos", "1",
    ];
    let mut args = base.to_vec();
    args.extend(["--saida", s(&saida_csv), "--trabalho", s(&trabalho)]);
    let o = qlearn(&args);
    ok(&o);
    let t = std::fs::read_to_string(&saida_csv).unwrap();
    let linhas: Vec<&str> = t.lines().collect();
    assert_eq!(linhas.len(), 13, "{}", t);
    assert_eq!(linhas[0], "ksl;ktp;limiar;teto;periodo;custo;trades;dias;trades_dia;pct_dias;soma_r;pf;acerto;max_perdas");
    for l in &linhas[1..] {
        assert_eq!(l.split(';').count(), 14, "{}", l);
    }
    let conta = |p: &str, c: &str| linhas[1..].iter().filter(|l| l.split(';').nth(4) == Some(p) && l.split(';').nth(5) == Some(c)).count();
    assert_eq!((conta("aprendizado", "com"), conta("avaliacao", "sem"), conta("avaliacao", "com")), (4, 4, 4));
    // --trabalho informado: as pastas ficam
    assert!(trabalho.join("1_2").is_dir() && trabalho.join("1.5_2").is_dir());
    assert!(!erro(&o).trim().is_empty(), "progresso no stderr");

    // sem --csv-aval e com --sem-spread: 2×1×2×1 linhas, custo=sem
    let s2 = raiz.join("v2.csv");
    let o = qlearn(&[
        "varrer", "--csv", s(&csv), "--chave", K, "--epocas", "1", "--ksl", "1", "--ktp", "2", "--limiares", "0,0.5",
        "--tetos", "0,1", "--sem-spread", "--saida", s(&s2),
    ]);
    ok(&o);
    let t = std::fs::read_to_string(&s2).unwrap();
    assert_eq!(t.lines().count(), 5, "{}", t);
    assert!(t.lines().skip(1).all(|l| l.split(';').nth(4) == Some("aprendizado") && l.split(';').nth(5) == Some("sem")));

    // lista inválida: uso errado
    let mut args = base.to_vec();
    args.extend(["--saida", s(&saida_csv)]);
    let i = args.iter().position(|a| *a == "1,1.5").unwrap();
    args[i] = "1,x";
    assert_eq!(qlearn(&args).status.code(), Some(1));
    let _ = std::fs::remove_dir_all(&raiz);
}

#[test]
fn varrer_recusa_trabalho_existente() {
    let raiz = pasta("varrer_rec");
    let csv = raiz.join("aprender");
    gerar_csv(&csv, &Config::default(), 100);
    let (out, trab) = (raiz.join("o.csv"), raiz.join("trab"));
    let args = |extra: &[&'static str]| {
        let mut v = vec![
            "varrer", "--csv", s(&csv), "--chave", K, "--epocas", "1", "--ksl", "1", "--ktp", "2", "--limiares", "0",
            "--tetos", "1", "--saida", s(&out), "--trabalho", s(&trab),
        ];
        v.extend(extra);
        v
    };
    ok(&qlearn(&args(&[])));
    let o = qlearn(&args(&[]));
    assert_eq!(o.status.code(), Some(1), "{}", erro(&o));
    assert!(erro(&o).contains("--continuar"), "{}", erro(&o));
    ok(&qlearn(&args(&["--continuar"])));
    // valores repetidos ou <= 0
    for (flag, v) in [("--ksl", "1,1"), ("--ktp", "0"), ("--ksl", "-1")] {
        let mut a = args(&["--continuar"]);
        let i = a.iter().position(|x| *x == flag).unwrap();
        a[i + 1] = v;
        assert_eq!(qlearn(&a).status.code(), Some(1), "{} {}", flag, v);
    }
    let _ = std::fs::remove_dir_all(&raiz);
}

#[test]
fn varrer_treino_ignora_limiar_e_teto_do_csv() {
    // mesmo mercado; um CSV com o #config padrão e outro com limiar/teto de teste (como um CSV
    // exportado por uma EA com inputs de teste): o treino tem de sair igual
    let raiz = pasta("varrer_treino");
    let (padrao, teste) = (raiz.join("padrao"), raiz.join("teste"));
    gerar_csv(&padrao, &Config::default(), 300);
    gerar_csv(&teste, &Config { limiar_entrada: 0.5, max_trades_dia: 1.0, ..Config::default() }, 300);
    let rodar = |csv: &Path, nome: &str| {
        let out = raiz.join(format!("{}.csv", nome));
        let o = qlearn(&[
            "varrer", "--csv", s(csv), "--chave", K, "--epocas", "2", "--ksl", "1", "--ktp", "2", "--limiares", "-1,0",
            "--tetos", "0,2", "--saida", s(&out), "--trabalho", s(&raiz.join(format!("trab_{}", nome))),
        ]);
        ok(&o);
        (std::fs::read_to_string(&out).unwrap(), erro(&o))
    };
    let (a, ea) = rodar(&padrao, "padrao");
    let (b, eb) = rodar(&teste, "teste");
    assert_eq!(a, b);
    assert!(!ea.contains("ignorados no treino"), "{}", ea);
    assert!(eb.contains("ignorados no treino") && eb.contains("limiar 0.5") && eb.contains("teto 1"), "{}", eb);
    let _ = std::fs::remove_dir_all(&raiz);
}

#[test]
fn varrer_tetos_so_inteiros_nao_negativos() {
    let raiz = pasta("varrer_tetos");
    let csv = raiz.join("aprender");
    gerar_csv(&csv, &Config::default(), 100);
    let out = raiz.join("o.csv");
    for (v, codigo) in [("1.5", 1), ("-1", 1), ("0,2.5", 1), ("0,1,3", 0)] {
        let o = qlearn(&[
            "varrer", "--csv", s(&csv), "--chave", K, "--epocas", "1", "--ksl", "1", "--ktp", "2", "--limiares", "0",
            "--tetos", v, "--saida", s(&out),
        ]);
        assert_eq!(o.status.code(), Some(codigo), "--tetos {}: {}", v, erro(&o));
        if codigo == 1 {
            assert!(erro(&o).contains("--tetos"), "{}", erro(&o));
        }
    }
    let _ = std::fs::remove_dir_all(&raiz);
}

// ---------------------------------------------------------------- mensal

/// 2024-10-01 00:00 (UTC); 8 barras por dia, 182 dias = outubro/2024 a março/2025.
const T_OUT24: i64 = 1_727_740_800;
const PASSO_3H: i64 = 10_800;
const BARRAS_6_MESES: usize = 182 * 8;
/// Outubro a dezembro de 2024: as barras antes de 2025-01.
const BARRAS_ATE_DEZ: usize = 92 * 8;

fn cfg_mensal() -> Config {
    let mut c = Config::default();
    c.pausa_ativa = 0.0;
    c.pausa_aprender = 0.0;
    c
}

fn csv_6_meses(raiz: &Path) -> PathBuf {
    let csv = raiz.join("csv");
    gerar_csv_passo(&csv, &cfg_mensal(), BARRAS_6_MESES, T_OUT24, PASSO_3H);
    csv
}

fn cenarios(raiz: &Path, linhas: &[&str]) -> PathBuf {
    cenarios_em(raiz, "cenarios.csv", linhas)
}

fn cenarios_em(raiz: &Path, nome: &str, linhas: &[&str]) -> PathBuf {
    let p = raiz.join(nome);
    std::fs::write(&p, format!("nome;ksl;ktp;limiar;teto\n{}\n", linhas.join("\n"))).unwrap();
    p
}

fn mensal(csv: &Path, cen: &Path, saida_csv: &Path, extra: &[&str]) -> Output {
    let mut a = vec![
        "mensal", "--csv", s(csv), "--chave", K, "--cenarios", s(cen), "--saida", s(saida_csv),
    ];
    a.extend(extra);
    qlearn(&a)
}

fn campos(l: &str) -> Vec<&str> {
    l.split(';').collect()
}

const CAB_MENSAL: &str =
    "janela;cenario;mes;custo;trades;dias;trades_dia;soma_r;pf;acerto;max_perdas;meses_janela;pct_meses_positivos;meses_avaliados";

#[test]
fn mensal_gera_linhas() {
    let raiz = pasta("mensal");
    let csv = csv_6_meses(&raiz);
    let cen = cenarios(&raiz, &["a;1;2;0;0", "b;1;2;0.5;1", "c;1.5;2;0;0"]);
    let (out, trab) = (raiz.join("m.csv"), raiz.join("trab"));
    let o = mensal(
        &csv, &cen, &out,
        &["--inicio", "2025-01", "--fim", "2025-03", "--janelas", "1,peso", "--epocas", "1", "--trabalho", s(&trab)],
    );
    ok(&o);
    let t = std::fs::read_to_string(&out).unwrap();
    let linhas: Vec<&str> = t.lines().collect();
    // 2 janelas x 3 cenários x 3 meses x 2 custos + 2 x 3 x 2 TOTAL + cabeçalho
    assert_eq!(linhas.len(), 1 + 36 + 12, "{}", t);
    assert_eq!(linhas[0], CAB_MENSAL);
    for l in &linhas[1..] {
        assert_eq!(campos(l).len(), 14, "{}", l);
    }
    let mensais: Vec<Vec<&str>> = linhas[1..].iter().map(|l| campos(l)).filter(|c| c[2] != "TOTAL").collect();
    let totais: Vec<Vec<&str>> = linhas[1..].iter().map(|l| campos(l)).filter(|c| c[2] == "TOTAL").collect();
    assert_eq!((mensais.len(), totais.len()), (36, 12));
    assert!(mensais.iter().all(|c| c[12].is_empty() && c[13].is_empty() && !c[11].is_empty()));
    for tot in &totais {
        let parte: Vec<&Vec<&str>> =
            mensais.iter().filter(|c| c[0] == tot[0] && c[1] == tot[1] && c[3] == tot[3]).collect();
        assert_eq!(parte.len(), 3);
        let soma = |i: usize| parte.iter().map(|c| c[i].parse::<u32>().unwrap()).sum::<u32>();
        assert_eq!(tot[4].parse::<u32>().unwrap(), soma(4), "trades {:?}", tot);
        assert_eq!(tot[5].parse::<u32>().unwrap(), soma(5), "dias {:?}", tot);
        let pos = parte.iter().filter(|c| c[7].parse::<f64>().unwrap() > 0.0).count() as f64;
        let pct: f64 = tot[12].parse().unwrap();
        assert!((pct - pos / 3.0 * 100.0).abs() < 0.001, "{:?} pos {}", tot, pos);
        assert_eq!(tot[13], "3");
        let r: f64 = tot[7].parse().unwrap();
        let rs: f64 = parte.iter().map(|c| c[7].parse::<f64>().unwrap()).sum();
        assert!((r - rs).abs() < 0.0005 * 3.0, "{:?}", tot);
    }
    // os dois cenários de mesmo (ksl, ktp) compartilham a tabela do mês
    assert!(trab.join("1").join("1_2").join("2025-01").is_dir());
    assert!(trab.join("peso").join("1.5_2").join("2025-03").is_dir());
    assert!(!trab.join("1").join("a").exists());
    assert!(!erro(&o).trim().is_empty(), "progresso no stderr");
    // meses de 2025: 31, 28, 31 dias de 8 barras
    let dias: Vec<u32> = mensais.iter().filter(|c| c[0] == "1" && c[1] == "a" && c[3] == "sem").map(|c| c[5].parse().unwrap()).collect();
    assert_eq!(dias, vec![31, 28, 31]);

    // cenário inválido e trabalho existente: exit 1
    let ruim = cenarios_em(&raiz, "ruim1.csv", &["a;0;2;0;0"]);
    let o = mensal(&csv, &ruim, &out, &["--inicio", "2025-01", "--fim", "2025-01", "--janelas", "1", "--epocas", "1"]);
    assert_eq!(o.status.code(), Some(1), "{}", erro(&o));
    let ruim = cenarios_em(&raiz, "ruim2.csv", &["a;1;2;0;1.5"]);
    let o = mensal(&csv, &ruim, &out, &["--inicio", "2025-01", "--fim", "2025-01", "--janelas", "1", "--epocas", "1"]);
    assert_eq!(o.status.code(), Some(1), "{}", erro(&o));
    let base = ["--inicio", "2025-01", "--fim", "2025-01", "--janelas", "1", "--epocas", "1", "--trabalho", s(&trab)];
    let o = mensal(&csv, &cen, &out, &base);
    assert_eq!(o.status.code(), Some(1), "{}", erro(&o));
    assert!(erro(&o).contains("--continuar"), "{}", erro(&o));
    let mut com = base.to_vec();
    com.push("--continuar");
    ok(&mensal(&csv, &cen, &out, &com));
    let _ = std::fs::remove_dir_all(&raiz);
}

#[test]
fn mensal_nao_treina_no_mes_avaliado() {
    let raiz = pasta("mensal_nt");
    let csv = csv_6_meses(&raiz);
    let cen = cenarios(&raiz, &["a;1;2;0;0"]);
    let (out, trab) = (raiz.join("m.csv"), raiz.join("trab"));
    ok(&mensal(
        &csv, &cen, &out,
        &["--inicio", "2025-01", "--fim", "2025-02", "--janelas", "3,12", "--epocas", "2", "--trabalho", s(&trab)],
    ));
    // referência: treinar só com as barras de out-dez/2024 (o prefixo do mesmo CSV)
    let pref = raiz.join("prefixo");
    gerar_csv_passo(&pref, &cfg_mensal(), BARRAS_ATE_DEZ, T_OUT24, PASSO_3H);
    let ref_dados = raiz.join("ref");
    ok(&treinar(&ref_dados, &pref, 2));
    let e_ref = estado(&ref_dados);
    let jan3 = estado(&trab.join("3").join("1_2").join("2025-01"));
    assert_eq!(jan3.tabela, e_ref.tabela, "o treino de jan/2025 só pode ver barras < 2025-01");
    assert_eq!(jan3.rng, e_ref.rng);
    assert_eq!(jan3.episodios_offline, e_ref.episodios_offline);
    assert!(e_ref.episodios_offline > 0);
    // a janela de 12 meses de janeiro é cortada no início do histórico: mesma tabela
    assert_eq!(estado(&trab.join("12").join("1_2").join("2025-01")).tabela, e_ref.tabela);
    // fevereiro (janela 3) viu janeiro, então a tabela é outra
    assert_ne!(estado(&trab.join("3").join("1_2").join("2025-02")).tabela, e_ref.tabela);

    let t = std::fs::read_to_string(&out).unwrap();
    let mj = |janela: &str, mes: &str| -> String {
        let l = t.lines().map(campos).find(|c| c[0] == janela && c[2] == mes && c[3] == "com").unwrap();
        l[11].to_string()
    };
    assert_eq!((mj("3", "2025-01").as_str(), mj("3", "2025-02").as_str()), ("3", "3"));
    // 12 meses: out-dez (3) para janeiro; out-jan (4) para fevereiro; o mês avaliado nunca conta
    assert_eq!((mj("12", "2025-01").as_str(), mj("12", "2025-02").as_str()), ("3", "4"));
    let _ = std::fs::remove_dir_all(&raiz);
}

#[test]
fn janela_maior_que_historico() {
    let raiz = pasta("mensal_jm");
    let csv = csv_6_meses(&raiz);
    let cen = cenarios(&raiz, &["a;1;2;0;0"]);
    let out = raiz.join("m.csv");
    // abril e maio de 2025 não têm barras: pulados com aviso
    let o = mensal(&csv, &cen, &out, &["--inicio", "2025-01", "--fim", "2025-05", "--janelas", "12", "--epocas", "1"]);
    ok(&o);
    let t = std::fs::read_to_string(&out).unwrap();
    let linhas: Vec<Vec<&str>> = t.lines().skip(1).map(campos).collect();
    assert_eq!(linhas.len(), 3 * 2 + 2, "{}", t);
    let mj: Vec<&str> = linhas.iter().filter(|c| c[3] == "com" && c[2] != "TOTAL").map(|c| c[11]).collect();
    assert_eq!(mj, vec!["3", "4", "5"], "meses reais cobertos, não 12");
    assert!(linhas.iter().all(|c| c[2] != "2025-04" && c[2] != "2025-05"));
    let e = erro(&o);
    assert!(e.contains("aviso") && e.contains("2025-04") && e.contains("2025-05"), "{}", e);
    // TOTAL: 3 meses avaliados (os pulados não contam)
    let tot = linhas.iter().find(|c| c[2] == "TOTAL" && c[3] == "com").unwrap();
    let p: f64 = tot[12].parse().unwrap();
    assert!([0.0, 100.0 / 3.0, 200.0 / 3.0, 100.0].iter().any(|v| (v - p).abs() < 0.001), "{}", p);
    let _ = std::fs::remove_dir_all(&raiz);
}

#[test]
fn mensal_fixa_reaproveita_tabela() {
    let raiz = pasta("mensal_fx");
    let csv = csv_6_meses(&raiz);
    let cen = cenarios(&raiz, &["a;1;2;0;0"]);
    let (out, trab) = (raiz.join("m.csv"), raiz.join("trab"));
    ok(&mensal(
        &csv, &cen, &out,
        &[
            "--inicio", "2025-01", "--fim", "2025-03", "--janelas", "3,fixa", "--fixa-ate", "2025-01", "--epocas", "3",
            "--epocas-fixa", "3", "--trabalho", s(&trab),
        ],
    ));
    let fixa = trab.join("fixa").join("1_2");
    let e = estado(&fixa);
    let jan3 = estado(&trab.join("3").join("1_2").join("2025-01"));
    assert!(e.episodios_offline > 0);
    assert_eq!(e.episodios_offline, jan3.episodios_offline, "treinada uma vez, com --epocas-fixa épocas");
    assert_eq!(e.rng, jan3.rng);
    // sem uma tabela por mês
    assert!(!fixa.join("2025-01").exists() && !fixa.join("2025-02").exists());
    assert_eq!(std::fs::read_dir(trab.join("fixa")).unwrap().count(), 1);
    // mesmos dados (out-dez/2024) e épocas que a janela de 3 meses de janeiro: mesma tabela
    assert_eq!(e.tabela, jan3.tabela);
    let t = std::fs::read_to_string(&out).unwrap();
    let f: Vec<Vec<&str>> = t.lines().skip(1).map(campos).filter(|c| c[0] == "fixa").collect();
    assert_eq!(f.len(), 3 * 2 + 2, "{}", t);
    assert!(f.iter().filter(|c| c[2] != "TOTAL").all(|c| c[11] == "3"), "meses do período de treino da fixa");
    let _ = std::fs::remove_dir_all(&raiz);
}

#[test]
fn mensal_continuar_reaproveita_sem_treinar() {
    let raiz = pasta("mensal_cont");
    let csv = csv_6_meses(&raiz);
    let cen = cenarios(&raiz, &["a;1;2;0;0"]);
    let (out1, out2, trab) = (raiz.join("m1.csv"), raiz.join("m2.csv"), raiz.join("trab"));
    let base = ["--inicio", "2025-01", "--fim", "2025-02", "--janelas", "3,fixa", "--epocas", "2", "--epocas-fixa", "2", "--trabalho", s(&trab)];
    ok(&mensal(&csv, &cen, &out1, &base));
    let arqs = [
        bin(&trab.join("3").join("1_2").join("2025-01")),
        bin(&trab.join("3").join("1_2").join("2025-02")),
        bin(&trab.join("fixa").join("1_2")),
    ];
    let antes: Vec<Vec<u8>> = arqs.iter().map(|a| std::fs::read(a).unwrap()).collect();
    let mut com = base.to_vec();
    com.push("--continuar");
    let o = mensal(&csv, &cen, &out2, &com);
    ok(&o);
    assert!(erro(&o).contains("reaproveitada"), "{}", erro(&o));
    let depois: Vec<Vec<u8>> = arqs.iter().map(|a| std::fs::read(a).unwrap()).collect();
    assert_eq!(antes, depois, "tabelas existentes não podem ser treinadas de novo");
    assert_eq!(std::fs::read_to_string(&out1).unwrap(), std::fs::read_to_string(&out2).unwrap());
    let _ = std::fs::remove_dir_all(&raiz);
}

#[test]
fn mensal_continuar_retreina_tabela_incompleta() {
    let raiz = pasta("mensal_inc");
    let csv = csv_6_meses(&raiz);
    let cen = cenarios(&raiz, &["a;1;2;0;0"]);
    let (out, ref_trab, trab) = (raiz.join("m.csv"), raiz.join("ref"), raiz.join("trab"));
    let args = |t: &Path, ep: &'static str| -> Vec<String> {
        ["--inicio", "2025-01", "--fim", "2025-02", "--janelas", "3,fixa", "--epocas", ep, "--epocas-fixa", ep, "--trabalho"]
            .iter()
            .map(|x| x.to_string())
            .chain([s(t).to_string()])
            .collect()
    };
    let rodar = |extra: Vec<String>| {
        let e: Vec<&str> = extra.iter().map(String::as_str).collect();
        mensal(&csv, &cen, &out, &e)
    };
    // referência: tudo treinado de uma vez com 2 épocas; cada tabela termina com a marca
    ok(&rodar(args(&ref_trab, "2")));
    let jan = |t: &Path| t.join("3").join("1_2").join("2025-01");
    let fev = |t: &Path| t.join("3").join("1_2").join("2025-02");
    let fixa = |t: &Path| t.join("fixa").join("1_2");
    for p in [jan(&ref_trab), fev(&ref_trab), fixa(&ref_trab)] {
        assert!(p.join("completo").is_file(), "{}", p.display());
    }
    // simula um treino interrompido: tabela de janeiro e a fixa com 1 época e sem a marca
    ok(&rodar(args(&trab, "1")));
    std::fs::remove_file(jan(&trab).join("completo")).unwrap();
    std::fs::remove_file(fixa(&trab).join("completo")).unwrap();
    let fev_antes = std::fs::read(bin(&fev(&trab))).unwrap();
    let mut com = args(&trab, "2");
    com.push("--continuar".to_string());
    let o = rodar(com);
    ok(&o);
    let e = erro(&o);
    assert!(e.contains("incompleta"), "{}", e);
    // as incompletas foram treinadas do zero (não somadas): iguais às da referência
    assert_eq!(estado(&jan(&trab)).tabela, estado(&jan(&ref_trab)).tabela);
    assert_eq!(estado(&jan(&trab)).episodios_offline, estado(&jan(&ref_trab)).episodios_offline);
    assert_eq!(estado(&fixa(&trab)).tabela, estado(&fixa(&ref_trab)).tabela);
    assert!(jan(&trab).join("completo").is_file() && fixa(&trab).join("completo").is_file());
    // a completa (fevereiro, 1 época) foi reaproveitada sem treinar
    assert_eq!(std::fs::read(bin(&fev(&trab))).unwrap(), fev_antes);
    assert!(e.contains("reaproveitada"), "{}", e);
    let _ = std::fs::remove_dir_all(&raiz);
}
