//! Leitura do histórico exportado pelo EA e gerador de dados sintéticos.

use crate::model::Candle;
use anyhow::{bail, Context, Result};
use chrono::{Datelike, Duration, NaiveDate, NaiveDateTime, Weekday};
use rand::rngs::StdRng;
use rand::{Rng, SeedableRng};
use std::path::Path;

/// Lê CSV com cabeçalho `time,open,high,low,close,volume`.
/// `time` pode ser unix (segundos) ou "YYYY.MM.DD HH:MM[:SS]" / "YYYY-MM-DD HH:MM[:SS]".
pub fn carregar_csv(path: &Path) -> Result<Vec<Candle>> {
    let mut rdr = csv::ReaderBuilder::new()
        .flexible(true)
        .trim(csv::Trim::All)
        .from_path(path)
        .with_context(|| format!("não consegui abrir {}", path.display()))?;
    let mut out = Vec::new();
    for (i, rec) in rdr.records().enumerate() {
        let r = rec?;
        if r.len() < 5 {
            continue;
        }
        let t = parse_time(&r[0]).with_context(|| format!("linha {}: tempo inválido", i + 2))?;
        let f = |k: usize| -> Result<f64> { Ok(r[k].replace(',', ".").parse::<f64>()?) };
        let c = Candle {
            t,
            o: f(1)?,
            h: f(2)?,
            l: f(3)?,
            c: f(4)?,
            v: if r.len() > 5 { f(5).unwrap_or(0.0) } else { 0.0 },
        };
        if c.h < c.l || c.o <= 0.0 {
            continue;
        }
        out.push(c);
    }
    if out.is_empty() {
        bail!("histórico vazio: {}", path.display());
    }
    out.sort_by_key(|c| c.t);
    out.dedup_by_key(|c| c.t);
    Ok(out)
}

fn parse_time(s: &str) -> Result<i64> {
    if let Ok(n) = s.parse::<i64>() {
        return Ok(n);
    }
    let s2 = s.replace('.', "-");
    for fmt in ["%Y-%m-%d %H:%M:%S", "%Y-%m-%d %H:%M"] {
        if let Ok(d) = NaiveDateTime::parse_from_str(&s2, fmt) {
            return Ok(d.and_utc().timestamp());
        }
    }
    bail!("formato de data desconhecido: {s}")
}

pub fn salvar_csv(path: &Path, candles: &[Candle]) -> Result<()> {
    if let Some(p) = path.parent() {
        std::fs::create_dir_all(p)?;
    }
    let mut w = csv::Writer::from_path(path)?;
    w.write_record(["time", "open", "high", "low", "close", "volume"])?;
    for c in candles {
        w.write_record([
            c.t.to_string(),
            format!("{:.0}", c.o),
            format!("{:.0}", c.h),
            format!("{:.0}", c.l),
            format!("{:.0}", c.c),
            format!("{:.0}", c.v),
        ])?;
    }
    w.flush()?;
    Ok(())
}

/// Recorta os últimos `pregoes` dias de pregão.
pub fn ultimos_pregoes(c: &[Candle], pregoes: usize) -> &[Candle] {
    let mut dias = 0usize;
    let mut ultimo = None;
    for i in (0..c.len()).rev() {
        let d = c[i].dia();
        if Some(d) != ultimo {
            dias += 1;
            ultimo = Some(d);
            if dias > pregoes {
                return &c[i + 1..];
            }
        }
    }
    c
}

pub fn contar_pregoes(c: &[Candle]) -> usize {
    let mut n = 0;
    let mut ult = None;
    for x in c {
        let d = x.dia();
        if Some(d) != ult {
            n += 1;
            ult = Some(d);
        }
    }
    n
}

