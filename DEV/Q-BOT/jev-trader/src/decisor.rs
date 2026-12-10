//! Decisores: "regras" (local, determinístico) e "jev" (TypeSafe via OpenRouter).
//! Os dois devolvem o mesmo `Verdict`, então a política e o risco não mudam.

use crate::config::{Config, JevCfg};
use crate::features::Features;
use crate::model::Verdict;
use anyhow::{bail, Context, Result};
use serde::Deserialize;
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::collections::HashMap;
use std::io::Write;
use std::path::Path;
use std::time::Duration;

/// Viés diário vindo da camada lenta (TradingAgents / Claude), arquivo `vies.json`.
#[derive(Debug, Clone, Deserialize, Default)]
pub struct Vies {
    #[serde(default)]
    pub data: String,
    /// "alta", "baixa" ou "neutro"
    #[serde(default)]
    pub vies: String,
    #[serde(default)]
    pub resumo: String,
    #[serde(default)]
    pub tese_touro: String,
    #[serde(default)]
    pub tese_urso: String,
    /// Agenda econômica do dia (camada lenta).
    #[serde(default)]
    pub agenda_dia: String,
    /// Eventos da próxima hora (preenchido pelo motor a cada candle).
    #[serde(skip)]
    pub agenda_agora: String,
    /// Backtest: viés de cada dia (data "AAAA-MM-DD" → viés), gerado pela camada lenta.
    #[serde(skip)]
    pub historico: Option<std::sync::Arc<HashMap<String, Vies>>>,
}

impl Vies {
    pub fn carregar(path: &Path) -> Vies {
        std::fs::read_to_string(path)
            .ok()
            .and_then(|t| serde_json::from_str(&t).ok())
            .unwrap_or_default()
    }
    fn direcao(&self) -> i32 {
        match self.vies.to_lowercase().as_str() {
            "alta" | "compra" | "bull" => 1,
            "baixa" | "venda" | "bear" => -1,
            _ => 0,
        }
    }
}

pub trait Decisor {
    fn decidir(&mut self, f: &Features, posicao: i32, vies: &Vies) -> Result<Verdict>;
    #[allow(dead_code)]
    fn nome(&self) -> &str;
    /// Texto curto de andamento (consultas, cache, custo) para a barra de progresso.
    fn andamento(&self) -> String {
        String::new()
    }
}

// ---------------------------------------------------------------- regras

/// Decisor local por regras, em três famílias (config `modo_regras`):
/// - "tendencia": EMAs + VWAP + momento, com penalidade para esticamento;
/// - "reversao": aposta na volta à VWAP quando o preço estica demais;
/// - "rompimento": entra quando o preço rompe a máxima/mínima do dia com volume.
/// NÃO são estratégias validadas: use `otimizar` para testá-las nos seus dados.
pub struct Regras {
    pub modo: String,
}

impl Regras {
    pub fn de(cfg: &Config) -> Self {
        Regras { modo: cfg.estrategia.modo_regras.clone() }
    }
}

fn sig(x: f64) -> f64 {
    1.0 / (1.0 + (-x).exp())
}

impl Decisor for Regras {
    fn nome(&self) -> &str {
        "regras"
    }
    fn decidir(&mut self, f: &Features, _posicao: i32, vies: &Vies) -> Result<Verdict> {
        let atr = f.atr14.max(5.0);
        let cl = |x: f64| x.clamp(-2.0, 2.0);
        let tendencia = cl((f.ema9 - f.ema21) / atr);
        let vwap = cl(f.dist_vwap_pts / atr);
        let momento = cl(f.ret5_pts / atr);
        let z = match self.modo.as_str() {
            "reversao" => {
                let estic = cl((f.rsi14 - 50.0) / 15.0);
                let mut z = -(0.8 * vwap + 0.6 * estic + 0.3 * momento);
                // só aposta na volta quando o preço está longe da VWAP
                if (f.dist_vwap_pts / atr).abs() < 1.0 {
                    z *= 0.3;
                }
                z
            }
            "rompimento" => {
                let forca = 1.2 + (f.vol_rel - 1.0).clamp(0.0, 1.5);
                if f.candles_no_dia < 30 {
                    0.0
                } else if f.pos_range_dia >= 0.97 && f.vol_rel > 1.1 {
                    forca
                } else if f.pos_range_dia <= 0.03 && f.vol_rel > 1.1 {
                    -forca
                } else {
                    0.0
                }
            }
            _ => {
                let mut z = 0.9 * tendencia + 0.6 * vwap + 0.4 * momento;
                // esticado demais: reduz a chance de continuação
                if f.rsi14 > 75.0 && z > 0.0 {
                    z *= 0.4;
                }
                if f.rsi14 < 25.0 && z < 0.0 {
                    z *= 0.4;
                }
                z
            }
        };
        let p_lat = (0.45 - 0.25 * (f.vol_rel - 1.0)).clamp(0.10, 0.60);
        let s = sig(1.6 * z);
        let dir = if z > 0.0 { 1 } else if z < 0.0 { -1 } else { 0 };
        let vd = vies.direcao();
        let alinhado = if vd == 0 { 0.75 } else if vd == dir { 0.9 } else { 0.3 };
        Ok(Verdict {
            p_alta: s * (1.0 - p_lat),
            p_baixa: (1.0 - s) * (1.0 - p_lat),
            p_lateral: p_lat,
            conviccao: (z.abs() * 3.5).min(10.0),
            alinhado,
            fonte: "regras".into(),
            custo_usd: 0.0,
        })
    }
}

