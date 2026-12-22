//! Classificacao de regime (0-9) e codificacao de estado (0-99).
use crate::config::Config;

/// Observacao da barra fechada. Cruza a fronteira DLL: so `f64`.
#[repr(C)]
#[derive(Clone, Copy, Debug, Default)]
pub struct Obs {
    pub ema_rapida: f64,
    pub ema_lenta: f64,
    pub fechamento: f64,
    pub adx: f64,
    pub atr: f64,
    /// Media de `ATR/fechamento*100` nas ultimas `janela_vol` barras fechadas.
    pub natr_media: f64,
    pub rsi: f64,
    pub bb_sup: f64,
    pub bb_inf: f64,
    /// Dias desde 1970-01-01 no horario do servidor: `floor(tempo_unix / 86400)`.
    pub dia: f64,
}

/// Regime "caos": entradas so com folga `margem_caos` sobre manter.
pub const REGIME_CAOS: u8 = 8;

pub const NOMES_REGIME: [&str; 10] = [
    "alta calma", "alta normal", "alta volatil", "baixa calma", "baixa normal",
    "baixa volatil", "lateral calmo", "lateral volatil", "caos", "transicao",
];

impl Obs {
    pub fn valida(&self) -> bool {
        let finitos = [
            self.ema_rapida, self.ema_lenta, self.fechamento, self.adx, self.atr,
            self.natr_media, self.rsi, self.bb_sup, self.bb_inf, self.dia,
        ];
        finitos.iter().all(|v| v.is_finite())
            && self.fechamento > 0.0
            && self.atr > 0.0
            && self.natr_media > 0.0
            && (0.0..=100.0).contains(&self.rsi)
            && self.dia >= 0.0
    }
}

/// Regime 0-9. Assume `Obs` valida, mas nunca entra em panico.
pub fn regime(o: &Obs, c: &Config) -> u8 {
    let razao = (o.atr / o.fechamento * 100.0) / o.natr_media;
    let vol = if razao < c.vol_calma { 0 } else if razao > c.vol_volatil { 2 } else { 1 };
    let alta = o.ema_rapida > o.ema_lenta && o.fechamento > o.ema_lenta;
    let baixa = o.ema_rapida < o.ema_lenta && o.fechamento < o.ema_lenta;
    if o.adx >= c.adx_tendencia {
        if alta { return vol; }
        if baixa { return 3 + vol; }
    } else if o.adx < c.adx_lateral {
        if razao <= c.vol_volatil { return 6; }
        if razao <= c.vol_caos && o.bb_inf <= o.fechamento && o.fechamento <= o.bb_sup { return 7; }
        return REGIME_CAOS;
    }
    9
}

/// Estado 0-99 = `regime*10 + min(9, floor(rsi/10))`.
pub fn estado(o: &Obs, c: &Config) -> u8 {
    let faixa = ((o.rsi / 10.0).floor().max(0.0) as u8).min(9); // NaN -> 0
    regime(o, c) * 10 + faixa
}

#[cfg(test)]
mod testes {
    use super::*;
    use crate::config::Config;

    fn obs(ema_r: f64, ema_l: f64, fech: f64, adx: f64, razao: f64, rsi: f64, dentro_bb: bool) -> Obs {
        // fechamento 100 => natr = atr; natr_media 1.0 => razao = atr.
        let (bb_sup, bb_inf) = if dentro_bb { (fech + 10.0, fech - 10.0) } else { (fech - 1.0, fech - 10.0) };
        // Busca atr/natr_media (a +-16 ulp do valor ideal) com razao calculada exatamente igual a pedida.
        let atr0 = (razao * fech / 100.0).to_bits() as i64;
        let nm0 = 1.0f64.to_bits() as i64;
        let mut achou = None;
        'busca: for da in 0..=32i64 {
            for dn in 0..=32i64 {
                let atr = f64::from_bits((atr0 + (da - 16)) as u64);
                let nm = f64::from_bits((nm0 + (dn - 16)) as u64);
                if (atr / fech * 100.0) / nm == razao { achou = Some((atr, nm)); break 'busca; }
            }
        }
        let (atr, nm) = achou.expect("helper obs: razao inexata");
        Obs { ema_rapida: ema_r, ema_lenta: ema_l, fechamento: fech, adx, atr, natr_media: nm, rsi, bb_sup, bb_inf, dia: 0.0 }
    }
    fn alta(adx: f64, razao: f64) -> Obs { obs(110.0, 100.0, 120.0, adx, razao, 50.0, true) }
    fn reg(o: &Obs) -> u8 { regime(o, &Config::default()) }

