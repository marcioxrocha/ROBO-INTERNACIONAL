//+------------------------------------------------------------------+
//| OTELO v1 - testes das funcoes puras (script, nao envia ordens)   |
//| Resultado em MQL5\Files\otelo_testes.txt e na aba Experts.       |
//+------------------------------------------------------------------+
#property strict
#property script_show_inputs
#include "..\BASE\otelo.tempo.mqh"
#include "..\BASE\otelo.sinal.mqh"
#include "..\BASE\otelo.risco.mqh"

input bool InpFecharTerminal = false;   // Fecha o terminal ao terminar (uso automatizado)

int g_ok = 0, g_falha = 0, g_arq = INVALID_HANDLE;

void Confere(const bool cond, const string nome)
{
   if(cond) g_ok++; else g_falha++;
   string x = (cond ? "ok     " : "FALHA  ") + nome;
   Print(x);
   if(g_arq != INVALID_HANDLE) FileWriteString(g_arq, x + "\r\n");
}

//--- serie M1 ligando os pontos em linha reta; o pivo toca exatamente o ponto
void Serie(const double &pontos[], const int &passos[], MqlRates &r[])
{
   ArrayResize(r, 0);
   datetime t = D'2026.11.11 15:00';
   int n = 0;
   for(int k = 1; k < ArraySize(pontos); k++)
   {
      double de = pontos[k - 1], d = (pontos[k] - de) / passos[k - 1];
      for(int i = 0; i < passos[k - 1]; i++)
      {
         ArrayResize(r, n + 1);
         r[n].time        = t + n * 60;
         r[n].open        = de + d * i;
         r[n].close       = de + d * (i + 1);
         r[n].high        = MathMax(r[n].open, r[n].close) + 0.2;
         r[n].low         = MathMin(r[n].open, r[n].close);
         r[n].tick_volume = 100;
         r[n].spread      = 0;
         r[n].real_volume = 0;
         n++;
      }
   }
}

void Corta(const MqlRates &de[], MqlRates &para[], const int n)
{
   ArrayResize(para, n);
   for(int i = 0; i < n; i++) para[i] = de[i];
}

OteloParams Padrao()
{
   OteloParams p;
   p.numPivos      = 4;
   p.forca         = 3;
   p.encurtamento  = 1.0;
   p.pernaMinATR   = 1.0;
   p.rompMinATR    = 0.05;
   p.barrasRetorno = 15;
   p.gatilhoFecha  = false;
   p.filtroVolume  = false;
   p.volPeriodo    = 20;
   p.volFator      = 1.2;
   return p;
}

ENUM_OTELO_MOTIVO Roda(const MqlRates &r[], const int dir, const OteloParams &p, OteloSinal &s)
{
   return OteloDetecta(r, 60, r, OteloATR(r, 14), dir, p, s);
}

