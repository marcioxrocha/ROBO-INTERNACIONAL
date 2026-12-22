//+------------------------------------------------------------------+
//| OTELO v1 - detector do Padrao da Desaceleracao                   |
//|                                                                  |
//| Funcoes puras (so recebem candles FECHADOS, em ordem             |
//| cronologica). So existe a logica de COMPRA; a venda usa os       |
//| mesmos candles espelhados (preco x -1).                          |
//|                                                                  |
//| 1. perna de queda a partir da maxima do periodo analisado        |
//| 2. fundos que renovam a minima: F1 > F2 > F3, e o extremo E      |
//| 3. encurtamento: (F3-E) < (F2-F3) < (F1-F2)                      |
//| 4. falso rompimento: fura F3 e FECHA de volta acima de F3        |
//| 5. gatilho (Dow): maxima maior e minima maior que o anterior     |
//+------------------------------------------------------------------+
#ifndef OTELO_SINAL_MQH
#define OTELO_SINAL_MQH

enum ENUM_OTELO_MOTIVO
{
   OTM_OK = 0,
   OTM_DADOS,
   OTM_EXTREMO,        // extremo recente nao e o da perna
   OTM_PIVOS,          // faltam fundos/topos consecutivos
   OTM_ACELEROU,       // sem encurtamento: tese invalidada
   OTM_AMPLITUDE,      // perna ou rompimento pequeno demais
   OTM_RETORNO,        // nao fechou de volta, ou demorou
   OTM_GATILHO,        // sem maxima maior + minima maior
   OTM_VOLUME,
   OTM_TOTAL
};

struct OteloParams
{
   int    numPivos;        // extremos consecutivos, contando o do falso rompimento (3 ou mais)
   int    forca;           // candles de cada lado do pivo
   double encurtamento;    // cada perna < anterior x fator
   double pernaMinATR;
   double rompMinATR;
   int    barrasRetorno;   // candles do gatilho entre furar a referencia e o sinal
   bool   gatilhoFecha;    // exige fechamento alem da maxima/minima anterior
   bool   filtroVolume;
   int    volPeriodo;
   double volFator;
};

struct OteloSinal
{
   int      dir;           // +1 compra, -1 venda
   double   extremo;
   datetime tExtremo;
   double   referencia;    // fundo/topo furado
   double   zona;          // topo/fundo entre a referencia e o extremo (1a zona de conflito)
   double   atr;
   double   pernaInicial;
   double   pernaFinal;
   double   razao;         // pernaFinal / pernaInicial
};

double OteloATR(const MqlRates &r[], const int periodo)
{
   int n = ArraySize(r);
   if(periodo < 1 || n < periodo + 1) return 0;
   double s = 0;
   for(int i = n - periodo; i < n; i++)
      s += MathMax(r[i].high, r[i - 1].close) - MathMin(r[i].low, r[i - 1].close);
   return s / periodo;
}

void OteloEspelha(const MqlRates &de[], MqlRates &para[], const int dir)
{
   int n = ArraySize(de);
   ArrayResize(para, n);
   for(int i = 0; i < n; i++)
   {
      para[i] = de[i];
      if(dir > 0) continue;
      para[i].open  = -de[i].open;
      para[i].close = -de[i].close;
      para[i].high  = -de[i].low;
      para[i].low   = -de[i].high;
   }
}

bool OteloFundo(const MqlRates &r[], const int i, const int k)
{
   if(i - k < 0 || i + k >= ArraySize(r)) return false;
   for(int j = 1; j <= k; j++)
      if(r[i - j].low <= r[i].low || r[i + j].low < r[i].low) return false;
   return true;
}

