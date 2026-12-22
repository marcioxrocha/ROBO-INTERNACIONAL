//! Configuração do cérebro. A ordem dos campos é o contrato com a struct MQL5.

/// Versão da codificação do estado; entra no hash da configuração.
pub const VERSAO_CODIFICACAO: u32 = 1;

/// Número de valores `f64` da configuração.
pub const N_CAMPOS: usize = 70;

/// Quantidade de valores do formato intermediário (com limiar de entrada e teto diário, sem `min_visitas`).
pub const N_CAMPOS_69: usize = 69;

/// Quantidade de valores da configuração antiga (sem limiar de entrada e teto diário).
pub const N_CAMPOS_ANTIGO: usize = 67;

/// Só `f64` (sem padding) para casar byte a byte com a struct MQL5.
#[repr(C)]
#[derive(Clone, Copy, Debug)]
pub struct Config {
    // 0-15: entram no hash (definem o espaço de estados)
    pub ema_rapida: f64,
    pub ema_lenta: f64,
    pub adx_periodo: f64,
    pub atr_periodo: f64,
    pub rsi_periodo: f64,
    pub bb_periodo: f64,
    pub bb_desvio: f64,
    pub janela_vol: f64,
    pub adx_lateral: f64,
    pub adx_tendencia: f64,
    pub vol_calma: f64,
    pub vol_volatil: f64,
    pub vol_caos: f64,
    pub peso_perda: f64,
    pub bonus_rr_limiar: f64,
    pub bonus_rr_mult: f64,
    // 16-35: aprendizado, pausa e execução (fora do hash)
    pub alfa: f64,
    pub gama: f64,
    pub eps_ini: f64,
    pub eps_min: f64,
    pub eps_decai: f64,
    pub eps_demo: f64,
    pub eps_forcado: f64,
    pub peso_demo: f64,
    pub margem_caos: f64,
    pub k_sl: f64,
    pub k_tp: f64,
    pub pausa_ativa: f64,
    pub janela_pausa: f64,
    pub min_trades_pausa: f64,
    pub dd_max_pct: f64,
    pub acerto_min: f64,
    pub pf_min: f64,
    pub liberar_pausa: f64,
    pub tabela_avaliar: f64,
    pub semente: f64,
    // 36-65
    pub mult_sl: [f64; 10],
    pub mult_tp: [f64; 10],
    pub mult_lote: [f64; 10],
    // 66
    pub pausa_aprender: f64,
    // 67-68 (fora do hash)
    /// Folga mínima de Q(entrar) sobre Q(manter) para abrir posição (pode ser negativa).
    pub limiar_entrada: f64,
    /// Máximo de entradas por dia; 0 = sem teto.
    pub max_trades_dia: f64,
    // 69 (fora do hash)
    /// Mínimo de visitas da célula (sem posição, estado, ação) para uma entrada escolhida pela
    /// tabela (não vale para entradas por exploração); `< 0,5` = sem regra.
    pub min_visitas: f64,
}

impl Default for Config {
    fn default() -> Self {
        Config {
            ema_rapida: 20.0,
            ema_lenta: 50.0,
            adx_periodo: 14.0,
            atr_periodo: 14.0,
            rsi_periodo: 14.0,
            bb_periodo: 20.0,
            bb_desvio: 2.0,
            janela_vol: 100.0,
            adx_lateral: 20.0,
            adx_tendencia: 25.0,
            vol_calma: 0.8,
            vol_volatil: 1.3,
            vol_caos: 1.8,
            peso_perda: 1.5,
            bonus_rr_limiar: 1.5,
            bonus_rr_mult: 1.25,
            alfa: 0.10,
            gama: 0.95,
            eps_ini: 0.5,
            eps_min: 0.05,
            eps_decai: 0.995,
            eps_demo: 0.2,
            eps_forcado: -1.0,
            peso_demo: 3.0,
            margem_caos: 0.05,
            k_sl: 1.0,
            k_tp: 2.0,
            pausa_ativa: 1.0,
            janela_pausa: 30.0,
            min_trades_pausa: 20.0,
            dd_max_pct: 10.0,
            acerto_min: 0.30,
            pf_min: 0.9,
            liberar_pausa: 0.0,
            tabela_avaliar: 0.0,
            semente: 12345.0,
            mult_sl: [0.8, 1.0, 1.5, 0.8, 1.0, 1.5, 0.8, 0.8, 1.5, 1.0],
            mult_tp: [1.5, 1.0, 1.5, 1.5, 1.0, 1.5, 0.6, 0.6, 1.0, 1.0],
            mult_lote: [1.0, 1.0, 0.5, 1.0, 1.0, 0.5, 1.0, 0.7, 0.3, 0.8],
            pausa_aprender: 0.0,
            limiar_entrada: 0.0,
            max_trades_dia: 0.0,
            min_visitas: 0.0,
        }
    }
}