void TestaSinal()
{
   OteloSinal s;
   MqlRates r[], v[], c[];
   //--- fundos 960, 930, 915, 910: pernas 30 > 15 > 5 e volta acima de 915
   double pts[] = {990, 1000, 960, 975, 930, 945, 915, 925, 910, 918};
   int    ps[]  = {10, 10, 5, 8, 5, 6, 5, 6, 3};
   Serie(pts, ps, r);
   Confere(Roda(r, 1, Padrao(), s) == OTM_OK, "compra: desaceleracao + falso rompimento + gatilho");
   Confere(s.dir == 1 && MathAbs(s.extremo - 910) < 1e-6 && MathAbs(s.referencia - 915) < 1e-6, "compra: extremo 910 e referencia 915");
   Confere(MathAbs(s.pernaInicial - 30) < 1e-6 && MathAbs(s.pernaFinal - 5) < 1e-6, "compra: pernas 30 e 5");
   Confere(MathAbs(s.zona - 925.2) < 1e-6, "compra: zona de conflito no topo 925.2");
   Confere(Roda(r, -1, Padrao(), s) != OTM_OK, "a mesma serie nao gera venda");

   //--- espelho da serie gera venda com os mesmos valores refletidos
   ArrayResize(v, ArraySize(r));
   for(int i = 0; i < ArraySize(r); i++)
   {
      v[i]       = r[i];
      v[i].open  = 2000 - r[i].open;
      v[i].close = 2000 - r[i].close;
      v[i].high  = 2000 - r[i].low;
      v[i].low   = 2000 - r[i].high;
   }
   Confere(Roda(v, -1, Padrao(), s) == OTM_OK && s.dir == -1 && MathAbs(s.extremo - 1090) < 1e-6 && MathAbs(s.referencia - 1085) < 1e-6,
           "venda: espelho gera extremo 1090 e referencia 1085");

   //--- novo fundo acelera: 30, 15 e 25
   double ac[] = {990, 1000, 960, 975, 930, 945, 915, 925, 890, 918};
   int    pa[] = {10, 10, 5, 8, 5, 6, 5, 6, 3};
   Serie(ac, pa, r);
   Confere(Roda(r, 1, Padrao(), s) == OTM_ACELEROU, "aceleracao invalida a tese");

   //--- furou e nao voltou
   double sv[] = {990, 1000, 960, 975, 930, 945, 915, 925, 910, 913};
   Serie(sv, ps, r);
   Confere(Roda(r, 1, Padrao(), s) == OTM_RETORNO, "sem fechamento de volta nao ha sinal");

   //--- so dois fundos antes do rompimento
   double pp[] = {990, 1000, 930, 945, 915, 925, 910, 918};
   int    pq[] = {20, 20, 5, 6, 5, 6, 3};
   Serie(pp, pq, r);
   Confere(Roda(r, 1, Padrao(), s) == OTM_PIVOS, "faltando fundos nao ha sinal");
   OteloParams p3 = Padrao();
   p3.numPivos = 3;
   Confere(Roda(r, 1, p3, s) == OTM_OK, "com InpNumPivos=3 a mesma serie vale (15 > 5)");

   //--- ultimo candle ainda faz nova minima
   Serie(pts, ps, r);
   Corta(r, c, ArraySize(r) - 3);
   Confere(Roda(c, 1, Padrao(), s) != OTM_OK, "no candle do extremo ainda nao ha entrada");
   r[ArraySize(r) - 1].high = r[ArraySize(r) - 2].high - 0.1;
   Confere(Roda(r, 1, Padrao(), s) == OTM_GATILHO, "sem maxima maior nao ha gatilho");

   //--- volume
   Serie(pts, ps, r);
   OteloParams pv = Padrao();
   pv.filtroVolume = true;
   Confere(Roda(r, 1, pv, s) == OTM_VOLUME, "filtro de volume recusa volume na media");
   for(int i = ArraySize(r) - 3; i < ArraySize(r); i++) r[i].tick_volume = 300;
   Confere(Roda(r, 1, pv, s) == OTM_OK, "filtro de volume aceita rejeicao com 3x a media");
}

