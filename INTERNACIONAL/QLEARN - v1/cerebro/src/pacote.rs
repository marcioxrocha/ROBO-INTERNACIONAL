//! Pacote `.qpack`: backtest + demo num arquivo so, com checksum, para levar o aprendizado a outra maquina.

use crate::arquivo::{caminho_fonte, chave_valida, com_sufixo, desserializar, gravar_atomico, io, ler, serializar, travar, trunc, ErroArq, Leitor};
use crate::config::fnv1a64;
use crate::fonte::{EstadoFonte, Fonte};
use std::path::{Path, PathBuf};

const ASSINATURA: &[u8; 4] = b"QLP1";
const VERSAO: u32 = 1;

#[derive(Debug, PartialEq)]
pub struct PacoteLido {
    pub hash: u64,
    pub geracao: u64,
    pub criado_em: i64,
    pub chave: String,
    pub backtest: EstadoFonte,
    pub demo: Option<EstadoFonte>,
}

pub fn caminho_pacote(pasta: &Path, chave: &str) -> PathBuf {
    pasta.join(format!("QLEARN_{}.qpack", chave))
}

pub fn empacotar(pasta_dados: &Path, chave: &str, destino: &Path, agora: i64) -> Result<PathBuf, ErroArq> {
    if !chave_valida(chave) {
        return Err(ErroArq::Io(format!("chave invalida: {}", chave)));
    }
    let c_bt = caminho_fonte(pasta_dados, chave, Fonte::Backtest);
    let c_dm = caminho_fonte(pasta_dados, chave, Fonte::Demo);
    if !c_bt.exists() {
        return Err(ErroArq::Io(format!("sem arquivo backtest {}", c_bt.display())));
    }
    let bt = ler(&c_bt)?;
    let dm = if c_dm.exists() { Some(ler(&c_dm)?) } else { None };
    let mut geracao = bt.geracao;
    if let Some(d) = &dm {
        if d.hash != bt.hash {
            return Err(ErroArq::Hash { arquivo: d.hash, esperado: bt.hash });
        }
        geracao = geracao.max(d.geracao);
    }
    let geracao = geracao + 1;

    let mut b: Vec<u8> = Vec::new();
    b.extend_from_slice(ASSINATURA);
    b.extend_from_slice(&VERSAO.to_le_bytes());
    b.extend_from_slice(&bt.hash.to_le_bytes());
    b.extend_from_slice(&geracao.to_le_bytes());
    b.extend_from_slice(&agora.to_le_bytes());
    let k = chave.as_bytes();
    let tam = k.len().min(u16::MAX as usize);
    b.extend_from_slice(&(tam as u16).to_le_bytes());
    b.extend_from_slice(&k[..tam]);
    let sb = serializar(&bt);
    b.extend_from_slice(&(sb.len() as u32).to_le_bytes());
    b.extend_from_slice(&sb);
    match &dm {
        Some(d) => {
            let sd = serializar(d);
            b.push(1);
            b.extend_from_slice(&(sd.len() as u32).to_le_bytes());
            b.extend_from_slice(&sd);
        }
        None => b.push(0),
    }
    let h = fnv1a64(&b);
    b.extend_from_slice(&h.to_le_bytes());

    std::fs::create_dir_all(destino).map_err(io)?;
    let saida = caminho_pacote(destino, chave);
    gravar_atomico(&saida, &b)?;
    Ok(saida)
}

