//+------------------------------------------------------------------+
//|                                                      MEDIDOR.mq5 |
//|  BRAVO v1 - sonda de Fase 0. NAO OPERA.                          |
//|                                                                  |
//|  Para cada sinal grava o desfecho em R com primeira ocorrencia:  |
//|  se o stop de -1R chegou antes de +kR, o resultado e -1R; se o    |
//|  +kR chegou antes, e +kR; se o horizonte acabar sem nenhum, e 0. |
//|                                                                  |
//|  Medir MFE e MAE de forma independente (como na primeira versao) |
//|  nao serve: com R pequeno os dois estouram em ~90% das vezes e    |
//|  uma entrada aleatoria produz o mesmo numero.                    |
//|                                                                  |
//|  Cada sinal tem um gemeo ALEATORIO aberto no mesmo tick e preco, |
//|  com direcao sorteada. Se o sinal nao bater o aleatorio, nao ha  |
//|  edge — o que a metrica tem que provar e a diferenca, nao o      |
//|  numero absoluto.                                                |
//|                                                                  |
//|  Custo de R$ 0,51 por contrato = 2,55 pts (0,20 R$/pt) e         |
//|  descontado dos dois lados.                                      |
//+------------------------------------------------------------------+
#property copyright "Expert Developer"
#property version   "1.2026.10.17"
#property description "BRAVO v1 - sonda de Fase 0 (nao opera)"
#property strict

#include "./../BASE/fluxo.mqh"

input group "--- Medicao ---"
input int      InpHorizonteMin = 120;    // Horizonte de acompanhamento (minutos)
input double   InpATRMultiplo  = 1.0;    // Stop de referencia em multiplos de ATR M1
input int      InpATRPeriodo   = 14;     // Periodo do ATR
input double   InpCustoPts     = 2.55;   // R$0,51 / R$0,20 = custo por contrato em pontos
input double   InpCadenciaMin  = 0.25;   // |cadencia| minima para sinal de fluxo
input double   InpPersistMin   = 0.60;   // Persistencia minima
input double   InpExaustaoMin  = 0.50;   // Exaustao minima
input double   InpBasisZ       = 1.50;   // |z| minimo do basis

input group "--- Absorcao (esforco sem resultado) ---"
input double   InpAbsVolMult     = 2.0;  // Volume da barra >= X x media de 20
input double   InpAbsRangeMult   = 1.0;  // Amplitude da barra <= Y x ATR20 (0.6 x 2.0x = 1 barra em 440k)
input int      InpAbsExtremoN    = 0;    // Filtro: perto de extremo de N barras (0=off)
input int      InpCooldownMin    = 30;   // Anti-agrupamento: 1 sinal por N minutos

#define N_MOD 4

CFluxo g_fluxo;
CBasis g_basis;

//--- uma posicao virtual por modulo, para sinal e para o gemeo aleatorio
struct SAberto {
   bool     ativo;
   int      dir;
   datetime t0;
   double   entrada;
   double   r;
   double   mfe;
   double   mae;
   bool     stop;
   double   mfeStop;
   int      ano;
};

SAberto g_sig[N_MOD];
SAberto g_bas[N_MOD];

struct SRes {
   int    ano;
   double r1;
   double r2;
   double r3;
};

SRes g_sigFluxo[], g_sigExa[], g_sigBasis[], g_sigAbs[];
SRes g_basFluxo[], g_basExa[], g_basBasis[], g_basAbs[];

double g_cadMax = 0.0, g_persMax = 0.0;
long   g_avals  = 0;

//+------------------------------------------------------------------+
double atrM1() {
   double buf[];
   int h = iATR(_Symbol, PERIOD_M1, InpATRPeriodo);
   if(h == INVALID_HANDLE) return(0.0);
   if(CopyBuffer(h, 0, 1, 1, buf) != 1) return(0.0);
   return(buf[0]);
}

//+------------------------------------------------------------------+
void abre(SAberto &a, int dir, double preco, double r, datetime t, int ano) {
   a.ativo   = true;
   a.dir     = dir;
   a.entrada = preco;
   a.r       = r;
   a.t0      = t;
   a.mfe     = 0.0;
   a.mae     = 0.0;
   a.stop    = false;
   a.mfeStop = 0.0;
   a.ano     = ano;
}

//+------------------------------------------------------------------+
void fecha(SAberto &a, SRes &arr[]) {
   int n = ArraySize(arr);
   ArrayResize(arr, n + 1);
   double custoR = (a.r > 0.0) ? InpCustoPts / a.r : 0.0;

   for(int k = 1; k <= 3; k++) {
      double out;
      if(a.stop) out = (a.mfeStop >= (double)k * a.r) ? (double)k : -1.0;
      else       out = (a.mfe     >= (double)k * a.r) ? (double)k : 0.0;
      out -= custoR;
      if(k == 1) arr[n].r1 = out;
      if(k == 2) arr[n].r2 = out;
      if(k == 3) arr[n].r3 = out;
   }
   arr[n].ano = a.ano;
   a.ativo = false;
}