//--- pv = candles dos pivos, gt = candles do gatilho (so fechados)
ENUM_OTELO_MOTIVO OteloDetecta(const MqlRates &pv[], const int segPivo, const MqlRates &gt[],
                               const double atr, const int dir, const OteloParams &p, OteloSinal &s)
{
   ZeroMemory(s);
   int nP = ArraySize(pv), nG = ArraySize(gt);
   if(atr <= 0 || p.numPivos < 3 || nP < 2 * p.forca + 5 || nG < MathMax(p.barrasRetorno, p.volPeriodo) + 5) return OTM_DADOS;

   MqlRates P[], G[];
   OteloEspelha(pv, P, dir);
   OteloEspelha(gt, G, dir);
   int u = nG - 1;

   //--- extremo do falso rompimento, antes do candle de gatilho. Em empate vale o PRIMEIRO toque:
   //--- com o ultimo, o primeiro viraria um pivo na mesma minima e anularia o sinal
   int e = u;
   for(int i = u - 1; i >= u - p.barrasRetorno; i--)
      if(G[i].low < G[e].low || (e != u && G[i].low == G[e].low)) e = i;
   if(e == u) return OTM_EXTREMO;
   double E = G[e].low;
   datetime tE = G[e].time;

   //--- inicio da perna = maior maxima antes do extremo; E tem de ser o menor preco desde entao
   int ini = -1;
   for(int i = 0; i < nP && P[i].time < tE; i++)
      if(ini < 0 || P[i].high > P[ini].high) ini = i;
   if(ini < 0) return OTM_DADOS;
   for(int i = ini; i < nP; i++)
      if(P[i].low < E) return OTM_EXTREMO;

   //--- fundos confirmados que renovaram a minima da perna, todos anteriores ao extremo
   double F[];
   datetime tF[];
   int c = 0;
   for(int i = ini; i < nP && P[i].time + segPivo <= tE; i++)
   {
      if(!OteloFundo(P, i, p.forca)) continue;
      if(c > 0 && P[i].low >= F[c - 1]) continue;
      ArrayResize(F, c + 1);
      ArrayResize(tF, c + 1);
      F[c]  = P[i].low;
      tF[c] = P[i].time;
      c++;
   }
   int usa = p.numPivos - 1;
   if(c < usa) return OTM_PIVOS;
   double ref = F[c - 1];
   if(E >= ref) return OTM_EXTREMO;

   //--- encurtamento progressivo
   double primeira = F[c - usa] - F[c - usa + 1], anterior = primeira;
   for(int i = c - usa + 1; i < c; i++)
   {
      double perna = F[i] - (i + 1 < c ? F[i + 1] : E);
      if(perna >= anterior * p.encurtamento) return OTM_ACELEROU;
      anterior = perna;
   }
   if(primeira < p.pernaMinATR * atr || ref - E < p.rompMinATR * atr) return OTM_AMPLITUDE;

   //--- furou a referencia ha poucos candles e fechou de volta
   int b = -1, volta = -1;
   for(int i = 0; i <= u; i++)
   {
      if(G[i].time <= tF[c - 1]) continue;
      if(b < 0 && G[i].low < ref) b = i;
      if(volta < 0 && i >= e && G[i].close > ref) volta = i;
   }
   if(b < 0 || u - b > p.barrasRetorno || volta < 0 || G[u].close <= ref) return OTM_RETORNO;

   //--- mudanca de estrutura no candle recem fechado
   if(!(G[u].high > G[u - 1].high && G[u].low > G[u - 1].low && G[u].close > G[u].open)) return OTM_GATILHO;
   if(p.gatilhoFecha && G[u].close <= G[u - 1].high) return OTM_GATILHO;

   //--- fluxo (opcional): rejeicao com volume acima da media e fechamento no terco favoravel
   if(p.filtroVolume)
   {
      if(volta < p.volPeriodo) return OTM_DADOS;
      double m = 0;
      for(int i = 1; i <= p.volPeriodo; i++) m += (double)G[volta - i].tick_volume;
      m /= p.volPeriodo;
      double amp = G[volta].high - G[volta].low;
      if((double)G[volta].tick_volume < m * p.volFator || amp <= 0 || (G[volta].close - G[volta].low) / amp < 2.0 / 3.0)
         return OTM_VOLUME;
   }

   double zona = -DBL_MAX;
   for(int i = 0; i <= e; i++)
      if(G[i].time > tF[c - 1] && G[i].high > zona) zona = G[i].high;

   s.dir          = dir;
   s.extremo      = E * dir;
   s.tExtremo     = tE;
   s.referencia   = ref * dir;
   s.zona         = zona * dir;
   s.atr          = atr;
   s.pernaInicial = primeira;
   s.pernaFinal   = ref - E;
   s.razao        = s.pernaFinal / primeira;
   return OTM_OK;
}

//--- ultimo fundo (dir=+1) ou topo (dir=-1) confirmado depois de 'desde'; 0 se nao houver
double OteloUltimoPivo(const MqlRates &r[], const int dir, const int k, const datetime desde)
{
   MqlRates M[];
   OteloEspelha(r, M, dir);
   for(int i = ArraySize(M) - 1 - k; i >= k && M[i].time >= desde; i--)
      if(OteloFundo(M, i, k)) return M[i].low * dir;
   return 0;
}
#endif
