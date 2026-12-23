//+------------------------------------------------------------------+
//|                                      qlearn.indicadores.mqh      |
//|  Indicadores do MT5 -> QlObs da barra fechada (shift 1)          |
//+------------------------------------------------------------------+
//| O EA so le valores brutos; regime e estado saem da DLL.          |
//| natr_media = media de ATR[i]/close[i]*100, i = 1..janela_vol.    |
//| QlIndLer devolve false se algum CopyBuffer/CopyClose falhar ou   |
//| vier valor vazio (inicio do historico) ou iTime da barra aberta  |
//| for 0: o EA nao chama a DLL e tenta de novo no proximo tick.     |
//| Dois tempos (InpDoisTempos, grafico M1): ema/adx/atr/bb e natr_  |
//| media vem das barras H1 FECHADAS; rsi e fechamento da M1 fechada.|
//+------------------------------------------------------------------+
#ifndef QLEARN_INDICADORES_MQH
#define QLEARN_INDICADORES_MQH

#include "qlearn.tipos.mqh"
#include "qlearn.inputs.mqh"

int g_ql_ema_r = INVALID_HANDLE;
int g_ql_ema_l = INVALID_HANDLE;
int g_ql_adx   = INVALID_HANDLE;
int g_ql_atr   = INVALID_HANDLE;
int g_ql_rsi   = INVALID_HANDLE;
int g_ql_bb    = INVALID_HANDLE;

bool QlIndCriar(const QlConfig &c)
  {
   // desligado: tudo no tf do grafico; ligado: regime no H1 e rsi no M1
   ENUM_TIMEFRAMES tf_reg = InpDoisTempos ? PERIOD_H1 : (ENUM_TIMEFRAMES)_Period;
   ENUM_TIMEFRAMES tf_gat = InpDoisTempos ? PERIOD_M1 : (ENUM_TIMEFRAMES)_Period;
   g_ql_ema_r = iMA(_Symbol, tf_reg, (int)c.ema_rapida, 0, MODE_EMA, PRICE_CLOSE);
   g_ql_ema_l = iMA(_Symbol, tf_reg, (int)c.ema_lenta, 0, MODE_EMA, PRICE_CLOSE);
   g_ql_adx   = iADX(_Symbol, tf_reg, (int)c.adx_periodo);
   g_ql_atr   = iATR(_Symbol, tf_reg, (int)c.atr_periodo);
   g_ql_rsi   = iRSI(_Symbol, tf_gat, (int)c.rsi_periodo, PRICE_CLOSE);
   g_ql_bb    = iBands(_Symbol, tf_reg, (int)c.bb_periodo, 0, c.bb_desvio, PRICE_CLOSE);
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

// um valor do buffer na barra de indice shift (1 = a fechada mais recente)
bool QlIndUm(const int handle, const int buffer, double &v, const int shift = 1)
  {
   double b[];
   if(CopyBuffer(handle, buffer, shift, 1, b) != 1)
      return false;
   v = b[0];
   return v != EMPTY_VALUE;
  }

// Dois tempos: regime na barra H1 de indice s_h1 (1 = ultima fechada); rsi e
// fechamento da M1 fechada mais recente (shift 1); dia = o da M1 aberta.
// O exportador passa o s_h1 da regra da linha k (ver QLEARN_exportar).
bool QlIndLerDT(const QlConfig &c, QlObs &o, const int s_h1)
  {
   if(s_h1 < 1) return false;
   if(!QlIndUm(g_ql_ema_r, 0, o.ema_rapida, s_h1)) return false;
   if(!QlIndUm(g_ql_ema_l, 0, o.ema_lenta, s_h1))  return false;
   if(!QlIndUm(g_ql_adx, 0, o.adx, s_h1))          return false;
   if(!QlIndUm(g_ql_bb, 1, o.bb_sup, s_h1))        return false;
   if(!QlIndUm(g_ql_bb, 2, o.bb_inf, s_h1))        return false;
   if(!QlIndUm(g_ql_rsi, 0, o.rsi, 1))             return false;   // RSI do M1

   int jan = (int)c.janela_vol;
   if(jan < 1)
      return false;
   double atr[], fech[], m1[];
   if(CopyBuffer(g_ql_atr, 0, s_h1, jan, atr) != jan) return false;
   if(CopyClose(_Symbol, PERIOD_H1, s_h1, jan, fech) != jan) return false;
   if(CopyClose(_Symbol, PERIOD_M1, 1, 1, m1) != 1) return false;
   double soma = 0.0;
   for(int i = 0; i < jan; i++)
     {
      if(fech[i] <= 0.0 || atr[i] == EMPTY_VALUE)
         return false;
      soma += atr[i] / fech[i] * 100.0;
     }
   if(m1[0] <= 0.0)
      return false;
   o.atr        = atr[jan - 1];
   o.fechamento = m1[0];
   o.natr_media = soma / jan;
   datetime t0 = iTime(_Symbol, PERIOD_M1, 0);
   if(t0 <= 0)
      return false;
   o.dia        = MathFloor((double)t0 / 86400.0);
   return true;
  }

bool QlIndLer(const QlConfig &c, QlObs &o)
  {
   if(InpDoisTempos)
      return QlIndLerDT(c, o, 1);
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