/// Gera candles M1 SINTÉTICOS (09:00–17:59) para testar o encanamento.
/// Passeio aleatório com volatilidade que muda por dia e leve autocorrelação
/// que alterna entre dias de tendência e de reversão. Não contém "edge" real.
pub fn gerar_sintetico(anos: f64, seed: u64) -> Vec<Candle> {
    let mut rng = StdRng::seed_from_u64(seed);
    let fim = chrono::Utc::now().date_naive();
    let ini = fim - Duration::days((anos * 365.25) as i64);
    let mut preco = 110_000.0f64;
    let mut out = Vec::with_capacity((anos * 252.0 * 540.0) as usize);
    let mut d: NaiveDate = ini;
    while d <= fim {
        if matches!(d.weekday(), Weekday::Sat | Weekday::Sun) {
            d += Duration::days(1);
            continue;
        }
        // gap de abertura
        preco *= 1.0 + normal(&mut rng) * 0.004;
        let vol_dia = 0.00045 * (0.6 + rng.gen::<f64>() * 1.2); // ~0,45% por raiz de minuto… escala
        let ar = if rng.gen::<f64>() < 0.5 { 0.08 } else { -0.08 };
        let mut ret_ant = 0.0;
        for m in 0..540u32 {
            let min = 9 * 60 + m;
            let t = d.and_hms_opt(min / 60, min % 60, 0).unwrap().and_utc().timestamp();
            // volatilidade em "U": maior na abertura e no fechamento
            let u = 1.0 + 0.8 * (-(m as f64) / 45.0).exp() + 0.4 * (-((539 - m) as f64) / 45.0).exp();
            let ret = ar * ret_ant + normal(&mut rng) * vol_dia * u;
            ret_ant = ret;
            let o = preco;
            let c = preco * (1.0 + ret);
            let amp = (vol_dia * u * preco * rng.gen::<f64>()).abs();
            let h = o.max(c) + amp * 0.5;
            let l = o.min(c) - amp * 0.5;
            let q = |x: f64| (x / 5.0).round() * 5.0;
            let v = (400.0 + rng.gen::<f64>() * 1600.0) * u;
            out.push(Candle { t, o: q(o), h: q(h), l: q(l), c: q(c), v: v.round() });
            preco = c;
        }
        d += Duration::days(1);
    }
    out
}

fn normal(rng: &mut StdRng) -> f64 {
    // Box-Muller
    let u1: f64 = rng.gen::<f64>().max(1e-12);
    let u2: f64 = rng.gen();
    (-2.0 * u1.ln()).sqrt() * (2.0 * std::f64::consts::PI * u2).cos()
}

// ------------------------------------------------------------------ ticks

/// Formato detectado de um arquivo de histórico.
#[derive(Debug, Clone, Copy, PartialEq)]
pub enum Formato {
    Candles,
    Ticks,
}

/// Abre o arquivo como texto, aceitando UTF-8/ANSI ou UTF-16 LE (com BOM),
/// que é como alguns exports do MetaTrader saem.
fn abrir_texto(path: &Path) -> Result<Box<dyn std::io::BufRead>> {
    use std::io::{BufReader, Read};
    let mut f = std::fs::File::open(path).with_context(|| format!("não consegui abrir {}", path.display()))?;
    let mut bom = [0u8; 2];
    let n = f.read(&mut bom)?;
    let f = std::fs::File::open(path)?;
    if n == 2 && bom == [0xFF, 0xFE] {
        Ok(Box::new(BufReader::with_capacity(1 << 20, Utf16Le::new(f))))
    } else {
        Ok(Box::new(BufReader::with_capacity(1 << 20, f)))
    }
}

/// Decodificador UTF-16 LE → UTF-8 em fluxo (arquivos de ticks podem ter GBs).
struct Utf16Le<R: std::io::Read> {
    inner: std::io::BufReader<R>,
    saida: Vec<u8>,
    pos: usize,
    primeiro: bool,
}

impl<R: std::io::Read> Utf16Le<R> {
    fn new(r: R) -> Self {
        Self { inner: std::io::BufReader::with_capacity(1 << 20, r), saida: Vec::new(), pos: 0, primeiro: true }
    }
}

