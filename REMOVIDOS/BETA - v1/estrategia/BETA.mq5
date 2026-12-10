//+------------------------------------------------------------------+
//|                                      Robo_Fibo_Adaptativo_WIN.mq5|
//+------------------------------------------------------------------+
#property copyright "Expert Developer"
#property version   "3.13.2026.07.28"
#property strict

#include <Trade\Trade.mqh>
#include "./../../BASE/base.bot.mqh"
#include "./../../INCLUDES/CDATA.mqh"

enum ENUM_FIBO_LEVELS {
    FIBO_382  = 382,
    FIBO_500  = 500,
    FIBO_618  = 618,
    FIBO_764  = 764,
    FIBO_100  = 1000,
    FIBO_1618 = 1618
};

//--- INPUTS GERAIS
input group "--- Configurações do Bot ---"
input ENUM_TIMEFRAMES            intervalo_tempo_grafico = PERIOD_M5; 
input int                        qtd                     = 1;
input ulong                      magic_number            = 10001004;

input group "--- Estratégia Fibonacci ---"
input int                        InpFiboCandles = 50;          
input ENUM_FIBO_LEVELS           InpEntryLevel  = FIBO_618;    
input ENUM_FIBO_LEVELS           InpTargetLevel = FIBO_1618;   

input group "--- Gestão de Risco ---"
input int                        InpStopLossPoints   = 300;      
input int                        InpMaxTradesDay     = 5;
input double                     ganho_maximo_diario = 150;
input double                     perda_maxima_diaria = 230;

input group "--- Filtros Adaptativos ---"
input int                        InpADXPeriod   = 14;
input int                        InpADXMin      = 25;          
input int                        InpKAMAPeriod  = 10;          

//=============================================================================
input group "Horários"
//=============================================================================
input bool                       somente_entrada1                       = false;
input ENUM_TIMES                 entrada1_inicio                        = TIME_1000;
input ENUM_TIMES                 entrada1_termino                       = TIME_1200;
input ENUM_TIMES                 entrada2_inicio                        = TIME_1400;
input ENUM_TIMES                 entrada2_termino                       = TIME_1630;
input ENUM_TIMES                 termino                                = TIME_1700;

//=============================================================================
input group "--- Slippage ---"
//=============================================================================
input double                     InpSlippage                            = 10;
input double                     InpSlippageMin                         = 0;
input bool                       slippage_rand                          = false;
input bool                       a_cada                                 = false;
input int                        a_cada_ordens                          = 3;
input int                        perde_tantas_ordens                    = 1;
input bool                       isbacktest                             = false;

//=============================================================================
input group "AUTO Contratos"
//=============================================================================
input ENUM_CALCULA_CONTRATOS     calculaContratos                       = NAO_CALCULA;
input int                        fake_order                             = -1;
input double                     maximoContratos                        = 8;
input double                     saldo_inicial                          = 10000;
input double                     perda_maxima                           = 6000;
input double                     perda_maxima_perc                      = .5;
input int                        perdas_consecutivas                    = 2;
input double                     contratos_fator                        = 0.04;
input double                     to_currency                            = 0.2;
input bool                       salva_contratos                        = false;

input string                     nmAtivo                                = "";

input double                     perc_perda_maxima                      = 0.2;
input double                     perc_perda_maxima_retomada             = 0.03;
input bool                       backtest                               = true;

//=============================================================================
input group "PARÂMETROS DE TRAILING STOP"
//=============================================================================
input bool   InpTrailingStop           = true;   // Ativar Trailing Stop automático
input double InpTrailingActivation     = 50.0;   // Ativar após X%% do TP atingido
input double InpTrailingActivationMax  = 0;      // Ou Ativar se TP maior que em $
input double InpTrailingStep           = 200.0;  // Passo mínimo do trailing (points)
input double InpTrailingATRMult        = 0.5;    // Multiplicador ATR para step do trailing (0 = desativado)
input int    InpATR_Period             = 14;

