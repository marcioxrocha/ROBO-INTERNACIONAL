//! Filtro de entrada por arquivos para EAs do MetaTrader (ex.: CCI v24).
//!
//! O EA grava `Common\Files\cci24\sinais_<tag>.csv` (um sinal por linha, com features de
//! candles fechados). Este módulo:
//!   1. `pontuar`: pergunta à Jev, para cada sinal, se o ciclo tende a terminar no lucro
//!      e grava `scores` (chave;lado;p_lucro;qualidade). Chamadas em paralelo, com cache
//!      pelo hash do corpo inteiro (mudar o prompt nunca reaproveita resposta antiga).
//!   2. `decidir`: aplica um limiar e grava `decisoes_<nome>.csv` (chave;decisao) ORDENADO,
//!      que o EA lê no modo 2.
//!
//! O prompt NÃO leva data nem preço absoluto: a Jev poderia "lembrar" o que o índice fez
//! naquele dia (olhar o futuro). Só vão distâncias em pontos, horário e dia da semana.

use crate::config::Config;
use anyhow::{bail, Context, Result};
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::collections::HashMap;
use std::io::Write;
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};
use std::time::Duration;

/// Versão do prompt: entra no corpo, então muda a chave do cache quando o prompt muda.
const VERSAO_PROMPT: &str = "cci24-filtro-v1";

#[derive(Clone, Debug)]
struct Sinal {
    chave: String,
    lado: i32,
    campos: HashMap<String, f64>,
}

fn ler_sinais(arquivos: &[PathBuf]) -> Result<Vec<Sinal>> {
    let mut out = Vec::new();
    for arq in arquivos {
        let mut rdr = csv::ReaderBuilder::new()
            .delimiter(b';')
            .flexible(true)
            .from_path(arq)
            .with_context(|| format!("abrindo {}", arq.display()))?;
        let cab: Vec<String> = rdr.headers()?.iter().map(|s| s.trim().to_string()).collect();
        for reg in rdr.records() {
            let reg = reg?;
            let mut campos = HashMap::new();
            let mut chave = String::new();
            let mut lado = 0;
            for (i, v) in reg.iter().enumerate() {
                let nome = cab.get(i).map(|s| s.as_str()).unwrap_or("");
                match nome {
                    "chave" => chave = v.trim().to_string(),
                    "lado" => lado = v.trim().parse().unwrap_or(0),
                    "bar_time" => {} // data NÃO vai para a Jev
                    _ => {
                        if let Ok(x) = v.trim().parse::<f64>() {
                            campos.insert(nome.to_string(), x);
                        }
                    }
                }
            }
            if !chave.is_empty() {
                out.push(Sinal { chave, lado, campos });
            }
        }
    }
    Ok(out)
}

const DIAS: [&str; 7] = ["domingo", "segunda", "terça", "quarta", "quinta", "sexta", "sábado"];

fn g(s: &Sinal, k: &str) -> f64 {
    *s.campos.get(k).unwrap_or(&0.0)
}

fn corpo(modelo: &str, s: &Sinal) -> Value {
    let lado = if s.lado == 1 { "COMPRA" } else { "VENDA" };
    let min = g(s, "min_dia") as i64;
    let dow = (g(s, "dow") as usize).min(6);
    json!({
        "model": modelo,
        "state": {
            "versao": VERSAO_PROMPT,
            "ativo": "WIN (mini índice futuro B3), R$ 0,20 por ponto, 1 contrato, candles de 1 minuto",
            "estrategia": "Robô de reversão pelo CCI: o sinal nasce quando o CCI cruza a própria média contra a direção da média móvel curta. \
Compra com ordem limitada 120 pontos abaixo do fechamento; venda com ordem limitada 90 pontos acima. \
Stop de 400 pontos; a saída é conduzida por trailing stop e break-even (+15 pontos após 150 de lucro); \
pode reforçar a posição com mais 1 contrato 80 pontos adiante. Novas entradas só das 09h às 11h e das 15h às 17h; perda diária máxima de R$ 100.",
            "sinal": lado,
            "horario": format!("{:02}:{:02}, {}", min / 60, min % 60, DIAS[dow]),
            "mercado_em_pontos": {
                "atr_1min_14": g(s, "atr"),
                "fechamento_menos_media_movel": g(s, "dist_sma"),
                "inclinacao_media_movel_2_candles": g(s, "incl_sma"),
                "cci_atual": g(s, "cci0"),
                "media_do_cci": g(s, "mcci0"),
                "cci_anterior": g(s, "cci1"),
                "rsi": g(s, "rsi"),
                "variacao_desde_abertura_do_dia": g(s, "ret_dia"),
                "amplitude_do_dia_ate_agora": g(s, "range_dia"),
                "posicao_na_amplitude_do_dia_0_a_1": g(s, "pos_dia"),
                "fechamento_menos_vwap_do_dia": g(s, "dist_vwap"),
                "gap_de_abertura": g(s, "gap"),
                "variacao_do_dia_anterior": g(s, "ret_ontem"),
                "amplitude_do_dia_anterior": g(s, "range_ontem"),
                "amplitude_media_10_dias": g(s, "range_med10"),
            }
        },
        "questions": {
            "lucro": {
                "type": "noul",
                "instructions": "Considerando a estratégia e o contexto, este ciclo de operação tende a terminar com lucro líquido depois dos custos?",
                "criteria": {
                    "true": "O ciclo termina com lucro líquido.",
                    "false": "O ciclo termina no prejuízo ou praticamente zerado."
                }
            },
            "qualidade": {
                "type": "score",
                "instructions": "Quão favorável é o contexto de mercado para uma entrada de reversão nesta direção agora?",
                "criteria": [
                    "Desfavorável: tendência forte contra a entrada",
                    "Fraco",
                    "Neutro",
                    "Favorável",
                    "Muito favorável: esticado e com sinais de reversão alinhados"
                ]
            }
        }
    })
}

