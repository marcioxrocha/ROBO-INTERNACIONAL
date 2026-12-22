//+------------------------------------------------------------------+
//|                                      qlearn.indicadores.mqh      |
//|  Indicadores do MT5 -> QlObs da barra fechada (shift 1)          |
//+------------------------------------------------------------------+
//| O EA so le valores brutos; regime e estado saem da DLL.          |
//| natr_media = media de ATR[i]/close[i]*100, i = 1..janela_vol.    |
//| QlIndLer devolve false se algum CopyBuffer/CopyClose falhar ou   |
//| vier valor vazio (inicio do historico) ou iTime da barra aberta  |
//| for 0: o EA nao chama a DLL e tenta de novo no proximo tick.     |
//+------------------------------------------------------------------+
#ifndef QLEARN_INDICADORES_MQH
#define QLEARN_INDICADORES_MQH

#include "qlearn.tipos.mqh"

int g_ql_ema_r = INVALID_HANDLE;
int g_ql_ema_l = INVALID_HANDLE;
int g_ql_adx   = INVALID_HANDLE;
int g_ql_atr   = INVALID_HANDLE;
int g_ql_rsi   = INVALID_HANDLE;
int g_ql_bb    = INVALID_HANDLE;

bool QlIndCriar(const QlConfig &c)
  {
   g_ql_ema_r = iMA(_Symbol, _Period, (int)c.ema_rapida, 0, MODE_EMA, PRICE_CLOSE);
   g_ql_ema_l = iMA(_Symbol, _Period, (int)c.ema_lenta, 0, MODE_EMA, PRICE_CLOSE);
   g_ql_adx   = iADX(_Symbol, _Period, (int)c.adx_periodo);
   g_ql_atr   = iATR(_Symbol, _Period, (int)c.atr_periodo);
   g_ql_rsi   = iRSI(_Symbol, _Period, (int)c.rsi_periodo, PRICE_CLOSE);
   g_ql_bb    = iBands(_Symbol, _Period, (int)c.bb_periodo, 0, c.bb_desvio, PRICE_CLOSE);
   return g_ql_ema_r != INVALID_HANDLE && g_ql_ema_l != INVALID_HANDLE && g_ql_adx != INVALID_HANDLE &&
          g_ql_atr != INVALID_HANDLE && g_ql_rsi != INVALID_HANDLE && g_ql_bb != INVALID_HANDLE;
  }

void QlIndSoltar()
  {
   if(g_ql_ema_r != INVALID_HANDLE) IndicatorRelease(g_ql_ema_r);
   if(g_ql_ema_l != INVALID_HANDLE) IndicatorRelease(g_ql_ema_l);
   if(g_ql_adx != INVALID_HANDLE)   IndicatorRelease(g_ql_adx);
   if(g_ql_atr != INVALID_HANDLE)   IndicatorRelease(g_ql_atr);
   if(g_ql_rsi != INVALID_HANDLE)   IndicatorRelease(g_ql_rsi);
   if(g_ql_bb != INVALID_HANDLE)    IndicatorRelease(g_ql_bb);
   g_ql_ema_r = g_ql_ema_l = g_ql_adx = g_ql_atr = g_ql_rsi = g_ql_bb = INVALID_HANDLE;
  }

// um valor do buffer na barra fechada (shift 1)
bool QlIndUm(const int handle, const int buffer, double &v)
  {
   double b[];
   if(CopyBuffer(handle, buffer, 1, 1, b) != 1)
      return false;
   v = b[0];
   return v != EMPTY_VALUE;
  }

bool QlIndLer(const QlConfig &c, QlObs &o)
  {
   if(!QlIndUm(g_ql_ema_r, 0, o.ema_rapida)) return false;
   if(!QlIndUm(g_ql_ema_l, 0, o.ema_lenta))  return false;
   if(!QlIndUm(g_ql_adx, 0, o.adx))          return false; // MAIN_LINE
   if(!QlIndUm(g_ql_rsi, 0, o.rsi))          return false;
   if(!QlIndUm(g_ql_bb, 1, o.bb_sup))        return false; // UPPER_BAND
   if(!QlIndUm(g_ql_bb, 2, o.bb_inf))        return false; // LOWER_BAND

   int jan = (int)c.janela_vol;
   if(jan < 1)
      return false;
   double atr[], fech[];
   // arrays nao-serie: indice jan-1 = barra 1 (a fechada mais recente)
   if(CopyBuffer(g_ql_atr, 0, 1, jan, atr) != jan) return false;
   if(CopyClose(_Symbol, _Period, 1, jan, fech) != jan) return false;
   double soma = 0.0;
   for(int i = 0; i < jan; i++)
     {
      if(fech[i] <= 0.0 || atr[i] == EMPTY_VALUE)
         return false;
      soma += atr[i] / fech[i] * 100.0;
     }
   o.atr        = atr[jan - 1];
   o.fechamento = fech[jan - 1];
   o.natr_media = soma / jan;
   // dia da barra em que se decide (a aberta): o teto diario conta por este dia.
   // iTime 0 (barra ainda nao disponivel): obs nao lida, para o dia nunca virar 0 e zerar a contagem
   datetime t0 = iTime(_Symbol, _Period, 0);
   if(t0 <= 0)
      return false;
   o.dia        = MathFloor((double)t0 / 86400.0);
   return true;
  }

#endif
//+------------------------------------------------------------------+
