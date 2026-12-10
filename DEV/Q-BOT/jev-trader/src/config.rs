//! Configuração lida de `config.toml`.
//! Tudo que o usuário escolhe (capital, risco, perda diária, horários) mora aqui.

use anyhow::{bail, Context, Result};
use serde::Deserialize;
use std::path::{Path, PathBuf};

#[derive(Debug, Clone, Deserialize)]
pub struct Config {
    pub conta: Conta,
    pub ativo: Ativo,
    pub estrategia: Estrategia,
    #[serde(default)]
    pub jev: JevCfg,
    #[serde(default)]
    pub ponte: Ponte,
    #[serde(default)]
    pub simulacao: Simulacao,
    #[serde(default)]
    pub custos: Custos,
    #[serde(default)]
    pub smc: Smc,
}

/// Estratégia Smart Money Concepts (seção [smc] do config.toml).
#[derive(Debug, Clone, Deserialize)]
#[serde(default)]
pub struct Smc {
    /// Candles de cada lado para confirmar topo/fundo (fractal) no M1 e no M15.
    pub pivo_m1: usize,
    pub pivo_m15: usize,
    /// Tamanho mínimo do vazio de preço (FVG) no M15 e do gap de abertura, em pontos.
    pub fvg_min_pts: f64,
    pub gap_min_pts: f64,
    /// Nível da Fibonacci da perna do CHoCH onde fica a ordem limitada (0,5 a 0,62).
    pub fib_entrada: f64,
    /// Alvo em múltiplos do risco.
    pub rr: f64,
    /// Minutos que a ordem limitada fica ativa; minutos para o CHoCH acontecer após o toque.
    pub validade_ordem_min: i64,
    pub max_espera_toque_min: i64,
    /// Stop mínimo/máximo aceito (pontos).
    pub stop_min_pts: f64,
    pub stop_max_pts: f64,
    /// Gestão: breakeven em N× o risco; stop de pivô em pivô após o breakeven; barra a barra após N× o risco.
    pub breakeven_r: f64,
    pub trailing_pivo: bool,
    pub barra_a_barra_r: f64,
    /// Exige liquidez varrida antes do toque na zona.
    pub exigir_liquidez: bool,
    /// Usa a Jev para julgar cada setup, e os limites para aceitar.
    pub usar_jev: bool,
    pub jev_qualidade_min: f64,
    pub jev_prob_min: f64,
    /// Opera só a favor do viés do TradingAgents quando existir.
    pub usar_vies: bool,
}

impl Default for Smc {
    fn default() -> Self {
        Self {
            pivo_m1: 3,
            pivo_m15: 2,
            fvg_min_pts: 60.0,
            gap_min_pts: 100.0,
            fib_entrada: 0.5,
            rr: 3.0,
            validade_ordem_min: 30,
            max_espera_toque_min: 60,
            stop_min_pts: 40.0,
            stop_max_pts: 400.0,
            breakeven_r: 1.0,
            trailing_pivo: true,
            barra_a_barra_r: 3.0,
            exigir_liquidez: true,
            usar_jev: false,
            jev_qualidade_min: 5.0,
            jev_prob_min: 0.5,
            usar_vies: true,
        }
    }
}

