//+------------------------------------------------------------------+
//| OTELO v2 - testes das funcoes puras (usado pelo script e pelo EA)|
//+------------------------------------------------------------------+
#ifndef OTELO2_TESTES_MQH
#define OTELO2_TESTES_MQH
#include "..\BASE\otelo.tempo.mqh"
#include "..\BASE\otelo.sinal.mqh"
#include "..\BASE\otelo.risco.mqh"
#include "..\BASE\otelo.ciclo.mqh"
int g_ok = 0, g_falha = 0, g_arq = INVALID_HANDLE;

void Confere(const bool cond, const string nome)
{
   if(cond) g_ok++; else g_falha++;
   string x = (cond ? "ok     " : "FALHA  ") + nome;
   Print(x);
   if(g_arq != INVALID_HANDLE) FileWriteString(g_arq, x + "\r\n");
}

bool Perto(const double a, const double b, const double tol = 1e-6) { return MathAbs(a - b) <= tol; }

void Barra(MqlRates &r, const double o, const double h, const double l, const double c, const long v = 100)
{
   r.time = 0; r.open = o; r.high = h; r.low = l; r.close = c; r.tick_volume = v; r.spread = 0; r.real_volume = 0;
}

void TestaBandas()
{
   Confere(Perto(JustNivel(100000, 1.0, 0.5, 0, 1), 99000), "banda inferior 1% de 100000 = 99000");
   Confere(Perto(JustNivel(100000, 1.0, 0.5, 0, -1), 101000), "banda superior 1% de 100000 = 101000");
   Confere(Perto(JustNivel(100000, 1.0, 0.5, 2, 1), 98000), "nivel 2 da compra (1% + 2 x 0,5%) = 98000");
   Confere(Perto(JustNivel(1.1, 2.0, 0.5, 1, -1), 1.1 * 1.025, 1e-12), "nivel 1 da venda com banda 2%");
}

void TestaBarras()
{
   MqlRates a, b;
   Barra(a, 10, 12, 9, 11);
   Barra(b, 11, 13, 10, 12);
   Confere(JustUpBar(a, b) && !JustDownBar(a, b), "Up Bar: maxima e minima maiores");
   Barra(b, 11, 13, 9, 12);
   Confere(!JustUpBar(a, b), "minima igual nao e Up Bar (estritamente maior)");
   Barra(b, 10, 11, 8, 9);
   Confere(JustDownBar(a, b) && !JustUpBar(a, b), "Down Bar: maxima e minima menores");
   Barra(b, 10, 13, 8, 11);
   Confere(!JustUpBar(a, b) && !JustDownBar(a, b), "barra de expansao nao e Up nem Down Bar");
}

void TestaZ()
{
   MqlRates r[];
   ArrayResize(r, 30);
   for(int i = 0; i < 30; i++) Barra(r[i], 100, 101, 99, 100 + ((i % 2) == 0 ? 1 : -1));
   double m, d;
   Confere(JustMediaDesvio(r, 19, 20, m, d) && Perto(m, 100) && Perto(d, 1), "media 100 e desvio 1 em serie alternada");
   //--- esticou para baixo na barra 27 e voltou nas 28-29
   r[27].close = 95;
   r[28].close = 99;
   r[29].close = 100;
   Confere(JustZScore(r, 27, 20) < -1.5, "Z da barra esticada < -1,5");
   Confere(JustZRecuperou(r, 20, 1.5, 5, 1), "compra: Z esticou e voltou dentro de 5 barras");
   Confere(!JustZRecuperou(r, 20, 1.5, 5, -1), "venda: sem esticada para cima, nao confirma");
   r[29].close = 94;
   Confere(!JustZRecuperou(r, 20, 1.5, 5, 1), "ultima barra ainda esticada: nao recuperou");
}

void TestaVolumeExtremo()
{
   MqlRates r[];
   ArrayResize(r, 6);
   for(int i = 0; i < 6; i++) Barra(r[i], 100, 101 + i, 99 - i, 100, 100);
   r[5].tick_volume = 150;
   Confere(JustVolumeAcima(r, 5, 1.2), "volume 150 >= media 100 x 1,2");
   Confere(!JustVolumeAcima(r, 5, 1.6), "volume 150 < media 100 x 1,6");
   Confere(Perto(JustExtremo(r, 3, 1), 94), "menor minima das 3 ultimas = 94");
   Confere(Perto(JustExtremo(r, 3, -1), 106), "maior maxima das 3 ultimas = 106");
}

void TestaAncora()
{
   MqlRates r[];
   ArrayResize(r, 3);
   Barra(r[0], 100, 100, 100, 100, 100);
   Barra(r[1], 110, 110, 110, 110, 300);
   Barra(r[2], 120, 120, 120, 120, 100);
   Confere(Perto(JustVWAP(r), 110), "VWAP pondera pelo volume");
   r[1].tick_volume = 1000;
   double poc = JustPOC(r, 0.5);
   Confere(MathAbs(poc - 110) < 110 * 0.005, StringFormat("POC na faixa de maior volume (%.3f)", poc));
}

