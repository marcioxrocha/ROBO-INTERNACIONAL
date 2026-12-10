//! Ponte por arquivos com o EA do MetaTrader 5.
//!
//! Pasta: %APPDATA%\MetaQuotes\Terminal\Common\Files\jevbridge\
//!   market.json  EA → Rust   retrato do mercado a cada candle fechado
//!   signal.csv   Rust → EA   `id;bar_time;contratos;sl_pts;tp_pts` (posição-alvo)
//!   ack.csv      EA → Rust   `id;OK|FAIL|REJECT;detalhe` (uma linha por sinal, acumulado)
//!   heartbeat.txt Rust → EA  unix time da última volta do motor
//!   STOP         você        kill switch: EA zera e ignora sinais

use crate::model::{Alvo, Market};
use anyhow::{Context, Result};
use std::fs;
use std::path::{Path, PathBuf};
use std::time::SystemTime;

pub struct Ponte {
    pub dir: PathBuf,
    ack_lido: usize,
}

impl Ponte {
    pub fn nova(dir: PathBuf) -> Result<Self> {
        fs::create_dir_all(&dir).with_context(|| format!("não consegui criar {}", dir.display()))?;
        Ok(Self { dir, ack_lido: 0 })
    }

    pub fn caminho(&self, nome: &str) -> PathBuf {
        self.dir.join(nome)
    }

    /// Lê market.json; devolve também a idade do arquivo em segundos.
    pub fn ler_market(&self) -> Option<(Market, u64)> {
        let p = self.caminho("market.json");
        let idade = fs::metadata(&p)
            .and_then(|m| m.modified())
            .ok()
            .and_then(|t| SystemTime::now().duration_since(t).ok())
            .map(|d| d.as_secs())
            .unwrap_or(u64::MAX);
        let txt = fs::read_to_string(&p).ok()?;
        let m: Market = serde_json::from_str(&txt).ok()?;
        Some((m, idade))
    }

    pub fn enviar(&self, a: &Alvo) -> Result<()> {
        escrever_atomico(&self.caminho("signal.csv"), &a.linha_csv())
    }

    pub fn heartbeat(&self) {
        let now = chrono::Utc::now().timestamp();
        let _ = escrever_atomico(&self.caminho("heartbeat.txt"), &now.to_string());
    }

    pub fn stop_ativo(&self) -> bool {
        self.caminho("STOP").exists()
    }

    /// Novas linhas de ack.csv desde a última leitura.
    pub fn novos_acks(&mut self) -> Vec<String> {
        let Ok(txt) = fs::read_to_string(self.caminho("ack.csv")) else { return vec![] };
        let linhas: Vec<String> = txt.lines().map(|s| s.trim().to_string()).filter(|s| !s.is_empty()).collect();
        if linhas.len() < self.ack_lido {
            self.ack_lido = 0; // arquivo foi recriado
        }
        let novas = linhas[self.ack_lido..].to_vec();
        self.ack_lido = linhas.len();
        novas
    }
}

/// Grava em .tmp e renomeia (no Windows `rename` substitui o destino).
pub fn escrever_atomico(p: &Path, conteudo: &str) -> Result<()> {
    let tmp = p.with_extension("tmp_rs");
    fs::write(&tmp, conteudo)?;
    for _ in 0..20 {
        match fs::rename(&tmp, p) {
            Ok(()) => return Ok(()),
            // o EA pode estar com o arquivo aberto por alguns ms
            Err(_) => std::thread::sleep(std::time::Duration::from_millis(15)),
        }
    }
    fs::rename(&tmp, p).with_context(|| format!("não consegui gravar {}", p.display()))
}
