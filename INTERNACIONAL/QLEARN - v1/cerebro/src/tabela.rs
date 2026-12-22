//! Tabela Q: 3 lados da posicao x 100 estados x 4 acoes, indexada `[lado][estado][acao]`.
//! As funcoes assumem `lado <= 2` e `s <= 99`; quem chama (a fronteira da DLL) valida.

pub const ESTADOS: usize = 100;
pub const ACOES: usize = 4;
pub const LADOS: usize = 3;

pub const MANTER: u8 = 0;
pub const COMPRAR: u8 = 1;
pub const VENDER: u8 = 2;
pub const FECHAR: u8 = 3;

pub const SEM_POSICAO: u8 = 0;
pub const COMPRADO: u8 = 1;
pub const VENDIDO: u8 = 2;

/// Valores ficam no heap (`Box`): a thread de uma EA no MT5 pode ter pilha pequena e o `Agente`
/// carrega várias tabelas. A indexação `t.q[l][s][a]` é a mesma (deref).
#[derive(Clone, PartialEq, Debug)]
pub struct Tabela {
    pub q: Box<[[[f64; 4]; 100]; 3]>,
    pub n: Box<[[[u32; 4]; 100]; 3]>,
}

impl Tabela {
    pub fn nova() -> Tabela {
        Tabela { q: Box::new([[[0.0; 4]; 100]; 3]), n: Box::new([[[0; 4]; 100]; 3]) }
    }

    /// `q += alfa*(r + gama*max_prox - q)`; `n` sobe saturando. Exige `lado <= 2`, `s <= 99`, `a <= 3`.
    #[allow(clippy::too_many_arguments)]
    pub fn atualizar(&mut self, lado: u8, s: u8, a: u8, r: f64, max_prox: f64, alfa: f64, gama: f64) {
        let (l, s, a) = (lado as usize, s as usize, a as usize);
        let q = self.q[l][s][a];
        self.q[l][s][a] = q + alfa * (r + gama * max_prox - q);
        self.n[l][s][a] = self.n[l][s][a].saturating_add(1);
    }
}

/// Combina backtest `b` e demo `d`: `q = (Nb*Qb + w*Nd*Qd)/(Nb + w*Nd)` (0 se denominador 0);
/// `n = Nb + Nd` saturando. Sem demo devolve copia de `b`.
pub fn combinar(b: &Tabela, d: Option<&Tabela>, peso_demo: f64) -> Tabela {
    let d = match d {
        Some(d) => d,
        None => return b.clone(),
    };
    let mut r = Tabela::nova();
    for l in 0..LADOS {
        for s in 0..ESTADOS {
            for a in 0..ACOES {
                let nb = b.n[l][s][a] as f64;
                let nd = d.n[l][s][a] as f64;
                let den = nb + peso_demo * nd;
                r.q[l][s][a] = if den > 0.0 {
                    (nb * b.q[l][s][a] + peso_demo * nd * d.q[l][s][a]) / den
                } else {
                    0.0
                };
                r.n[l][s][a] = b.n[l][s][a].saturating_add(d.n[l][s][a]);
            }
        }
    }
    r
}

/// Acoes permitidas por lado: sem posicao `[manter, comprar, vender]`; com posicao `[manter, fechar]`.
pub fn acoes_validas(lado: u8) -> &'static [u8] {
    if lado == SEM_POSICAO {
        &[MANTER, COMPRAR, VENDER]
    } else {
        &[MANTER, FECHAR]
    }
}

/// Maior Q entre as acoes validas do lado no estado `s`.
pub fn max_valido(t: &Tabela, lado: u8, s: u8) -> f64 {
    let q = &t.q[lado as usize][s as usize];
    acoes_validas(lado).iter().map(|&a| q[a as usize]).fold(f64::NEG_INFINITY, f64::max)
}

#[cfg(test)]
mod testes {
    use super::*;

    #[test]
    fn atualizar_formula() {
        let mut t = Tabela::nova();
        t.atualizar(SEM_POSICAO, 5, COMPRAR, 1.0, 2.0, 0.1, 0.95);
        assert!((t.q[0][5][1] - 0.29).abs() < 1e-12);
        assert_eq!(t.n[0][5][1], 1);
    }

    #[test]
    fn combinar_peso_3() {
        let mut b = Tabela::nova();
        let mut d = Tabela::nova();
        b.q[1][37][3] = 1.0;
        b.n[1][37][3] = 10;
        d.q[1][37][3] = -1.0;
        d.n[1][37][3] = 5;
        let c = combinar(&b, Some(&d), 3.0);
        assert!((c.q[1][37][3] - (-0.2)).abs() < 1e-12);
        assert_eq!(c.n[1][37][3], 15);
    }

    #[test]
    fn combinar_sem_demo() {
        let mut b = Tabela::nova();
        b.q[2][10][3] = 0.7;
        b.n[2][10][3] = 4;
        assert_eq!(combinar(&b, None, 3.0), b);
    }

    #[test]
    fn combinar_vazia() {
        let c = combinar(&Tabela::nova(), Some(&Tabela::nova()), 3.0);
        assert_eq!(c.q[0][0][0], 0.0);
        assert_eq!(c, Tabela::nova());
    }

    #[test]
    fn validas() {
        assert!(!acoes_validas(SEM_POSICAO).contains(&3));
        assert_eq!(acoes_validas(SEM_POSICAO), &[0, 1, 2]);
        assert_eq!(acoes_validas(COMPRADO), &[0, 3]);
        assert_eq!(acoes_validas(VENDIDO), &[0, 3]);
    }

    #[test]
    fn lados_independentes() {
        let mut t = Tabela::nova();
        t.atualizar(COMPRADO, 37, FECHAR, 1.0, 0.0, 0.5, 0.9);
        assert_eq!(t.q[VENDIDO as usize][37][FECHAR as usize], 0.0);
        assert_eq!(t.n[VENDIDO as usize][37][FECHAR as usize], 0);
        assert!(t.q[COMPRADO as usize][37][FECHAR as usize] > 0.0);
    }

    #[test]
    fn max_valido_ignora_invalidas() {
        let mut t = Tabela::nova();
        t.q[1][3][1] = 9.0;
        t.q[1][3][3] = 2.0;
        assert_eq!(max_valido(&t, COMPRADO, 3), 2.0);
    }
}