#[derive(Debug, Clone, Deserialize)]
pub struct Conta {
    /// Capital inicial em R$.
    pub capital_inicial: f64,
    /// % do capital arriscado em cada trade (distância até o stop).
    pub risco_por_trade_pct: f64,
    /// Perda máxima diária em % do capital do início do dia (opcional).
    pub perda_diaria_max_pct: Option<f64>,
    /// Perda máxima diária em R$ (opcional). Se as duas existirem, vale a menor.
    pub perda_diaria_max_brl: Option<f64>,
    /// Teto de contratos por operação.
    #[serde(default = "d_max_contratos")]
    pub max_contratos: u32,
    /// Margem de day trade exigida por contrato (limita o tamanho pelo capital).
    #[serde(default = "d_margem")]
    pub margem_por_contrato_brl: f64,
    /// Custo por contrato por lado (corretagem + emolumentos), em R$.
    #[serde(default = "d_custo")]
    pub custo_por_contrato_brl: f64,
    /// Derrapagem assumida por lado, em pontos.
    #[serde(default = "d_slip")]
    pub slippage_pts: f64,
    /// "config" = capital virtual (capital_inicial + resultado acumulado);
    /// "mt5" = usa o patrimônio (equity) informado pelo EA.
    #[serde(default = "d_fonte")]
    pub capital_fonte: String,
    /// Para o robô se o capital cair abaixo deste % do inicial.
    #[serde(default = "d_ruina")]
    pub parar_se_capital_abaixo_pct: f64,
}

#[derive(Debug, Clone, Deserialize)]
pub struct Ativo {
    #[serde(default = "d_simbolo")]
    pub simbolo: String,
    #[serde(default = "d_valor_ponto")]
    pub valor_ponto: f64,
    #[serde(default = "d_tick")]
    pub tick: f64,
    /// Tempo gráfico em minutos (o mesmo do gráfico onde o EA roda).
    #[serde(default = "d_tf")]
    pub timeframe_min: u32,
}

#[derive(Debug, Clone, Deserialize)]
pub struct Estrategia {
    /// "regras" (local, sem custo), "jev" (decide com a Jev) ou "jev_sombra"
    /// (decide com regras e só registra o que a Jev diria).
    #[serde(default = "d_decisor")]
    pub decisor: String,
    /// Família do decisor por regras: "tendencia", "reversao" ou "rompimento".
    #[serde(default = "d_modo")]
    pub modo_regras: String,
    #[serde(default = "d_stop_atr")]
    pub stop_atr_mult: f64,
    #[serde(default = "d_stop_min")]
    pub stop_min_pts: f64,
    #[serde(default = "d_stop_max")]
    pub stop_max_pts: f64,
    /// Alvo = stop × alvo_rr.
    #[serde(default = "d_rr")]
    pub alvo_rr: f64,
    #[serde(default = "d_prob")]
    pub prob_min: f64,
    /// Convicção mínima na escala 0–10.
    #[serde(default = "d_conv")]
    pub conviccao_min: f64,
    #[serde(default = "d_alinh")]
    pub alinhado_min: f64,
    #[serde(default = "d_max_trades")]
    pub max_trades_dia: u32,
    #[serde(default = "d_inicio")]
    pub inicio_entradas: String,
    #[serde(default = "d_fim")]
    pub fim_entradas: String,
    #[serde(default = "d_zerar")]
    pub zerar_as: String,
    /// Leva o stop para o preço de entrada quando o lucro (no fechamento do candle)
    /// atinge este múltiplo do risco inicial. 0 = desliga.
    #[serde(default)]
    pub breakeven_r: f64,
    /// Stop móvel: fica a este múltiplo do risco inicial atrás do fechamento. 0 = desliga.
    #[serde(default)]
    pub trailing_r: f64,
    /// Para de abrir posições no dia após N perdas seguidas. 0 = desliga.
    #[serde(default)]
    pub max_perdas_seguidas: u32,
    /// Só entra se a amplitude do dia até agora for ≥ este múltiplo do ATR. 0 = desliga.
    #[serde(default)]
    pub filtro_range_dia_atr: f64,
    /// Uso interno (walk-forward): não abre posições antes deste instante.
    #[serde(skip)]
    pub operar_a_partir_de: i64,
    /// Candles de espera após fechar uma operação.
    #[serde(default = "d_cool")]
    pub cooldown_candles: u32,
    /// Janelas sem novas entradas, formato "HH:MM-HH:MM" (ex.: Copom, payroll).
    #[serde(default)]
    pub janelas_bloqueadas: Vec<String>,
    /// Bloqueio automático por calendário econômico (exportado pelo EA).
    /// Minutos antes/depois de cada evento relevante sem novas entradas (0 e 0 = desliga).
    #[serde(default = "d_ev_antes")]
    pub evento_min_antes: u32,
    #[serde(default = "d_ev_depois")]
    pub evento_min_depois: u32,
    /// Importância mínima: 1 baixa, 2 moderada, 3 alta.
    #[serde(default = "d_ev_imp")]
    pub evento_importancia_min: u8,
    /// Países considerados (códigos do calendário do MT5: BR, US, EU, CN…).
    #[serde(default = "d_ev_paises")]
    pub evento_paises: Vec<String>,
    /// Arquivo opcional com o viés diário (gerado pela camada lenta, estilo TradingAgents).
    #[serde(default = "d_bias")]
    pub arquivo_vies: String,
}