void TestaLote()
{
   Confere(Perto(CJustRisco::Arredonda(0.0379, 0.01, 100, 0.01), 0.03), "lote 0,0379 arredonda para BAIXO: 0,03");
   Confere(Perto(CJustRisco::Arredonda(0.0099, 0.01, 100, 0.01), 0), "abaixo do minimo vira 0 (recusa)");
   Confere(Perto(CJustRisco::Arredonda(250, 0.01, 100, 0.01), 100), "limitado ao maximo");
   Confere(Perto(CJustRisco::Arredonda(1.25, 0.1, 50, 0.1), 1.2), "passo 0,1");
   double p;
   Confere(!CJustRisco::DivideLote(0.01, 50, 0.01, 0.01, p), "0,01 nao divide (BTC precisa de 0,02)");
   Confere(CJustRisco::DivideLote(0.02, 50, 0.01, 0.01, p) && Perto(p, 0.01), "0,02 divide em 0,01 + 0,01");
   Confere(CJustRisco::DivideLote(0.05, 20, 0.01, 0.01, p) && Perto(p, 0.01), "20% de 0,05 = 0,01");
   Confere(CJustRisco::DivideLote(0.03, 50, 0.01, 0.01, p) && Perto(p, 0.01), "50% de 0,03 arredonda para baixo: 0,01");
   Confere(Perto(CJustRisco::TetoPatrimonio(10000, 0.1), 0.1) && Perto(CJustRisco::TetoPatrimonio(40000, 0.1), 0.2), "teto sqrt: 10k -> 0,1 e 40k -> 0,2");
   Confere(CJustRisco::TetoPatrimonio(10000, 0) > 1e100, "fator 0 desliga o teto");
}

void TestaTempo()
{
   CJustRelogio rel;
   rel.Init(2, JDST_EUROPA);
   //--- inverno: servidor GMT+2. 10/01/2026 15:00 servidor = 13:00 UTC; corte 00 UTC = 02:00 servidor
   Confere(rel.CorteAnterior(D'2026.01.10 15:00', 0) == D'2026.01.10 02:00', "inverno: corte 00 UTC = 02:00 do servidor");
   Confere(rel.CorteAnterior(D'2026.01.10 01:30', 0) == D'2026.01.09 02:00', "antes do corte: vale o do dia anterior");
   //--- verao europeu: GMT+3. 15/07/2026: corte 00 UTC = 03:00 servidor
   Confere(rel.CorteAnterior(D'2026.07.15 12:00', 0) == D'2026.07.15 03:00', "verao: corte 00 UTC = 03:00 do servidor");
   //--- virada do DST: domingo 29/03/2026 01:00 UTC. Na segunda 30/03 o corte ja e 03:00
   Confere(rel.CorteAnterior(D'2026.03.30 10:00', 0) == D'2026.03.30 03:00', "depois da virada de marco: 03:00");
   Confere(rel.CorteAnterior(D'2026.03.28 10:00', 0) == D'2026.03.28 02:00', "antes da virada de marco: 02:00");
   Confere(rel.CorteAnterior(D'2026.10.26 10:00', 21) == D'2026.10.25 23:00', "corte 21 UTC depois da virada de outubro: 23:00 do dia anterior");
   //--- BRT = UTC-3: 10:00 BRT = 13:00 UTC = 15:00 servidor (inverno) / 16:00 (verao)
   Confere(rel.Minuto(D'2026.01.10 15:00', FUSO_BRT) == 600, "inverno: 15:00 servidor = 10:00 BRT");
   Confere(rel.Minuto(D'2026.07.15 16:00', FUSO_BRT) == 600, "verao: 16:00 servidor = 10:00 BRT");
   Confere(rel.Minuto(D'2026.07.15 16:00', FUSO_SERVIDOR) == 960, "fuso do servidor devolve a hora do servidor");
}

void TestaJanelas()
{
   int a[], b[];
   Confere(JustLeJanelas("21:30-00:30,04:00-06:00,10:00-11:30", a, b) && ArraySize(a) == 3, "le 3 janelas");
   Confere(JustDentro(23 * 60, a[0], b[0]) && JustDentro(10, a[0], b[0]) && !JustDentro(60, a[0], b[0]), "janela que cruza a meia-noite");
   Confere(JustDentro(600, a[2], b[2]) && !JustDentro(690, a[2], b[2]), "10:00 dentro e 11:30 fora de 10:00-11:30");
   Confere(JustLeJanelas("00:00-24:00", a, b) && JustDentro(0, a[0], b[0]) && JustDentro(1439, a[0], b[0]), "00:00-24:00 cobre o dia inteiro");
   Confere(JustLeJanelas("21:30-23:00,04:00-05:00,10:00-11:30", a, b) && JustDentro(22 * 60, a[0], b[0]) && !JustDentro(5 * 60, a[1], b[1]),
           "janelas padrao do roteiro: 22:00 dentro, 05:00 fora");
   Confere(!JustLeJanelas("10:00-25:00", a, b), "hora invalida recusada");
   Confere(!JustLeJanelas("10:00", a, b), "item sem fim recusado");
}