//--- VARIÁVEIS GLOBAIS
int         handleADX, handleKAMA;
BaseBot     *m_bot;
int         handleATR;

bool        breakMaxLoss;
datetime    breakMaxLossDay;
int         candle_start = 1;

//+------------------------------------------------------------------+
int OnInit() {
   m_bot = new BaseBot(
      nmAtivo,
      (ENUM_TIMEFRAMES)intervalo_tempo_grafico,
      magic_number, to_currency, InpStopLossPoints, InpStopLossPoints, 
      perdas_consecutivas, contratos_fator, fake_order, salva_contratos, 
      perc_perda_maxima, perc_perda_maxima_retomada, backtest
   );
  
   m_bot.setBacktest(isbacktest, InpSlippage, InpSlippageMin, slippage_rand, a_cada, a_cada_ordens, perde_tantas_ordens);
      
    if(m_bot.m_nomeAtivo_original == "WIN") {
       if(!m_bot.AtualizaAtivoWINGrafico(true)){
          return(INIT_FAILED);
       }
    }
    
    handleATR = iATR(m_bot.m_nomeAtivo, m_bot.m_intervalo_tempo_grafico, InpATR_Period);      
    handleADX  = iADX(m_bot.m_nomeAtivo, m_bot.m_intervalo_tempo_grafico, InpADXPeriod);
    handleKAMA = iAMA(m_bot.m_nomeAtivo, m_bot.m_intervalo_tempo_grafico, InpKAMAPeriod, 2, 30, 0, PRICE_CLOSE);
    
   m_bot.configuraContratos(qtd);
   m_bot.m_trade.SetTypeFilling(ORDER_FILLING_RETURN);
   m_bot.m_trade.SetMarginMode();
   m_bot.m_trade.SetAsyncMode(false);
   m_bot.m_trade.SetDeviationInPoints(InpSlippage);
    
    return(INIT_SUCCEEDED);
}

void OnDeinit(const int reason) {
    IndicatorRelease(handleADX);
    IndicatorRelease(handleKAMA);
    IndicatorRelease(handleATR);
    handleATR = INVALID_HANDLE;    
    if(CheckPointer(m_bot) == POINTER_DYNAMIC) delete m_bot;
}

