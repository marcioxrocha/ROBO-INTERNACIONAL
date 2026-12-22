//! Arquivo `.bin` por fonte, gravacao atomica e trava exclusiva do SO.

use crate::config::fnv1a64;
use crate::fonte::{EstadoFonte, Fonte, TradeLog, LOG_MAX};
use crate::politica::Rng;
use crate::tabela::{Tabela, ACOES, ESTADOS, LADOS};
use std::io::Write;
use std::path::{Path, PathBuf};

#[derive(Debug, PartialEq)]
pub enum ErroArq {
    Io(String),
    Assinatura,
    Versao,
    Checksum,
    Hash { arquivo: u64, esperado: u64 },
    Travado,
    Conteudo(String),
}

pub struct Trava {
    #[allow(dead_code)]
    arquivo: std::fs::File,
}

const ASSINATURA: &[u8; 4] = b"QLB1";
const VERSAO: u32 = 1;

pub fn serializar(e: &EstadoFonte) -> Vec<u8> {
    let mut b: Vec<u8> = Vec::with_capacity(16_000);
    b.extend_from_slice(ASSINATURA);
    b.extend_from_slice(&VERSAO.to_le_bytes());
    b.push(e.fonte as u8);
    b.extend_from_slice(&e.hash.to_le_bytes());
    b.extend_from_slice(&e.geracao.to_le_bytes());
    let chave = e.chave.as_bytes();
    let tam = chave.len().min(u16::MAX as usize);
    b.extend_from_slice(&(tam as u16).to_le_bytes());
    b.extend_from_slice(&chave[..tam]);
    for l in 0..LADOS {
        for s in 0..ESTADOS {
            for a in 0..ACOES {
                b.extend_from_slice(&e.tabela.q[l][s][a].to_le_bytes());
            }
        }
    }
    for l in 0..LADOS {
        for s in 0..ESTADOS {
            for a in 0..ACOES {
                b.extend_from_slice(&e.tabela.n[l][s][a].to_le_bytes());
            }
        }
    }
    b.extend_from_slice(&e.episodios_offline.to_le_bytes());
    b.extend_from_slice(&e.episodios_online.to_le_bytes());
    b.extend_from_slice(&e.recompensa_acum.to_le_bytes());
    b.extend_from_slice(&e.rng.0.to_le_bytes());
    b.push(e.pausado as u8);
    b.push(e.motivo_pausa);
    b.extend_from_slice(&e.trades_desde_liberacao.to_le_bytes());
    let nlog = e.log.len().min(u16::MAX as usize);
    b.extend_from_slice(&(nlog as u16).to_le_bytes());
    for t in &e.log[..nlog] {
        b.extend_from_slice(&t.tempo.to_le_bytes());
        b.extend_from_slice(&t.r_mult.to_le_bytes());
        b.extend_from_slice(&t.pts.to_le_bytes());
        b.extend_from_slice(&t.dinheiro.to_le_bytes());
        b.extend_from_slice(&t.saldo.to_le_bytes());
    }
    let h = fnv1a64(&b);
    b.extend_from_slice(&h.to_le_bytes());
    b
}

/// Leitor com limites verificados: nunca entra em panic.
pub(crate) struct Leitor<'a> {
    pub(crate) b: &'a [u8],
    pub(crate) pos: usize,
}