impl<R: std::io::Read> std::io::Read for Utf16Le<R> {
    fn read(&mut self, buf: &mut [u8]) -> std::io::Result<usize> {
        use std::io::BufRead;
        if self.pos >= self.saida.len() {
            self.saida.clear();
            self.pos = 0;
            let bytes = self.inner.fill_buf()?;
            if bytes.is_empty() {
                return Ok(0);
            }
            let usar = bytes.len() & !1;
            if usar == 0 {
                // byte solto no fim
                let n = bytes.len();
                self.inner.consume(n);
                return Ok(0);
            }
            let units: Vec<u16> = bytes[..usar].chunks_exact(2).map(|c| u16::from_le_bytes([c[0], c[1]])).collect();
            self.inner.consume(usar);
            let mut s = String::from_utf16_lossy(&units);
            if self.primeiro {
                s = s.trim_start_matches('\u{feff}').to_string();
                self.primeiro = false;
            }
            self.saida.extend_from_slice(s.as_bytes());
        }
        let n = buf.len().min(self.saida.len() - self.pos);
        buf[..n].copy_from_slice(&self.saida[self.pos..self.pos + n]);
        self.pos += n;
        Ok(n)
    }
}

fn primeira_linha(path: &Path) -> Result<String> {
    use std::io::BufRead;
    let mut r = abrir_texto(path)?;
    let mut l = String::new();
    r.read_line(&mut l)?;
    Ok(l.to_uppercase())
}

pub fn detectar_formato(path: &Path) -> Result<Formato> {
    use std::io::BufRead;
    let mut r = abrir_texto(path)?;
    let mut l = String::new();
    r.read_line(&mut l)?;
    let u = l.to_uppercase();
    Ok(if u.contains("BID") && u.contains("ASK") { Formato::Ticks } else { Formato::Candles })
}

/// Lê ticks no formato do MetaTrader 5 e monta candles de `tf_min` minutos.
/// Colunas: Date, Time, Bid, Ask, Last, Volume [, Flags] — separador TAB, `;` ou `,`.
/// Campos 0.0 significam "não mudou" e são preenchidos com o último valor.
/// `preco`: "last" (negócios, padrão), "bid" ou "mid" (média bid/ask).
pub fn carregar_ticks(path: &Path, tf_min: u32, preco: &str) -> Result<(Vec<Candle>, u64)> {
    use std::io::BufRead;
    let r = abrir_texto(path)?;
    let seg = (tf_min.max(1) as i64) * 60;
    let mut out: Vec<Candle> = Vec::new();
    let (mut bid, mut ask) = (0.0f64, 0.0f64);
    let mut n_ticks = 0u64;
    let mut sep: Option<char> = None;
    for linha in r.lines() {
        let linha = linha?;
        let l = linha.trim();
        if l.is_empty() {
            continue;
        }
        let s = *sep.get_or_insert_with(|| if l.contains('\t') { '\t' } else if l.contains(';') { ';' } else { ',' });
        let mut it = l.split(s);
        let (Some(d), Some(t)) = (it.next(), it.next()) else { continue };
        let d = d.trim();
        if !d.as_bytes().first().map(|b| b.is_ascii_digit()).unwrap_or(false) {
            continue; // cabeçalho
        }
        let num = |x: Option<&str>| -> f64 { x.map(|v| v.trim().replace(',', ".").parse::<f64>().unwrap_or(0.0)).unwrap_or(0.0) };
        let b = num(it.next());
        let a = num(it.next());
        let last = num(it.next());
        let vol = num(it.next());
        if b > 0.0 {
            bid = b;
        }
        if a > 0.0 {
            ask = a;
        }
        let Some(ts) = parse_data_hora(d, t.trim()) else { continue };
        // descarta o leilão de pré-abertura (antes das 09:00): preços teóricos
        if ts.rem_euclid(86_400) < INICIO_PREGAO_S {
            continue;
        }
        let cruzado = ask > 0.0 && bid > 0.0 && ask < bid;
        let px = match preco {
            "bid" => if b > 0.0 && !cruzado { bid } else { 0.0 },
            "mid" => if (b > 0.0 || a > 0.0) && bid > 0.0 && ask >= bid { (bid + ask) / 2.0 } else { 0.0 },
            _ => last,
        };
        if px <= 0.0 {
            continue;
        }
        n_ticks += 1;
        let bucket = ts - ts.rem_euclid(seg);
        match out.last_mut() {
            Some(c) if c.t == bucket => {
                c.h = c.h.max(px);
                c.l = c.l.min(px);
                c.c = px;
                c.v += vol;
            }
            Some(c) if c.t > bucket => {} // tick fora de ordem: ignora
            _ => out.push(Candle { t: bucket, o: px, h: px, l: px, c: px, v: vol }),
        }
    }
    Ok((out, n_ticks))
}