#[derive(Debug, Clone, Deserialize)]
pub struct JevCfg {
    #[serde(default = "d_jev_url")]
    pub url: String,
    #[serde(default = "d_jev_model")]
    pub modelo: String,
    #[serde(default = "d_jev_env")]
    pub api_key_env: String,
    #[serde(default = "d_jev_timeout")]
    pub timeout_ms: u64,
    #[serde(default = "d_jev_cache")]
    pub cache: String,
    /// Horizonte (em minutos) da pergunta de direção.
    #[serde(default = "d_jev_horiz")]
    pub horizonte_min: u32,
}

#[derive(Debug, Clone, Deserialize)]
pub struct Ponte {
    /// Pasta compartilhada com o EA. Vazio = %APPDATA%\MetaQuotes\Terminal\Common\Files\jevbridge
    #[serde(default)]
    pub dir: String,
    #[serde(default = "d_poll")]
    pub poll_ms: u64,
    /// Segundos sem atualizar market.json para considerar o EA parado.
    #[serde(default = "d_stale")]
    pub max_idade_s: u64,
}

#[derive(Debug, Clone, Deserialize)]
pub struct Simulacao {
    #[serde(default = "d_hist")]
    pub historico_csv: String,
    #[serde(default = "d_mc")]
    pub monte_carlo_rodadas: usize,
    #[serde(default = "d_seed")]
    pub seed: u64,
    #[serde(default = "d_saida")]
    pub pasta_saida: String,
    /// Calendário econômico histórico exportado pelo EA (opcional).
    #[serde(default = "d_cal_csv")]
    pub calendario_csv: String,
    /// Pasta com o viés diário histórico (vies_AAAA-MM-DD.json) para o backtest.
    #[serde(default = "d_vies_hist")]
    pub pasta_vies_historico: String,
    /// Para arquivos de ticks: "last" (negócios), "bid" ou "mid".
    #[serde(default = "d_preco_tick")]
    pub preco_tick: String,
}

/// Premissas para estimar o custo de IA no relatório.
#[derive(Debug, Clone, Deserialize)]
#[serde(default)]
pub struct Custos {
    pub cambio_brl_usd: f64,
    /// Jev: US$ por milhão de tokens de entrada (saída é grátis).
    pub jev_usd_milhao_entrada: f64,
    /// LLMs da camada lenta (TradingAgents), US$ por milhão de tokens.
    pub llm_deep_usd_milhao_entrada: f64,
    pub llm_deep_usd_milhao_saida: f64,
    pub llm_quick_usd_milhao_entrada: f64,
    pub llm_quick_usd_milhao_saida: f64,
    /// Tokens estimados por execução do TradingAgents (confira no painel do OpenRouter).
    pub ta_tokens_deep_entrada: f64,
    pub ta_tokens_deep_saida: f64,
    pub ta_tokens_quick_entrada: f64,
    pub ta_tokens_quick_saida: f64,
    pub ta_execucoes_por_dia: f64,
    /// Custo fixo mensal de VPS/servidor em R$ (0 = roda no seu PC).
    pub vps_brl_mes: f64,
    /// Nomes só para o relatório (os modelos usados de fato ficam em camada_lenta/config_vies.toml).
    pub llm_deep_modelo: String,
    pub llm_quick_modelo: String,
}