impl<'a> Leitor<'a> {
    pub(crate) fn pegar(&mut self, n: usize) -> Result<&'a [u8], ErroArq> {
        let fim = self.pos.checked_add(n).ok_or_else(trunc)?;
        let r = self.b.get(self.pos..fim).ok_or_else(trunc)?;
        self.pos = fim;
        Ok(r)
    }
    pub(crate) fn u8(&mut self) -> Result<u8, ErroArq> {
        Ok(self.pegar(1)?[0])
    }
    pub(crate) fn u16(&mut self) -> Result<u16, ErroArq> {
        Ok(u16::from_le_bytes(self.pegar(2)?.try_into().map_err(|_| trunc())?))
    }
    pub(crate) fn u32(&mut self) -> Result<u32, ErroArq> {
        Ok(u32::from_le_bytes(self.pegar(4)?.try_into().map_err(|_| trunc())?))
    }
    pub(crate) fn u64(&mut self) -> Result<u64, ErroArq> {
        Ok(u64::from_le_bytes(self.pegar(8)?.try_into().map_err(|_| trunc())?))
    }
    pub(crate) fn i64(&mut self) -> Result<i64, ErroArq> {
        Ok(i64::from_le_bytes(self.pegar(8)?.try_into().map_err(|_| trunc())?))
    }
    pub(crate) fn f64(&mut self) -> Result<f64, ErroArq> {
        Ok(f64::from_le_bytes(self.pegar(8)?.try_into().map_err(|_| trunc())?))
    }
    fn f64_finito(&mut self, que: &str) -> Result<f64, ErroArq> {
        let v = self.f64()?;
        if v.is_finite() {
            Ok(v)
        } else {
            Err(ErroArq::Conteudo(format!("{} nao finito", que)))
        }
    }
}

pub(crate) fn trunc() -> ErroArq {
    ErroArq::Conteudo("arquivo truncado".to_string())
}

pub fn desserializar(b: &[u8]) -> Result<EstadoFonte, ErroArq> {
    // cabecalho minimo: assinatura(4) + checksum(8)
    if b.len() < 12 {
        return Err(ErroArq::Assinatura);
    }
    if &b[..4] != ASSINATURA {
        return Err(ErroArq::Assinatura);
    }
    let n = b.len() - 8;
    let guardado = u64::from_le_bytes(b[n..].try_into().map_err(|_| trunc())?);
    if fnv1a64(&b[..n]) != guardado {
        return Err(ErroArq::Checksum);
    }
    let mut r = Leitor { b: &b[..n], pos: 4 };
    if r.u32()? != VERSAO {
        return Err(ErroArq::Versao);
    }
    let fonte = match r.u8()? {
        0 => Fonte::Backtest,
        1 => Fonte::Demo,
        2 => Fonte::Real,
        x => return Err(ErroArq::Conteudo(format!("fonte invalida: {}", x))),
    };
    let hash = r.u64()?;
    let geracao = r.u64()?;
    let tam = r.u16()? as usize;
    let chave = String::from_utf8(r.pegar(tam)?.to_vec())
        .map_err(|_| ErroArq::Conteudo("chave nao e UTF-8".to_string()))?;
    let mut tabela = Tabela::nova();
    for l in 0..LADOS {
        for s in 0..ESTADOS {
            for a in 0..ACOES {
                tabela.q[l][s][a] = r.f64_finito("q")?;
            }
        }
    }
    for l in 0..LADOS {
        for s in 0..ESTADOS {
            for a in 0..ACOES {
                tabela.n[l][s][a] = r.u32()?;
            }
        }
    }
    let episodios_offline = r.u64()?;
    let episodios_online = r.u64()?;
    let recompensa_acum = r.f64_finito("recompensa_acum")?;
    let rng = Rng(r.u64()?);
    let pausado = r.u8()? != 0;
    let motivo_pausa = r.u8()?;
    let trades_desde_liberacao = r.u32()?;
    let nlog = r.u16()? as usize;
    let mut log = Vec::with_capacity(nlog.min(LOG_MAX));
    for _ in 0..nlog {
        log.push(TradeLog {
            tempo: r.i64()?,
            r_mult: r.f64_finito("log.r_mult")?,
            pts: r.f64_finito("log.pts")?,
            dinheiro: r.f64_finito("log.dinheiro")?,
            saldo: r.f64_finito("log.saldo")?,
        });
    }
    Ok(EstadoFonte {
        fonte,
        hash,
        geracao,
        chave,
        tabela,
        episodios_offline,
        episodios_online,
        recompensa_acum,
        rng,
        pausado,
        motivo_pausa,
        trades_desde_liberacao,
        log,
    })
}