// ---------------------------------------------------------------- Jev

pub struct Jev {
    cfg: JevCfg,
    simbolo: String,
    key: String,
    http: reqwest::blocking::Client,
    cache: HashMap<String, Verdict>,
    cache_path: std::path::PathBuf,
    pub chamadas: u64,
    pub custo_total_usd: f64,
    pub do_cache: u64,
    /// Se true, nunca chama a API: usa só o cache (backtest barato).
    pub apenas_cache: bool,
}

impl Jev {
    /// Muda o tempo máximo de espera de cada chamada.
    pub fn com_timeout(mut self, ms: u64) -> Result<Self> {
        self.http = reqwest::blocking::Client::builder().timeout(Duration::from_millis(ms)).build()?;
        Ok(self)
    }

    pub fn novo(cfg: &Config) -> Result<Self> {
        let key = std::env::var(&cfg.jev.api_key_env).unwrap_or_default();
        let cache_path = std::path::PathBuf::from(&cfg.jev.cache);
        let mut cache = HashMap::new();
        if let Ok(txt) = std::fs::read_to_string(&cache_path) {
            for l in txt.lines() {
                if let Ok(v) = serde_json::from_str::<Value>(l) {
                    if let (Some(k), Some(vd)) = (v["k"].as_str(), v.get("v")) {
                        if let Ok(vd) = serde_json::from_value::<Verdict>(vd.clone()) {
                            cache.insert(k.to_string(), vd);
                        }
                    }
                }
            }
        }
        Ok(Self {
            cfg: cfg.jev.clone(),
            simbolo: cfg.ativo.simbolo.clone(),
            key,
            http: reqwest::blocking::Client::builder()
                .timeout(Duration::from_millis(cfg.jev.timeout_ms))
                .build()?,
            cache,
            cache_path,
            chamadas: 0,
            custo_total_usd: 0.0,
            do_cache: 0,
            apenas_cache: false,
        })
    }

    pub fn tem_chave(&self) -> bool {
        !self.key.is_empty()
    }

    /// Monta o corpo no formato documentado da Decisions API (alpha).
    pub fn corpo(&self, f: &Features, posicao: i32, vies: &Vies) -> Value {
        let pos_txt = match posicao {
            p if p > 0 => format!("comprado {p} contrato(s)"),
            p if p < 0 => format!("vendido {} contrato(s)", -p),
            _ => "zerado".into(),
        };
        json!({
            "model": self.cfg.modelo,
            "state": {
                "ativo": format!("{} (mini índice futuro B3, R$ 0,20 por ponto, candles de 1 minuto)", self.simbolo),
                "mercado": f.resumo(),
                "posicao_atual": pos_txt,
                "vies_diario": if vies.vies.is_empty() { "não informado".to_string() } else { format!("{} — {}", vies.vies, vies.resumo) },
                "tese_touro": vies.tese_touro,
                "tese_urso": vies.tese_urso,
                "agenda_economica_proxima_hora": if vies.agenda_agora.is_empty() { "não informada".to_string() } else { vies.agenda_agora.clone() },
                "agenda_economica_do_dia": vies.agenda_dia,
            },
            "questions": {
                "direcao": {
                    "type": "choice",
                    "instructions": format!("Para onde o preço tende a ir nos próximos {} minutos?", self.cfg.horizonte_min),
                    "criteria": {
                        "alta": "O preço deve subir mais que um ATR a partir do último valor.",
                        "baixa": "O preço deve cair mais que um ATR a partir do último valor.",
                        "lateral": "O preço deve ficar dentro de um ATR, sem direção clara."
                    }
                },
                "conviccao": {
                    "type": "score",
                    "instructions": "Quão clara e limpa está a configuração técnica agora?",
                    "criteria": [
                        "Confusa ou contraditória",
                        "Fraca",
                        "Moderada",
                        "Clara",
                        "Muito clara, sinais alinhados"
                    ]
                },
                "alinhado": {
                    "type": "noul",
                    "instructions": "A direção mais provável concorda com o viés diário e não há sinal de evento macro iminente?",
                    "criteria": {
                        "true": "Direção coerente com o viés diário (ou viés neutro) e sem indício de evento nos próximos 10 minutos.",
                        "false": "Direção contra o viés diário ou há risco de evento iminente."
                    }
                }
            }
        })
    }