fn hash(body: &Value) -> String {
    let mut h = Sha256::new();
    h.update(body.to_string().as_bytes());
    format!("{:x}", h.finalize())
}

fn post(http: &reqwest::blocking::Client, url: &str, key: &str, body: &Value) -> Result<Value> {
    let mut ultimo = None;
    for tentativa in 0..4u64 {
        match http.post(url).bearer_auth(key).json(body).send() {
            Ok(r) => {
                let st = r.status();
                if st.is_success() {
                    return Ok(r.json()?);
                }
                let txt = r.text().unwrap_or_default();
                if st.as_u16() < 500 && st.as_u16() != 429 {
                    bail!("Jev HTTP {st}: {}", txt.chars().take(300).collect::<String>());
                }
                ultimo = Some(anyhow::anyhow!("HTTP {st}"));
            }
            Err(e) => ultimo = Some(anyhow::anyhow!(e)),
        }
        std::thread::sleep(Duration::from_millis(800 * (tentativa + 1)));
    }
    Err(ultimo.unwrap().context("Jev: 4 tentativas falharam"))
}

/// (p_lucro, qualidade 0..10, custo US$)
fn extrair(resp: &Value) -> Result<(f64, f64, f64)> {
    let a = resp.get("answers").unwrap_or(resp);
    let p = a["lucro"]["noul"].as_f64().context("resposta sem lucro.noul")?;
    let q = a["qualidade"]["score"].as_f64().unwrap_or(0.0) * 2.5;
    let c = resp["usage"]["cost"].as_f64().unwrap_or(0.0);
    Ok((p, q, c))
}