void TestaTempo()
{
   COteloRelogio k;
   k.Init(2, DST_EUROPA);
   k.sessao[OTELO_NY].ativa = true;
   k.sessao[OTELO_NY].abertura = 570;
   k.sessao[OTELO_NY].espera = 30;
   k.sessao[OTELO_NY].duracao = 120;
   k.sessao[OTELO_NY].fechamento = 960;
   k.sessao[OTELO_ASIA].ativa = true;
   k.sessao[OTELO_ASIA].abertura = 540;
   k.sessao[OTELO_ASIA].espera = 30;
   k.sessao[OTELO_ASIA].duracao = 180;
   k.sessao[OTELO_ASIA].fechamento = 930;

   Confere(OteloDomingo(2026, 3, 2) == D'2026.03.08' && OteloDomingo(2026, 11, 1) == D'2026.11.01', "EUA 2026: 08/03 e 01/11");
   Confere(OteloDomingo(2026, 3, 0) == D'2026.03.29' && OteloDomingo(2026, 10, 0) == D'2026.10.25', "Europa 2026: 29/03 e 25/10");
   //--- abertura de NY no servidor do XM; 28/10 foi conferida no historico do US100Cash
   Confere(k.Abertura(OTELO_NY, D'2026.11.11 12:00') == D'2026.11.11 16:30', "NY abre 16:30 no inverno");
   Confere(k.Abertura(OTELO_NY, D'2026.07.15 12:00') == D'2026.07.15 16:30', "NY abre 16:30 no verao");
   Confere(k.Abertura(OTELO_NY, D'2026.10.28 12:00') == D'2026.10.28 15:30', "NY abre 15:30 em 28/10 (so EUA em horario de verao)");
   Confere(k.Abertura(OTELO_NY, D'2026.03.18 12:00') == D'2026.03.18 15:30', "NY abre 15:30 em 18/03");
   Confere(k.Abertura(OTELO_ASIA, D'2026.11.11 02:00') == D'2026.11.11 02:00', "Toquio abre 02:00 no inverno");
   Confere(k.Abertura(OTELO_ASIA, D'2026.07.15 03:00') == D'2026.07.15 03:00', "Toquio abre 03:00 no verao");
   Confere(!k.JanelaAberta(OTELO_NY, D'2026.11.11 16:59') && k.JanelaAberta(OTELO_NY, D'2026.11.11 17:00'), "janela de NY comeca apos a espera");
   Confere(k.JanelaAberta(OTELO_NY, D'2026.11.11 18:29') && !k.JanelaAberta(OTELO_NY, D'2026.11.11 18:30'), "janela de NY termina em 120 min");
   Confere(!k.JanelaAberta(OTELO_NY, D'2026.11.14 17:30'), "sabado nao abre janela");
   Confere(k.FechamentoAnterior(OTELO_NY, D'2026.11.16 17:00') == D'2026.11.13 23:00', "segunda usa o fechamento de sexta em NY");
   Confere(k.FechamentoAnterior(OTELO_ASIA, D'2026.11.11 03:00') == D'2026.11.10 08:30', "Asia usa o fechamento anterior de Toquio");
   Confere(k.PrazoDaEntrada(D'2026.11.11 17:30') == D'2026.11.11 23:00' && k.PrazoDaEntrada(D'2026.11.11 03:00') == D'2026.11.11 08:30', "prazo = fechamento da sessao da entrada");
   Confere(k.FimDeSemana(D'2026.11.13 22:50') && !k.FimDeSemana(D'2026.11.13 22:49') && !k.FimDeSemana(D'2026.11.12 23:30'), "fim de semana comeca 10 min antes do fechamento de sexta");
   datetime t = D'2026.10.28 15:30';
   Confere(k.ParaServidor(k.ParaGMT(t)) == t, "ida e volta servidor/GMT");
   Confere(OteloMinutos("09:30") == 570 && OteloMinutos("25:00") < 0 && OteloMinutos("x") < 0, "leitura de horario");
}

void TestaLote()
{
   double p = 0;
   Confere(!COteloRisco::DivideLote(0.1, 50, 0.1, 0.1, p), "0.1 com minimo 0.1 nao e divisivel");
   Confere(COteloRisco::DivideLote(0.2, 50, 0.1, 0.1, p) && MathAbs(p - 0.1) < 1e-9, "0.2 divide em 0.1 + 0.1");
   Confere(COteloRisco::DivideLote(0.3, 50, 0.1, 0.1, p) && MathAbs(p - 0.2) < 1e-9, "0.3 realiza 0.2 e deixa 0.1");
   Confere(COteloRisco::DivideLote(0.047, 50, 0.01, 0.001, p) && MathAbs(p - 0.024) < 1e-9, "0.047 com passo 0.001 realiza 0.024");
   Confere(COteloRisco::DivideLote(0.02, 60, 0.01, 0.01, p) && MathAbs(p - 0.01) < 1e-9, "60% de 0.02 respeita o minimo do saldo");
   Confere(!COteloRisco::DivideLote(0.0, 50, 0.01, 0.01, p), "lote zero nao opera");
}

void OnStart()
{
   g_arq = FileOpen("otelo_testes.txt", FILE_WRITE | FILE_BIN | FILE_ANSI);
   TestaSinal();
   TestaTempo();
   TestaLote();
   string fim = StringFormat("TOTAL: %d ok, %d falhas", g_ok, g_falha);
   Print(fim);
   if(g_arq != INVALID_HANDLE)
   {
      FileWriteString(g_arq, fim + "\r\n");
      FileClose(g_arq);
   }
   if(InpFecharTerminal) TerminalClose(g_falha);
}