impl Default for Custos {
    fn default() -> Self {
        Self {
            cambio_brl_usd: 5.14,
            jev_usd_milhao_entrada: 0.042,
            llm_deep_usd_milhao_entrada: 4.0,
            llm_deep_usd_milhao_saida: 20.0,
            llm_quick_usd_milhao_entrada: 0.75,
            llm_quick_usd_milhao_saida: 3.75,
            ta_tokens_deep_entrada: 40_000.0,
            ta_tokens_deep_saida: 6_000.0,
            ta_tokens_quick_entrada: 150_000.0,
            ta_tokens_quick_saida: 15_000.0,
            ta_execucoes_por_dia: 1.0,
            vps_brl_mes: 0.0,
            llm_deep_modelo: "anthropic/claude-opus-5.5".into(),
            llm_quick_modelo: "google/gemini-3.8-flash".into(),
        }
    }
}

fn d_max_contratos() -> u32 { 10 }
fn d_margem() -> f64 { 150.0 }
fn d_custo() -> f64 { 0.50 }
fn d_slip() -> f64 { 5.0 }
fn d_fonte() -> String { "config".into() }
fn d_ruina() -> f64 { 50.0 }
fn d_simbolo() -> String { "WIN$".into() }
fn d_valor_ponto() -> f64 { 0.20 }
fn d_tick() -> f64 { 5.0 }
fn d_tf() -> u32 { 1 }
fn d_preco_tick() -> String { "last".into() }
fn d_modo() -> String { "tendencia".into() }
fn d_decisor() -> String { "regras".into() }
fn d_stop_atr() -> f64 { 1.5 }
fn d_stop_min() -> f64 { 100.0 }
fn d_stop_max() -> f64 { 400.0 }
fn d_rr() -> f64 { 1.5 }
fn d_prob() -> f64 { 0.60 }
fn d_conv() -> f64 { 7.0 }
fn d_alinh() -> f64 { 0.70 }
fn d_max_trades() -> u32 { 6 }
fn d_inicio() -> String { "09:15".into() }
fn d_fim() -> String { "17:30".into() }
fn d_zerar() -> String { "17:50".into() }
fn d_cool() -> u32 { 3 }
fn d_ev_antes() -> u32 { 10 }
fn d_ev_depois() -> u32 { 15 }
fn d_ev_imp() -> u8 { 3 }
fn d_ev_paises() -> Vec<String> { vec!["BR".into(), "US".into()] }
fn d_cal_csv() -> String { "dados/calendario_historico.csv".into() }
fn d_vies_hist() -> String { "dados/vies_historico".into() }
fn d_bias() -> String { "dados/vies.json".into() }
fn d_jev_url() -> String { "https://openrouter.ai/api/alpha/decisions".into() }
fn d_jev_model() -> String { "typesafe/jev-1.13".into() }
fn d_jev_env() -> String { "OPENROUTER_API_KEY".into() }
fn d_jev_timeout() -> u64 { 2000 }
fn d_jev_cache() -> String { "dados/jev_cache.jsonl".into() }
fn d_jev_horiz() -> u32 { 15 }
fn d_poll() -> u64 { 200 }
fn d_stale() -> u64 { 180 }
fn d_hist() -> String { "dados/historico_WIN.csv".into() }
fn d_mc() -> usize { 2000 }
fn d_seed() -> u64 { 42 }
fn d_saida() -> String { "saida".into() }

