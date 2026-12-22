//! Politica epsilon-greedy com PRNG deterministico (splitmix64).
//! Exige `lado <= 2` e `s <= 99`; quem chama valida.

use crate::tabela::{acoes_validas, Tabela, COMPRAR, MANTER, VENDER};

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Rng(pub u64);

impl Rng {
    pub fn proximo_u64(&mut self) -> u64 {
        self.0 = self.0.wrapping_add(0x9E3779B97F4A7C15);
        let mut z = self.0;
        z = (z ^ (z >> 30)).wrapping_mul(0xBF58476D1CE4E5B9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94D049BB133111EB);
        z ^ (z >> 31)
    }

    /// Uniforme em [0,1) com 53 bits.
    pub fn uniforme(&mut self) -> f64 {
        (self.proximo_u64() >> 11) as f64 * (1.0 / (1u64 << 53) as f64)
    }
}

pub fn epsilon(ini: f64, min: f64, decai: f64, episodios: u64) -> f64 {
    let e = ini * decai.powf(episodios as f64);
    if e > min { e } else { min }
}

/// Devolve `(acao, foi_exploracao)`. Sempre consome um `uniforme()`; na exploracao,
/// mais um `proximo_u64()`. A margem de caos so vale na exploracao do melhor (exploit).
pub fn escolher(t: &Tabela, lado: u8, s: u8, eps: f64, caos: bool, margem_caos: f64, rng: &mut Rng) -> (u8, bool) {
    let validas = acoes_validas(lado);
    let u = rng.uniforme();
    if u < eps {
        let x = rng.proximo_u64();
        return (validas[(x % validas.len() as u64) as usize], true);
    }
    let q = &t.q[lado as usize][s as usize];
    let mut melhor = MANTER;
    for &a in validas {
        if q[a as usize] > q[melhor as usize] {
            melhor = a;
        }
    }
    if caos && (melhor == COMPRAR || melhor == VENDER) && q[melhor as usize] <= q[MANTER as usize] + margem_caos {
        melhor = MANTER;
    }
    (melhor, false)
}

#[cfg(test)]
mod testes {
    use super::*;
    use crate::tabela::*;

    #[test]
    fn empate_manter() {
        let t = Tabela::nova();
        let mut r = Rng(1);
        assert_eq!(escolher(&t, SEM_POSICAO, 0, 0.0, false, 0.0, &mut r), (MANTER, false));
    }

    #[test]
    fn melhor_valida() {
        let mut t = Tabela::nova();
        t.q[1][4][COMPRAR as usize] = 9.0;
        t.q[1][4][FECHAR as usize] = 1.0;
        let mut r = Rng(1);
        assert_eq!(escolher(&t, COMPRADO, 4, 0.0, false, 0.0, &mut r), (FECHAR, false));
    }

    #[test]
    fn caos_margem() {
        let mut t = Tabela::nova();
        t.q[0][2][COMPRAR as usize] = 0.04;
        let mut r = Rng(1);
        assert_eq!(escolher(&t, SEM_POSICAO, 2, 0.0, true, 0.05, &mut r).0, MANTER);
        t.q[0][2][COMPRAR as usize] = 0.06;
        assert_eq!(escolher(&t, SEM_POSICAO, 2, 0.0, true, 0.05, &mut r).0, COMPRAR);
    }

    #[test]
    fn eps_um_explora() {
        let t = Tabela::nova();
        let mut r = Rng(3);
        for lado in 0..3u8 {
            for _ in 0..1000 {
                let (a, ex) = escolher(&t, lado, 0, 1.0, true, 0.05, &mut r);
                assert!(ex);
                assert!(acoes_validas(lado).contains(&a));
            }
        }
    }

    #[test]
    fn consumo_do_rng() {
        let t = Tabela::nova();
        let mut a = Rng(9);
        escolher(&t, SEM_POSICAO, 0, 0.0, false, 0.0, &mut a);
        let mut b = Rng(9);
        b.uniforme();
        assert_eq!(a, b);
        let mut a = Rng(9);
        escolher(&t, SEM_POSICAO, 0, 1.0, false, 0.0, &mut a);
        let mut b = Rng(9);
        b.uniforme();
        b.proximo_u64();
        assert_eq!(a, b);
    }

    #[test]
    fn epsilon_decai() {
        assert_eq!(epsilon(0.5, 0.05, 0.995, 0), 0.5);
        assert_eq!(epsilon(0.5, 0.05, 0.995, 1000), 0.05);
    }

    #[test]
    fn rng_deterministico() {
        let (mut a, mut b) = (Rng(7), Rng(7));
        for _ in 0..10 {
            assert_eq!(a.proximo_u64(), b.proximo_u64());
        }
        let mut c = Rng(7);
        let u = c.uniforme();
        assert!((0.0..1.0).contains(&u));
    }
}