/// FNV-1a de 64 bits.
pub fn fnv1a64(bytes: &[u8]) -> u64 {
    let mut h: u64 = 0xcbf29ce484222325;
    for &b in bytes {
        h ^= b as u64;
        h = h.wrapping_mul(0x100000001b3);
    }
    h
}

impl Config {
    /// Hash da configuração que define o espaço de estados: `VERSAO_CODIFICACAO`
    /// (u32 LE) seguido dos campos 0-15 (f64 LE).
    pub fn hash(&self) -> u64 {
        let v = self.para_vec();
        let mut buf = Vec::with_capacity(4 + 16 * 8);
        buf.extend_from_slice(&VERSAO_CODIFICACAO.to_le_bytes());
        for x in &v[..16] {
            buf.extend_from_slice(&x.to_le_bytes());
        }
        fnv1a64(&buf)
    }

    /// Reconstrói a configuração a partir de 70 valores na ordem da struct, ou de 69 (`min_visitas`
    /// no padrão) ou 67 (formato antigo: `limiar_entrada`, `max_trades_dia` e `min_visitas` no padrão).
    pub fn de_slice(v: &[f64]) -> Option<Config> {
        if v.len() != N_CAMPOS && v.len() != N_CAMPOS_69 && v.len() != N_CAMPOS_ANTIGO {
            return None;
        }
        let mut c = Config::default();
        c.ema_rapida = v[0];
        c.ema_lenta = v[1];
        c.adx_periodo = v[2];
        c.atr_periodo = v[3];
        c.rsi_periodo = v[4];
        c.bb_periodo = v[5];
        c.bb_desvio = v[6];
        c.janela_vol = v[7];
        c.adx_lateral = v[8];
        c.adx_tendencia = v[9];
        c.vol_calma = v[10];
        c.vol_volatil = v[11];
        c.vol_caos = v[12];
        c.peso_perda = v[13];
        c.bonus_rr_limiar = v[14];
        c.bonus_rr_mult = v[15];
        c.alfa = v[16];
        c.gama = v[17];
        c.eps_ini = v[18];
        c.eps_min = v[19];
        c.eps_decai = v[20];
        c.eps_demo = v[21];
        c.eps_forcado = v[22];
        c.peso_demo = v[23];
        c.margem_caos = v[24];
        c.k_sl = v[25];
        c.k_tp = v[26];
        c.pausa_ativa = v[27];
        c.janela_pausa = v[28];
        c.min_trades_pausa = v[29];
        c.dd_max_pct = v[30];
        c.acerto_min = v[31];
        c.pf_min = v[32];
        c.liberar_pausa = v[33];
        c.tabela_avaliar = v[34];
        c.semente = v[35];
        c.mult_sl.copy_from_slice(&v[36..46]);
        c.mult_tp.copy_from_slice(&v[46..56]);
        c.mult_lote.copy_from_slice(&v[56..66]);
        c.pausa_aprender = v[66];
        if v.len() >= N_CAMPOS_69 {
            c.limiar_entrada = v[67];
            c.max_trades_dia = v[68];
        }
        if v.len() == N_CAMPOS {
            c.min_visitas = v[69];
        }
        Some(c)
    }

