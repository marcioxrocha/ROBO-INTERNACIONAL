//! Simulador do treinador offline (§6.11): reproduz barras exportadas do MT5, executa as
//! decisões do `Agente` na abertura da barra seguinte e resolve SL/TP nas barras M1.

use crate::agente::Agente;
use crate::arquivo::chave_valida;
use crate::config::{Config, N_CAMPOS, N_CAMPOS_69, N_CAMPOS_ANTIGO};
use crate::regime::Obs;
use crate::tabela::{COMPRADO, COMPRAR, FECHAR, SEM_POSICAO, VENDER, VENDIDO};
use std::fs::File;
use std::io::{BufRead, BufReader, Write};
use std::path::Path;

/// Barra fechada (preços bid) com os indicadores dessa barra.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Barra {
    pub tempo: i64,
    pub abertura: f64,
    pub maxima: f64,
    pub minima: f64,
    pub fechamento: f64,
    pub spread_pts: f64,
    pub ema_rapida: f64,
    pub ema_lenta: f64,
    pub adx: f64,
    pub atr: f64,
    pub natr_media: f64,
    pub rsi: f64,
    pub bb_sup: f64,
    pub bb_inf: f64,
}

impl Barra {
    pub fn obs(&self) -> Obs {
        Obs {
            ema_rapida: self.ema_rapida,
            ema_lenta: self.ema_lenta,
            fechamento: self.fechamento,
            adx: self.adx,
            atr: self.atr,
            natr_media: self.natr_media,
            rsi: self.rsi,
            bb_sup: self.bb_sup,
            bb_inf: self.bb_inf,
            dia: 0.0,
        }
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct BarraM1 {
    pub tempo: i64,
    pub abertura: f64,
    pub maxima: f64,
    pub minima: f64,
    pub fechamento: f64,
    pub spread_pts: f64,
}

#[derive(Clone)]
pub struct Dados {
    pub config: Config,
    pub ponto: f64,
    /// `SYMBOL_TRADE_STOPS_LEVEL` em pontos (`#stops=`; ausente → 0).
    pub stops_pts: f64,
    pub barras: Vec<Barra>,
    pub m1: Vec<BarraM1>,
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct ResumoEpoca {
    pub trades: u32,
    pub soma_r: f64,
    pub ganhos: u32,
    /// (tempo do fechamento, r_mult) de cada trade, na ordem em que fecharam.
    pub trades_r: Vec<(i64, f64)>,
}

impl Dados {
    /// Ignora custos em toda a simulação: spread zero nas barras e nas M1.
    pub fn zerar_spread(&mut self) {
        for b in self.barras.iter_mut() {
            b.spread_pts = 0.0;
        }
        for m in self.m1.iter_mut() {
            m.spread_pts = 0.0;
        }
    }

    /// Só as barras e M1 com `inicio <= tempo < fim`; config, ponto e stops iguais.
    pub fn recortar(&self, inicio: i64, fim: i64) -> Dados {
        Dados {
            config: self.config.clone(),
            ponto: self.ponto,
            stops_pts: self.stops_pts,
            barras: self.barras.iter().filter(|b| b.tempo >= inicio && b.tempo < fim).copied().collect(),
            m1: self.m1.iter().filter(|m| m.tempo >= inicio && m.tempo < fim).copied().collect(),
        }
    }
}

/// Métricas de uma época (um período, um cenário). `pct_dias_com_trade` e `acerto` em %.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Metricas {
    pub trades: u32,
    pub dias: u32,
    pub trades_por_dia: f64,
    pub pct_dias_com_trade: f64,
    pub soma_r: f64,
    pub pf: f64,
    pub acerto: f64,
    pub max_perdas_seguidas: u32,
}

fn dia_de(tempo: i64) -> i64 {
    tempo.div_euclid(86400)
}

/// `dias` = dias distintos das barras; um dia "com trade" é o do fechamento. `pf` = soma dos R
/// positivos / |soma dos R negativos| (`INFINITY` sem perdas, 0 sem trades).
pub fn metricas(r: &ResumoEpoca, d: &Dados) -> Metricas {
    let mut dias_barras: Vec<i64> = d.barras.iter().map(|b| dia_de(b.tempo)).collect();
    dias_barras.dedup(); // barras em ordem de tempo
    let dias = dias_barras.len() as u32;
    let mut dias_trade: Vec<i64> = r.trades_r.iter().map(|&(t, _)| dia_de(t)).collect();
    dias_trade.sort_unstable();
    dias_trade.dedup();
    let (mut ganho, mut perda, mut ganhos) = (0.0, 0.0, 0u32);
    let (mut seq, mut max_seq) = (0u32, 0u32);
    for &(_, x) in &r.trades_r {
        if x > 0.0 {
            ganho += x;
            ganhos += 1;
        } else if x < 0.0 {
            perda -= x;
        }
        if x < 0.0 {
            seq += 1;
            max_seq = max_seq.max(seq);
        } else {
            seq = 0;
        }
    }
    let n = r.trades_r.len() as u32;
    let pf = if n == 0 {
        0.0
    } else if perda > 0.0 {
        ganho / perda
    } else if ganho > 0.0 {
        f64::INFINITY
    } else {
        0.0
    };
    let por_dia = |x: f64| if dias > 0 { x / dias as f64 } else { 0.0 };
    Metricas {
        trades: n,
        dias,
        trades_por_dia: por_dia(n as f64),
        pct_dias_com_trade: por_dia(dias_trade.len() as f64) * 100.0,
        soma_r: r.trades_r.iter().map(|&(_, x)| x).sum(),
        pf,
        acerto: if n > 0 { ganhos as f64 / n as f64 * 100.0 } else { 0.0 },
        max_perdas_seguidas: max_seq,
    }
}

// ---------------------------------------------------------------- CSV

const COLUNAS_BARRAS: usize = 14;
const COLUNAS_M1: usize = 6;

/// Chama `f(numero_da_linha, linha)` para cada linha não vazia (sem `\r` e espaços nas pontas).
fn por_linha(caminho: &Path, mut f: impl FnMut(usize, &str) -> Result<(), String>) -> Result<(), String> {
    let arq = File::open(caminho).map_err(|e| format!("nao foi possivel abrir {}: {}", caminho.display(), e))?;
    let mut r = BufReader::with_capacity(1 << 16, arq);
    let mut linha = String::new();
    let mut n = 0usize;
    loop {
        linha.clear();
        let lidos = r
            .read_line(&mut linha)
            .map_err(|e| format!("{} linha {}: erro de leitura: {}", caminho.display(), n + 1, e))?;
        if lidos == 0 {
            return Ok(());
        }
        n += 1;
        // BOM UTF-8 no começo do arquivo (Bloco de Notas, alguns exportadores)
        let l = if n == 1 { linha.trim_start_matches('\u{feff}') } else { &linha };
        let l = l.trim();
        if !l.is_empty() {
            f(n, l)?;
        }
    }
}

/// Separa `l` em exatamente `v.len() + 1` colunas: tempo (inteiro) e os números em `v`.
fn colunas(l: &str, v: &mut [f64]) -> Result<i64, String> {
    let mut it = l.split(';');
    let t = it.next().unwrap_or("").trim();
    let tempo = t.parse::<i64>().map_err(|_| format!("tempo invalido: '{}'", t))?;
    let mut i = 0;
    for c in it {
        if i >= v.len() {
            return Err(format!("mais de {} colunas", v.len() + 1));
        }
        let c = c.trim();
        v[i] = c.parse::<f64>().map_err(|_| format!("numero invalido na coluna {}: '{}'", i + 2, c))?;
        i += 1;
    }
    if i < v.len() {
        return Err(format!("esperadas {} colunas, achadas {}", v.len() + 1, i + 1));
    }
    Ok(tempo)
}

fn finitos(v: &[f64]) -> Result<(), String> {
    match v.iter().position(|x| !x.is_finite()) {
        Some(i) => Err(format!("valor nao finito na coluna {}", i + 2)),
        None => Ok(()),
    }
}

/// Lê `<chave>_barras.csv` e `<chave>_m1.csv` de `pasta_csv` (formato da Task 11).
pub fn carregar(pasta_csv: &Path, chave: &str) -> Result<Dados, String> {
    if !chave_valida(chave) {
        return Err(format!("chave invalida: {}", chave));
    }
    let c_barras = pasta_csv.join(format!("{}_barras.csv", chave));
    let c_m1 = pasta_csv.join(format!("{}_m1.csv", chave));

    let mut config: Option<Config> = None;
    let mut ponto: Option<f64> = None;
    // CSV antigo, sem a linha #stops=: 0
    let mut stops = 0.0f64;
    let mut barras: Vec<Barra> = Vec::new();
    let nome = c_barras.display().to_string();
    por_linha(&c_barras, |n, l| {
        let erro = |m: String| format!("{} linha {}: {}", nome, n, m);
        if let Some(resto) = l.strip_prefix('#') {
            if let Some(v) = resto.strip_prefix("config=") {
                let mut vals = Vec::with_capacity(N_CAMPOS);
                for (i, x) in v.split(';').enumerate() {
                    let x = x.trim();
                    let f = x.parse::<f64>().ok().filter(|f| f.is_finite());
                    vals.push(f.ok_or_else(|| erro(format!("#config: valor {} invalido: '{}'", i + 1, x)))?);
                }
                let c = Config::de_slice(&vals)
                    .ok_or_else(|| erro(format!("#config precisa de {}, {} ou {} valores, tem {}", N_CAMPOS_ANTIGO, N_CAMPOS_69, N_CAMPOS, vals.len())))?;
                config = Some(c);
            } else if let Some(v) = resto.strip_prefix("ponto=") {
                let p = v.trim().parse::<f64>().ok().filter(|p| p.is_finite() && *p > 0.0);
                ponto = Some(p.ok_or_else(|| erro(format!("#ponto invalido: '{}'", v.trim())))?);
            } else if let Some(v) = resto.strip_prefix("stops=") {
                let s = v.trim().parse::<f64>().ok().filter(|s| s.is_finite() && *s >= 0.0);
                stops = s.ok_or_else(|| erro(format!("#stops invalido: '{}'", v.trim())))?;
            }
            return Ok(());
        }
        let mut v = [0.0; COLUNAS_BARRAS - 1];
        let tempo = colunas(l, &mut v).map_err(erro)?;
        // preços e spread precisam ser finitos; indicador NaN (início do histórico) vira obs inválida
        finitos(&v[..5]).map_err(erro)?;
        if let Some(ant) = barras.last() {
            if tempo <= ant.tempo {
                return Err(erro(format!("tempo {} fora de ordem (anterior {})", tempo, ant.tempo)));
            }
        }
        barras.push(Barra {
            tempo,
            abertura: v[0],
            maxima: v[1],
            minima: v[2],
            fechamento: v[3],
            spread_pts: v[4],
            ema_rapida: v[5],
            ema_lenta: v[6],
            adx: v[7],
            atr: v[8],
            natr_media: v[9],
            rsi: v[10],
            bb_sup: v[11],
            bb_inf: v[12],
        });
        Ok(())
    })?;
    let config = config.ok_or_else(|| format!("{}: falta a linha #config=", nome))?;
    let ponto = ponto.ok_or_else(|| format!("{}: falta a linha #ponto=", nome))?;
    if barras.len() < 2 {
        return Err(format!("{}: precisa de pelo menos 2 barras, tem {}", nome, barras.len()));
    }

    let mut m1: Vec<BarraM1> = Vec::new();
    let nome = c_m1.display().to_string();
    por_linha(&c_m1, |n, l| {
        if l.starts_with('#') {
            return Ok(());
        }
        let erro = |m: String| format!("{} linha {}: {}", nome, n, m);
        let mut v = [0.0; COLUNAS_M1 - 1];
        let tempo = colunas(l, &mut v).map_err(erro)?;
        finitos(&v).map_err(erro)?;
        if let Some(ant) = m1.last() {
            if tempo <= ant.tempo {
                return Err(erro(format!("tempo {} fora de ordem (anterior {})", tempo, ant.tempo)));
            }
        }
        m1.push(BarraM1 { tempo, abertura: v[0], maxima: v[1], minima: v[2], fechamento: v[3], spread_pts: v[4] });
        Ok(())
    })?;
    Ok(Dados { config, ponto, stops_pts: stops, barras, m1 })
}

/// Junta o histórico de várias pastas (cada uma lida como em `carregar`) numa série só, em ordem
/// de tempo. Todas precisam ter o mesmo hash de config e o mesmo ponto; `stops_pts` = o maior.
/// Tempo repetido entre pastas: fica a primeira ocorrência (pasta que veio antes na lista).
pub fn carregar_varias(pastas: &[&Path], chave: &str) -> Result<Dados, String> {
    let mut acc: Option<(Dados, String)> = None;
    for p in pastas {
        let d = carregar(p, chave)?;
        let nome = p.display().to_string();
        match acc.as_mut() {
            None => acc = Some((d, nome)),
            Some((a, nome_a)) => {
                if a.config.hash() != d.config.hash() {
                    return Err(format!("#config diferente entre {} e {}", nome_a, nome));
                }
                if a.ponto != d.ponto {
                    return Err(format!("#ponto diferente entre {} ({}) e {} ({})", nome_a, a.ponto, nome, d.ponto));
                }
                a.stops_pts = a.stops_pts.max(d.stops_pts);
                a.barras.extend(d.barras);
                a.m1.extend(d.m1);
            }
        }
    }
    let (mut dd, _) = acc.ok_or_else(|| "nenhuma pasta de CSV informada".to_string())?;
    // ordenação estável: em empate, a ocorrência da pasta anterior fica na frente e a repetida cai
    dd.barras.sort_by_key(|b| b.tempo);
    dd.barras.dedup_by_key(|b| b.tempo);
    dd.m1.sort_by_key(|m| m.tempo);
    dd.m1.dedup_by_key(|m| m.tempo);
    Ok(dd)
}

// ---------------------------------------------------------------- simulação

#[derive(Clone, Copy)]
struct Posicao {
    lado: u8,
    entrada: f64,
    sl: f64,
    tp: f64,
}

/// Trade fechado, a informar ao agente na barra seguinte.
#[derive(Clone, Copy)]
struct Fechado {
    pts: f64,
    risco: f64,
    tempo: i64,
}

impl Posicao {
    fn fechar(&self, saida: f64, ponto: f64, tempo: i64) -> Fechado {
        let pts = if self.lado == COMPRADO { (saida - self.entrada) / ponto } else { (self.entrada - saida) / ponto };
        Fechado { pts, risco: (self.entrada - self.sl).abs() / ponto, tempo }
    }

    /// Preço de saída se SL ou TP foi tocado (SL checado antes). Preços bid; a venda sai no ask.
    /// Se a barra já abre além do SL (gap), sai na abertura, pior que o SL (pessimista, como o
    /// Testador). O TP sai sempre exatamente no TP (sem deslizamento a favor).
    fn tocou(&self, abertura: f64, maxima: f64, minima: f64, spread: f64) -> Option<f64> {
        if self.lado == COMPRADO {
            if minima <= self.sl {
                return Some(abertura.min(self.sl));
            }
            if maxima >= self.tp {
                return Some(self.tp);
            }
        } else {
            if maxima + spread >= self.sl {
                return Some((abertura + spread).max(self.sl));
            }
            if minima + spread <= self.tp {
                return Some(self.tp);
            }
        }
        None
    }
}

/// Mesma regra da EA (`QlAbrirPosicao`), em pontos: SL maior que o spread da barra e SL/TP pelo
/// menos no stops level. Senão a ordem seria recusada ("invalid stops") e nada abre.
fn stops_validos(dist_sl_pts: f64, dist_tp_pts: f64, spread_pts: f64, stops_pts: f64) -> bool {
    dist_sl_pts > spread_pts && dist_sl_pts >= stops_pts && dist_tp_pts >= stops_pts
}

fn informar(ag: &mut Agente, f: Fechado, r: &mut ResumoEpoca) {
    let r_mult = if f.risco > 0.0 { f.pts / f.risco } else { 0.0 };
    let r_mult = if r_mult.is_finite() { r_mult } else { 0.0 };
    // em Treino/Avaliar não grava nada aqui, então não há erro de E/S a tratar
    let _ = ag.trade_fechado(f.pts, f.risco, r_mult, 0.0, f.tempo);
    r.trades += 1;
    r.soma_r += r_mult;
    r.trades_r.push((f.tempo, r_mult));
    if r_mult > 0.0 {
        r.ganhos += 1;
    }
}

/// Uma passada pelas barras (§6.11). Na barra `k`: informa o trade fechado em `k−1`, decide com a
/// observação de `k−1`, executa na abertura de `k` (entrada recusada pelos stops → "manter", ver
/// `stops_validos`) e resolve SL/TP nas M1 de `k`. No fim fecha a
/// posição no último fechamento, credita o último passo e encerra o episódio. Não grava: quem
/// chama faz `salvar()`. Erro ao escrever o log de decisões: para de logar, termina a época (o
/// agente fica consistente) e devolve o primeiro erro.
pub fn rodar_epoca(ag: &mut Agente, d: &Dados, log_decisoes: Option<&mut dyn Write>) -> std::io::Result<ResumoEpoca> {
    rodar_epoca_ponderada(ag, d, &|_| 1.0, log_decisoes)
}

/// Como `rodar_epoca`, mas antes de cada `decidir` pede `peso(tempo da barra em que se decide)` e o
/// passa ao agente (`definir_peso_aprendizado`). Esse `decidir` credita o passo ANTERIOR (decidido na
/// barra anterior): o peso vale, portanto, no momento do crédito, pelo tempo da barra que credita, e
/// a atualização do Q usa `alfa * peso`. O passo final (crédito do último passo) usa o tempo da
/// última barra. Ao terminar o peso do agente volta a 1.
pub fn rodar_epoca_ponderada(
    ag: &mut Agente,
    d: &Dados,
    peso: &dyn Fn(i64) -> f64,
    mut log_decisoes: Option<&mut dyn Write>,
) -> std::io::Result<ResumoEpoca> {
    let mut res = ResumoEpoca::default();
    let n = d.barras.len();
    if n == 0 {
        ag.fim_de_episodio();
        return Ok(res);
    }
    let (c, ponto) = (&d.config, d.ponto);
    let mut pos: Option<Posicao> = None;
    let mut pendente: Option<Fechado> = None;
    // primeira M1 ainda não usada; avança sempre para a frente
    let mut j = 0usize;
    let mut erro_log: Option<std::io::Error> = None;

    for k in 1..n {
        let bar = &d.barras[k];
        if let Some(f) = pendente.take() {
            informar(ag, f, &mut res);
        }
        // observação da barra fechada; `dia` é o da barra em que se decide
        let mut obs = d.barras[k - 1].obs();
        obs.dia = dia_de(bar.tempo) as f64;
        let lado = pos.map_or(SEM_POSICAO, |p| p.lado);
        ag.definir_peso_aprendizado(peso(bar.tempo));
        let dec = ag.decidir(&obs, lado);
        if erro_log.is_none() {
            if let Some(w) = log_decisoes.as_mut() {
                let r = writeln!(w, "{};{};{};{};{}", bar.tempo, lado, dec.estado as i64, dec.acao as i64, dec.exploracao as i64);
                // guarda o primeiro erro e para de logar; a época vai até o fim para o agente ficar consistente
                erro_log = r.err();
            }
        }

        // execução na abertura de k
        let spread = bar.spread_pts * ponto;
        let dist_sl = dec.mult_sl * c.k_sl * obs.atr;
        let dist_tp = dec.mult_tp * c.k_tp * obs.atr;
        let entrada = matches!((dec.acao as u8, pos), (COMPRAR, None) | (VENDER, None));
        // a corretora recusa ("invalid stops") e a EA não envia: SL dentro do spread ou SL/TP
        // abaixo do stops level → não abre e o passo vira "manter", como a EA faz
        let recusada = entrada && !stops_validos(dist_sl / ponto, dist_tp / ponto, bar.spread_pts, d.stops_pts);
        if recusada {
            ag.acao_nao_executada();
        }
        match (dec.acao as u8, pos) {
            _ if recusada => {}
            (COMPRAR, None) => {
                let e = bar.abertura + spread;
                pos = Some(Posicao { lado: COMPRADO, entrada: e, sl: e - dist_sl, tp: e + dist_tp });
            }
            (VENDER, None) => {
                let e = bar.abertura;
                pos = Some(Posicao { lado: VENDIDO, entrada: e, sl: e + dist_sl, tp: e - dist_tp });
            }
            (FECHAR, Some(p)) => {
                let saida = if p.lado == COMPRADO { bar.abertura } else { bar.abertura + spread };
                pendente = Some(p.fechar(saida, ponto, bar.tempo));
                pos = None;
            }
            _ => {}
        }

        // M1 da barra k: tempo em [t(k), t(k+1)); na última, até o fim
        j += d.m1[j..].partition_point(|m| m.tempo < bar.tempo);
        let fim = if k + 1 < n { j + d.m1[j..].partition_point(|m| m.tempo < d.barras[k + 1].tempo) } else { d.m1.len() };
        if let Some(p) = pos {
            let saida = if j < fim {
                d.m1[j..fim]
                    .iter()
                    .find_map(|m| p.tocou(m.abertura, m.maxima, m.minima, m.spread_pts * ponto).map(|px| (px, m.tempo)))
            } else {
                p.tocou(bar.abertura, bar.maxima, bar.minima, spread).map(|px| (px, bar.tempo))
            };
            if let Some((px, t)) = saida {
                pendente = Some(p.fechar(px, ponto, t));
                pos = None;
            }
        }
        j = fim;
    }

    // fim da época
    let ult = &d.barras[n - 1];
    if let Some(f) = pendente.take() {
        informar(ag, f, &mut res);
    }
    if let Some(p) = pos.take() {
        // venda sai no ask, como nas outras saídas
        let saida = if p.lado == COMPRADO { ult.fechamento } else { ult.fechamento + ult.spread_pts * ponto };
        informar(ag, p.fechar(saida, ponto, ult.tempo), &mut res);
    }
    // credita a recompensa ao último passo; a ação escolhida é descartada
    let mut obs_ult = ult.obs();
    obs_ult.dia = dia_de(ult.tempo) as f64;
    ag.definir_peso_aprendizado(peso(ult.tempo));
    let _ = ag.decidir(&obs_ult, SEM_POSICAO);
    ag.fim_de_episodio();
    // nenhum peso velho vaza para um `decidir` direto depois
    ag.definir_peso_aprendizado(1.0);
    match erro_log {
        Some(e) => Err(e),
        None => Ok(res),
    }
}

#[cfg(test)]
mod testes {
    use super::*;
    use crate::agente::{abrir, Ambiente};
    use crate::arquivo::{caminho_fonte, gravar_atomico, ler, serializar};
    use crate::fonte::{EstadoFonte, Fonte, TradeLog};
    use crate::regime::estado;
    use crate::tabela::{Tabela, COMPRAR, FECHAR, MANTER, VENDER};
    use std::path::PathBuf;

    const K: &str = "BTCUSD_M15_T9";

    fn pasta(nome: &str) -> PathBuf {
        let p = std::env::temp_dir().join(format!("qlearn_t9_{}_{}", nome, std::process::id()));
        let _ = std::fs::remove_dir_all(&p);
        std::fs::create_dir_all(&p).unwrap();
        p
    }

    /// ε zerado; SL = 1·ATR e TP = 2·ATR em todos os regimes (o regime deixa de importar).
    fn cfg() -> Config {
        Config { eps_ini: 0.0, eps_min: 0.0, mult_sl: [1.0; 10], mult_tp: [1.0; 10], ..Config::default() }
    }

    /// Barra com indicadores válidos e ATR 1.
    fn b(tempo: i64, o: f64, h: f64, l: f64, c: f64, spread: f64) -> Barra {
        Barra {
            tempo,
            abertura: o,
            maxima: h,
            minima: l,
            fechamento: c,
            spread_pts: spread,
            ema_rapida: 100.0,
            ema_lenta: 100.0,
            adx: 22.0,
            atr: 1.0,
            natr_media: 1.0,
            rsi: 50.0,
            bb_sup: 110.0,
            bb_inf: 90.0,
        }
    }

    fn m(tempo: i64, o: f64, h: f64, l: f64, c: f64, spread: f64) -> BarraM1 {
        BarraM1 { tempo, abertura: o, maxima: h, minima: l, fechamento: c, spread_pts: spread }
    }

    /// ponto 0,25: preços em quartos são exatos.
    fn dados(barras: Vec<Barra>, m1: Vec<BarraM1>) -> Dados {
        Dados { config: cfg(), ponto: 0.25, stops_pts: 0.0, barras, m1 }
    }

    /// Agente em Treino com a tabela backtest pré-carregada: `forcar` liga Q = 10 nas ações
    /// `(lado, acao)` em todos os estados.
    fn agente(d: &Path, forcar: &[(u8, u8)]) -> Agente {
        agente_cfg(d, forcar, cfg())
    }

    fn agente_cfg(d: &Path, forcar: &[(u8, u8)], c: Config) -> Agente {
        let mut e = EstadoFonte::novo(Fonte::Backtest, c.hash(), K, 7);
        let mut t = Tabela::nova();
        for &(l, a) in forcar {
            for s in 0..100 {
                t.q[l as usize][s][a as usize] = 10.0;
            }
        }
        e.tabela = t;
        gravar_atomico(&caminho_fonte(d, K, Fonte::Backtest), &serializar(&e)).unwrap();
        abrir(d, d, K, Ambiente::Treino, c).unwrap()
    }

    fn salvo(ag: &mut Agente, d: &Path) -> EstadoFonte {
        ag.salvar().unwrap();
        ler(&caminho_fonte(d, K, Fonte::Backtest)).unwrap()
    }

    fn confere(t: &TradeLog, tempo: i64, pts: f64, r: f64) {
        assert_eq!(t.tempo, tempo, "tempo {:?}", t);
        assert!((t.pts - pts).abs() < 1e-9, "pts {:?}", t);
        assert!((t.r_mult - r).abs() < 1e-9, "r {:?}", t);
        // `dinheiro` recebe o r_mult
        assert!((t.dinheiro - r).abs() < 1e-9, "dinheiro {:?}", t);
    }

    #[test]
    fn obs_vem_da_barra() {
        let x = b(0, 1.0, 2.0, 0.5, 1.5, 3.0);
        let o = x.obs();
        assert_eq!(o.fechamento, 1.5);
        assert_eq!(o.atr, 1.0);
        assert_eq!(o.rsi, 50.0);
        assert!(o.valida());
    }

    #[test]
    fn compra_sl_antes_do_tp_na_mesma_m1() {
        let d = pasta("sl_antes_tp");
        let mut ag = agente(&d, &[(0, COMPRAR), (1, MANTER)]);
        // entrada 100 + 2·0,25 = 100,5; SL 99,5; TP 102,5; a mesma M1 toca os dois
        let dd = dados(
            vec![b(0, 100.0, 100.0, 100.0, 100.0, 2.0), b(900, 100.0, 103.0, 99.0, 100.0, 2.0)],
            vec![m(900, 100.0, 103.0, 99.0, 100.0, 2.0)],
        );
        let mut log: Vec<u8> = Vec::new();
        let r = rodar_epoca(&mut ag, &dd, Some(&mut log)).unwrap();
        assert_eq!((r.trades, r.soma_r, r.ganhos), (1, -1.0, 0));
        let e = salvo(&mut ag, &d);
        assert_eq!(e.log.len(), 1);
        confere(&e.log[0], 900, -4.0, -1.0);
        assert_eq!(e.log[0].pts, -4.0); // resultado = −risco
        let s = estado(&dd.barras[0].obs(), &dd.config);
        assert_eq!(String::from_utf8(log).unwrap(), format!("900;0;{};1;0\n", s));
        drop(ag);
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn venda_usa_ask_no_sl() {
        // venda em 100 (bid); SL 101; TP 98
        let d = pasta("venda_ask_sl");
        let mut ag = agente(&d, &[(0, VENDER), (2, MANTER)]);
        // máxima bid 100,5 < SL, mas ask = 100,5 + 2·0,25 = 101 ≥ SL
        let dd = dados(
            vec![b(0, 100.0, 100.0, 100.0, 100.0, 2.0), b(900, 100.0, 100.5, 99.0, 100.0, 2.0)],
            vec![m(960, 100.0, 100.5, 99.0, 100.0, 2.0)],
        );
        let r = rodar_epoca(&mut ag, &dd, None).unwrap();
        assert_eq!(r.trades, 1);
        let e = salvo(&mut ag, &d);
        confere(&e.log[0], 960, -4.0, -1.0);
        drop(ag);
        let _ = std::fs::remove_dir_all(&d);

        // TP também pelo ask: mínima bid 97,75 → ask 98,25 > TP; só a M1 seguinte (97,5 → 98) sai
        let d = pasta("venda_ask_tp");
        let mut ag = agente(&d, &[(0, VENDER), (2, MANTER)]);
        let dd = dados(
            vec![b(0, 100.0, 100.0, 100.0, 100.0, 2.0), b(900, 100.0, 100.0, 97.5, 98.0, 2.0)],
            vec![m(900, 100.0, 100.0, 97.75, 98.0, 2.0), m(960, 98.0, 98.0, 97.5, 98.0, 2.0)],
        );
        rodar_epoca(&mut ag, &dd, None).unwrap();
        let e = salvo(&mut ag, &d);
        assert_eq!(e.log.len(), 1);
        confere(&e.log[0], 960, 8.0, 2.0);
        drop(ag);
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn sem_m1_usa_barra() {
        let d = pasta("sem_m1");
        let mut ag = agente(&d, &[(0, COMPRAR), (1, MANTER)]);
        // M1 só nas barras 0 e 2 (ambas furariam o SL); a barra 1 usa a própria OHLC → TP 102,5
        let dd = dados(
            vec![
                b(0, 100.0, 100.0, 100.0, 100.0, 2.0),
                b(900, 100.0, 103.0, 99.75, 100.0, 2.0),
                b(1800, 100.0, 100.0, 50.0, 100.0, 2.0),
            ],
            vec![m(0, 100.0, 100.0, 50.0, 100.0, 2.0), m(1800, 100.0, 100.0, 50.0, 100.0, 2.0)],
        );
        let r = rodar_epoca(&mut ag, &dd, None).unwrap();
        assert_eq!((r.trades, r.soma_r, r.ganhos), (2, 1.0, 1));
        let e = salvo(&mut ag, &d);
        confere(&e.log[0], 900, 8.0, 2.0);
        // recompra na barra 2, cuja M1 fura o SL
        confere(&e.log[1], 1800, -4.0, -1.0);
        drop(ag);
        let _ = std::fs::remove_dir_all(&d);

        // barra sem M1 que toca SL e TP: SL primeiro (pessimista)
        let d = pasta("sem_m1_pess");
        let mut ag = agente(&d, &[(0, COMPRAR), (1, MANTER)]);
        let dd = dados(
            vec![b(0, 100.0, 100.0, 100.0, 100.0, 2.0), b(900, 100.0, 103.0, 99.0, 100.0, 2.0)],
            vec![],
        );
        rodar_epoca(&mut ag, &dd, None).unwrap();
        let e = salvo(&mut ag, &d);
        confere(&e.log[0], 900, -4.0, -1.0);
        drop(ag);
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn fechar_na_abertura_seguinte() {
        // compra em 100,5; fecha na abertura da barra 2 pelo bid (101)
        let d = pasta("fechar_compra");
        let mut ag = agente(&d, &[(0, COMPRAR), (1, FECHAR)]);
        let dd = dados(
            vec![
                b(0, 100.0, 100.0, 100.0, 100.0, 2.0),
                b(900, 100.0, 100.25, 99.75, 100.0, 2.0),
                b(1800, 101.0, 101.0, 101.0, 101.0, 4.0),
            ],
            vec![m(900, 100.0, 100.25, 99.75, 100.0, 2.0)],
        );
        let r = rodar_epoca(&mut ag, &dd, None).unwrap();
        assert_eq!((r.trades, r.soma_r, r.ganhos), (1, 0.5, 1));
        let e = salvo(&mut ag, &d);
        confere(&e.log[0], 1800, 2.0, 0.5);
        drop(ag);
        let _ = std::fs::remove_dir_all(&d);

        // venda em 100; fecha na abertura da barra 2 pelo ask: 98,5 + 2·0,25 = 99
        let d = pasta("fechar_venda");
        let mut ag = agente(&d, &[(0, VENDER), (2, FECHAR)]);
        let dd = dados(
            vec![
                b(0, 100.0, 100.0, 100.0, 100.0, 2.0),
                b(900, 100.0, 100.25, 99.75, 100.0, 2.0),
                b(1800, 98.5, 98.5, 98.5, 98.5, 2.0),
            ],
            vec![m(900, 100.0, 100.25, 99.75, 100.0, 2.0)],
        );
        rodar_epoca(&mut ag, &dd, None).unwrap();
        let e = salvo(&mut ag, &d);
        assert_eq!(e.log.len(), 1);
        confere(&e.log[0], 1800, 4.0, 1.0);
        drop(ag);
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn fim_de_epoca_fecha_posicao() {
        let d = pasta("fim_epoca");
        let mut ag = agente(&d, &[(0, COMPRAR), (1, MANTER)]);
        // compra em 100,5 sem tocar SL/TP; fecha no último fechamento (100,25)
        let dd = dados(
            vec![b(0, 100.0, 100.0, 100.0, 100.0, 2.0), b(900, 100.0, 100.25, 99.75, 100.25, 2.0)],
            vec![m(900, 100.0, 100.25, 99.75, 100.25, 2.0)],
        );
        let r = rodar_epoca(&mut ag, &dd, None).unwrap();
        assert_eq!(r.trades, 1);
        let e = salvo(&mut ag, &d);
        assert_eq!(e.episodios_offline, 1);
        confere(&e.log[0], 900, -1.0, -0.25);
        // a recompensa do último trade foi creditada ao passo (lado 0, estado da barra 0, comprar)
        let s0 = estado(&dd.barras[0].obs(), &dd.config) as usize;
        assert_eq!(e.tabela.n[0][s0][COMPRAR as usize], 1);
        assert!(e.tabela.q[0][s0][COMPRAR as usize] < 10.0);

        // a época seguinte começa sem passo pendente: só mais um crédito
        let r2 = rodar_epoca(&mut ag, &dd, None).unwrap();
        assert_eq!(r2.trades, 1);
        let e = salvo(&mut ag, &d);
        assert_eq!(e.tabela.n[0][s0][COMPRAR as usize], 2);
        assert_eq!(e.episodios_offline, 2);
        drop(ag);
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn epoca_vazia_nao_quebra() {
        let d = pasta("vazia");
        let mut ag = agente(&d, &[(0, COMPRAR)]);
        assert_eq!(rodar_epoca(&mut ag, &dados(vec![], vec![]), None).unwrap(), ResumoEpoca::default());
        let um = dados(vec![b(0, 100.0, 100.0, 100.0, 100.0, 2.0)], vec![]);
        assert_eq!(rodar_epoca(&mut ag, &um, None).unwrap().trades, 0);
        drop(ag);
        let _ = std::fs::remove_dir_all(&d);
    }

    /// Roda uma época com as ações forçadas e devolve o log de trades gravado.
    fn cenario(nome: &str, forcar: &[(u8, u8)], barras: Vec<Barra>, m1: Vec<BarraM1>) -> Vec<TradeLog> {
        let d = pasta(nome);
        let mut ag = agente(&d, forcar);
        rodar_epoca(&mut ag, &dados(barras, m1), None).unwrap();
        let e = salvo(&mut ag, &d);
        drop(ag);
        let _ = std::fs::remove_dir_all(&d);
        e.log
    }

    #[test]
    fn usa_barra_fechada_e_spread_da_barra_atual() {
        // barra 0: ATR 1, RSI 50, spread 2; barra 1: ATR 2, RSI 85, spread 3
        let b0 = b(0, 100.0, 100.0, 100.0, 100.0, 2.0);
        let b1 = Barra { atr: 2.0, rsi: 85.0, ..b(900, 100.0, 101.75, 100.0, 101.75, 3.0) };
        let c = cfg();
        let (s0, s1) = (estado(&b0.obs(), &c), estado(&b1.obs(), &c));
        assert_ne!(s0, s1);
        let d = pasta("look_ahead");
        let mut ag = agente(&d, &[(0, COMPRAR), (1, MANTER)]);
        let mut log: Vec<u8> = Vec::new();
        let dd = dados(vec![b0, b1], vec![m(900, 100.0, 101.75, 100.0, 101.75, 3.0)]);
        rodar_epoca(&mut ag, &dd, Some(&mut log)).unwrap();
        // o estado logado é o da barra fechada (0), não o da barra que abre (1)
        assert_eq!(String::from_utf8(log).unwrap(), format!("900;0;{};1;0\n", s0));
        let e = salvo(&mut ag, &d);
        assert_eq!(e.log.len(), 1);
        // entrada = 100 + 3·0,25 = 100,75 (spread da barra 1; com o da barra 0 seria 100,5 → 5 pts);
        // SL = 100,75 − 1·ATR(barra 0) = 99,75 → risco 4 pts (com o ATR da barra 1 seriam 8 → r 0,5);
        // fecha no fim em 101,75 → +4 pts, r = 1
        confere(&e.log[0], 900, 4.0, 1.0);
        drop(ag);
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn sl_com_gap_preenche_na_abertura() {
        let b0 = b(0, 100.0, 100.0, 100.0, 100.0, 2.0);
        let quieta = m(900, 100.0, 100.25, 99.75, 100.0, 2.0);
        let compra = [(0, COMPRAR), (1, MANTER)];
        let venda = [(0, VENDER), (2, MANTER)];

        // compra em 100,5, SL 99,5: a M1 abre em 99 (abaixo do SL) → sai em 99, não em 99,5
        let log = cenario(
            "gap_compra",
            &compra,
            vec![b0, b(900, 100.0, 100.25, 98.75, 99.0, 2.0)],
            vec![quieta, m(960, 99.0, 99.0, 98.75, 99.0, 2.0)],
        );
        confere(&log[0], 960, -6.0, -1.5);

        // venda em 100, SL 101: a M1 abre com ask 101,25 + 0,5 = 101,75 → sai em 101,75
        let log = cenario(
            "gap_venda",
            &venda,
            vec![b0, b(900, 100.0, 101.5, 99.75, 101.5, 2.0)],
            vec![quieta, m(960, 101.25, 101.5, 101.25, 101.5, 2.0)],
        );
        confere(&log[0], 960, -7.0, -1.75);

        // barra sem M1 (a barra 2) abrindo além do SL: mesma regra com a abertura da barra
        let log = cenario(
            "gap_compra_barra",
            &compra,
            vec![b0, b(900, 100.0, 100.25, 99.75, 100.0, 2.0), b(1800, 99.0, 99.0, 98.5, 99.0, 2.0)],
            vec![quieta],
        );
        confere(&log[0], 1800, -6.0, -1.5);
        let log = cenario(
            "gap_venda_barra",
            &venda,
            vec![b0, b(900, 100.0, 100.25, 99.75, 100.0, 2.0), b(1800, 101.25, 101.5, 101.0, 101.25, 2.0)],
            vec![quieta],
        );
        confere(&log[0], 1800, -7.0, -1.75);

        // TP com gap a favor: sai exatamente no TP (102,5), sem deslizamento positivo
        let log = cenario(
            "gap_tp",
            &compra,
            vec![b0, b(900, 100.0, 103.5, 99.75, 103.0, 2.0)],
            vec![quieta, m(960, 103.0, 103.5, 103.0, 103.0, 2.0)],
        );
        confere(&log[0], 960, 8.0, 2.0);
    }

    /// Roda uma época com compra forçada e devolve (resumo, tabela salva, estado da barra 0).
    fn compra_recusada(nome: &str, dd: &Dados) -> (ResumoEpoca, EstadoFonte, usize) {
        let d = pasta(nome);
        let mut ag = agente(&d, &[(0, COMPRAR), (1, MANTER)]);
        let r = rodar_epoca(&mut ag, dd, None).unwrap();
        let e = salvo(&mut ag, &d);
        drop(ag);
        let _ = std::fs::remove_dir_all(&d);
        (r, e, estado(&dd.barras[0].obs(), &dd.config) as usize)
    }

    #[test]
    fn sl_menor_que_spread_nao_abre() {
        // SL = 1·ATR = 1 = 4 pts; a barra 1 abre com spread 4 pts (SL <= spread): a corretora
        // recusaria ("invalid stops"). Sem a regra, a compra entraria em 101 com SL 100 e a M1
        // furaria o SL: perda de 1R no ato.
        let barras = vec![b(0, 100.0, 100.0, 100.0, 100.0, 2.0), b(900, 100.0, 100.0, 99.0, 99.0, 4.0)];
        let m1 = vec![m(900, 100.0, 100.0, 99.0, 99.0, 4.0)];
        let (r, e, s0) = compra_recusada("sl_spread", &dados(barras.clone(), m1.clone()));
        assert_eq!(r, ResumoEpoca::default(), "nenhum trade");
        assert!(e.log.is_empty());
        // o passo pendente virou MANTER (igual à EA com ql_acao_nao_executada)
        assert_eq!(e.tabela.n[0][s0][COMPRAR as usize], 0);
        assert_eq!(e.tabela.n[0][s0][MANTER as usize], 1);
        assert_eq!(e.tabela.q[0][s0][COMPRAR as usize], 10.0);

        // spread 3 pts < SL 4 pts: abre normalmente
        let mut b1 = barras.clone();
        b1[1].spread_pts = 3.0;
        let (r, _, _) = compra_recusada("sl_spread_ok", &dados(b1, m1.clone()));
        assert_eq!(r.trades, 1);

        // stops level 5 pts > SL 4 pts: não abre
        let mut dd = dados(barras.clone(), m1.clone());
        dd.barras[1].spread_pts = 2.0;
        dd.stops_pts = 5.0;
        let (r, e, s0) = compra_recusada("sl_stops", &dd);
        assert_eq!(r.trades, 0);
        assert_eq!(e.tabela.n[0][s0][MANTER as usize], 1);

        // TP (k_tp 0,5 → 2 pts) abaixo do stops level 3 pts, SL 4 pts ok: não abre
        let mut dd = dados(barras.clone(), m1.clone());
        dd.barras[1].spread_pts = 2.0;
        dd.stops_pts = 3.0;
        dd.config.k_tp = 0.5;
        let (r, _, _) = compra_recusada("tp_stops", &dd);
        assert_eq!(r.trades, 0);

        // stops level igual ao SL (4): abre (a regra é dist < stops)
        let mut dd = dados(barras, m1);
        dd.barras[1].spread_pts = 2.0;
        dd.stops_pts = 4.0;
        let (r, _, _) = compra_recusada("sl_stops_igual", &dd);
        assert_eq!(r.trades, 1);
    }

    struct Falho;

    impl Write for Falho {
        fn write(&mut self, _: &[u8]) -> std::io::Result<usize> {
            Err(std::io::Error::other("disco cheio"))
        }
        fn flush(&mut self) -> std::io::Result<()> {
            Ok(())
        }
    }

    #[test]
    fn erro_no_log_de_decisoes_e_devolvido() {
        let d = pasta("log_erro");
        let mut ag = agente(&d, &[(0, COMPRAR), (1, MANTER)]);
        let dd = dados(
            vec![b(0, 100.0, 100.0, 100.0, 100.0, 2.0), b(900, 100.0, 100.25, 99.75, 100.25, 2.0)],
            vec![],
        );
        let e = rodar_epoca(&mut ag, &dd, Some(&mut Falho)).unwrap_err();
        assert!(e.to_string().contains("disco cheio"), "{}", e);
        // a época foi até o fim (o episódio fechou): a seguinte começa limpa
        assert_eq!(rodar_epoca(&mut ag, &dd, None).unwrap().trades, 1);
        let e = salvo(&mut ag, &d);
        let s0 = estado(&dd.barras[0].obs(), &dd.config) as usize;
        assert_eq!(e.tabela.n[0][s0][COMPRAR as usize], 2);
        drop(ag);
        let _ = std::fs::remove_dir_all(&d);
    }

    // ---- carregar ----

    fn cabecalho(c: &Config) -> String {
        let v: Vec<String> = c.para_vec().iter().map(|x| format!("{}", x)).collect();
        format!("#config={}\n#ponto=0.25\n", v.join(";"))
    }

    const L1: &str = "900;100;101;99;100.5;2;100;100;22;1;1;50;110;90\n";
    const L2: &str = "1800;100.5;101;99;100;3;100;100;22;1;1;nan;110;90\n";

    fn escreve(d: &Path, barras: &str, m1: &str) {
        std::fs::write(d.join(format!("{}_barras.csv", K)), barras).unwrap();
        std::fs::write(d.join(format!("{}_m1.csv", K)), m1).unwrap();
    }

    #[test]
    fn csv_com_bom_carrega() {
        let d = pasta("bom");
        let c = Config { adx_tendencia: 26.0, ..Config::default() };
        escreve(&d, &format!("\u{feff}{}{}{}", cabecalho(&c), L1, L2), "\u{feff}900;100;101;99;100.5;2\n");
        let dd = carregar(&d, K).unwrap();
        assert_eq!(dd.config.hash(), c.hash());
        assert_eq!(dd.barras.len(), 2);
        assert_eq!(dd.m1, vec![m(900, 100.0, 101.0, 99.0, 100.5, 2.0)]);
        // BOM só vale no começo do arquivo
        escreve(&d, &format!("{}{}\u{feff}{}", cabecalho(&c), L1, L2), "900;100;101;99;100.5;2\n");
        let e = carregar(&d, K).err().unwrap_or_default();
        assert!(e.contains("linha 4"), "{}", e);
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn carregar_le_csv() {
        let d = pasta("carregar_ok");
        let c = Config { adx_tendencia: 26.0, ..Config::default() };
        escreve(&d, &format!("{}\n{}\r\n{}", cabecalho(&c), L1, L2), "900;100;101;99;100.5;2\n960;100.5;101;99;100;3\n");
        let dd = carregar(&d, K).unwrap();
        assert_eq!(dd.config.hash(), c.hash());
        assert_eq!(dd.config.adx_tendencia, 26.0);
        assert_eq!(dd.ponto, 0.25);
        assert_eq!(dd.barras.len(), 2);
        assert_eq!(dd.barras[0], Barra {
            tempo: 900, abertura: 100.0, maxima: 101.0, minima: 99.0, fechamento: 100.5, spread_pts: 2.0,
            ema_rapida: 100.0, ema_lenta: 100.0, adx: 22.0, atr: 1.0, natr_media: 1.0, rsi: 50.0,
            bb_sup: 110.0, bb_inf: 90.0,
        });
        // indicador NaN (início do histórico) é aceito: vira observação inválida
        assert!(dd.barras[1].rsi.is_nan());
        assert!(!dd.barras[1].obs().valida());
        assert_eq!(dd.m1.len(), 2);
        assert_eq!(dd.m1[1], m(960, 100.5, 101.0, 99.0, 100.0, 3.0));
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn carrega_config_67() {
        // CSV antigo (67 valores): limiar e teto ficam no padrão
        let d = pasta("config_67");
        let c = Config { adx_tendencia: 26.0, limiar_entrada: -0.4, max_trades_dia: 3.0, ..Config::default() };
        let v: Vec<String> = c.para_vec()[..67].iter().map(|x| format!("{}", x)).collect();
        escreve(&d, &format!("#config={}\n#ponto=0.25\n{}{}", v.join(";"), L1, L2), "900;100;101;99;100.5;2\n");
        let dd = carregar(&d, K).unwrap();
        assert_eq!(dd.config.adx_tendencia, 26.0);
        assert_eq!(dd.config.hash(), c.hash());
        assert_eq!(dd.config.limiar_entrada, 0.0);
        assert_eq!(dd.config.max_trades_dia, 0.0);
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn stops_level_do_cabecalho() {
        let d = pasta("stops");
        let c = Config::default();
        let m1 = "900;100;101;99;100.5;2\n";
        // depois do #ponto=, como o exportador grava
        escreve(&d, &format!("{}#stops=7\n{}{}", cabecalho(&c), L1, L2), m1);
        assert_eq!(carregar(&d, K).unwrap().stops_pts, 7.0);
        // CSV antigo, sem a linha: 0
        escreve(&d, &format!("{}{}{}", cabecalho(&c), L1, L2), m1);
        assert_eq!(carregar(&d, K).unwrap().stops_pts, 0.0);
        // inválido ou negativo: erro com a linha
        for v in ["abc", "-1", "nan"] {
            escreve(&d, &format!("{}#stops={}\n{}{}", cabecalho(&c), v, L1, L2), m1);
            let e = carregar(&d, K).err().unwrap_or_default();
            assert!(e.contains("linha 3") && e.contains("#stops"), "{}: {}", v, e);
        }
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn carregar_erros() {
        let d = pasta("carregar_erros");
        let c = Config::default();
        let h = cabecalho(&c);
        let m1 = "900;100;101;99;100.5;2\n";
        let erro = |barras: &str, m1: &str| {
            escreve(&d, barras, m1);
            carregar(&d, K).err().unwrap_or_default()
        };
        // chave inválida
        assert!(carregar(&d, "../x").is_err());
        // arquivo ausente
        assert!(carregar(&d, "OUTRA").is_err());
        // config com 66 valores
        let v: Vec<String> = c.para_vec()[..66].iter().map(|x| format!("{}", x)).collect();
        let e = erro(&format!("#config={}\n#ponto=0.25\n{}{}", v.join(";"), L1, L2), m1);
        assert!(e.contains("67, 69 ou 70 valores, tem 66"), "{}", e);
        // sem ponto
        let sem_ponto = format!("#config={}\n{}{}", h.lines().next().unwrap().trim_start_matches("#config="), L1, L2);
        assert!(!erro(&sem_ponto, m1).is_empty());
        // coluna faltando na linha 4
        let e = erro(&format!("{}{}1800;100\n", h, L1), m1);
        assert!(e.contains("linha 4"), "{}", e);
        // número inválido na linha 3
        let e = erro(&format!("{}900;abc;101;99;100.5;2;100;100;22;1;1;50;110;90\n{}", h, L2), m1);
        assert!(e.contains("linha 3"), "{}", e);
        // fora de ordem
        let e = erro(&format!("{}{}{}", h, L2, L1), m1);
        assert!(e.contains("linha 4"), "{}", e);
        // M1 fora de ordem / coluna faltando
        let e = erro(&format!("{}{}{}", h, L1, L2), "960;1;1;1;1;1\n900;1;1;1;1;1\n");
        assert!(e.contains("linha 2"), "{}", e);
        let e = erro(&format!("{}{}{}", h, L1, L2), "900;1;1;1;1\n");
        assert!(e.contains("linha 1"), "{}", e);
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn sem_spread_entra_no_preco_de_abertura() {
        // com spread 2: entrada 100,5, SL 99,5 → a mínima 99,5 fura o SL; sem spread: entrada 100,
        // SL 99, TP 102 → só o TP é tocado (+8 pts, r 2)
        let barras = vec![b(0, 100.0, 100.0, 100.0, 100.0, 2.0), b(900, 100.0, 102.5, 99.5, 100.0, 2.0)];
        let m1 = vec![m(900, 100.0, 102.5, 99.5, 100.0, 2.0)];
        let d = pasta("sem_spread");
        let mut ag = agente(&d, &[(0, COMPRAR), (1, MANTER)]);
        rodar_epoca(&mut ag, &dados(barras.clone(), m1.clone()), None).unwrap();
        let e = salvo(&mut ag, &d);
        confere(&e.log[0], 900, -4.0, -1.0);
        drop(ag);
        let _ = std::fs::remove_dir_all(&d);

        let mut dd = dados(barras, m1);
        dd.zerar_spread();
        assert!(dd.barras.iter().all(|x| x.spread_pts == 0.0) && dd.m1.iter().all(|x| x.spread_pts == 0.0));
        let d = pasta("sem_spread2");
        let mut ag = agente(&d, &[(0, COMPRAR), (1, MANTER)]);
        let r = rodar_epoca(&mut ag, &dd, None).unwrap();
        assert_eq!(r.trades_r, vec![(900, 2.0)]);
        let e = salvo(&mut ag, &d);
        confere(&e.log[0], 900, 8.0, 2.0);
        drop(ag);
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn sem_spread_venda_sai_no_bid() {
        // venda a 100 (bid); SL 101, TP 98. Máxima 100,5 e mínima 97,75.
        // Com spread 2 (0,5): ask máximo 101 ≥ SL → perde (−4 pts, r −1).
        // Sem spread: SL não tocado, TP tocado no bid (+8 pts, r 2).
        let barras = vec![b(0, 100.0, 100.0, 100.0, 100.0, 2.0), b(900, 100.0, 100.5, 97.75, 98.0, 2.0)];
        let m1 = vec![m(900, 100.0, 100.5, 97.75, 98.0, 2.0)];
        let d = pasta("venda_com");
        let mut ag = agente(&d, &[(0, VENDER), (2, MANTER)]);
        rodar_epoca(&mut ag, &dados(barras.clone(), m1.clone()), None).unwrap();
        let e = salvo(&mut ag, &d);
        confere(&e.log[0], 900, -4.0, -1.0);
        drop(ag);
        let _ = std::fs::remove_dir_all(&d);

        let mut dd = dados(barras, m1);
        dd.zerar_spread();
        let d = pasta("venda_sem");
        let mut ag = agente(&d, &[(0, VENDER), (2, MANTER)]);
        rodar_epoca(&mut ag, &dd, None).unwrap();
        let e = salvo(&mut ag, &d);
        confere(&e.log[0], 900, 8.0, 2.0);
        drop(ag);
        let _ = std::fs::remove_dir_all(&d);
    }

    /// Teto de 1 entrada por dia, entrada forçada em toda barra, SL sempre tocado na própria barra.
    fn teto_um(nome: &str, tempos: &[i64]) -> ResumoEpoca {
        let c = Config { limiar_entrada: -1e9, max_trades_dia: 1.0, ..cfg() };
        let barras: Vec<Barra> = tempos.iter().map(|&t| b(t, 100.0, 100.0, 98.0, 100.0, 0.0)).collect();
        let dd = Dados { config: c, ponto: 0.25, stops_pts: 0.0, barras, m1: vec![] };
        let d = pasta(nome);
        let mut ag = agente_cfg(&d, &[(0, COMPRAR), (1, MANTER)], c);
        let r = rodar_epoca(&mut ag, &dd, None).unwrap();
        drop(ag);
        let _ = std::fs::remove_dir_all(&d);
        r
    }

    #[test]
    fn dia_e_da_barra_de_decisao() {
        // B (dia 0) e C (dia 1): a decisão em C usa o dia de C, não o da barra fechada B → entra
        let r = teto_um("dia_decisao", &[86400 - 1800, 86400 - 900, 86400]);
        assert_eq!(r.trades, 2, "{:?}", r);
    }

    #[test]
    fn limiar_baixo_respeita_teto_no_simulador() {
        // limiar −1e9 entraria em toda barra; o teto limita a 1 por dia (2 dias, 3 barras cada)
        let ts = [0, 900, 1800, 86400, 87300, 88200];
        let r = teto_um("teto_dia", &ts);
        assert_eq!(r.trades, 2, "{:?}", r);
        let dias: Vec<i64> = r.trades_r.iter().map(|&(t, _)| t / 86400).collect();
        assert_eq!(dias, vec![0, 1]);
    }

    #[test]
    fn metricas_pf_e_dias() {
        let dd = dados(vec![b(0, 1.0, 1.0, 1.0, 1.0, 0.0), b(900, 1.0, 1.0, 1.0, 1.0, 0.0), b(86400, 1.0, 1.0, 1.0, 1.0, 0.0)], vec![]);
        let r = ResumoEpoca {
            trades: 4,
            soma_r: 1.0,
            ganhos: 2,
            trades_r: vec![(100, 2.0), (200, -1.0), (86500, -1.0), (86600, 1.0)],
        };
        let x = metricas(&r, &dd);
        assert_eq!((x.trades, x.dias, x.max_perdas_seguidas), (4, 2, 2));
        assert!((x.pf - 1.5).abs() < 1e-12 && (x.trades_por_dia - 2.0).abs() < 1e-12);
        assert!((x.pct_dias_com_trade - 100.0).abs() < 1e-12 && (x.soma_r - 1.0).abs() < 1e-12);
        assert!((x.acerto - 50.0).abs() < 1e-12);
        let sem_perda = ResumoEpoca { trades: 1, trades_r: vec![(1, 1.0)], ..Default::default() };
        assert!(metricas(&sem_perda, &dd).pf.is_infinite());
        assert_eq!(metricas(&ResumoEpoca::default(), &dd).pf, 0.0);
    }

    // ---- várias pastas, recorte e peso ----

    fn linha_barra(t: i64, spread: f64) -> String {
        format!("{};100;101;99;100.5;{};100;100;22;1;1;50;110;90\n", t, spread)
    }

    fn linha_m1(t: i64) -> String {
        format!("{};100;101;99;100.5;2\n", t)
    }

    /// Pasta com as barras e M1 dos tempos dados (spread das barras escolhido por quem chama).
    fn pasta_tempos(nome: &str, c: &Config, tempos: &[i64], spread: f64) -> PathBuf {
        let d = pasta(nome);
        let b: String = tempos.iter().map(|&t| linha_barra(t, spread)).collect();
        let m1: String = tempos.iter().map(|&t| linha_m1(t)).collect();
        escreve(&d, &format!("{}{}", cabecalho(c), b), &m1);
        d
    }

    #[test]
    fn carregar_varias_pastas_junta_em_ordem() {
        let c = Config::default();
        let a = pasta_tempos("varias_a", &c, &[900, 1800], 2.0);
        let b = pasta_tempos("varias_b", &c, &[2700, 3600], 2.0);
        // a pasta mais nova vem primeiro na lista: o resultado sai em ordem de tempo
        let dd = carregar_varias(&[b.as_path(), a.as_path()], K).unwrap();
        let tb: Vec<i64> = dd.barras.iter().map(|x| x.tempo).collect();
        let tm: Vec<i64> = dd.m1.iter().map(|x| x.tempo).collect();
        assert_eq!(tb, vec![900, 1800, 2700, 3600]);
        assert_eq!(tm, vec![900, 1800, 2700, 3600]);
        assert_eq!(dd.config.hash(), c.hash());
        assert_eq!(dd.ponto, 0.25);
        let _ = std::fs::remove_dir_all(&a);
        let _ = std::fs::remove_dir_all(&b);
    }

    #[test]
    fn carregar_varias_pastas_sem_duplicar() {
        let c = Config::default();
        let a = pasta_tempos("dup_a", &c, &[900, 1800], 2.0);
        let b = pasta_tempos("dup_b", &c, &[1800, 2700], 9.0);
        let dd = carregar_varias(&[a.as_path(), b.as_path()], K).unwrap();
        let tb: Vec<i64> = dd.barras.iter().map(|x| x.tempo).collect();
        assert_eq!(tb, vec![900, 1800, 2700]);
        // fica a primeira ocorrência (da pasta que veio antes na lista)
        assert_eq!(dd.barras[1].spread_pts, 2.0);
        assert_eq!(dd.barras[2].spread_pts, 9.0);
        assert_eq!(dd.m1.len(), 3);
        let _ = std::fs::remove_dir_all(&a);
        let _ = std::fs::remove_dir_all(&b);
    }

    #[test]
    fn carregar_varias_pastas_hash_diferente() {
        let a = pasta_tempos("hash_a", &Config::default(), &[900, 1800], 2.0);
        let outra = Config { adx_tendencia: 26.0, ..Config::default() };
        let b = pasta_tempos("hash_b", &outra, &[2700, 3600], 2.0);
        let e = carregar_varias(&[a.as_path(), b.as_path()], K).err().unwrap_or_default();
        assert!(e.contains("hash_a") && e.contains("hash_b"), "{}", e);
        assert!(carregar_varias(&[], K).is_err());
        let _ = std::fs::remove_dir_all(&a);
        let _ = std::fs::remove_dir_all(&b);
    }

    #[test]
    fn recortar_respeita_limites() {
        let bs: Vec<Barra> = (0..6).map(|i| b(i * 900, 100.0, 101.0, 99.0, 100.0, 2.0)).collect();
        let ms: Vec<BarraM1> = (0..12).map(|i| m(i * 450, 100.0, 101.0, 99.0, 100.0, 2.0)).collect();
        let mut dd = dados(bs, ms);
        dd.stops_pts = 7.0;
        let r = dd.recortar(900, 2700);
        let tb: Vec<i64> = r.barras.iter().map(|x| x.tempo).collect();
        assert_eq!(tb, vec![900, 1800]);
        assert_eq!(r.m1.first().unwrap().tempo, 900);
        assert_eq!(r.m1.last().unwrap().tempo, 2250);
        assert_eq!((r.ponto, r.stops_pts, r.config.hash()), (0.25, 7.0, dd.config.hash()));
        assert!(dd.recortar(10_000, 20_000).barras.is_empty());
        assert!(dd.recortar(2700, 900).barras.is_empty());
    }

    fn tres_barras() -> Dados {
        // compra na barra 1 e perde 1R no SL (mesma M1 do teste sl_antes_tp)
        dados(
            vec![b(0, 100.0, 100.0, 100.0, 100.0, 2.0), b(900, 100.0, 103.0, 99.0, 100.0, 2.0)],
            vec![m(900, 100.0, 103.0, 99.0, 100.0, 2.0)],
        )
    }

    #[test]
    fn peso_um_igual_ao_treino_atual() {
        // Q à mão: o passo COMPRAR em lado 0 perde 1R; crédito no passo final com max_prox = 10
        let dd = tres_barras();
        let c = cfg();
        let s0 = estado(&dd.barras[0].obs(), &dd.config) as usize;
        let esperado = 10.0 + c.alfa * (-c.peso_perda + c.gama * 10.0 - 10.0);
        for (nome, ponderada) in [("peso_um_a", false), ("peso_um_b", true)] {
            let d = pasta(nome);
            let mut ag = agente(&d, &[(0, COMPRAR), (1, MANTER)]);
            if ponderada {
                rodar_epoca_ponderada(&mut ag, &dd, &|_| 1.0, None).unwrap();
            } else {
                rodar_epoca(&mut ag, &dd, None).unwrap();
            }
            let q = salvo(&mut ag, &d).tabela.q[0][s0][COMPRAR as usize];
            assert!((q - esperado).abs() < 1e-12, "{}: q {} esperado {}", nome, q, esperado);
            drop(ag);
            let _ = std::fs::remove_dir_all(&d);
        }
    }

    #[test]
    fn peso_usa_tempo_da_barra_de_credito() {
        // barras em 0, 900 e 1800: a compra é decidida em 900 e creditada na decisão de 1800
        let dd = dados(
            vec![
                b(0, 100.0, 100.0, 100.0, 100.0, 2.0),
                b(900, 100.0, 103.0, 99.0, 100.0, 2.0),
                b(1800, 100.0, 100.0, 100.0, 100.0, 2.0),
            ],
            vec![m(900, 100.0, 103.0, 99.0, 100.0, 2.0)],
        );
        let s0 = estado(&dd.barras[0].obs(), &dd.config) as usize;
        let q_com = |nome: &str, peso: &dyn Fn(i64) -> f64| {
            let d = pasta(nome);
            let mut ag = agente(&d, &[(0, COMPRAR), (1, MANTER)]);
            rodar_epoca_ponderada(&mut ag, &dd, peso, None).unwrap();
            let q = salvo(&mut ag, &d).tabela.q[0][s0][COMPRAR as usize];
            drop(ag);
            let _ = std::fs::remove_dir_all(&d);
            q
        };
        // 1 antes de 1000 e 0,5 depois: todo crédito acontece em t >= 1800
        let q_tempo = q_com("peso_tempo", &|t| if t < 1000 { 1.0 } else { 0.5 });
        let q_meio = q_com("peso_tempo_meio", &|_| 0.5);
        let q_um = q_com("peso_tempo_um", &|_| 1.0);
        assert_eq!(q_tempo, q_meio);
        assert_ne!(q_tempo, q_um);
    }

    #[test]
    fn peso_meio_reduz_atualizacao() {
        let dd = tres_barras();
        let s0 = estado(&dd.barras[0].obs(), &dd.config) as usize;
        let q_final = |nome: &str, w: f64| {
            let d = pasta(nome);
            let mut ag = agente(&d, &[(0, COMPRAR), (1, MANTER)]);
            let pedidos = std::cell::RefCell::new(Vec::new());
            rodar_epoca_ponderada(&mut ag, &dd, &|t| { pedidos.borrow_mut().push(t); w }, None).unwrap();
            // o peso é pedido pelo tempo da barra de decisão (k = 1) e da barra final
            assert!(pedidos.borrow().contains(&900), "{:?}", pedidos.borrow());
            let q = salvo(&mut ag, &d).tabela.q[0][s0][COMPRAR as usize];
            drop(ag);
            let _ = std::fs::remove_dir_all(&d);
            q
        };
        let d1 = q_final("peso_w1", 1.0) - 10.0;
        let d05 = q_final("peso_w05", 0.5) - 10.0;
        assert!(d1.abs() > 1e-6, "sem atualizacao: {}", d1);
        assert!((d05 - d1 * 0.5).abs() < 1e-9, "w=1: {}, w=0,5: {}", d1, d05);
    }

    #[test]
    fn peso_invalido_vale_um() {
        let dd = tres_barras();
        let d1 = pasta("peso_inv_a");
        let mut a1 = agente(&d1, &[(0, COMPRAR), (1, MANTER)]);
        rodar_epoca(&mut a1, &dd, None).unwrap();
        let ref_t = salvo(&mut a1, &d1).tabela;
        drop(a1);
        for w in [0.0, -1.0, 2.0, f64::NAN, f64::INFINITY] {
            let d = pasta("peso_inv_b");
            let mut ag = agente(&d, &[(0, COMPRAR), (1, MANTER)]);
            rodar_epoca_ponderada(&mut ag, &dd, &|_| w, None).unwrap();
            assert_eq!(salvo(&mut ag, &d).tabela, ref_t, "w = {}", w);
            drop(ag);
            let _ = std::fs::remove_dir_all(&d);
        }
        let _ = std::fs::remove_dir_all(&d1);
    }
}