void OnTick() {
   datetime time = TimeCurrent();
   
   bool breakMaxLoss = BreakMaxLoss(time);
   if(breakMaxLoss) {
      m_bot.cancelaTodasOrdens();
   }

   if(calculaContratos) {
      m_bot.onTick();
   }
   
   ApplyTrailingStop(m_bot.m_nomeAtivo);
   
   if(!m_bot.novoCandle()){
      return;
   }

   MqlRates rates[];
   
   if(CopyRates(m_bot.m_nomeAtivo, intervalo_tempo_grafico, candle_start, 4, rates) < 2) {
      Print("[" + m_bot.m_magic_number + "] - Não foi possível obter os dados dos candles.");
      return;
   }
   ArraySetAsSeries(rates, true);

   m_bot.configuraInfoCalculoContratosPorPerdaMaxima(
      calculaContratos,
      maximoContratos,
      saldo_inicial,
      4000,
      perda_maxima_perc,
      rates[0]
   );
   
   if(time > retornaData(termino)){
      m_bot.cancelaTodasOrdens();
      m_bot.fechaTodasPosicoes(rates[0]);
      return;
   }

   if(!breakMaxLoss && m_bot.liquidez(1) && ((retornaData(entrada1_inicio) <= time && time <= retornaData(entrada1_termino)) || (!somente_entrada1 && retornaData(entrada2_inicio) <= time && time <= retornaData(entrada2_termino)))){
   
       // 1. DETECÇÃO DE TENDÊNCIA POR ESTRUTURA (HiIdx vs LoIdx)
       int hiIdx = iHighest(m_bot.m_nomeAtivo, m_bot.m_intervalo_tempo_grafico, MODE_HIGH, InpFiboCandles, 1);
       int loIdx = iLowest(m_bot.m_nomeAtivo, m_bot.m_intervalo_tempo_grafico, MODE_LOW, InpFiboCandles, 1);
       
       double high = iHigh(m_bot.m_nomeAtivo, m_bot.m_intervalo_tempo_grafico, hiIdx);
       double low  = iLow(m_bot.m_nomeAtivo, m_bot.m_intervalo_tempo_grafico, loIdx);
       double range = high - low;
   
       // 2. INDICADORES
       double adx[1], kama[2];
   
       CopyBuffer(handleADX, 0, 0, 1, adx);
       CopyBuffer(handleKAMA, 0, 0, 2, kama);
   
       ArraySetAsSeries(adx, true);
       ArraySetAsSeries(kama, true);
       
       bool trendStrong = (adx[0] > InpADXMin);
       bool kamaUp      = (kama[0] > kama[1]);
       bool kamaDown    = (kama[0] < kama[1]);
       
       double volume = m_bot.m_qtd_contratos;
       double bid = SymbolInfoDouble(m_bot.m_nomeAtivo, SYMBOL_BID);
       double ask = SymbolInfoDouble(m_bot.m_nomeAtivo, SYMBOL_ASK);
       
   
       // COMPRA: Mínima aconteceu ANTES da máxima (Tendência de Alta) + KAMA subindo
       if(loIdx > hiIdx && kamaUp && trendStrong) {
           double entry = m_bot.normaliza(high - (range * (double)InpEntryLevel / 1000.0));
           double tp    = m_bot.normaliza(low + (range * (double)InpTargetLevel / 1000.0));
           double sl    = m_bot.normaliza(entry - InpStopLossPoints);
       
           m_bot.cancelaTodasOrdens();
           
           if(bid > entry && m_bot.numPosicao() <= 0 && m_bot.numOrdem() <= 0) {
               m_bot.novaCompra(entry, volume, sl, tp);
           }
       }
       // VENDA: Máxima aconteceu ANTES da mínima (Tendência de Baixa) + KAMA caindo
       if(hiIdx > loIdx && kamaDown && trendStrong) {
           double entry = m_bot.normaliza(low + (range * (double)InpEntryLevel / 1000.0));
           double tp    = m_bot.normaliza(high - (range * (double)InpTargetLevel / 1000.0));
           double sl    = m_bot.normaliza(entry + InpStopLossPoints);
           
           m_bot.cancelaTodasOrdens();
           
           if(ask < entry && m_bot.numPosicao() <= 0 && m_bot.numOrdem() <= 0) {
               m_bot.novaVenda(entry, volume, sl, tp);
           }
       }
       
   } else {
      m_bot.cancelaTodasOrdens();
   }
    
   breakMaxLoss = BreakMaxLoss(time);
   if(breakMaxLoss) {
         m_bot.cancelaTodasOrdens();
   }
}