/// Ticks antes deste horário (09:00) são ignorados.
const INICIO_PREGAO_S: i64 = 9 * 3600;

/// "2026.07.03" + "08:55:00.228" → segundos (milissegundos descartados).
fn parse_data_hora(d: &str, t: &str) -> Option<i64> {
    let db = d.as_bytes();
    if db.len() < 10 {
        return None;
    }
    let y: i32 = d.get(0..4)?.parse().ok()?;
    let mo: u32 = d.get(5..7)?.parse().ok()?;
    let da: u32 = d.get(8..10)?.parse().ok()?;
    let h: u32 = t.get(0..2)?.parse().ok()?;
    let mi: u32 = t.get(3..5)?.parse().ok()?;
    let s: u32 = t.get(6..8).and_then(|x| x.parse().ok()).unwrap_or(0);
    Some(NaiveDate::from_ymd_opt(y, mo, da)?.and_hms_opt(h, mi, s)?.and_utc().timestamp())
}

/// Lê barras exportadas pelo MetaTrader (Símbolos > Barras > Exportar, ou Ctrl+U):
/// `<DATE> <TIME> <OPEN> <HIGH> <LOW> <CLOSE> <TICKVOL> <VOL> <SPREAD>`, separado por TAB.
/// Usa o volume real (<VOL>) quando existir; senão, o de ticks.
pub fn carregar_barras_mt5(path: &Path) -> Result<Vec<Candle>> {
    use std::io::BufRead;
    let r = abrir_texto(path)?;
    let mut out = Vec::new();
    let mut idx: Option<(usize, usize, usize, usize, usize, usize, Option<usize>, Option<usize>)> = None;
    let mut sep = '\t';
    for linha in r.lines() {
        let linha = linha?;
        let l = linha.trim();
        if l.is_empty() {
            continue;
        }
        if idx.is_none() {
            sep = if l.contains('\t') { '\t' } else if l.contains(';') { ';' } else { ',' };
            let cab: Vec<String> = l.split(sep).map(|c| c.trim().trim_matches(|x| x == '<' || x == '>').to_uppercase()).collect();
            let pos = |n: &str| cab.iter().position(|c| c == n);
            match (pos("DATE"), pos("TIME"), pos("OPEN"), pos("HIGH"), pos("LOW"), pos("CLOSE")) {
                (Some(d), Some(t), Some(o), Some(h), Some(lo), Some(c)) => idx = Some((d, t, o, h, lo, c, pos("VOL"), pos("TICKVOL"))),
                _ => bail!("cabeçalho de barras do MT5 não reconhecido em {}", path.display()),
            }
            continue;
        }
        let (d, t, o, h, lo, c, vol, tickvol) = idx.unwrap();
        let p: Vec<&str> = l.split(sep).collect();
        let num = |i: usize| p.get(i).and_then(|x| x.trim().replace(',', ".").parse::<f64>().ok());
        let (Some(ts), Some(o), Some(h), Some(lo), Some(c)) = (
            p.get(d).zip(p.get(t)).and_then(|(d, t)| parse_data_hora(d.trim(), t.trim())),
            num(o),
            num(h),
            num(lo),
            num(c),
        ) else {
            continue;
        };
        let v = vol.and_then(num).filter(|v| *v > 0.0).or_else(|| tickvol.and_then(num)).unwrap_or(0.0);
        if o > 0.0 && h >= lo {
            out.push(Candle { t: ts, o, h, l: lo, c, v });
        }
    }
    if out.is_empty() {
        bail!("nenhuma barra lida de {}", path.display());
    }
    out.sort_by_key(|c| c.t);
    out.dedup_by_key(|c| c.t);
    Ok(out)
}