//+------------------------------------------------------------------+
void relata(const string nome, const SRes &arr[]) {
   int n = ArraySize(arr);
   if(n == 0) { PrintFormat("PORTAO %-9s n=0", nome); return; }

   string linha = StringFormat("PORTAO %-9s n=%d", nome, n);
   for(int k = 1; k <= 3; k++) {
      double soma = 0.0, acertos = 0.0;
      for(int i = 0; i < n; i++) {
         double v = (k == 1) ? arr[i].r1 : (k == 2 ? arr[i].r2 : arr[i].r3);
         soma += v;
         if(v > 0.0) acertos++;
      }
      linha += StringFormat(" | %dR media=%+.3f acerto=%.2f", k, soma / n, acertos / n);
   }
   Print(linha);

   //--- por ano, no alvo 2R
   int anos[16]; double somaAno[16]; int cntAno[16]; int na = 0;
   for(int i = 0; i < n; i++) {
      int p = -1;
      for(int j = 0; j < na; j++) if(anos[j] == arr[i].ano) { p = j; break; }
      if(p < 0) { p = na; anos[na] = arr[i].ano; somaAno[na] = 0.0; cntAno[na] = 0; na++; }
      somaAno[p] += arr[i].r2;
      cntAno[p]++;
   }
   string porAno = "  ANO " + nome + ":";
   int positivos = 0;
   for(int j = 0; j < na; j++) {
      double med = somaAno[j] / cntAno[j];
      if(med > 0.0) positivos++;
      porAno += StringFormat(" %d=%+.2f(n=%d)", anos[j], med, cntAno[j]);
   }
   Print(porAno);
   PrintFormat("  ANO %s: %d de %d anos positivos", nome, positivos, na);
}

//+------------------------------------------------------------------+
void dispara(int i, int dir, double preco, double r, datetime t, int ano) {
   if(g_sig[i].ativo) return;
   abre(g_sig[i], dir, preco, r, t, ano);

   //--- gemeo aleatorio no MESMO tick e preco
   if(!g_bas[i].ativo) {
      MqlDateTime dt; TimeToStruct(t, dt);
      int dirAle = ((MathRand() % 2) == 0) ? 1 : -1;
      abre(g_bas[i], dirAle, preco, r, t, ano);
   }
}

//+------------------------------------------------------------------+
int OnInit() {
   if(InpHorizonteMin < 1 || InpATRMultiplo <= 0.0 || InpATRPeriodo < 1)
      return(INIT_PARAMETERS_INCORRECT);

   MathSrand(20261017);          // baseline reproduzivel

   if(!g_fluxo.init(_Symbol, NIVEL_NAO_DETECTADO, 30)) {
      Print("FALHA: init do CFluxo");
      return(INIT_FAILED);
   }
   g_basis.init();
   for(int i = 0; i < N_MOD; i++) { g_sig[i].ativo = false; g_bas[i].ativo = false; }

   PrintFormat("MEDIDOR iniciado em %s | horizonte %d min | ATR %.2f | custo %.2f pts",
               _Symbol, InpHorizonteMin, InpATRMultiplo, InpCustoPts);
   return(INIT_SUCCEEDED);
}

//+------------------------------------------------------------------+
void OnDeinit(const int reason) {
   PrintFormat("DIAG nivel=%s avaliacoes=%d cadMax=%.2f persMax=%.2f",
               EnumToString(g_fluxo.nivel()), g_avals, g_cadMax, g_persMax);

   relata("fluxo",    g_sigFluxo); relata("baseline_fluxo",    g_basFluxo);
   relata("exaustao", g_sigExa);   relata("baseline_exaustao", g_basExa);
   relata("basis",    g_sigBasis); relata("baseline_basis",    g_basBasis);
   relata("absorcao", g_sigAbs);   relata("baseline_absorcao", g_basAbs);
}

//+------------------------------------------------------------------+
void acompanha(SAberto &a, const MqlTick &t, SRes &arr[]) {
   if(!a.ativo) return;
   double atual = (a.dir > 0) ? t.bid : t.ask;
   if(atual > 0.0) {
      double mov = (atual - a.entrada) * a.dir;
      if(mov > a.mfe) a.mfe = mov;
      if(mov < a.mae) a.mae = mov;
      if(!a.stop && a.mae <= -a.r) { a.stop = true; a.mfeStop = a.mfe; }
   }
   if((long)(t.time - a.t0) >= (long)InpHorizonteMin * 60)
      fecha(a, arr);
}

