//! Fronteira C da DLL (§6.13). Chamada pelo EA MQL5 (`BASE/qlearn.cerebro.mqh`).
//!
//! - Strings chegam em UTF-16 terminadas em zero (as `string` do MQL5).
//! - Structs só com `f64`; lidas e escritas sem exigir alinhamento.
//! - Nenhum panic atravessa: o corpo roda em `catch_unwind` e devolve −5.
//! - Toda falha grava uma mensagem em português no último erro (`ql_ultimo_erro`).
//!
//! Códigos: ≥ 0 ok (em `ql_abrir`, o handle > 0); −1 argumento inválido (nulo, ambiente fora de
//! 0..=4, lado fora de 0..=2, handle inexistente, chave inválida, contagem negativa); −2 hash de configuração
//! diferente; −3 sem aprendizado; −4 arquivo corrompido; −5 panic; −6 E/S ou trava.

use crate::agente::{self, Agente, Ambiente, Decisao, ErroAgente, Status};
use crate::arquivo::{chave_valida, ErroArq};
use crate::config::Config;
use crate::regime::Obs;
use std::collections::HashMap;
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::path::PathBuf;
use std::sync::atomic::{AtomicI32, Ordering};
use std::sync::{LazyLock, Mutex, MutexGuard};

pub const OK: i32 = 0;
pub const ERRO_ARGUMENTO: i32 = -1;
pub const ERRO_HASH: i32 = -2;
pub const ERRO_SEM_APRENDIZADO: i32 = -3;
pub const ERRO_CORROMPIDO: i32 = -4;
pub const ERRO_PANIC: i32 = -5;
pub const ERRO_IO: i32 = -6;

/// Um agente por handle (um por gráfico); handles a partir de 1, crescentes.
static AGENTES: LazyLock<Mutex<HashMap<i32, Box<Agente>>>> = LazyLock::new(|| Mutex::new(HashMap::new()));
static PROXIMO: AtomicI32 = AtomicI32::new(1);
static ULTIMO_ERRO: Mutex<String> = Mutex::new(String::new());

/// Maior string aceita do MQL5, em unidades UTF-16 (protege de ponteiro sem terminador).
const MAX_STR: usize = 32_768;

type Falha = (i32, String);

/// Um panic capturado com o lock na mão envenena o mutex; o conteúdo continua utilizável.
fn travar<T>(m: &Mutex<T>) -> MutexGuard<'_, T> {
    m.lock().unwrap_or_else(|e| e.into_inner())
}

fn gravar_erro(msg: &str) {
    let mut e = travar(&ULTIMO_ERRO);
    e.clear();
    e.push_str(msg);
}

fn argumento(msg: impl Into<String>) -> Falha {
    (ERRO_ARGUMENTO, msg.into())
}

fn handle_invalido(h: i32) -> Falha {
    argumento(format!("handle inexistente: {}", h))
}

/// Roda `f` sem deixar panic sair; falha → grava a mensagem e devolve o código.
fn proteger(nome: &str, f: impl FnOnce() -> Result<i32, Falha>) -> i32 {
    match catch_unwind(AssertUnwindSafe(f)) {
        Ok(Ok(v)) => v,
        Ok(Err((codigo, msg))) => {
            gravar_erro(&format!("{}: {}", nome, msg));
            codigo
        }
        Err(p) => {
            let det = p
                .downcast_ref::<&str>()
                .map(|s| s.to_string())
                .or_else(|| p.downcast_ref::<String>().cloned())
                .unwrap_or_default();
            gravar_erro(&format!("{}: erro interno (panic) {}", nome, det));
            ERRO_PANIC
        }
    }
}

