//! Simulador do treinador offline (§6.11): reproduz barras exportadas do MT5, executa as
//! decisões do `Agente` na abertura da barra seguinte e resolve SL/TP nas barras M1.

use crate::agente::Agente;
use crate::arquivo::chave_valida;
use crate::config::{Config, N_CAMPOS};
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

pub struct Dados {
    pub config: Config,
    pub ponto: f64,
    pub barras: Vec<Barra>,
    pub m1: Vec<BarraM1>,
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct ResumoEpoca {
    pub trades: u32,
    pub soma_r: f64,
    pub ganhos: u32,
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
        let l = linha.trim();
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
                    .ok_or_else(|| erro(format!("#config precisa de {} valores, tem {}", N_CAMPOS, vals.len())))?;
                config = Some(c);
            } else if let Some(v) = resto.strip_prefix("ponto=") {
                let p = v.trim().parse::<f64>().ok().filter(|p| p.is_finite() && *p > 0.0);
                ponto = Some(p.ok_or_else(|| erro(format!("#ponto invalido: '{}'", v.trim())))?);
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
    Ok(Dados { config, ponto, barras, m1 })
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
    fn tocou(&self, maxima: f64, minima: f64, spread: f64) -> Option<f64> {
        let (alta, baixa) = if self.lado == COMPRADO { (maxima, minima) } else { (maxima + spread, minima + spread) };
        if self.lado == COMPRADO {
            if baixa <= self.sl {
                return Some(self.sl);
            }
            if alta >= self.tp {
                return Some(self.tp);
            }
        } else {
            if alta >= self.sl {
                return Some(self.sl);
            }
            if baixa <= self.tp {
                return Some(self.tp);
            }
        }
        None
    }
}

fn informar(ag: &mut Agente, f: Fechado, r: &mut ResumoEpoca) {
    let r_mult = if f.risco > 0.0 { f.pts / f.risco } else { 0.0 };
    let r_mult = if r_mult.is_finite() { r_mult } else { 0.0 };
    // em Treino/Avaliar não grava nada aqui, então não há erro de E/S a tratar
    let _ = ag.trade_fechado(f.pts, f.risco, r_mult, 0.0, f.tempo);
    r.trades += 1;
    r.soma_r += r_mult;
    if r_mult > 0.0 {
        r.ganhos += 1;
    }
}

/// Uma passada pelas barras (§6.11). Na barra `k`: informa o trade fechado em `k−1`, decide com a
/// observação de `k−1`, executa na abertura de `k` e resolve SL/TP nas M1 de `k`. No fim fecha a
/// posição no último fechamento, credita o último passo e encerra o episódio. Não grava: quem
/// chama faz `salvar()`.
pub fn rodar_epoca(ag: &mut Agente, d: &Dados, mut log_decisoes: Option<&mut dyn Write>) -> ResumoEpoca {
    let mut res = ResumoEpoca::default();
    let n = d.barras.len();
    if n == 0 {
        ag.fim_de_episodio();
        return res;
    }
    let (c, ponto) = (&d.config, d.ponto);
    let mut pos: Option<Posicao> = None;
    let mut pendente: Option<Fechado> = None;
    // primeira M1 ainda não usada; avança sempre para a frente
    let mut j = 0usize;

    for k in 1..n {
        let bar = &d.barras[k];
        if let Some(f) = pendente.take() {
            informar(ag, f, &mut res);
        }
        let obs = d.barras[k - 1].obs();
        let lado = pos.map_or(SEM_POSICAO, |p| p.lado);
        let dec = ag.decidir(&obs, lado);
        if let Some(w) = log_decisoes.as_mut() {
            let _ = writeln!(w, "{};{};{};{};{}", bar.tempo, lado, dec.estado as i64, dec.acao as i64, dec.exploracao as i64);
        }

        // execução na abertura de k
        let spread = bar.spread_pts * ponto;
        let dist_sl = dec.mult_sl * c.k_sl * obs.atr;
        let dist_tp = dec.mult_tp * c.k_tp * obs.atr;
        match (dec.acao as u8, pos) {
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
                d.m1[j..fim].iter().find_map(|m| p.tocou(m.maxima, m.minima, m.spread_pts * ponto).map(|px| (px, m.tempo)))
            } else {
                p.tocou(bar.maxima, bar.minima, spread).map(|px| (px, bar.tempo))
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
    let _ = ag.decidir(&ult.obs(), SEM_POSICAO);
    ag.fim_de_episodio();
    res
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
        Dados { config: cfg(), ponto: 0.25, barras, m1 }
    }

    /// Agente em Treino com a tabela backtest pré-carregada: `forcar` liga Q = 10 nas ações
    /// `(lado, acao)` em todos os estados.
    fn agente(d: &Path, forcar: &[(u8, u8)]) -> Agente {
        let c = cfg();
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
        let r = rodar_epoca(&mut ag, &dd, Some(&mut log));
        assert_eq!(r, ResumoEpoca { trades: 1, soma_r: -1.0, ganhos: 0 });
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
        let r = rodar_epoca(&mut ag, &dd, None);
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
        rodar_epoca(&mut ag, &dd, None);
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
        let r = rodar_epoca(&mut ag, &dd, None);
        assert_eq!(r, ResumoEpoca { trades: 2, soma_r: 1.0, ganhos: 1 });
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
        rodar_epoca(&mut ag, &dd, None);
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
        let r = rodar_epoca(&mut ag, &dd, None);
        assert_eq!(r, ResumoEpoca { trades: 1, soma_r: 0.5, ganhos: 1 });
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
        rodar_epoca(&mut ag, &dd, None);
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
        let r = rodar_epoca(&mut ag, &dd, None);
        assert_eq!(r.trades, 1);
        let e = salvo(&mut ag, &d);
        assert_eq!(e.episodios_offline, 1);
        confere(&e.log[0], 900, -1.0, -0.25);
        // a recompensa do último trade foi creditada ao passo (lado 0, estado da barra 0, comprar)
        let s0 = estado(&dd.barras[0].obs(), &dd.config) as usize;
        assert_eq!(e.tabela.n[0][s0][COMPRAR as usize], 1);
        assert!(e.tabela.q[0][s0][COMPRAR as usize] < 10.0);

        // a época seguinte começa sem passo pendente: só mais um crédito
        let r2 = rodar_epoca(&mut ag, &dd, None);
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
        assert_eq!(rodar_epoca(&mut ag, &dados(vec![], vec![]), None), ResumoEpoca::default());
        let um = dados(vec![b(0, 100.0, 100.0, 100.0, 100.0, 2.0)], vec![]);
        assert_eq!(rodar_epoca(&mut ag, &um, None).trades, 0);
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
        assert!(!erro(&format!("#config={}\n#ponto=0.25\n{}{}", v.join(";"), L1, L2), m1).is_empty());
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
}