//+------------------------------------------------------------------+
//| Absorcao: esforco (volume) sem resultado (amplitude).            |
//|                                                                  |
//| Direcao: como na barra NAO existe agressao assinada, uso o CLV   |
//| (posicao do fechamento na faixa) como proxy do lado agressor.    |
//| Fechou perto da maxima => comprador agrediu e foi absorvido =>   |
//| vende. Isso e proxy declarado, nao flag de agressor.             |
//+------------------------------------------------------------------+
void avaliaAbsorcao(const MqlRates &r, const MqlTick &t, int ano) {
   static datetime ultimoSinal = 0;
   if(ultimoSinal > 0 && (long)(r.time - ultimoSinal) < (long)InpCooldownMin * 60)
      return;

   MqlRates hist[];
   if(CopyRates(_Symbol, PERIOD_M1, 2, 20, hist) < 20) return;

   double somaVol = 0.0, somaRange = 0.0;
   double maior = -1e18, menor = 1e18;
   for(int i = 0; i < 20; i++) {
      somaVol   += (double)hist[i].tick_volume;
      somaRange += (hist[i].high - hist[i].low);
      if(hist[i].high > maior) maior = hist[i].high;
      if(hist[i].low  < menor) menor = hist[i].low;
   }
   double volMed = somaVol / 20.0;
   double atr20  = somaRange / 20.0;
   double range  = r.high - r.low;
   if(volMed <= 0.0 || atr20 <= 0.0) return;

   if((double)r.tick_volume < InpAbsVolMult * volMed)  return;
   if(range > InpAbsRangeMult * atr20)                 return;
   if(InpAbsExtremoN > 0) {
      bool pertoTopo = MathAbs(r.high - maior) <= 0.25 * atr20;
      bool pertoFundo = MathAbs(r.low - menor) <= 0.25 * atr20;
      if(!pertoTopo && !pertoFundo) return;
   }

   if(range <= 0.0) return;
   double clv = (((r.close - r.low) - (r.high - r.close)) / range);
   int dir = (clv > 0.0) ? -1 : 1;      // contra o lado que agrediu

   double rr = atrM1() * InpATRMultiplo;
   if(rr <= 0.0) return;

   dispara(3, dir, (dir > 0) ? t.ask : t.bid, rr, t.time, ano);
   ultimoSinal = r.time;
}

//+------------------------------------------------------------------+
void OnTick() {
   MqlTick t;
   if(!SymbolInfoTick(_Symbol, t)) return;

   static datetime ultimaBarra = 0;
   if(g_fluxo.nivel() == NIVEL_C) {
      MqlRates r[];
      if(CopyRates(_Symbol, PERIOD_M1, 1, 1, r) == 1 && r[0].time != ultimaBarra) {
         ultimaBarra = r[0].time;
         g_fluxo.atualiza(r[0]);
      }
   } else {
      g_fluxo.atualiza(t);
   }

   MetricasFluxo m = g_fluxo.metricas();
   if(m.minutos >= 10) {
      if(MathAbs(m.cadencia) > g_cadMax) g_cadMax = MathAbs(m.cadencia);
      if(m.persistencia > g_persMax)     g_persMax = m.persistencia;
      g_avals++;
   }

   MqlDateTime dh; TimeToStruct(t.time, dh);
   int ano = dh.year;

   static datetime ultimaBarraAbs = 0;
   MqlRates ra[];
   if(CopyRates(_Symbol, PERIOD_M1, 1, 1, ra) == 1 && ra[0].time != ultimaBarraAbs) {
      ultimaBarraAbs = ra[0].time;
      avaliaAbsorcao(ra[0], t, ano);
   }

   acompanha(g_sig[0], t, g_sigFluxo);
   acompanha(g_sig[1], t, g_sigExa);
   acompanha(g_sig[2], t, g_sigBasis);
   acompanha(g_bas[0], t, g_basFluxo);
   acompanha(g_bas[1], t, g_basExa);
   acompanha(g_bas[2], t, g_basBasis);
   acompanha(g_sig[3], t, g_sigAbs);
   acompanha(g_bas[3], t, g_basAbs);

   if(m.minutos < 10) return;

   double r = atrM1() * InpATRMultiplo;
   if(r <= 0.0) return;

   if(m.lado != 0 && MathAbs(m.cadencia) >= InpCadenciaMin && m.persistencia >= InpPersistMin)
      dispara(0, m.lado, (m.lado > 0) ? t.ask : t.bid, r, t.time, ano);

   if(m.lado != 0 && m.exaustao >= InpExaustaoMin &&
      ((m.aceleracao > 0 && m.lado < 0) || (m.aceleracao < 0 && m.lado > 0)))
      dispara(1, -m.lado, (-m.lado > 0) ? t.ask : t.bid, r, t.time, ano);

   int minutoDia = dh.hour * 60 + dh.min;
   if(minutoDia >= 600 && minutoDia <= 630) {
      MetricasBasis mb = g_basis.calcula(_Symbol, t.time);
      if(mb.valido && MathAbs(mb.z) >= InpBasisZ) {
         int dir = (mb.z > 0) ? -1 : 1;
         dispara(2, dir, (dir > 0) ? t.ask : t.bid, r, t.time, ano);
      }
   }
}
//+------------------------------------------------------------------+