fn falha_arq(e: ErroArq) -> Falha {
    match e {
        ErroArq::Hash { arquivo, esperado } => (
            ERRO_HASH,
            format!("hash da configuração diferente do arquivo ({:016x} no arquivo, {:016x} esperado)", arquivo, esperado),
        ),
        ErroArq::Checksum => (ERRO_CORROMPIDO, "arquivo corrompido (checksum)".to_string()),
        ErroArq::Assinatura => (ERRO_CORROMPIDO, "arquivo corrompido (assinatura)".to_string()),
        ErroArq::Versao => (ERRO_CORROMPIDO, "versão de arquivo desconhecida".to_string()),
        ErroArq::Conteudo(m) => (ERRO_CORROMPIDO, format!("arquivo com conteúdo inválido: {}", m)),
        ErroArq::Io(m) => (ERRO_IO, format!("erro de E/S: {}", m)),
        ErroArq::Travado => (ERRO_IO, "arquivo travado por outra instância".to_string()),
    }
}

fn falha_agente(e: ErroAgente) -> Falha {
    match e {
        ErroAgente::SemAprendizado => (
            ERRO_SEM_APRENDIZADO,
            "sem aprendizado (backtest ou pacote ausente, ou pacote de outra chave)".to_string(),
        ),
        ErroAgente::HashDiferente => (ERRO_HASH, "hash da configuração diferente do arquivo".to_string()),
        ErroAgente::Arquivo(a) => falha_arq(a),
    }
}

/// Lê uma string UTF-16 terminada em zero.
///
/// # Safety
/// `p` nulo ou apontando para uma sequência de `u16` terminada em zero.
unsafe fn ler_utf16(p: *const u16, que: &str) -> Result<Vec<u16>, Falha> {
    if p.is_null() {
        return Err(argumento(format!("{} nulo", que)));
    }
    let mut v = Vec::new();
    loop {
        let u = unsafe { p.add(v.len()).read_unaligned() };
        if u == 0 {
            return Ok(v);
        }
        if v.len() >= MAX_STR {
            return Err(argumento(format!("{} longo demais (sem terminador?)", que)));
        }
        v.push(u);
    }
}

fn caminho(w: &[u16]) -> PathBuf {
    #[cfg(windows)]
    {
        use std::os::windows::ffi::OsStringExt;
        PathBuf::from(std::ffi::OsString::from_wide(w))
    }
    #[cfg(not(windows))]
    {
        PathBuf::from(String::from_utf16_lossy(w))
    }
}

/// Abre um agente. Devolve o handle (> 0) ou um código negativo.
///
/// # Safety
/// Strings nulas ou UTF-16 terminadas em zero; `cfg` nulo ou apontando para 69 `f64`.
#[no_mangle]
pub unsafe extern "C" fn ql_abrir(pasta_dados: *const u16, pasta_pacote: *const u16, chave: *const u16, ambiente: i32, cfg: *const Config) -> i32 {
    proteger("ql_abrir", || {
        let dados = caminho(&unsafe { ler_utf16(pasta_dados, "pasta_dados") }?);
        let pacote = caminho(&unsafe { ler_utf16(pasta_pacote, "pasta_pacote") }?);
        let chave = String::from_utf16(&unsafe { ler_utf16(chave, "chave") }?).map_err(|_| argumento("chave com UTF-16 inválido"))?;
        if cfg.is_null() {
            return Err(argumento("cfg nulo"));
        }
        if !chave_valida(&chave) {
            return Err(argumento(format!("chave inválida: '{}'", chave)));
        }
        if dados.as_os_str().is_empty() {
            return Err(argumento("pasta_dados vazia"));
        }
        let amb = match ambiente {
            0 => Ambiente::Otimizacao,
            1 => Ambiente::Aprender,
            2 => Ambiente::Avaliar,
            3 => Ambiente::Demo,
            4 => Ambiente::Real,
            x => return Err(argumento(format!("ambiente fora de 0..4: {}", x))),
        };
        let c = unsafe { cfg.read_unaligned() };
        // a trava precisa da pasta
        std::fs::create_dir_all(&dados).map_err(|e| (ERRO_IO, format!("não foi possível criar {}: {}", dados.display(), e)))?;
        let ag = agente::abrir(&dados, &pacote, &chave, amb, c).map_err(falha_agente)?;
        let h = PROXIMO.fetch_add(1, Ordering::Relaxed);
        if h <= 0 {
            return Err(argumento("handles esgotados"));
        }
        travar(&AGENTES).insert(h, Box::new(ag));
        Ok(h)
    })
}