pub fn ler_pacote(caminho: &Path) -> Result<PacoteLido, ErroArq> {
    let b = std::fs::read(caminho).map_err(io)?;
    if b.len() < 12 || &b[..4] != ASSINATURA {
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
    let hash = r.u64()?;
    let geracao = r.u64()?;
    let criado_em = r.i64()?;
    let tam = r.u16()? as usize;
    let chave = String::from_utf8(r.pegar(tam)?.to_vec())
        .map_err(|_| ErroArq::Conteudo("chave nao e UTF-8".to_string()))?;
    if !chave_valida(&chave) {
        return Err(ErroArq::Conteudo("chave invalida no pacote".to_string()));
    }
    let len_bt = r.u32()? as usize;
    let backtest = desserializar(r.pegar(len_bt)?)?;
    let demo = match r.u8()? {
        0 => None,
        1 => {
            let len_dm = r.u32()? as usize;
            Some(desserializar(r.pegar(len_dm)?)?)
        }
        x => return Err(ErroArq::Conteudo(format!("tem_demo invalido: {}", x))),
    };
    if r.pos != n {
        return Err(ErroArq::Conteudo("bytes sobrando no pacote".to_string()));
    }
    for e in std::iter::once(&backtest).chain(demo.iter()) {
        if e.hash != hash {
            return Err(ErroArq::Hash { arquivo: e.hash, esperado: hash });
        }
    }
    Ok(PacoteLido { hash, geracao, criado_em, chave, backtest, demo })
}

/// Sem rollback: se uma gravacao falhar depois dos renomes, os dados anteriores
/// ficam nos arquivos `.bak` (backtest e demo).
pub fn desempacotar(pacote: &Path, pasta_dados: &Path, substituir: bool) -> Result<(), ErroArq> {
    let p = ler_pacote(pacote)?;
    std::fs::create_dir_all(pasta_dados).map_err(io)?;
    let c_bt = caminho_fonte(pasta_dados, &p.chave, Fonte::Backtest);
    let c_dm = caminho_fonte(pasta_dados, &p.chave, Fonte::Demo);
    // travas nas duas, mantidas ate o fim
    let _t_bt = travar(&c_bt)?;
    let _t_dm = travar(&c_dm)?;

    let existentes: Vec<&PathBuf> = [&c_bt, &c_dm].into_iter().filter(|c| c.exists()).collect();
    if !existentes.is_empty() && !substituir {
        let mais_novo = existentes
            .iter()
            .any(|c| ler(c).map(|e| e.geracao).unwrap_or(0) > p.geracao);
        let msg = if mais_novo {
            format!("pacote com aprendizado mais antigo que o existente em {}", pasta_dados.display())
        } else {
            format!("ja existe aprendizado de {} em {}", p.chave, pasta_dados.display())
        };
        return Err(ErroArq::Io(msg));
    }
    for c in existentes {
        let bak = com_sufixo(c, ".bak");
        if bak.exists() {
            std::fs::remove_file(&bak).map_err(io)?;
        }
        std::fs::rename(c, &bak).map_err(io)?;
    }
    let mut bt = p.backtest;
    bt.geracao = p.geracao;
    gravar_atomico(&c_bt, &serializar(&bt))?;
    if let Some(mut d) = p.demo {
        d.geracao = p.geracao;
        gravar_atomico(&c_dm, &serializar(&d))?;
    }
    Ok(())
}

#[cfg(test)]
mod testes {
    use super::*;

    fn pasta(nome: &str) -> PathBuf {
        let p = std::env::temp_dir().join(format!("qlearn_t7_{}_{}", nome, std::process::id()));
        let _ = std::fs::remove_dir_all(&p);
        std::fs::create_dir_all(&p).unwrap();
        p
    }

    fn estado(f: Fonte, hash: u64, geracao: u64, tweak: f64) -> EstadoFonte {
        let mut e = EstadoFonte::novo(f, hash, "K", 5);
        e.tabela.q[0][3][1] = tweak;
        e.tabela.q[2][50][3] = -tweak;
        e.tabela.n[1][7][0] = 42;
        e.geracao = geracao;
        e.episodios_offline = 10;
        e
    }

    fn grava(d: &Path, e: &EstadoFonte) {
        gravar_atomico(&caminho_fonte(d, "K", e.fonte), &serializar(e)).unwrap();
    }

    #[test]
    fn empacota_e_le() {
        let d = pasta("empacota");
        let bt = estado(Fonte::Backtest, 9, 3, 1.5);
        let dm = estado(Fonte::Demo, 9, 5, 2.5);
        grava(&d, &bt);
        grava(&d, &dm);
        let p = empacotar(&d, "K", &d.join("out"), 1234).unwrap();
        assert_eq!(p, caminho_pacote(&d.join("out"), "K"));
        let l = ler_pacote(&p).unwrap();
        assert_eq!(l.hash, 9);
        assert_eq!(l.criado_em, 1234);
        assert_eq!(l.chave, "K");
        assert_eq!(l.geracao, 6);
        assert_eq!(l.backtest, bt);
        assert_eq!(l.demo, Some(dm));
        // os .bin nao mudam
        assert_eq!(ler(&caminho_fonte(&d, "K", Fonte::Backtest)).unwrap().geracao, 3);
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn sem_demo_ok() {
        let d = pasta("sem_demo");
        let bt = estado(Fonte::Backtest, 9, 0, 1.5);
        grava(&d, &bt);
        let p = empacotar(&d, "K", &d, 1).unwrap();
        let l = ler_pacote(&p).unwrap();
        assert_eq!(l.demo, None);
        assert_eq!(l.backtest, bt);
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn sem_backtest_falha() {
        let d = pasta("sem_bt");
        grava(&d, &estado(Fonte::Demo, 9, 0, 1.0));
        match empacotar(&d, "K", &d, 1) {
            Err(ErroArq::Io(m)) => assert!(m.contains("sem arquivo backtest")),
            o => panic!("{:?}", o),
        }
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn hash_diferente_falha() {
        let d = pasta("hash_dif");
        grava(&d, &estado(Fonte::Backtest, 9, 0, 1.0));
        grava(&d, &estado(Fonte::Demo, 8, 0, 1.0));
        assert_eq!(empacotar(&d, "K", &d, 1), Err(ErroArq::Hash { arquivo: 8, esperado: 9 }));
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn geracao_incrementa() {
        let d = pasta("geracao");
        grava(&d, &estado(Fonte::Backtest, 9, 4, 1.0));
        let p = empacotar(&d, "K", &d, 1).unwrap();
        assert_eq!(ler_pacote(&p).unwrap().geracao, 5);
        // empacotar de novo: .bin inalterados, mesma geracao
        let p = empacotar(&d, "K", &d, 2).unwrap();
        assert_eq!(ler_pacote(&p).unwrap().geracao, 5);
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn checksum_pacote() {
        let d = pasta("checksum");
        grava(&d, &estado(Fonte::Backtest, 9, 0, 1.0));
        let p = empacotar(&d, "K", &d, 1).unwrap();
        let mut b = std::fs::read(&p).unwrap();
        let m = b.len() / 2;
        b[m] ^= 1;
        std::fs::write(&p, &b).unwrap();
        assert_eq!(ler_pacote(&p), Err(ErroArq::Checksum));
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn lixo_e_truncado_nao_entram_em_panic() {
        let d = pasta("lixo");
        grava(&d, &estado(Fonte::Backtest, 9, 0, 1.0));
        let p = empacotar(&d, "K", &d, 1).unwrap();
        let b = std::fs::read(&p).unwrap();
        let t = d.join("t.qpack");
        for n in [0usize, 3, 11, 12, 20, b.len() / 2, b.len() - 1] {
            std::fs::write(&t, &b[..n]).unwrap();
            assert!(ler_pacote(&t).is_err());
        }
        std::fs::write(&t, vec![0xAB; 500]).unwrap();
        assert!(ler_pacote(&t).is_err());
        assert!(ler_pacote(&d.join("nao_existe.qpack")).is_err());
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn desempacota_em_pasta_vazia() {
        let o = pasta("dep_origem");
        let dest = pasta("dep_destino").join("nova");
        let bt = estado(Fonte::Backtest, 9, 3, 1.5);
        let dm = estado(Fonte::Demo, 9, 5, 2.5);
        grava(&o, &bt);
        grava(&o, &dm);
        let p = empacotar(&o, "K", &o, 1).unwrap();
        desempacotar(&p, &dest, false).unwrap();
        let mut bt2 = bt.clone();
        bt2.geracao = 6;
        let mut dm2 = dm.clone();
        dm2.geracao = 6;
        assert_eq!(ler(&caminho_fonte(&dest, "K", Fonte::Backtest)).unwrap(), bt2);
        assert_eq!(ler(&caminho_fonte(&dest, "K", Fonte::Demo)).unwrap(), dm2);
        let _ = std::fs::remove_dir_all(&o);
        let _ = std::fs::remove_dir_all(dest.parent().unwrap());
    }

    #[test]
    fn desempacota_recusa_existente() {
        let o = pasta("rec_origem");
        let dest = pasta("rec_destino");
        grava(&o, &estado(Fonte::Backtest, 9, 3, 1.5));
        let p = empacotar(&o, "K", &o, 1).unwrap(); // geracao 4
        // existente de geracao igual/menor: "ja existe"
        grava(&dest, &estado(Fonte::Backtest, 9, 2, 7.0));
        match desempacotar(&p, &dest, false) {
            Err(ErroArq::Io(m)) => assert!(m.contains("ja existe"), "{}", m),
            r => panic!("{:?}", r),
        }
        // existente mais novo: "aprendizado mais antigo"
        grava(&dest, &estado(Fonte::Backtest, 9, 10, 7.0));
        match desempacotar(&p, &dest, false) {
            Err(ErroArq::Io(m)) => assert!(m.contains("aprendizado mais antigo"), "{}", m),
            r => panic!("{:?}", r),
        }
        // intocado
        assert_eq!(ler(&caminho_fonte(&dest, "K", Fonte::Backtest)).unwrap().geracao, 10);
        let _ = std::fs::remove_dir_all(&o);
        let _ = std::fs::remove_dir_all(&dest);
    }

    #[test]
    fn desempacota_substitui_com_bak() {
        let o = pasta("sub_origem");
        let dest = pasta("sub_destino");
        grava(&o, &estado(Fonte::Backtest, 9, 3, 1.5));
        let p = empacotar(&o, "K", &o, 1).unwrap(); // sem demo
        let velho_bt = estado(Fonte::Backtest, 9, 10, 7.0);
        let velho_dm = estado(Fonte::Demo, 9, 1, 8.0);
        grava(&dest, &velho_bt);
        grava(&dest, &velho_dm);
        // .bak antigo e substituido
        std::fs::write(caminho_fonte(&dest, "K", Fonte::Backtest).with_extension("bin.bak"), b"velho").unwrap();
        desempacotar(&p, &dest, true).unwrap();
        let novo = ler(&caminho_fonte(&dest, "K", Fonte::Backtest)).unwrap();
        assert_eq!(novo.geracao, 4);
        assert_eq!(novo.tabela.q[0][3][1], 1.5);
        let bak_bt = com_sufixo(&caminho_fonte(&dest, "K", Fonte::Backtest), ".bak");
        let bak_dm = com_sufixo(&caminho_fonte(&dest, "K", Fonte::Demo), ".bak");
        assert_eq!(ler(&bak_bt).unwrap(), velho_bt);
        assert_eq!(ler(&bak_dm).unwrap(), velho_dm);
        // pacote sem demo: demo antigo nao fica misturado
        assert!(!caminho_fonte(&dest, "K", Fonte::Demo).exists());
        let _ = std::fs::remove_dir_all(&o);
        let _ = std::fs::remove_dir_all(&dest);
    }

    #[test]
    fn desempacota_recusa_travado() {
        let o = pasta("tr_origem");
        let dest = pasta("tr_destino");
        grava(&o, &estado(Fonte::Backtest, 9, 3, 1.5));
        let p = empacotar(&o, "K", &o, 1).unwrap();
        let _t = travar(&caminho_fonte(&dest, "K", Fonte::Backtest)).unwrap();
        assert_eq!(desempacotar(&p, &dest, true), Err(ErroArq::Travado));
        assert!(!caminho_fonte(&dest, "K", Fonte::Backtest).exists());
        drop(_t);
        let _ = std::fs::remove_dir_all(&o);
        let _ = std::fs::remove_dir_all(&dest);
    }

    #[test]
    fn chave_valida_regras() {
        assert!(crate::arquivo::chave_valida("BTCUSD_M15_20261222"));
        for k in ["", "..\\x", "a/b", "a\\b", "C:x", "a..b"] {
            assert!(!crate::arquivo::chave_valida(k), "{}", k);
        }
        assert!(!crate::arquivo::chave_valida(&"a".repeat(201)));
        assert!(crate::arquivo::chave_valida(&"a".repeat(200)));
    }

    #[test]
    fn ler_pacote_recusa_chave_maliciosa() {
        let d = pasta("maliciosa");
        let bt = estado(Fonte::Backtest, 9, 0, 1.0);
        let mut b: Vec<u8> = Vec::new();
        b.extend_from_slice(b"QLP1");
        b.extend_from_slice(&1u32.to_le_bytes());
        b.extend_from_slice(&9u64.to_le_bytes());
        b.extend_from_slice(&1u64.to_le_bytes());
        b.extend_from_slice(&0i64.to_le_bytes());
        let k = b"..\\fora";
        b.extend_from_slice(&(k.len() as u16).to_le_bytes());
        b.extend_from_slice(k);
        let sb = serializar(&bt);
        b.extend_from_slice(&(sb.len() as u32).to_le_bytes());
        b.extend_from_slice(&sb);
        b.push(0);
        let h = fnv1a64(&b);
        b.extend_from_slice(&h.to_le_bytes());
        let p = d.join("m.qpack");
        std::fs::write(&p, &b).unwrap();
        assert!(matches!(ler_pacote(&p), Err(ErroArq::Conteudo(_))));
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn empacotar_recusa_chave_invalida() {
        let d = pasta("chave_inv");
        assert!(matches!(empacotar(&d, "..\\x", &d, 1), Err(ErroArq::Io(_))));
        assert!(matches!(empacotar(&d, "", &d, 1), Err(ErroArq::Io(_))));
        let _ = std::fs::remove_dir_all(&d);
    }
}