pub(crate) fn io(e: std::io::Error) -> ErroArq {
    ErroArq::Io(e.to_string())
}

pub(crate) fn com_sufixo(caminho: &Path, sufixo: &str) -> PathBuf {
    let mut nome = caminho.as_os_str().to_os_string();
    nome.push(sufixo);
    PathBuf::from(nome)
}

pub fn gravar_atomico(caminho: &Path, bytes: &[u8]) -> Result<(), ErroArq> {
    if let Some(pai) = caminho.parent() {
        if !pai.as_os_str().is_empty() {
            std::fs::create_dir_all(pai).map_err(io)?;
        }
    }
    let tmp = com_sufixo(caminho, ".tmp");
    {
        let mut f = std::fs::File::create(&tmp).map_err(io)?;
        f.write_all(bytes).map_err(io)?;
        f.sync_all().map_err(io)?;
    }
    std::fs::rename(&tmp, caminho).map_err(|e| {
        let _ = std::fs::remove_file(&tmp);
        io(e)
    })
}

pub fn ler(caminho: &Path) -> Result<EstadoFonte, ErroArq> {
    let b = std::fs::read(caminho).map_err(io)?;
    desserializar(&b)
}

pub fn travar(caminho_bin: &Path) -> Result<Trava, ErroArq> {
    if let Some(pai) = caminho_bin.parent() {
        if !pai.as_os_str().is_empty() {
            std::fs::create_dir_all(pai).map_err(io)?;
        }
    }
    let arquivo = std::fs::OpenOptions::new()
        .create(true)
        .truncate(false)
        .read(true)
        .write(true)
        .open(com_sufixo(caminho_bin, ".lock"))
        .map_err(io)?;
    match arquivo.try_lock() {
        Ok(()) => Ok(Trava { arquivo }),
        Err(std::fs::TryLockError::WouldBlock) => Err(ErroArq::Travado),
        Err(std::fs::TryLockError::Error(e)) => Err(io(e)),
    }
}

/// Chave segura para nome de arquivo: nao vazia, ate 200 bytes, so [A-Za-z0-9_.-], sem "..".
pub fn chave_valida(chave: &str) -> bool {
    !chave.is_empty()
        && chave.len() <= 200
        && !chave.contains("..")
        && chave.chars().all(|c| c.is_ascii_alphanumeric() || c == '_' || c == '.' || c == '-')
}

pub fn caminho_fonte(pasta: &Path, chave: &str, f: Fonte) -> PathBuf {
    pasta.join(format!("{}_{}.bin", chave, f.sufixo()))
}

#[cfg(test)]
mod testes {
    use super::*;

    fn pasta(nome: &str) -> PathBuf {
        let p = std::env::temp_dir().join(format!("qlearn_t5_{}_{}", nome, std::process::id()));
        let _ = std::fs::remove_dir_all(&p);
        std::fs::create_dir_all(&p).unwrap();
        p
    }

    fn tl(i: i64) -> TradeLog {
        TradeLog { tempo: i, r_mult: i as f64 * 0.5, pts: i as f64, dinheiro: -(i as f64), saldo: 1000.0 + i as f64 }
    }

    fn cheio() -> EstadoFonte {
        let mut e = EstadoFonte::novo(Fonte::Demo, 0xDEADBEEF12345678, "BTCUSD_M15_20261222", 77);
        for l in 0..3 {
            for s in 0..100 {
                for a in 0..4 {
                    e.tabela.q[l][s][a] = (l * 1000 + s * 10 + a) as f64 * 0.37 - 5.0;
                    e.tabela.n[l][s][a] = (l * 7 + s + a) as u32;
                }
            }
        }
        e.geracao = 9;
        e.episodios_offline = 123;
        e.episodios_online = 45;
        e.recompensa_acum = -12.5;
        e.rng = Rng(0xABCDEF);
        e.pausado = true;
        e.motivo_pausa = 3;
        for i in 0..5 {
            e.registrar(tl(i));
        }
        assert_eq!(e.trades_desde_liberacao, 5);
        e.trades_desde_liberacao = 3;
        e
    }