    #[test] fn alta_calma() { assert_eq!(reg(&alta(30.0, 0.7)), 0); }
    #[test] fn alta_normal() { assert_eq!(reg(&alta(30.0, 1.0)), 1); }
    #[test] fn alta_volatil() { assert_eq!(reg(&alta(30.0, 1.5)), 2); }
    #[test] fn baixa_normal() { assert_eq!(reg(&obs(90.0, 100.0, 80.0, 30.0, 1.0, 50.0, true)), 4); }
    #[test] fn lateral_calmo() { assert_eq!(reg(&obs(100.0, 100.0, 100.0, 15.0, 1.2, 50.0, true)), 6); }
    #[test] fn lateral_volatil() { assert_eq!(reg(&obs(100.0, 100.0, 100.0, 15.0, 1.5, 50.0, true)), 7); }
    #[test] fn caos_por_vol() { assert_eq!(reg(&obs(100.0, 100.0, 100.0, 15.0, 2.0, 50.0, true)), 8); }
    #[test] fn caos_fora_bb() { assert_eq!(reg(&obs(100.0, 100.0, 100.0, 15.0, 1.5, 50.0, false)), 8); }
    #[test] fn transicao_adx_meio() { assert_eq!(reg(&alta(22.0, 1.0)), 9); }
    #[test] fn transicao_sem_direcao() { assert_eq!(reg(&obs(110.0, 100.0, 95.0, 30.0, 1.0, 50.0, true)), 9); }
    #[test] fn estado_codifica() {
        let c = Config::default();
        let mut o = obs(90.0, 100.0, 80.0, 30.0, 0.7, 75.0, true); // regime 3
        assert_eq!(estado(&o, &c), 37);
        o.rsi = 100.0; assert_eq!(estado(&o, &c), 39);
        o.rsi = 0.0; assert_eq!(estado(&o, &c), 30);
    }
    #[test] fn limites_exatos() {
        let l = |adx: f64, razao: f64| reg(&obs(95.0, 90.0, 100.0, adx, razao, 50.0, true));
        assert_eq!(l(25.0, 1.0), 1);
        assert_eq!(l(20.0, 1.0), 9);
        assert_eq!(l(30.0, 1.3), 1);
        assert_eq!(l(30.0, 0.8), 1);
    }
    #[test] fn lateral_calmo_mesmo_fora_bb() { assert_eq!(reg(&obs(100.0, 100.0, 100.0, 15.0, 1.2, 50.0, false)), 6); }
    #[test] fn caos_limite_vol_caos() {
        assert_eq!(reg(&obs(100.0, 100.0, 100.0, 15.0, 1.8, 50.0, true)), 7);
        assert_eq!(reg(&obs(100.0, 100.0, 100.0, 15.0, 1.81, 50.0, true)), 8);
    }
    #[test] fn obs_invalida() {
        assert!(obs(110.0, 100.0, 120.0, 30.0, 1.0, 50.0, true).valida());
        let mut o = alta(30.0, 1.0); o.atr = 0.0; assert!(!o.valida());
        let mut o = alta(30.0, 1.0); o.fechamento = 0.0; assert!(!o.valida());
        let mut o = alta(30.0, 1.0); o.rsi = f64::NAN; assert!(!o.valida());
        let mut o = alta(30.0, 1.0); o.adx = f64::INFINITY; assert!(!o.valida());
        let mut o = alta(30.0, 1.0); o.rsi = 101.0; assert!(!o.valida());
    }
    #[test] fn obs_dia_invalido_e_invalida() {
        let mut o = alta(30.0, 1.0); o.dia = 20000.0; assert!(o.valida());
        let mut o = alta(30.0, 1.0); o.dia = f64::NAN; assert!(!o.valida());
        let mut o = alta(30.0, 1.0); o.dia = -1.0; assert!(!o.valida());
        let mut o = alta(30.0, 1.0); o.dia = f64::INFINITY; assert!(!o.valida());
    }
    #[test] fn nao_entra_em_panico() {
        let o = Obs { ema_rapida: f64::NAN, ema_lenta: f64::NAN, fechamento: 0.0, adx: f64::NAN, atr: 0.0, natr_media: 0.0, rsi: f64::NAN, bb_sup: f64::NAN, bb_inf: f64::NAN, dia: 0.0 };
        assert!(reg(&o) <= 9);
        assert!(estado(&o, &Config::default()) <= 99);
    }
}