pub fn pontuar(cfg: &Config, sinais: &[PathBuf], saida: &Path, cache_path: &Path, threads: usize, apenas_cache: bool) -> Result<()> {
    let lista = ler_sinais(sinais)?;
    println!("{} sinais lidos de {} arquivo(s)", lista.len(), sinais.len());
    let key = std::env::var(&cfg.jev.api_key_env).unwrap_or_default();
    if key.is_empty() && !apenas_cache {
        bail!("defina a variável de ambiente {}", cfg.jev.api_key_env);
    }

    // cache: hash -> [p, q]
    let mut cache: HashMap<String, (f64, f64)> = HashMap::new();
    if let Ok(txt) = std::fs::read_to_string(cache_path) {
        for l in txt.lines() {
            if let Ok(v) = serde_json::from_str::<Value>(l) {
                if let (Some(k), Some(p), Some(q)) = (v["k"].as_str(), v["p"].as_f64(), v["q"].as_f64()) {
                    cache.insert(k.to_string(), (p, q));
                }
            }
        }
    }
    println!("cache: {} respostas em {}", cache.len(), cache_path.display());
    if let Some(p) = cache_path.parent() {
        std::fs::create_dir_all(p)?;
    }

    let cache = Arc::new(Mutex::new(cache));
    let arq_cache = Arc::new(Mutex::new(std::fs::OpenOptions::new().create(true).append(true).open(cache_path)?));
    let resultados: Arc<Mutex<Vec<(String, i32, f64, f64)>>> = Arc::new(Mutex::new(Vec::new()));
    let erros: Arc<Mutex<Vec<String>>> = Arc::new(Mutex::new(Vec::new()));
    let custo = Arc::new(Mutex::new((0u64, 0u64, 0.0f64))); // novas, do cache, US$
    let fila = Arc::new(Mutex::new(lista.clone().into_iter().collect::<std::collections::VecDeque<_>>()));
    let total = lista.len();
    let inicio = std::time::Instant::now();

    let mut hs = Vec::new();
    for _ in 0..threads.max(1) {
        let (fila, cache, arq_cache, resultados, erros, custo) =
            (fila.clone(), cache.clone(), arq_cache.clone(), resultados.clone(), erros.clone(), custo.clone());
        let (modelo, url, key) = (cfg.jev.modelo.clone(), cfg.jev.url.clone(), key.clone());
        let http = reqwest::blocking::Client::builder().timeout(Duration::from_millis(cfg.jev.timeout_ms.max(30_000))).build()?;
        hs.push(std::thread::spawn(move || loop {
            let Some(s) = fila.lock().unwrap().pop_front() else { break };
            let body = corpo(&modelo, &s);
            let k = hash(&body);
            let hit = cache.lock().unwrap().get(&k).copied();
            let r = match hit {
                Some((p, q)) => {
                    custo.lock().unwrap().1 += 1;
                    Ok((p, q))
                }
                None if apenas_cache => Err(anyhow::anyhow!("sem cache")),
                None => post(&http, &url, &key, &body).and_then(|resp| extrair(&resp)).map(|(p, q, c)| {
                    let _ = writeln!(arq_cache.lock().unwrap(), "{}", json!({"k": k, "p": p, "q": q}));
                    cache.lock().unwrap().insert(k.clone(), (p, q));
                    let mut cu = custo.lock().unwrap();
                    cu.0 += 1;
                    cu.2 += c;
                    (p, q)
                }),
            };
            match r {
                Ok((p, q)) => {
                    let mut res = resultados.lock().unwrap();
                    res.push((s.chave.clone(), s.lado, p, q));
                    if res.len() % 200 == 0 {
                        let cu = custo.lock().unwrap();
                        println!("  {}/{}  novas={} cache={} US$ {:.4}  {:.0}s", res.len(), total, cu.0, cu.1, cu.2, inicio.elapsed().as_secs_f64());
                    }
                }
                Err(e) => erros.lock().unwrap().push(format!("{}: {e:#}", s.chave)),
            }
        }));
    }
    for h in hs {
        let _ = h.join();
    }

    let mut res = resultados.lock().unwrap().clone();
    res.sort_by(|a, b| a.0.parse::<i64>().unwrap_or(0).cmp(&b.0.parse::<i64>().unwrap_or(0)));
    let mut f = std::fs::File::create(saida)?;
    writeln!(f, "chave;lado;p_lucro;qualidade")?;
    for (k, l, p, q) in &res {
        writeln!(f, "{k};{l};{p:.4};{q:.2}")?;
    }
    let cu = custo.lock().unwrap();
    let er = erros.lock().unwrap();
    println!("OK: {} pontuados -> {} | novas={} do cache={} custo US$ {:.4} | ERROS={}", res.len(), saida.display(), cu.0, cu.1, cu.2, er.len());
    for e in er.iter().take(5) {
        println!("  erro {e}");
    }
    if !er.is_empty() {
        bail!("{} sinais sem resposta (rode de novo: o cache aproveita o que já foi pago)", er.len());
    }
    Ok(())
}

/// Grava decisoes (chave;decisao) ORDENADO: 1 (opera) se `campo` >= limiar, senão 0 (veta).
pub fn decidir(scores: &Path, campo: &str, limiar: f64, saida: &Path) -> Result<()> {
    let mut rdr = csv::ReaderBuilder::new().delimiter(b';').from_path(scores)?;
    let cab: Vec<String> = rdr.headers()?.iter().map(|s| s.to_string()).collect();
    let ic = cab.iter().position(|c| c == campo).with_context(|| format!("campo {campo} não existe em {}", scores.display()))?;
    let mut v: Vec<(i64, i32)> = Vec::new();
    for reg in rdr.records() {
        let reg = reg?;
        let k: i64 = reg[0].parse()?;
        let x: f64 = reg[ic].parse()?;
        v.push((k, (x >= limiar) as i32));
    }
    v.sort();
    v.dedup_by_key(|x| x.0);
    let mut f = std::fs::File::create(saida)?;
    writeln!(f, "chave;decisao")?;
    for (k, d) in &v {
        writeln!(f, "{k};{d}")?;
    }
    let aprov = v.iter().filter(|x| x.1 == 1).count();
    println!("decisoes: {} sinais, {} aprovados ({:.0}%) -> {}", v.len(), aprov, 100.0 * aprov as f64 / v.len().max(1) as f64, saida.display());
    Ok(())
}