void TestaCiclo()
{
   //--- roteiro: compra a 100, alvo 0,40% (100,40), stop 0,20% (99,80). P1 em 50% do caminho (100,20) fecha 50% de 1 lote.
   //--- Realizado = 0,5 x 0,20 = 0,10 (valor 1 por unidade). BE efetivo do 0,5 restante = 100 - 0,10/0,5 = 99,80 = o stop original.
   Confere(Perto(JustBEEfetivo(100, 0.10, 0.5, 1.0, 1), 99.80, 1e-9), "padroes do roteiro: BE efetivo da compra cai no stop original");
   Confere(Perto(JustBEEfetivo(100, 0.10, 0.5, 1.0, -1), 100.20, 1e-9), "venda: BE efetivo acima do medio");
   Confere(Perto(JustBEEfetivo(100, 0, 0.5, 1.0, 1), 100), "sem realizado, BE efetivo = medio");
   //--- giro: recompra 0,5 a 100,05 (acima do BE 99,80). Novo medio 100,025, BE = 100,025 - 0,10/1,0 = 99,925 (mais apertado)
   double medio = (100.0 * 0.5 + 100.05 * 0.5) / 1.0, be2 = JustBEEfetivo(medio, 0.10, 1.0, 1.0, 1);
   Confere(Perto(be2, 99.925, 1e-9) && be2 > 99.80, "giro: BE efetivo recalculado fica mais apertado que o anterior");
   Confere(Perto(JustMaisApertado(99.8, 99.9, 1), 99.9) && Perto(JustMaisApertado(100.2, 100.1, -1), 100.1) && Perto(JustMaisApertado(0, 99.9, 1), 99.9),
           "stop mais apertado: maior na compra, menor na venda, 0 = sem stop");

   double vol[], ab[], f[];
   ArrayResize(vol, 1); ArrayResize(ab, 1);
   vol[0] = 0.10; ab[0] = 100;
   Confere(Perto(JustPlanoFechamento(vol, ab, 1, 0.05, 0.01, 0.01, f), 0.05) && Perto(f[0], 0.05), "1 ticket: fecha 0,05 de 0,10");
   ArrayResize(vol, 2); ArrayResize(ab, 2);
   vol[0] = 0.03; ab[0] = 99;  vol[1] = 0.03; ab[1] = 100;
   Confere(Perto(JustPlanoFechamento(vol, ab, 1, 0.04, 0.01, 0.01, f), 0.04) && Perto(f[1], 0.03) && Perto(f[0], 0.01),
           "compra: fecha primeiro o ticket mais caro (100) inteiro, depois 0,01 do outro");
   Confere(Perto(JustPlanoFechamento(vol, ab, -1, 0.04, 0.01, 0.01, f), 0.04) && Perto(f[0], 0.03) && Perto(f[1], 0.01),
           "venda: fecha primeiro o ticket mais barato (99)");
   vol[0] = 0.02; ab[0] = 99;  vol[1] = 0.03; ab[1] = 100;
   Confere(Perto(JustPlanoFechamento(vol, ab, 1, 0.025, 0.01, 0.001, f), 0.02) && Perto(f[1], 0.02) && Perto(f[0], 0),
           "nunca deixa menos que o lote minimo num ticket: de 0,025 pedidos fecha 0,02");
   double p1 = 0, p2 = 0;
   Confere(CJustRisco::DivideLote(0.03, 50, 0.01, 0.01, p1) && CJustRisco::DivideLote(0.03 - p1, 50, 0.01, 0.01, p2) && Perto(p1, 0.01) && Perto(p2, 0.01),
           "0,03 lote ja faz P1 e P2 (0,01 + 0,01, runner 0,01)");
   Confere(CJustRisco::DivideLote(0.02, 50, 0.01, 0.01, p1) && !CJustRisco::DivideLote(0.02 - p1, 50, 0.01, 0.01, p2), "0,02 lote: so P1");
}

void RodaTestes()
{
   g_arq = FileOpen("otelo2_testes.txt", FILE_WRITE | FILE_TXT | FILE_ANSI);
   TestaBandas();
   TestaBarras();
   TestaZ();
   TestaVolumeExtremo();
   TestaAncora();
   TestaLote();
   TestaTempo();
   TestaJanelas();
   TestaCiclo();
   string fim = StringFormat("RESULTADO: %d ok, %d falhas", g_ok, g_falha);
   Print(fim);
   if(g_arq != INVALID_HANDLE)
   {
      FileWriteString(g_arq, fim + "\r\n");
      FileClose(g_arq);
   }
}
#endif
