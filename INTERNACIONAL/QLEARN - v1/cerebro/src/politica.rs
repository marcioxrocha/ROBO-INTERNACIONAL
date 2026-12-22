//! Politica epsilon-greedy com PRNG deterministico (splitmix64).
//! Exige `lado <= 2` e `s <= 99`; quem chama valida.

use crate::tabela::{acoes_validas, Tabela, COMPRAR, MANTER, SEM_POSICAO, VENDER};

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
/// mais um `proximo_u64()`. Sem posicao, a entrada (COMPRAR/VENDER) so vale com
/// `pode_entrar` e, no exploit, quando `Q(entrada) - Q(manter) > limiar`.
pub fn escolher(t: &Tabela, lado: u8, s: u8, eps: f64, limiar: f64, pode_entrar: bool, rng: &mut Rng) -> (u8, bool) {
    let sem_posicao = lado == SEM_POSICAO;
    let u = rng.uniforme();
    if u < eps {
        let x = rng.proximo_u64();
        if sem_posicao && !pode_entrar {
            return (MANTER, true);
        }
        let validas = acoes_validas(lado);
        return (validas[(x % validas.len() as u64) as usize], true);
    }
    let q = &t.q[lado as usize][s as usize];
    if sem_posicao {
        let e = if q[COMPRAR as usize] >= q[VENDER as usize] { COMPRAR } else { VENDER };
        if pode_entrar && q[e as usize] - q[MANTER as usize] > limiar {
            return (e, false);
        }
        return (MANTER, false);
    }
    let mut melhor = MANTER;
    for &a in acoes_validas(lado) {
        if q[a as usize] > q[melhor as usize] {
            melhor = a;
        }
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
        assert_eq!(escolher(&t, SEM_POSICAO, 0, 0.0, 0.0, true, &mut r), (MANTER, false));
    }

    #[test]
    fn melhor_valida() {
        let mut t = Tabela::nova();
        t.q[1][4][COMPRAR as usize] = 9.0;
        t.q[1][4][FECHAR as usize] = 1.0;
        let mut r = Rng(1);
        assert_eq!(escolher(&t, COMPRADO, 4, 0.0, 0.0, true, &mut r), (FECHAR, false));
    }

    #[test]
    fn caos_margem() {
        let mut t = Tabela::nova();
        t.q[0][2][COMPRAR as usize] = 0.04;
        let mut r = Rng(1);
        assert_eq!(escolher(&t, SEM_POSICAO, 2, 0.0, 0.05, true, &mut r).0, MANTER);
        t.q[0][2][COMPRAR as usize] = 0.06;
        assert_eq!(escolher(&t, SEM_POSICAO, 2, 0.0, 0.05, true, &mut r).0, COMPRAR);
    }

    #[test]
    fn eps_um_explora() {
        let t = Tabela::nova();
        let mut r = Rng(3);
        for lado in 0..3u8 {
            for _ in 0..1000 {
                let (a, ex) = escolher(&t, lado, 0, 1.0, 0.05, true, &mut r);
                assert!(ex);
                assert!(acoes_validas(lado).contains(&a));
            }
        }
    }

    #[test]
    fn consumo_do_rng() {
        let t = Tabela::nova();
        let mut a = Rng(9);
        escolher(&t, SEM_POSICAO, 0, 0.0, 0.0, true, &mut a);
        let mut b = Rng(9);
        b.uniforme();
        assert_eq!(a, b);
        let mut a = Rng(9);
        escolher(&t, SEM_POSICAO, 0, 1.0, 0.0, true, &mut a);
        let mut b = Rng(9);
        b.uniforme();
        b.proximo_u64();
        assert_eq!(a, b);
    }

    #[test]
    fn limiar_negativo_entra_abaixo_de_manter() {
        let mut t = Tabela::nova();
        t.q[0][2][COMPRAR as usize] = -0.2;
        t.q[0][2][VENDER as usize] = -0.5;
        let mut r = Rng(1);
        assert_eq!(escolher(&t, SEM_POSICAO, 2, 0.0, -0.3, true, &mut r), (COMPRAR, false));
        assert_eq!(escolher(&t, SEM_POSICAO, 2, 0.0, -0.1, true, &mut r), (MANTER, false));
    }

    #[test]
    fn limiar_positivo_exige_folga() {
        let mut t = Tabela::nova();
        t.q[0][2][COMPRAR as usize] = 0.1;
        let mut r = Rng(1);
        assert_eq!(escolher(&t, SEM_POSICAO, 2, 0.0, 0.2, true, &mut r), (MANTER, false));
        assert_eq!(escolher(&t, SEM_POSICAO, 2, 0.0, 0.05, true, &mut r), (COMPRAR, false));
    }

    #[test]
    fn sem_pode_entrar_so_manter() {
        let mut t = Tabela::nova();
        t.q[0][0][COMPRAR as usize] = 5.0;
        let mut r = Rng(3);
        for _ in 0..1000 {
            assert_eq!(escolher(&t, SEM_POSICAO, 0, 1.0, 0.0, false, &mut r), (MANTER, true));
            assert_eq!(escolher(&t, SEM_POSICAO, 0, 0.0, -1e9, false, &mut r), (MANTER, false));
        }
        // com posicao o teto nao atrapalha
        assert!(acoes_validas(COMPRADO).contains(&escolher(&t, COMPRADO, 0, 1.0, 0.0, false, &mut r).0));
    }

    #[test]
    fn padrao_igual_ao_anterior() {
        // limiar 0 e pode_entrar: entra so com Q(melhor) > Q(manter); empate COMPRAR/VENDER vai para COMPRAR
        let mut t = Tabela::nova();
        let mut r = Rng(1);
        assert_eq!(escolher(&t, SEM_POSICAO, 5, 0.0, 0.0, true, &mut r), (MANTER, false));
        t.q[0][5][VENDER as usize] = 0.3;
        assert_eq!(escolher(&t, SEM_POSICAO, 5, 0.0, 0.0, true, &mut r), (VENDER, false));
        t.q[0][5][COMPRAR as usize] = 0.3;
        assert_eq!(escolher(&t, SEM_POSICAO, 5, 0.0, 0.0, true, &mut r), (COMPRAR, false));
        t.q[0][5][COMPRAR as usize] = 0.2;
        assert_eq!(escolher(&t, SEM_POSICAO, 5, 0.0, 0.0, true, &mut r), (VENDER, false));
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