/// Decide na abertura da barra. `lado`: 0 sem posição, 1 comprado, 2 vendido.
///
/// # Safety
/// `obs` e `saida` nulos ou apontando para structs só de `f64` do tamanho de `Obs`/`Decisao`.
#[no_mangle]
pub unsafe extern "C" fn ql_decidir(h: i32, obs: *const Obs, lado: i32, saida: *mut Decisao) -> i32 {
    proteger("ql_decidir", || {
        if obs.is_null() {
            return Err(argumento("obs nulo"));
        }
        if saida.is_null() {
            return Err(argumento("saida nulo"));
        }
        if !(0..=2).contains(&lado) {
            return Err(argumento(format!("lado fora de 0..2: {}", lado)));
        }
        let o = unsafe { obs.read_unaligned() };
        let mut m = travar(&AGENTES);
        let ag = m.get_mut(&h).ok_or_else(|| handle_invalido(h))?;
        let d = ag.decidir(&o, lado as u8);
        unsafe { saida.write_unaligned(d) };
        Ok(OK)
    })
}

/// Trade fechado. Em Demo/Real grava na hora: falha de gravação → −6.
#[no_mangle]
pub extern "C" fn ql_trade_fechado(h: i32, resultado_pts: f64, risco_pts: f64, dinheiro: f64, saldo: f64, tempo: i64) -> i32 {
    proteger("ql_trade_fechado", || {
        let mut m = travar(&AGENTES);
        let ag = m.get_mut(&h).ok_or_else(|| handle_invalido(h))?;
        ag.trade_fechado(resultado_pts, risco_pts, dinheiro, saldo, tempo).map_err(falha_arq)?;
        Ok(OK)
    })
}

/// A ação decidida não foi executada: o passo pendente vira "manter".
#[no_mangle]
pub extern "C" fn ql_acao_nao_executada(h: i32) -> i32 {
    proteger("ql_acao_nao_executada", || {
        let mut m = travar(&AGENTES);
        let ag = m.get_mut(&h).ok_or_else(|| handle_invalido(h))?;
        ag.acao_nao_executada();
        Ok(OK)
    })
}

/// Entradas já feitas no dia `dia` (dias desde 1970 no horário do servidor), contadas pela EA no
/// histórico ao iniciar: o teto diário continua valendo depois de um reinício. `n < 0` → −1.
#[no_mangle]
pub extern "C" fn ql_definir_trades_hoje(h: i32, dia: i64, n: i32) -> i32 {
    proteger("ql_definir_trades_hoje", || {
        if n < 0 {
            return Err(argumento(format!("n negativo: {}", n)));
        }
        let mut m = travar(&AGENTES);
        let ag = m.get_mut(&h).ok_or_else(|| handle_invalido(h))?;
        ag.definir_trades_hoje(dia, n as u32);
        Ok(OK)
    })
}

/// # Safety
/// `saida` nulo ou apontando para uma struct só de `f64` do tamanho de `Status`.
#[no_mangle]
pub unsafe extern "C" fn ql_status(h: i32, saida: *mut Status) -> i32 {
    proteger("ql_status", || {
        if saida.is_null() {
            return Err(argumento("saida nulo"));
        }
        let m = travar(&AGENTES);
        let ag = m.get(&h).ok_or_else(|| handle_invalido(h))?;
        let s = ag.status();
        unsafe { saida.write_unaligned(s) };
        Ok(OK)
    })
}

/// Remove o handle, grava (se esta instância grava) e solta a trava.
#[no_mangle]
pub extern "C" fn ql_fechar(h: i32) -> i32 {
    proteger("ql_fechar", || {
        let ag = travar(&AGENTES).remove(&h).ok_or_else(|| handle_invalido(h))?;
        (*ag).fechar().map_err(falha_arq)?;
        Ok(OK)
    })
}