    #[test]
    fn ida_e_volta() {
        let e = cheio();
        assert_eq!(desserializar(&serializar(&e)).unwrap(), e);
    }

    #[test]
    fn checksum_detecta_bit_trocado() {
        let mut b = serializar(&cheio());
        let m = b.len() / 2;
        b[m] ^= 0x01;
        assert_eq!(desserializar(&b), Err(ErroArq::Checksum));
    }

    #[test]
    fn truncado_falha() {
        let b = serializar(&cheio());
        assert!(desserializar(&b[..b.len() - 10]).is_err());
        assert!(desserializar(&b[..3]).is_err());
        assert!(desserializar(&[]).is_err());
    }

    #[test]
    fn assinatura_errada() {
        let mut b = serializar(&cheio());
        b[0] = b'X';
        assert_eq!(desserializar(&b), Err(ErroArq::Assinatura));
    }

    #[test]
    fn versao_errada() {
        let mut b = serializar(&cheio());
        b[4] = 2;
        let n = b.len() - 8;
        let h = crate::config::fnv1a64(&b[..n]);
        b[n..].copy_from_slice(&h.to_le_bytes());
        assert_eq!(desserializar(&b), Err(ErroArq::Versao));
    }

    #[test]
    fn nao_finito_vira_conteudo() {
        let mut e = cheio();
        e.tabela.q[1][5][2] = f64::NAN;
        assert!(matches!(desserializar(&serializar(&e)), Err(ErroArq::Conteudo(_))));
        let mut e = cheio();
        e.recompensa_acum = f64::INFINITY;
        assert!(matches!(desserializar(&serializar(&e)), Err(ErroArq::Conteudo(_))));
        let mut e = cheio();
        e.log[0].saldo = f64::NAN;
        assert!(matches!(desserializar(&serializar(&e)), Err(ErroArq::Conteudo(_))));
    }

    #[test]
    fn fonte_invalida_vira_conteudo() {
        let mut b = serializar(&cheio());
        b[8] = 9;
        let n = b.len() - 8;
        let h = crate::config::fnv1a64(&b[..n]);
        b[n..].copy_from_slice(&h.to_le_bytes());
        assert!(matches!(desserializar(&b), Err(ErroArq::Conteudo(_))));
    }

    #[test]
    fn log_limita_200() {
        let mut e = EstadoFonte::novo(Fonte::Backtest, 1, "k", 1);
        for i in 0..250 {
            e.registrar(tl(i));
        }
        assert_eq!(e.log.len(), 200);
        assert_eq!(e.log[0].tempo, 50);
    }

    #[test]
    fn gravar_atomico_substitui() {
        let d = pasta("atomico").join("sub");
        let c = d.join("x_backtest.bin");
        let mut a = cheio();
        a.geracao = 1;
        let mut b = cheio();
        b.geracao = 2;
        gravar_atomico(&c, &serializar(&a)).unwrap();
        assert_eq!(ler(&c).unwrap().geracao, 1);
        gravar_atomico(&c, &serializar(&b)).unwrap();
        assert_eq!(ler(&c).unwrap(), b);
        assert!(!d.join("x_backtest.bin.tmp").exists());
        let _ = std::fs::remove_dir_all(pasta("atomico"));
    }

    #[test]
    fn trava_exclusiva() {
        let d = pasta("trava_ex");
        let c = d.join("x_backtest.bin");
        let t1 = travar(&c).unwrap();
        assert!(matches!(travar(&c), Err(ErroArq::Travado)));
        drop(t1);
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn trava_liberada_ao_soltar_handle() {
        let d = pasta("trava_lib");
        let c = d.join("x_backtest.bin");
        let t1 = travar(&c).unwrap();
        drop(t1);
        assert!(travar(&c).is_ok());
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn caminho_fonte_monta_nome() {
        let p = caminho_fonte(Path::new("pasta"), "K", Fonte::Real);
        assert_eq!(p.file_name().unwrap().to_str().unwrap(), "K_real.bin");
    }
}