    /// POST na API com até 3 tentativas (erros 4xx de chave/crédito não são repetidos).
    fn post(&self, body: &Value) -> Result<Value> {
        // até 3 tentativas: a primeira conexão (DNS + TLS) pode demorar
        let mut ultimo_erro = None;
        let mut resp: Option<Value> = None;
        for tentativa in 0..3 {
            match self.http.post(&self.cfg.url).bearer_auth(&self.key).json(body).send() {
                Ok(r) => {
                    let status = r.status();
                    if status.is_success() {
                        resp = Some(r.json()?);
                        break;
                    }
                    let texto = r.text().unwrap_or_default();
                    // erro de chave/crédito/formato: não adianta repetir
                    if status.as_u16() < 500 && status.as_u16() != 429 {
                        bail!("Jev devolveu HTTP {status}: {}", texto.chars().take(400).collect::<String>());
                    }
                    ultimo_erro = Some(anyhow::anyhow!("HTTP {status}: {}", texto.chars().take(200).collect::<String>()));
                }
                Err(e) => ultimo_erro = Some(anyhow::anyhow!(e)),
            }
            std::thread::sleep(Duration::from_millis(500 * (tentativa + 1)));
        }
        let resp = match resp {
            Some(r) => r,
            None => return Err(ultimo_erro.unwrap().context("falha de rede ao chamar a Jev (3 tentativas)")),
        };
        Ok(resp)
    }

    fn chave(body: &Value) -> String {
        let mut h = Sha256::new();
        h.update(body.to_string().as_bytes());
        format!("{:x}", h.finalize())
    }

    fn parse(resp: &Value) -> Result<Verdict> {
        let a = resp.get("answers").unwrap_or(resp);
        let d = &a["direcao"]["probabilities"];
        let p_alta = d["alta"].as_f64().context("resposta sem direcao.alta")?;
        let p_baixa = d["baixa"].as_f64().unwrap_or(0.0);
        let p_lat = d["lateral"].as_f64().unwrap_or(0.0);
        // score 0..4 → 0..10
        let score = a["conviccao"]["score"].as_f64().unwrap_or(0.0);
        let alinhado = a["alinhado"]["noul"].as_f64().unwrap_or(0.0);
        let custo = resp["usage"]["cost"].as_f64().unwrap_or(0.0);
        Ok(Verdict {
            p_alta,
            p_baixa,
            p_lateral: p_lat,
            conviccao: score * 2.5,
            alinhado,
            fonte: "jev".into(),
            custo_usd: custo,
        })
    }