/// Copia o último erro em UTF-16 com terminador, truncando se preciso. Devolve o nº de unidades
/// copiadas (sem o terminador); `buf` nulo ou `cap <= 0` → −1.
///
/// # Safety
/// `buf` nulo ou apontando para pelo menos `cap` unidades `u16` graváveis.
#[no_mangle]
pub unsafe extern "C" fn ql_ultimo_erro(buf: *mut u16, cap: i32) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        if buf.is_null() || cap <= 0 {
            return ERRO_ARGUMENTO;
        }
        let msg: Vec<u16> = travar(&ULTIMO_ERRO).encode_utf16().collect();
        let mut n = msg.len().min(cap as usize - 1);
        // não corta um par substituto ao meio
        if n < msg.len() && n > 0 && (0xD800..0xDC00).contains(&msg[n - 1]) {
            n -= 1;
        }
        for (i, &u) in msg[..n].iter().enumerate() {
            unsafe { buf.add(i).write_unaligned(u) };
        }
        unsafe { buf.add(n).write_unaligned(0) };
        n as i32
    }))
    .unwrap_or(ERRO_PANIC)
}

#[cfg(test)]
mod testes {
    use super::*;
    use std::path::PathBuf;
    use std::ptr::{null, null_mut};
    use std::sync::Mutex;

    /// Registro e último erro são globais: os testes desta fronteira rodam um de cada vez.
    static SERIAL: Mutex<()> = Mutex::new(());

    const K: &str = "BTCUSD_M15_FFI";