impl Default for JevCfg {
    fn default() -> Self {
        Self {
            url: d_jev_url(),
            modelo: d_jev_model(),
            api_key_env: d_jev_env(),
            timeout_ms: d_jev_timeout(),
            cache: d_jev_cache(),
            horizonte_min: d_jev_horiz(),
        }
    }
}
impl Default for Ponte {
    fn default() -> Self {
        Self { dir: String::new(), poll_ms: d_poll(), max_idade_s: d_stale() }
    }
}
impl Default for Simulacao {
    fn default() -> Self {
        Self {
            historico_csv: d_hist(),
            monte_carlo_rodadas: d_mc(),
            seed: d_seed(),
            pasta_saida: d_saida(),
            preco_tick: d_preco_tick(),
            calendario_csv: d_cal_csv(),
            pasta_vies_historico: d_vies_hist(),
        }
    }
}

/// Converte "HH:MM" em minutos desde meia-noite.
pub fn hhmm(s: &str) -> Result<u32> {
    let (h, m) = s
        .trim()
        .split_once(':')
        .with_context(|| format!("horário inválido: {s}"))?;
    let h: u32 = h.parse()?;
    let m: u32 = m.parse()?;
    if h > 23 || m > 59 {
        bail!("horário inválido: {s}");
    }
    Ok(h * 60 + m)
}

impl Config {
    pub fn carregar(path: &Path) -> Result<Self> {
        let txt = std::fs::read_to_string(path)
            .with_context(|| format!("não achei {}", path.display()))?;
        let cfg: Config = toml::from_str(&txt).context("erro no config.toml")?;
        cfg.validar()?;
        Ok(cfg)
    }

    pub fn validar(&self) -> Result<()> {
        let c = &self.conta;
        if c.capital_inicial <= 0.0 {
            bail!("capital_inicial deve ser > 0");
        }
        if !(0.0 < c.risco_por_trade_pct && c.risco_por_trade_pct <= 10.0) {
            bail!("risco_por_trade_pct deve estar entre 0 e 10 (%)");
        }
        if let Some(p) = c.perda_diaria_max_pct {
            if !(0.0 < p && p <= 50.0) {
                bail!("perda_diaria_max_pct deve estar entre 0 e 50 (%)");
            }
        }
        if let Some(v) = c.perda_diaria_max_brl {
            if v <= 0.0 {
                bail!("perda_diaria_max_brl deve ser > 0");
            }
        }
        if !(1..=60).contains(&self.ativo.timeframe_min) {
            bail!("timeframe_min deve estar entre 1 e 60");
        }
        if !matches!(self.simulacao.preco_tick.as_str(), "last" | "bid" | "mid") {
            bail!("preco_tick deve ser last, bid ou mid");
        }
        if c.max_contratos == 0 {
            bail!("max_contratos deve ser >= 1");
        }
        match self.estrategia.decisor.as_str() {
            "regras" | "jev" | "jev_sombra" => {}
            o => bail!("decisor desconhecido: {o} (use regras, jev ou jev_sombra)"),
        }
        let e = &self.estrategia;
        if !matches!(e.modo_regras.as_str(), "tendencia" | "reversao" | "rompimento") {
            bail!("modo_regras deve ser tendencia, reversao ou rompimento");
        }
        hhmm(&e.inicio_entradas)?;
        hhmm(&e.fim_entradas)?;
        hhmm(&e.zerar_as)?;
        for j in &e.janelas_bloqueadas {
            let (a, b) = j.split_once('-').with_context(|| format!("janela inválida: {j}"))?;
            hhmm(a)?;
            hhmm(b)?;
        }
        if e.stop_min_pts > e.stop_max_pts {
            bail!("stop_min_pts > stop_max_pts");
        }
        Ok(())
    }

    /// Pasta da ponte com o EA.
    pub fn dir_ponte(&self) -> PathBuf {
        if !self.ponte.dir.trim().is_empty() {
            return PathBuf::from(self.ponte.dir.trim());
        }
        let base = std::env::var("APPDATA").unwrap_or_else(|_| ".".into());
        PathBuf::from(base)
            .join("MetaQuotes")
            .join("Terminal")
            .join("Common")
            .join("Files")
            .join("jevbridge")
    }
}