void ApplyTrailingStop(string symbol)
{
   if(!InpTrailingStop) return;
   if(!m_bot.PrecoSano(symbol)) return; // feed corrompido -> nao move SL

   double point = SymbolInfoDouble(symbol, SYMBOL_POINT);

   // Calcula step dinâmico baseado no ATR
   double trailingStep = InpTrailingStep;
   if(InpTrailingATRMult > 0)
   {
      double atrBuf[];
      ArraySetAsSeries(atrBuf, true);
      if(CopyBuffer(handleATR, 0, 1, 1, atrBuf) == 1)
      {
         double atrStep = atrBuf[0] / point * InpTrailingATRMult;
         trailingStep = MathMax(InpTrailingStep, atrStep);
      }
   }

   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(!PositionSelectByTicket(ticket))              continue;
      if(PositionGetInteger(POSITION_MAGIC) != m_bot.m_magic_number) continue;
      if(PositionGetString(POSITION_SYMBOL) != symbol) continue;

      double openPrice = PositionGetDouble(POSITION_PRICE_OPEN);
      double currentSL = PositionGetDouble(POSITION_SL);
      double currentTP = PositionGetDouble(POSITION_TP);
      double bid       = SymbolInfoDouble(symbol, SYMBOL_BID);
      double ask       = SymbolInfoDouble(symbol, SYMBOL_ASK);
      long   posType   = PositionGetInteger(POSITION_TYPE);

      if(currentTP == 0) continue;

      double tpDist  = 0;
      double profit  = 0;
      double newSL   = 0;

      if(posType == POSITION_TYPE_BUY)
      {
         tpDist = (currentTP - openPrice) / point;
         profit = (bid - openPrice) / point;
         double activation = tpDist * InpTrailingActivation / 100.0;
         double trailingActivationMax = InpTrailingActivationMax / m_bot.ticket();
         
         activation = activation < trailingActivationMax || trailingActivationMax <= 0 ? activation : trailingActivationMax;
         
         if(profit < activation) continue;

         newSL = NormalizeDouble(bid - trailingStep * point, _Digits);
         newSL = MathMax(newSL, openPrice);
         if(newSL <= currentSL) continue;

         if(newSL <= bid) {
            m_bot.m_trade.PositionClose(ticket);
            continue;
         }
      }
      else if(posType == POSITION_TYPE_SELL)
      {
         tpDist = (openPrice - currentTP) / point;
         profit = (openPrice - ask) / point;
         if(profit < tpDist * InpTrailingActivation / 100.0) continue;

         newSL = NormalizeDouble(ask + trailingStep * point, _Digits);
         newSL = MathMin(newSL, openPrice);
         if(newSL >= currentSL || currentSL == 0) continue;
         
         if(newSL >= ask) {
            m_bot.m_trade.PositionClose(ticket);
            continue;
         }
      }
      else continue;
      
      newSL = m_bot.normaliza(newSL);

      if(!m_bot.m_trade.PositionModify(ticket, newSL, currentTP)) {
         Print("[" + m_bot.m_magic_number + "] - [Trailing] Erro ao mover SL: ", m_bot.m_trade.ResultRetcode());
         m_bot.m_trade.PositionClose(ticket);
      } else
         PrintFormat("[" + m_bot.m_magic_number + "] - [Trailing] #%d SL movido %.0f -> %.0f (step=%.0f pts, lucro=%.0f pts / %.0f%% TP)",
                     ticket, currentSL, newSL, trailingStep, profit, profit / tpDist * 100.0);
   }
}

bool BreakMaxLoss(datetime time) {
   int total_deals = HistoryDealsTotal();
   int tradesToday = 0;

   MqlDateTime data;
   TimeToStruct(time, data);
   
   data.hour = 0;
   data.min = 0;
   data.sec = 0;
   
   datetime today = StructToTime(data);

   double profit = 0;
   double loss = 0;

   if(!HistorySelect(today, time)) return false;
   total_deals = HistoryDealsTotal();

   for(int i = total_deals - 1; i >= 0; i--) {
      ulong ticket = HistoryDealGetTicket(i);
      
      if(HistoryDealGetInteger(ticket, DEAL_MAGIC) != m_bot.m_magic_number) continue;
      if(HistoryDealGetString(ticket, DEAL_SYMBOL) != m_bot.m_nomeAtivo) continue;

      if(HistoryDealGetInteger(ticket, DEAL_ENTRY) != DEAL_ENTRY_OUT) continue;

      tradesToday++;

      double deal = HistoryDealGetDouble(ticket, DEAL_PROFIT) + 
                      HistoryDealGetDouble(ticket, DEAL_COMMISSION) + 
                      HistoryDealGetDouble(ticket, DEAL_SWAP);
                      
      profit += deal;
      
      if(deal < 0) {
         loss += deal;
      }
   }

   bool result = profit <= -1*MathAbs(perda_maxima_diaria)*(m_bot.m_qtd_contratos>1?m_bot.m_qtd_contratos/2:1) ||
                 loss <= -1 * MathAbs(perda_maxima_diaria) * (m_bot.m_qtd_contratos > 1 ? m_bot.m_qtd_contratos / 2 : 1) && profit > 0 ||
                 (ganho_maximo_diario != -1 && profit >= ganho_maximo_diario*m_bot.m_qtd_contratos) ||
                 (tradesToday >= InpMaxTradesDay && InpMaxTradesDay != -1);

   if(breakMaxLossDay != today){
      breakMaxLoss = false;
      breakMaxLossDay = today;
   }

   if(!breakMaxLoss && result) {
      breakMaxLoss = true;
   }
   
   return breakMaxLoss;
}