    fn serial() -> std::sync::MutexGuard<'static, ()> {
        SERIAL.lock().unwrap_or_else(|e| e.into_inner())
    }

    fn w(s: &str) -> Vec<u16> {
        s.encode_utf16().chain(std::iter::once(0)).collect()
    }

    fn base(nome: &str) -> PathBuf {
        let p = std::env::temp_dir().join(format!("qlearn_t10_{}_{}", nome, std::process::id()));
        let _ = std::fs::remove_dir_all(&p);
        p
    }

    fn obs_valida() -> Obs {
        Obs {
            ema_rapida: 101.0,
            ema_lenta: 99.0,
            fechamento: 100.0,
            adx: 30.0,
            atr: 1.0,
            natr_media: 1.0,
            rsi: 55.0,
            bb_sup: 105.0,
            bb_inf: 95.0,
            dia: 20000.0,
        }
    }

    fn abrir(pasta: &PathBuf, amb: i32, c: &Config) -> i32 {
        let d = w(pasta.to_str().unwrap());
        let vazio = w("");
        let k = w(K);
        unsafe { ql_abrir(d.as_ptr(), vazio.as_ptr(), k.as_ptr(), amb, c) }
    }

    fn ultimo_erro() -> String {
        let mut buf = [0u16; 512];
        let n = unsafe { ql_ultimo_erro(buf.as_mut_ptr(), buf.len() as i32) };
        assert!(n >= 0);
        String::from_utf16(&buf[..n as usize]).unwrap()
    }

    #[test]
    fn abrir_utf16_e_decidir() {
        let _g = serial();
        let raiz = base("utf16");
        let pasta = raiz.join("Ação").join("QLEARN"); // não existe: ql_abrir cria
        let c = Config::default();
        let h = abrir(&pasta, 1, &c);
        assert!(h > 0, "handle {} ({})", h, ultimo_erro());

        let mut d = Decisao { aviso: -9.0, ..Decisao::default() };
        assert_eq!(unsafe { ql_decidir(h, &obs_valida(), 0, &mut d) }, 0);
        assert_eq!(d.aviso, 0.0);
        assert_eq!(d.regime, 1.0); // alta normal
        assert_eq!(d.estado, 15.0);
        assert!([0.0, 1.0, 2.0].contains(&d.acao));
        assert_eq!(d.mult_sl, c.mult_sl[1]);

        assert_eq!(ql_acao_nao_executada(h), 0);
        assert_eq!(ql_trade_fechado(h, 100.0, 100.0, 10.0, 10010.0, 1_760_000_000), 0);
        let mut s = Status { geracao: -1.0, ..Status::default() };
        assert_eq!(unsafe { ql_status(h, &mut s) }, 0);
        assert_eq!(s.episodios_backtest, 1.0);
        assert_eq!(s.gravando, 1.0);

        assert_eq!(ql_fechar(h), 0);
        assert!(pasta.join(format!("{}_backtest.bin", K)).exists(), "bin na pasta com acento");
        // handle fechado não vale mais
        assert_eq!(ql_fechar(h), -1);
        let _ = std::fs::remove_dir_all(&raiz);
    }

    #[test]
    fn handles_crescentes() {
        let _g = serial();
        let p1 = base("cresce1");
        let p2 = base("cresce2");
        let h1 = abrir(&p1, 1, &Config::default());
        let h2 = abrir(&p2, 1, &Config::default());
        assert!(h1 > 0 && h2 > h1, "{} {}", h1, h2);
        assert_eq!(ql_fechar(h1), 0);
        assert_eq!(ql_fechar(h2), 0);
        let _ = std::fs::remove_dir_all(&p1);
        let _ = std::fs::remove_dir_all(&p2);
    }

    #[test]
    fn handle_invalido_da_menos_1() {
        let _g = serial();
        let mut d = Decisao::default();
        let mut s = Status::default();
        for h in [0, -3, 987_654] {
            assert_eq!(unsafe { ql_decidir(h, &obs_valida(), 0, &mut d) }, -1);
            assert_eq!(ql_trade_fechado(h, 1.0, 1.0, 1.0, 1.0, 0), -1);
            assert_eq!(ql_acao_nao_executada(h), -1);
            assert_eq!(unsafe { ql_status(h, &mut s) }, -1);
            assert_eq!(ql_fechar(h), -1);
        }
        assert!(ultimo_erro().contains("handle"));
    }

    #[test]
    fn obs_tem_10_f64() {
        assert_eq!(std::mem::size_of::<Obs>(), 10 * 8);
    }

    #[test]
    fn definir_trades_hoje_handle_invalido() {
        let _g = serial();
        for h in [0, -3, 987_654] {
            assert_eq!(ql_definir_trades_hoje(h, 20000, 1), -1);
        }
        assert!(ultimo_erro().contains("handle"));
    }

    #[test]
    fn definir_trades_hoje_n_negativo_e_teto() {
        let _g = serial();
        let p = base("trades_hoje");
        let c = Config { limiar_entrada: -1.0e9, max_trades_dia: 2.0, ..Config::default() };
        let h = abrir(&p, 1, &c);
        assert!(h > 0, "handle {} ({})", h, ultimo_erro());
        assert_eq!(ql_definir_trades_hoje(h, 20000, -1), -1);
        assert!(ultimo_erro().contains("negativo"));
        assert_eq!(ql_definir_trades_hoje(h, 20000, 2), 0);
        // teto já atingido no dia: decide manter
        let mut d = Decisao::default();
        assert_eq!(unsafe { ql_decidir(h, &obs_valida(), 0, &mut d) }, 0);
        assert_eq!(d.acao, 0.0, "teto do dia atingido -> manter");
        assert_eq!(ql_fechar(h), 0);
        let _ = std::fs::remove_dir_all(&p);
    }

    #[test]
    fn lado_e_ambiente_fora_da_faixa() {
        let _g = serial();
        let p = base("faixa");
        let c = Config::default();
        assert_eq!(abrir(&p, 5, &c), -1, "Treino nao e exposto");
        assert_eq!(abrir(&p, -1, &c), -1);
        let h = abrir(&p, 1, &c);
        assert!(h > 0);
        let mut d = Decisao::default();
        assert_eq!(unsafe { ql_decidir(h, &obs_valida(), 3, &mut d) }, -1);
        assert_eq!(unsafe { ql_decidir(h, &obs_valida(), -1, &mut d) }, -1);
        assert_eq!(ql_fechar(h), 0);
        let _ = std::fs::remove_dir_all(&p);
    }

    #[test]
    fn ultimo_erro_preenche_buffer() {
        let _g = serial();
        let p = base("erro");
        // Avaliar sem backtest gravado -> sem aprendizado
        assert_eq!(abrir(&p, 2, &Config::default()), -3);
        let msg = ultimo_erro();
        assert!(msg.contains("aprendizado"), "{}", msg);

        // trunca e termina com zero
        let mut pequeno = [0xFFFFu16; 4];
        assert_eq!(unsafe { ql_ultimo_erro(pequeno.as_mut_ptr(), 4) }, 3);
        assert_eq!(pequeno[3], 0);
        let esperado: Vec<u16> = msg.encode_utf16().take(3).collect();
        assert_eq!(&pequeno[..3], &esperado[..]);

        let mut um = [0xFFFFu16; 1];
        assert_eq!(unsafe { ql_ultimo_erro(um.as_mut_ptr(), 1) }, 0);
        assert_eq!(um[0], 0);
        assert_eq!(unsafe { ql_ultimo_erro(null_mut(), 10) }, -1);
        assert_eq!(unsafe { ql_ultimo_erro(pequeno.as_mut_ptr(), 0) }, -1);
        let _ = std::fs::remove_dir_all(&p);
    }

    #[test]
    fn otimizacao_hash_diferente_da_menos_2() {
        let _g = serial();
        let p = base("hash");
        let c = Config::default();
        let h = abrir(&p, 1, &c);
        assert!(h > 0);
        assert_eq!(ql_fechar(h), 0); // grava o backtest com o hash de `c`
        let h = abrir(&p, 0, &c);
        assert!(h > 0, "mesmo hash abre: {}", ultimo_erro());
        assert_eq!(ql_fechar(h), 0);
        let c26 = Config { adx_tendencia: 26.0, ..c };
        assert_eq!(abrir(&p, 0, &c26), -2);
        assert!(ultimo_erro().contains("hash"));
        let _ = std::fs::remove_dir_all(&p);
    }

    #[test]
    fn arquivo_corrompido_da_menos_4() {
        let _g = serial();
        let p = base("corrompido");
        std::fs::create_dir_all(&p).unwrap();
        std::fs::write(p.join(format!("{}_backtest.bin", K)), b"QLB1 lixo lixo lixo").unwrap();
        assert_eq!(abrir(&p, 0, &Config::default()), -4);
        let _ = std::fs::remove_dir_all(&p);
    }

    #[test]
    fn ponteiro_nulo_nao_quebra() {
        let _g = serial();
        let p = base("nulo");
        let d = w(p.to_str().unwrap());
        let k = w(K);
        let vazio = w("");
        let c = Config::default();
        unsafe {
            assert_eq!(ql_abrir(null(), vazio.as_ptr(), k.as_ptr(), 1, &c), -1);
            assert_eq!(ql_abrir(d.as_ptr(), null(), k.as_ptr(), 1, &c), -1);
            assert_eq!(ql_abrir(d.as_ptr(), vazio.as_ptr(), null(), 1, &c), -1);
            assert_eq!(ql_abrir(d.as_ptr(), vazio.as_ptr(), k.as_ptr(), 1, null()), -1);
        }
        let h = abrir(&p, 1, &c);
        assert!(h > 0);
        let mut dec = Decisao::default();
        let mut s = Status::default();
        unsafe {
            assert_eq!(ql_decidir(h, null(), 0, &mut dec), -1);
            assert_eq!(ql_decidir(h, &obs_valida(), 0, null_mut()), -1);
            assert_eq!(ql_status(h, null_mut()), -1);
        }
        assert!(ultimo_erro().contains("nulo"));
        // o handle segue utilizável depois das recusas
        assert_eq!(unsafe { ql_status(h, &mut s) }, 0);
        assert_eq!(ql_fechar(h), 0);
        let _ = std::fs::remove_dir_all(&p);
    }
}
