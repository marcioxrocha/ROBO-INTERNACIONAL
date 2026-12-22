//+------------------------------------------------------------------+
//| OTELO v2 - funcoes puras do sinal (testaveis sem mercado)        |
//|                                                                  |
//| Arrays de MqlRates em ordem CRONOLOGICA: [0] e o mais antigo e   |
//| o ultimo e o candle fechado mais recente (barra 1 do MT5).       |
//+------------------------------------------------------------------+
#ifndef OTELO2_SINAL_MQH
#define OTELO2_SINAL_MQH

//--- nivel da banda: k = 0 e a banda; k >= 1 sao os niveis de escalonamento, cada um passo% alem
double JustNivel(const double ref, const double bandaPct, const double passoPct, const int k, const int dir)
{
   return ref * (1.0 - dir * (bandaPct + k * passoPct) / 100.0);
}

//--- Up Bar: maxima E minima maiores que as do candle anterior (rejeicao de fundo)
bool JustUpBar(const MqlRates &anterior, const MqlRates &atual)
{
   return atual.high > anterior.high && atual.low > anterior.low;
}

//--- Down Bar: maxima E minima menores que as do candle anterior (rejeicao de topo)
bool JustDownBar(const MqlRates &anterior, const MqlRates &atual)
{
   return atual.high < anterior.high && atual.low < anterior.low;
}

//--- media e desvio padrao (populacional) dos fechamentos r[fim-n+1 .. fim]
bool JustMediaDesvio(const MqlRates &r[], const int fim, const int n, double &media, double &desvio)
{
   media  = 0;
   desvio = 0;
   if(n < 2 || fim < n - 1 || fim >= ArraySize(r)) return false;
   for(int i = fim - n + 1; i <= fim; i++) media += r[i].close;
   media /= n;
   double s = 0;
   for(int i = fim - n + 1; i <= fim; i++) s += (r[i].close - media) * (r[i].close - media);
   desvio = MathSqrt(s / n);
   return desvio > 0;
}

//--- Z-Score do fechamento r[fim] na janela de n candles terminando nele
double JustZScore(const MqlRates &r[], const int fim, const int n)
{
   double m, d;
   if(!JustMediaDesvio(r, fim, n, m, d)) return 0;
   return (r[fim].close - m) / d;
}

//--- "esticou e voltou": algum Z das ultimas `janela` barras passou de -limite (compra) / +limite (venda)
//--- e o Z da ultima barra ja voltou para dentro do limite
bool JustZRecuperou(const MqlRates &r[], const int periodo, const double limite, const int janela, const int dir)
{
   int u = ArraySize(r) - 1;
   if(u - janela + 1 < periodo - 1) return false;
   double zu = JustZScore(r, u, periodo);
   if(dir * zu < -limite) return false;          // ainda fora: nao recuperou
   for(int i = u - 1; i >= u - janela && i >= periodo - 1; i--)
      if(dir * JustZScore(r, i, periodo) <= -limite) return true;
   return false;
}

//--- VWAP pelo preco tipico x volume de ticks
double JustVWAP(const MqlRates &r[])
{
   double pv = 0, v = 0;
   for(int i = 0; i < ArraySize(r); i++)
   {
      double vol = (double)MathMax(r[i].tick_volume, 1);
      pv += (r[i].high + r[i].low + r[i].close) / 3.0 * vol;
      v  += vol;
   }
   return v > 0 ? pv / v : 0;
}

//--- POC: faixa de preco com maior volume; o volume de cada candle e espalhado entre minima e maxima
double JustPOC(const MqlRates &r[], const double passoPct)
{
   int n = ArraySize(r);
   if(n == 0 || passoPct <= 0) return 0;
   double lo = r[0].low, hi = r[0].high;
   for(int i = 1; i < n; i++) { lo = MathMin(lo, r[i].low); hi = MathMax(hi, r[i].high); }
   double passo = (lo + hi) / 2.0 * passoPct / 100.0;
   if(passo <= 0) return 0;
   int nb = (int)MathFloor((hi - lo) / passo) + 1;
   if(nb > 5000) { passo = (hi - lo) / 4999.0; nb = 5000; }
   double hist[];
   ArrayResize(hist, nb);
   ArrayInitialize(hist, 0);
   for(int i = 0; i < n; i++)
   {
      int a = (int)MathFloor((r[i].low - lo) / passo), b = (int)MathFloor((r[i].high - lo) / passo);
      a = MathMax(0, MathMin(a, nb - 1));
      b = MathMax(a, MathMin(b, nb - 1));
      double parte = (double)MathMax(r[i].tick_volume, 1) / (b - a + 1);
      for(int k = a; k <= b; k++) hist[k] += parte;
   }
   int best = 0;
   for(int k = 1; k < nb; k++) if(hist[k] > hist[best]) best = k;
   return lo + (best + 0.5) * passo;
}

//--- volume da ultima barra contra a media das `n` anteriores
bool JustVolumeAcima(const MqlRates &r[], const int n, const double fator)
{
   int u = ArraySize(r) - 1;
   if(n < 1 || u < n) return false;
   double s = 0;
   for(int i = u - n; i < u; i++) s += (double)r[i].tick_volume;
   return (double)r[u].tick_volume >= s / n * fator;
}

//--- menor minima (dir>0) ou maior maxima (dir<0) das ultimas `n` barras
double JustExtremo(const MqlRates &r[], const int n, const int dir)
{
   int u = ArraySize(r) - 1;
   if(u < 0) return 0;
   double x = dir > 0 ? r[u].low : r[u].high;
   for(int i = u - 1; i > u - n && i >= 0; i--) x = dir > 0 ? MathMin(x, r[i].low) : MathMax(x, r[i].high);
   return x;
}
#endif