bool IsFiniteMQL5(double x){
   if(x != x) return false;
   const double LIM = 1e290;
   if(x > LIM || x < -LIM) return false;
   return true;
}

//+------------------------------------------------------------------+
//| Custom optimization criterion                                    |
//+------------------------------------------------------------------+
double OnTester() {
   double lucro        = TesterStatistics(STAT_PROFIT);
   double recovery     = TesterStatistics(STAT_RECOVERY_FACTOR);
   double dd_abs       = TesterStatistics(STAT_BALANCE_DD);
   double balac_min    = TesterStatistics(STAT_BALANCEMIN);
   double equity_min   = TesterStatistics(STAT_EQUITYMIN);
   double gains        = TesterStatistics(STAT_PROFIT_TRADES);
   double loss         = TesterStatistics(STAT_LOSS_TRADES);
   double cgains       = TesterStatistics(STAT_PROFITTRADES_AVGCON);
   double closs        = TesterStatistics(STAT_LOSSTRADES_AVGCON);
   double trades       = TesterStatistics(STAT_TRADES);
   double gainFac      = TesterStatistics(STAT_PROFIT_FACTOR);
   double sharpeRatio  = TesterStatistics(STAT_SHARPE_RATIO);

   if(!IsFiniteMQL5(lucro))      lucro          = 0.0;
   if(!IsFiniteMQL5(recovery))   recovery       = 0.0;
   if(!IsFiniteMQL5(dd_abs))     dd_abs         = 0.0;
   if(!IsFiniteMQL5(gains))      gains          = 0.0;
   if(!IsFiniteMQL5(loss))       loss           = 0.0;
   if(!IsFiniteMQL5(cgains))     cgains         = 0.0;
   if(!IsFiniteMQL5(closs))      closs          = 0.0;
   if(!IsFiniteMQL5(trades))     trades         = 0.0;
   if(!IsFiniteMQL5(balac_min))  balac_min      = 0.0;
   if(!IsFiniteMQL5(gainFac))    gainFac        = 0.0;

   double winRate = (trades > 0) ? (gains / trades) * 100.0 : 0.0;
   double lossRate = (trades > 0) ? (loss / trades) * 100.0 : 0.0;
   double cgainVScloss = (closs > 0) ? (cgains / 2*closs) * 100.0 : 0.0;
   double sharpe = sharpeRatio < 0.15 ? (sharpeRatio - 0.15) * 100 : sharpeRatio >= 2 ? (sharpeRatio+1) * -100 : 10000 * (sharpeRatio + 1);

   if(dd_abs < 0) dd_abs = 0;
   if(loss < 0) loss = 0;

   double score = (lucro         * 10000)          +
                  (recovery      * 100)            -
                  (dd_abs        * 1000)           +
                  (balac_min     * 100)            +
                  (equity_min    * 100)            -
                  (closs         * 1)              -
                  (loss          * 1)              +
                  (gainFac       * 100)            +
                  (cgainVScloss  * 1)              +
                  (winRate       * 1)              +
                  (trades        * 1)              +
                  sharpe;

   return score;
}