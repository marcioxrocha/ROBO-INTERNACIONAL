//! Calendário econômico exportado pelo EA (funções Calendar* do MQL5).
//!
//! - live: `calendario.json` na pasta da ponte (hoje + próximos dias)
//! - backtest: `calendario_historico.csv` exportado no modo Exportar do EA
//!
//! Usos: bloquear entradas perto de eventos fortes e dar a agenda à Jev.

use crate::config::Config;
use anyhow::{Context, Result};
use serde::Deserialize;
use std::path::Path;

#[derive(Debug, Clone, Deserialize)]
pub struct Evento {
    /// Horário do evento (horário do servidor, igual aos candles).
    pub t: i64,
    pub pais: String,
    pub evento: String,
    /// 1 = baixa, 2 = moderada, 3 = alta
    pub importancia: u8,
    #[serde(default)]
    pub atual: Option<f64>,
    #[serde(default)]
    pub previsto: Option<f64>,
    #[serde(default)]
    pub anterior: Option<f64>,
}

#[derive(Debug, Clone, Default)]
pub struct Calendario {
    /// Ordenado por horário.
    pub eventos: Vec<Evento>,
}

impl Calendario {
    /// Lê o JSON do EA (lista de eventos). Arquivo ausente = calendário vazio.
    pub fn carregar_json(path: &Path) -> Calendario {
        let mut eventos: Vec<Evento> = std::fs::read_to_string(path)
            .ok()
            .and_then(|t| serde_json::from_str(&t).ok())
            .unwrap_or_default();
        eventos.sort_by_key(|e| e.t);
        Calendario { eventos }
    }

    /// Lê o CSV histórico: `t;pais;importancia;evento;atual;previsto;anterior`.
    pub fn carregar_csv(path: &Path) -> Result<Calendario> {
        let mut rdr = csv::ReaderBuilder::new()
            .delimiter(b';')
            .flexible(true)
            .from_path(path)
            .with_context(|| format!("não consegui abrir {}", path.display()))?;
        let num = |s: Option<&str>| s.and_then(|x| x.trim().replace(',', ".").parse::<f64>().ok());
        let mut eventos = Vec::new();
        for r in rdr.records() {
            let r = r?;
            let (Some(t), Some(p), Some(i), Some(ev)) = (r.get(0), r.get(1), r.get(2), r.get(3)) else { continue };
            let Ok(t) = t.trim().parse::<i64>() else { continue };
            eventos.push(Evento {
                t,
                pais: p.trim().to_string(),
                importancia: i.trim().parse().unwrap_or(1),
                evento: ev.trim().to_string(),
                atual: num(r.get(4)),
                previsto: num(r.get(5)),
                anterior: num(r.get(6)),
            });
        }
        eventos.sort_by_key(|e| e.t);
        Ok(Calendario { eventos })
    }

    fn relevante(&self, e: &Evento, cfg: &Config) -> bool {
        let c = &cfg.estrategia;
        e.importancia >= c.evento_importancia_min && (c.evento_paises.is_empty() || c.evento_paises.iter().any(|p| p.eq_ignore_ascii_case(&e.pais)))
    }

    /// Evento relevante cuja janela [t - antes, t + depois] contém `t`.
    pub fn bloqueio(&self, t: i64, cfg: &Config) -> Option<&Evento> {
        let c = &cfg.estrategia;
        if c.evento_min_antes == 0 && c.evento_min_depois == 0 {
            return None;
        }
        let antes = c.evento_min_antes as i64 * 60;
        let depois = c.evento_min_depois as i64 * 60;
        // primeiro evento com e.t >= t - depois
        let ini = self.eventos.partition_point(|e| e.t < t - depois);
        self.eventos[ini..]
            .iter()
            .take_while(|e| e.t <= t + antes)
            .find(|e| self.relevante(e, cfg))
    }

    /// Texto curto com os eventos relevantes nas próximas `min` minutos (para a Jev).
    pub fn agenda(&self, t: i64, min: i64, cfg: &Config) -> String {
        let ini = self.eventos.partition_point(|e| e.t < t - 30 * 60);
        let itens: Vec<String> = self.eventos[ini..]
            .iter()
            .take_while(|e| e.t <= t + min * 60)
            .filter(|e| e.importancia >= 2 && (cfg.estrategia.evento_paises.is_empty() || cfg.estrategia.evento_paises.iter().any(|p| p.eq_ignore_ascii_case(&e.pais))))
            .map(|e| {
                let dm = (e.t - t) / 60;
                let quando = if dm >= 0 { format!("em {dm} min") } else { format!("há {} min", -dm) };
                let mut s = format!("{} {} ({}, importância {})", e.pais, e.evento, quando, e.importancia);
                if let Some(a) = e.atual {
                    s.push_str(&format!(" atual {a}"));
                }
                if let Some(p) = e.previsto {
                    s.push_str(&format!(" previsto {p}"));
                }
                if let Some(x) = e.anterior {
                    s.push_str(&format!(" anterior {x}"));
                }
                s
            })
            .collect();
        if itens.is_empty() { "sem eventos relevantes".into() } else { itens.join("; ") }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn cfg() -> Config {
        toml::from_str(
            "[conta]\ncapital_inicial = 10000\nrisco_por_trade_pct = 1\n[ativo]\n[estrategia]\nevento_min_antes = 10\nevento_min_depois = 15\nevento_importancia_min = 3\nevento_paises = [\"BR\",\"US\"]\n",
        )
        .unwrap()
    }

    #[test]
    fn bloqueia_perto_de_evento_forte() {
        let c = cfg();
        let t0 = 1_790_000_000i64;
        let cal = Calendario {
            eventos: vec![
                Evento { t: t0, pais: "BR".into(), evento: "Copom".into(), importancia: 3, atual: None, previsto: None, anterior: None },
                Evento { t: t0 + 7200, pais: "BR".into(), evento: "Fraco".into(), importancia: 1, atual: None, previsto: None, anterior: None },
                Evento { t: t0 + 9000, pais: "JP".into(), evento: "Outro país".into(), importancia: 3, atual: None, previsto: None, anterior: None },
            ],
        };
        assert!(cal.bloqueio(t0 - 11 * 60, &c).is_none());
        assert!(cal.bloqueio(t0 - 10 * 60, &c).is_some());
        assert!(cal.bloqueio(t0 + 15 * 60, &c).is_some());
        assert!(cal.bloqueio(t0 + 16 * 60, &c).is_none());
        assert!(cal.bloqueio(t0 + 7200, &c).is_none()); // importância baixa
        assert!(cal.bloqueio(t0 + 9000, &c).is_none()); // país fora da lista
        assert!(cal.agenda(t0 - 20 * 60, 60, &c).contains("Copom"));
    }
}