/// Reagrupa candles em `tf_min` minutos.
pub fn reamostrar(c: &[Candle], tf_min: u32) -> Vec<Candle> {
    if tf_min <= 1 {
        return c.to_vec();
    }
    let seg = tf_min as i64 * 60;
    let mut out: Vec<Candle> = Vec::new();
    for x in c {
        let b = x.t - x.t.rem_euclid(seg);
        match out.last_mut() {
            Some(k) if k.t == b => {
                k.h = k.h.max(x.h);
                k.l = k.l.min(x.l);
                k.c = x.c;
                k.v += x.v;
            }
            _ => out.push(Candle { t: b, ..*x }),
        }
    }
    out
}

/// Carrega um arquivo OU uma pasta de arquivos (.csv/.txt), detectando se cada
/// um é de candles ou de ticks. Devolve os candles e uma descrição da fonte.
pub fn carregar_historico(path: &Path, tf_min: u32, preco_tick: &str) -> Result<(Vec<Candle>, String)> {
    let arquivos: Vec<std::path::PathBuf> = if path.is_dir() {
        let mut v: Vec<_> = std::fs::read_dir(path)?
            .filter_map(|e| e.ok().map(|e| e.path()))
            .filter(|p| matches!(p.extension().and_then(|x| x.to_str()).map(|x| x.to_lowercase()).as_deref(), Some("csv") | Some("txt")))
            .collect();
        v.sort();
        v
    } else {
        vec![path.to_path_buf()]
    };
    if arquivos.is_empty() {
        bail!("nenhum .csv/.txt em {}", path.display());
    }
    let mut todos = Vec::new();
    let (mut n_ticks, mut n_cand_files, mut n_tick_files) = (0u64, 0, 0);
    for a in &arquivos {
        match detectar_formato(a)? {
            Formato::Ticks => {
                let (mut c, n) = carregar_ticks(a, tf_min, preco_tick)?;
                if c.is_empty() && preco_tick == "last" {
                    eprintln!("  {}: nenhum tick com Last > 0; usando Bid", a.display());
                    c = carregar_ticks(a, tf_min, "bid")?.0;
                }
                n_ticks += n;
                n_tick_files += 1;
                todos.extend(c);
            }
            Formato::Candles => {
                let c = if primeira_linha(a)?.contains("<DATE>") { carregar_barras_mt5(a)? } else { carregar_csv(a)? };
                n_cand_files += 1;
                todos.extend(reamostrar(&c, tf_min));
            }
        }
    }
    todos.sort_by_key(|c| c.t);
    todos.dedup_by_key(|c| c.t);
    if todos.is_empty() {
        bail!("nenhum candle montado a partir de {}", path.display());
    }
    let mut desc = path.display().to_string();
    if n_tick_files > 0 {
        desc.push_str(&format!(" ({} arquivo(s) de ticks, {} ticks → candles de {} min, preço {})", n_tick_files, n_ticks, tf_min, preco_tick));
    }
    if n_cand_files > 0 && n_tick_files > 0 {
        desc.push_str(&format!(" + {} arquivo(s) de candles", n_cand_files));
    }
    Ok((todos, desc))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn ticks_formato_mt5() {
        let dir = std::env::temp_dir().join("jev_ticks_teste.csv");
        std::fs::write(
            &dir,
            "<DATE>\t<TIME>\t<BID>\t<ASK>\t<LAST>\t<VOLUME>\t<FLAGS>\n\
             2026.07.03\t08:55:00.228\t192775.0\t0.0\t0.0\t0\t2\n\
             2026.07.03\t08:55:00.228\t192775.0\t157730.0\t0.0\t0\t4\n\
             2026.07.03\t09:00:00.100\t0.0\t0.0\t192800.0\t3\t8\n\
             2026.07.03\t09:00:10.100\t0.0\t0.0\t192850.0\t1\t8\n\
             2026.07.03\t09:00:40.100\t0.0\t0.0\t192790.0\t2\t8\n\
             2026.07.03\t09:01:05.000\t0.0\t0.0\t192810.0\t5\t8\n",
        )
        .unwrap();
        assert_eq!(detectar_formato(&dir).unwrap(), Formato::Ticks);
        let (c, n) = carregar_ticks(&dir, 1, "last").unwrap();
        assert_eq!(n, 4);
        assert_eq!(c.len(), 2);
        assert_eq!((c[0].o, c[0].h, c[0].l, c[0].c, c[0].v), (192800.0, 192850.0, 192790.0, 192790.0, 6.0));
        assert_eq!(c[0].minuto(), 9 * 60);
        // pré-abertura (08:55) é descartada em qualquer modo
        let (cb, _) = carregar_ticks(&dir, 1, "bid").unwrap();
        assert!(cb.is_empty());
    }

    #[test]
    fn ticks_campos_vazios() {
        let p = std::env::temp_dir().join("jev_ticks_vazios.csv");
        std::fs::write(
            &p,
            "<DATE>\t<TIME>\t<BID>\t<ASK>\t<LAST>\t<VOLUME>\t<FLAGS>\n\
             2026.06.18\t08:55:00.326\t170945\t\t\t\t2\n\
             2026.06.18\t08:55:00.401\t170945\t154360\t\t\t6\n\
             2026.06.18\t08:55:00.612\t188660\t154360\t\t\t6\n\
             2026.06.18\t09:00:00.010\t\t\t171000\t2\t88\n\
             2026.06.18\t09:00:30.500\t\t\t171050\t1\t88\n",
        )
        .unwrap();
        assert_eq!(detectar_formato(&p).unwrap(), Formato::Ticks);
        let (c, n) = carregar_ticks(&p, 1, "last").unwrap();
        assert_eq!(n, 2);
        assert_eq!((c[0].o, c[0].c, c[0].v), (171000.0, 171050.0, 3.0));
        // bid de leilão (08:55, book cruzado) não vira candle
        let (cb, _) = carregar_ticks(&p, 1, "bid").unwrap();
        assert!(cb.is_empty());
    }

    #[test]
    fn barras_mt5() {
        let p = std::env::temp_dir().join("jev_barras_mt5.csv");
        std::fs::write(
            &p,
            "<DATE>\t<TIME>\t<OPEN>\t<HIGH>\t<LOW>\t<CLOSE>\t<TICKVOL>\t<VOL>\t<SPREAD>\n\
             2021.09.24\t09:00:00\t113000\t113200\t112900\t113100\t5000\t12000\t5\n\
             2021.09.24\t09:01:00\t113100\t113150\t113000\t113050\t4000\t0\t5\n",
        )
        .unwrap();
        assert_eq!(detectar_formato(&p).unwrap(), Formato::Candles);
        let (c, _) = carregar_historico(&p, 1, "last").unwrap();
        assert_eq!(c.len(), 2);
        assert_eq!((c[0].o, c[0].c, c[0].v), (113000.0, 113100.0, 12000.0));
        assert_eq!(c[1].v, 4000.0); // sem volume real: usa ticks
        assert_eq!(c[0].minuto(), 9 * 60);
    }

    #[test]
    fn ticks_utf16() {
        let p = std::env::temp_dir().join("jev_ticks_utf16.csv");
        let txt = "Date\tTime\tBid\tAsk\tLast\tVolume\n2026.07.03\t09:00:00.100\t0.0\t0.0\t192800.0\t3\n";
        let mut b = vec![0xFF, 0xFE];
        for u in txt.encode_utf16() {
            b.extend_from_slice(&u.to_le_bytes());
        }
        std::fs::write(&p, b).unwrap();
        assert_eq!(detectar_formato(&p).unwrap(), Formato::Ticks);
        let (c, _) = carregar_ticks(&p, 1, "last").unwrap();
        assert_eq!(c.len(), 1);
    }
}