    /// Julga um setup SMC já detectado pelas regras. Devolve (qualidade 0–10, prob. de atingir o alvo).
    /// Usa o mesmo cache: a mesma descrição de setup nunca é paga duas vezes.
    pub fn julgar_setup(&mut self, descricao: &str, rr: f64, vies: &Vies) -> Result<(f64, f64)> {
        let body = json!({
            "model": self.cfg.modelo,
            "state": {
                "ativo": format!("{} (mini índice futuro B3, R$ 0,20 por ponto)", self.simbolo),
                "metodo": "Smart Money Concepts: zona de gap/FVG no M15, quebra de estrutura, liquidez varrida antes do toque, CHoCH no M1 e entrada limitada na Fibonacci 50-62% da perna do CHoCH.",
                "setup": descricao,
                "vies_diario": if vies.vies.is_empty() { "não informado".to_string() } else { format!("{} — {}", vies.vies, vies.resumo) },
            },
            "questions": {
                "qualidade": {
                    "type": "score",
                    "instructions": "Quão bom é este setup segundo o método (zona limpa, estrutura clara, liquidez capturada, contexto favorável)?",
                    "criteria": ["Ruim, não operar", "Fraco", "Aceitável", "Bom", "Excelente, todos os critérios claros"]
                },
                "alvo": {
                    "type": "noul",
                    "instructions": format!("O preço deve atingir o alvo de {rr} vezes o risco antes de tocar o stop?"),
                    "criteria": {
                        "true": "O alvo é atingido antes do stop.",
                        "false": "O stop é atingido antes do alvo, ou o preço não chega ao alvo no dia."
                    }
                }
            }
        });
        let k = Self::chave(&body);
        if let Some(v) = self.cache.get(&k) {
            self.do_cache += 1;
            return Ok((v.conviccao, v.p_alta));
        }
        if self.apenas_cache {
            bail!("sem cache para este setup (modo apenas_cache)");
        }
        if self.key.is_empty() {
            bail!("variável {} não definida", self.cfg.api_key_env);
        }
        let resp = self.post(&body)?;
        let a = resp.get("answers").unwrap_or(&resp);
        let q = a["qualidade"]["score"].as_f64().context("resposta sem qualidade")? * 2.5;
        let p = a["alvo"]["noul"].as_f64().context("resposta sem alvo")?;
        let custo = resp["usage"]["cost"].as_f64().unwrap_or(0.0);
        let v = Verdict { p_alta: p, conviccao: q, fonte: "jev_smc".into(), custo_usd: custo, ..Default::default() };
        self.chamadas += 1;
        self.custo_total_usd += custo;
        self.gravar_cache(&k, &v);
        self.cache.insert(k, v);
        Ok((q, p))
    }

    fn gravar_cache(&self, k: &str, v: &Verdict) {
        if let Some(p) = self.cache_path.parent() {
            let _ = std::fs::create_dir_all(p);
        }
        if let Ok(mut f) = std::fs::OpenOptions::new().create(true).append(true).open(&self.cache_path) {
            let _ = writeln!(f, "{}", json!({"k": k, "v": v}));
        }
    }
}

impl Decisor for Jev {
    fn nome(&self) -> &str {
        "jev"
    }
    fn andamento(&self) -> String {
        format!("Jev: {} novas, {} do cache, US$ {:.4}", self.chamadas, self.do_cache, self.custo_total_usd)
    }
    fn decidir(&mut self, f: &Features, posicao: i32, vies: &Vies) -> Result<Verdict> {
        let body = self.corpo(f, posicao, vies);
        let k = Self::chave(&body);
        // Sem viés diário a pergunta "alinhado" não tem referência: não bloqueia
        // (mesmo valor neutro do decisor de regras). Eventos já são bloqueados pelo calendário.
        let sem_vies = vies.vies.trim().is_empty();
        let ajustar = |mut v: Verdict| {
            if sem_vies {
                v.alinhado = v.alinhado.max(0.75);
            }
            v
        };
        if let Some(v) = self.cache.get(&k) {
            let mut v = v.clone();
            v.custo_usd = 0.0;
            self.do_cache += 1;
            return Ok(ajustar(v));
        }
        if self.apenas_cache {
            bail!("sem cache para este candle (modo apenas_cache)");
        }
        if self.key.is_empty() {
            bail!("variável {} não definida", self.cfg.api_key_env);
        }
        let resp = self.post(&body)?;
        let v = Self::parse(&resp)?;
        self.chamadas += 1;
        self.custo_total_usd += v.custo_usd;
        self.gravar_cache(&k, &v);
        self.cache.insert(k, v.clone());
        Ok(ajustar(v))
    }
}

pub fn criar(cfg: &Config) -> Result<Box<dyn Decisor>> {
    Ok(match cfg.estrategia.decisor.as_str() {
        "jev" => Box::new(Jev::novo(cfg)?),
        _ => Box::new(Regras::de(cfg)),
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parse_resposta_documentada() {
        let r = json!({
            "id": "gen-dec-1",
            "answers": {
                "direcao": {"type":"choice","choice":"alta","confidence":0.6,
                            "probabilities":{"alta":0.7,"baixa":0.1,"lateral":0.2}},
                "conviccao": {"type":"score","score":3.1,"confidence":0.8,
                              "probabilities":{"3":0.9,"4":0.1}},
                "alinhado": {"type":"noul","noul":0.85}
            },
            "usage": {"input_tokens": 500, "output_tokens": 70, "cost": 0.00002}
        });
        let v = Jev::parse(&r).unwrap();
        assert!((v.p_alta - 0.7).abs() < 1e-9);
        assert!((v.conviccao - 7.75).abs() < 1e-9);
        assert!((v.alinhado - 0.85).abs() < 1e-9);
    }
}