    /// Os 70 valores na ordem da struct.
    pub fn para_vec(&self) -> Vec<f64> {
        let mut v = vec![
            self.ema_rapida,
            self.ema_lenta,
            self.adx_periodo,
            self.atr_periodo,
            self.rsi_periodo,
            self.bb_periodo,
            self.bb_desvio,
            self.janela_vol,
            self.adx_lateral,
            self.adx_tendencia,
            self.vol_calma,
            self.vol_volatil,
            self.vol_caos,
            self.peso_perda,
            self.bonus_rr_limiar,
            self.bonus_rr_mult,
            self.alfa,
            self.gama,
            self.eps_ini,
            self.eps_min,
            self.eps_decai,
            self.eps_demo,
            self.eps_forcado,
            self.peso_demo,
            self.margem_caos,
            self.k_sl,
            self.k_tp,
            self.pausa_ativa,
            self.janela_pausa,
            self.min_trades_pausa,
            self.dd_max_pct,
            self.acerto_min,
            self.pf_min,
            self.liberar_pausa,
            self.tabela_avaliar,
            self.semente,
        ];
        v.extend_from_slice(&self.mult_sl);
        v.extend_from_slice(&self.mult_tp);
        v.extend_from_slice(&self.mult_lote);
        v.push(self.pausa_aprender);
        v.push(self.limiar_entrada);
        v.push(self.max_trades_dia);
        v.push(self.min_visitas);
        v
    }
}

#[cfg(test)]
mod testes {
    use super::*;

    #[test]
    fn hash_padrao_estavel() {
        let c = Config::default();
        assert_eq!(c.hash(), c.hash());
        assert_ne!(c.hash(), 0);
    }

    #[test]
    fn hash_muda_com_campo_do_hash() {
        let mut c = Config::default();
        let h = c.hash();
        c.adx_tendencia = 26.0;
        assert_ne!(c.hash(), h);
    }

    #[test]
    fn hash_ignora_campos_fora() {
        let base = Config::default();
        let h = base.hash();
        let mut c = base;
        c.alfa = 0.5;
        c.k_sl = 3.0;
        c.mult_lote[3] = 9.0;
        c.peso_demo = 7.0;
        assert_eq!(c.hash(), h);
    }

    #[test]
    fn fnv_vetor_conhecido() {
        assert_eq!(fnv1a64(b""), 0xcbf29ce484222325);
        assert_eq!(fnv1a64(b"a"), 0xaf63dc4c8601ec8c);
    }

    #[test]
    fn config_70_campos() {
        assert_eq!(std::mem::size_of::<Config>(), 70 * 8);
        assert_eq!(N_CAMPOS, 70);
    }

    #[test]
    fn config_69_valores_usa_padrao_min_visitas() {
        let mut c0 = Config::default();
        c0.limiar_entrada = -0.4;
        c0.max_trades_dia = 3.0;
        c0.min_visitas = 5.0;
        let v = c0.para_vec();
        let c = Config::de_slice(&v[..69]).expect("69 valores");
        assert_eq!(c.limiar_entrada, -0.4);
        assert_eq!(c.max_trades_dia, 3.0);
        assert_eq!(c.min_visitas, 0.0);
        let c = Config::de_slice(&v).expect("70 valores");
        assert_eq!(c.min_visitas, 5.0);
        assert!(Config::de_slice(&v[..68]).is_none());
    }

    #[test]
    fn hash_ignora_min_visitas() {
        let base = Config::default();
        let mut c = base;
        c.min_visitas = 7.0;
        assert_eq!(c.hash(), base.hash());
    }

    #[test]
    fn config_67_valores_usa_padroes() {
        let v = Config::default().para_vec();
        let c = Config::de_slice(&v[..67]).expect("67 valores");
        assert_eq!(c.limiar_entrada, 0.0);
        assert_eq!(c.max_trades_dia, 0.0);
        assert_eq!(c.pausa_aprender, v[66]);
        assert!(Config::de_slice(&v[..68]).is_none());
    }

    #[test]
    fn hash_ignora_limiar_e_teto() {
        let base = Config::default();
        let mut c = base;
        c.limiar_entrada = -0.4;
        c.max_trades_dia = 3.0;
        assert_eq!(c.hash(), base.hash());
    }

    #[test]
    fn vec_ida_e_volta() {
        let c = Config::default();
        let v = c.para_vec();
        assert_eq!(v.len(), 70);
        let c2 = Config::de_slice(&v).expect("70 valores");
        assert_eq!(c2.para_vec(), v);
        assert!(Config::de_slice(&v[..66]).is_none());
    }
}
