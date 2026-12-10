//+------------------------------------------------------------------+
//|                                             estrategia 6 CCI.mq5 |
//|                                  Copyright 2025, MetaQuotes Ltd. |
//|                                             https://www.mql5.com |
//+------------------------------------------------------------------+
#property version   "16.01.2026.08.28"

#include "./../../BASE/types.mqh";
#include "./../../BASE/base.bot.mqh";
#include "./../../INCLUDES/CDATA.mqh";

input ENUM_TIMEFRAMES            intervalo_tempo_grafico                = PERIOD_M2;
input int                        qtd                                    = 1;
input ulong                      magic_number                           = 100006;

input double                     entrada1                               = 20;
input double                     entrada2                               = 20;
input double                     entrada3                               = 90;
input double                     entrada4                               = 130;

input double                     saidaTP1                               = 95;
input double                     saidaSL2                               = 180;
input double                     saidaTP2                               = 100;
input double                     saidaTP3                               = 90;
input double                     saidaSL4                               = 180;
input double                     saidaTP4                               = 90;

input ENUM_TIMES                 entrada1_inicio                        = TIME_1430;
input ENUM_TIMES                 entrada1_termino                       = TIME_1530;

input ENUM_TIMES                 entrada2_inicio                        = TIME_1430;
input ENUM_TIMES                 entrada2_termino                       = TIME_1530;

input ENUM_TIMES                 termino                                = TIME_1730;

input double                     rsi_valor1                             = 55;
input double                     rsi_valor2                             = 55;

input double                     min_pode_abrir_segunda_posicao         = -1;

input int                        media1                                 = 18;

input int                        cci_media                              = 2;
input int                        cci_period                             = 15;
input int                        rsi_period1                            = 9;
input int                        rsi_period2                            = 9;

//=============================================================================
input group "--- Slippage ---"
//=============================================================================
input double                     InpSlippage             = 20;
input double                     InpSlippageMin          = 0;
input bool                       slippage_rand           = false;
input bool                       a_cada                  = false;
input int                        a_cada_ordens           = 3;
input int                        perde_tantas_ordens     = 1;
input bool                       isbacktest              = false;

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

input bool                       salva_dados_backtest                   = false;

input double                     perc_perda_maxima                      = 0.2;
input double                     perc_perda_maxima_retomada             = 0.03;
input bool                       backtest                               = true;

//=============================================================================
input group "PARÂMETROS DE TRAILING STOP"
//=============================================================================
input bool   InpTrailingStop           = true;   // Ativar Trailing Stop automático
input double InpTrailingActivation     = 50.0;   // Ativar após X%% do TP atingido
input double InpTrailingActivationMax  = 50;     // Ativar após $X atingido
input double InpTrailingStep           = 200.0;  // Passo mínimo do trailing (points)
input double InpTrailingATRMult        = 0.5;    // Multiplicador ATR para step do trailing (0 = desativado)
input int    InpATR_Period             = 14;

int m1Handle;
int cciHandle;
int entrada1RSIHandle;
int entrada2RSIHandle;
int handleATR;

bool podeAbrir = true;
datetime podeAbrirDia = 0;

BaseBot *m_bot;

CData* data;

//--- Estrutura que representa cada item do array de controle
struct PosicaoInfo
  {
   ulong    ticket;   // ticket da posição
   double   preco;    // Bid (se BUY) ou Ask (se SELL) NO MOMENTO DA ABERTURA
   long     tipo;     // tipo da posição (POSITION_TYPE_BUY / POSITION_TYPE_SELL)
   double   profit;
   double   sl;
   double   openSL;
   double   distSL;
   double   step;
   double   ultmTP;
  };
 
//--- Array global que guarda as posições monitoradas
PosicaoInfo g_posicoes[];

//+------------------------------------------------------------------+
//| Expert initialization function                                   |
//+------------------------------------------------------------------+
int OnInit(){
   ArrayResize(g_posicoes, 0);
   
   AtualizarArrayPosicoes();
   
   data = new CData("", "", "backtest.csv");

   if(salva_dados_backtest) {
      data.ClearFile();
   }

   double tp = saidaTP1 > saidaTP2 ? saidaTP1 : saidaTP2;
   tp = tp > saidaTP3 ? tp : saidaTP3;
   tp = tp > saidaTP4 ? tp : saidaTP4;
   
   double sl = saidaSL2 > saidaSL4 ? saidaSL2 : saidaSL4;

   m_bot = new BaseBot(
      nmAtivo,
      (ENUM_TIMEFRAMES)intervalo_tempo_grafico,
      magic_number, to_currency, sl, tp, 
      perdas_consecutivas, contratos_fator, fake_order, salva_contratos, 
      perc_perda_maxima, perc_perda_maxima_retomada, backtest
   );
   
   m_bot.setBacktest(isbacktest, InpSlippage, InpSlippageMin, slippage_rand, a_cada, a_cada_ordens, perde_tantas_ordens);
   
   if(m_bot.m_nomeAtivo_original == "WIN") {
      if(!m_bot.AtualizaAtivoWINGrafico(true)){
         return(INIT_FAILED);
      }
   }

   if(!m_bot.verificaInputs()){
      return INIT_FAILED;
   }
   
   handleATR = iATR(m_bot.m_nomeAtivo, m_bot.m_intervalo_tempo_grafico, InpATR_Period);
   m1Handle = iMA(m_bot.m_nomeAtivo, m_bot.m_intervalo_tempo_grafico, media1, 0, MODE_SMA, PRICE_CLOSE);
   cciHandle = iCCI(m_bot.m_nomeAtivo, m_bot.m_intervalo_tempo_grafico, cci_period, PRICE_TYPICAL);
   entrada1RSIHandle = iRSI(m_bot.m_nomeAtivo, m_bot.m_intervalo_tempo_grafico, rsi_period1, PRICE_CLOSE);
   entrada2RSIHandle = iRSI(m_bot.m_nomeAtivo, m_bot.m_intervalo_tempo_grafico, rsi_period2, PRICE_CLOSE);
   
   m_bot.configuraContratos(qtd);
   m_bot.m_trade.SetTypeFilling(ORDER_FILLING_RETURN);
   m_bot.m_trade.SetMarginMode();
   m_bot.m_trade.SetAsyncMode(false);
   m_bot.m_trade.SetDeviationInPoints(InpSlippage);

   return(INIT_SUCCEEDED);
}

//+------------------------------------------------------------------+
//| Expert deinitialization function                                 |
//+------------------------------------------------------------------+
void OnDeinit(const int reason){
    ArrayFree(g_posicoes);
    IndicatorRelease(handleATR);
    handleATR = INVALID_HANDLE;    
    IndicatorRelease(m1Handle);
    IndicatorRelease(cciHandle);
    IndicatorRelease(entrada1RSIHandle);
    IndicatorRelease(entrada2RSIHandle);
    if(CheckPointer(m_bot) == POINTER_DYNAMIC) delete m_bot;
    if(CheckPointer(data) == POINTER_DYNAMIC) delete data;
}

//+------------------------------------------------------------------+
//| Expert tick function                                             |
//+------------------------------------------------------------------+
void OnTick(){
   datetime time = TimeCurrent();

   if(calculaContratos) m_bot.onTick();
   
   MqlRates rates[];
   
   if(CopyRates(m_bot.m_nomeAtivo, intervalo_tempo_grafico, 1, 2, rates) < 2) {
      Print("[" + m_bot.m_magic_number + "] - Não foi possível obter os dados dos candles.");
      return;
   }
   
   ArraySetAsSeries(rates, true);   
   
   
   MqlDateTime data;
   TimeToStruct(time, data);
   
   data.hour = 0;
   data.min = 0;
   data.sec = 0;
   
   datetime today = StructToTime(data);   

   if(podeAbrirDia != today){
      podeAbrir = true;
      podeAbrirDia = today;
   }

   if(min_pode_abrir_segunda_posicao > 0) {
      double profit = 0;
      int total_positions = PositionsTotal();   
      int pos = 0;
      bool pa = false;
   
      for(int i=0; i<total_positions; i++){
         ulong ticket = PositionGetTicket(i);
         
         if(!PositionSelectByTicket(ticket)) continue;
         
         if(PositionGetInteger(POSITION_MAGIC) != m_bot.m_magic_number) continue;
         if(PositionGetString(POSITION_SYMBOL) != m_bot.m_nomeAtivo) continue;
         
         double deal = 0;
         
         if(PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY) deal = (PositionGetDouble(POSITION_PRICE_CURRENT) - PositionGetDouble(POSITION_PRICE_OPEN)) * m_bot.m_to_currency;
         else if(PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_SELL) deal = (PositionGetDouble(POSITION_PRICE_OPEN) - PositionGetDouble(POSITION_PRICE_CURRENT)) * m_bot.m_to_currency;
         
         if(pos == 0) {
            profit = deal;
         }

         pos++;
         
         if(profit > MathAbs(min_pode_abrir_segunda_posicao) && pos > 1) {
            pa = true;
            break;
         }
      }
      
      podeAbrir = pa || pos == 0;
   }


   
   
   if (m_bot.numPosicaoCompra() == m_bot.m_qtd_contratos){
      m_bot.modificaPosicoesCompras(m_bot.m_qtd_contratos, 0, m_bot.precoCompra() + saidaTP1);
   }

   if (m_bot.numPosicaoCompra() == 2*m_bot.m_qtd_contratos){
      m_bot.modificaPosicoesCompras(2*m_bot.m_qtd_contratos, m_bot.precoCompra() - saidaSL2, m_bot.precoCompra() + saidaTP2);
   }
   
   if (m_bot.numPosicaoVenda() == m_bot.m_qtd_contratos) {
      m_bot.modificaPosicoesVendas(m_bot.m_qtd_contratos, 0, m_bot.precoVenda() - saidaTP3);
   }
   
   if (m_bot.numPosicaoVenda() == 2*m_bot.m_qtd_contratos){
      m_bot.modificaPosicoesVendas(2*m_bot.m_qtd_contratos, m_bot.precoVenda() + saidaSL4, m_bot.precoVenda() - saidaTP4);
   }

   ApplyTrailingStop(m_bot.m_nomeAtivo);

   if(!m_bot.novoCandle()){
      return;
   }

   m_bot.configuraInfoCalculoContratosPorPerdaMaxima(
      calculaContratos,
      maximoContratos,
      saldo_inicial,
      perda_maxima,
      perda_maxima_perc,
      rates[0]
   );
   
   double close[];
   double open[];
   
   m_bot.fechamentos(close);
   m_bot.aberturas(open);
   
   if(time > retornaData(termino)){
      m_bot.cancelaTodasOrdens();
      m_bot.fechaTodasPosicoes(rates[0]);
      return;
   }
   
   if(m_bot.hasOperationInCurrentCandle(rates[0])){
      return;
   }
   
   double m[];
   double mc[];
   double cc[];
   double rsi1[];
   double rsi2[];
   double volBuffer[];
   
   calc(m1Handle, 0, m);
   calc(cciHandle, 0, cc, (cci_media + 4)*3);
   calc(entrada1RSIHandle, 0, rsi1);
   calc(entrada2RSIHandle, 0, rsi2);
   
   ArrayResize(mc, 3);
   double tmp = 0;
   
   int start = 0;
   int end = cci_media - 1;
   for(int a=0; a<3; a++){
      double v = 0;
      for(int b=start; b<end; b++){
         v += cc[b];
      }
      mc[a] = v/cci_media;
      start = end;
      end += (cci_media - 1);
   }
   
   bool cancelaTodasOrdens = true;
   
   if (podeAbrir && close[0] < m[0] && cc[1] < mc[1] && cc[0] > mc[0] && m_bot.numPosicao() == 0 && time > retornaData(entrada1_inicio) && time < retornaData(entrada1_termino) && m[0] > m[2] && rsi1[0] < rsi_valor1) {
      if(m_bot.numPosicao() > 0 || m_bot.numOrdem() > 0) {
         return;
      }

      m_bot.cancelaTodasOrdens();      
      m_bot.novaCompra(close[0] - entrada1, m_bot.m_qtd_contratos);
      
      cancelaTodasOrdens = false;
   }
   
   if (podeAbrir && close[0] > m[0] && cc[1] > mc[1] && cc[0] < mc[0] && m_bot.numPosicao() == 0 && time > retornaData(entrada2_inicio) && time < retornaData(entrada2_termino) && m[0] < m[2] && rsi2[0] > rsi_valor2) {
      if(m_bot.numPosicao() > 0 || m_bot.numOrdem() > 0) {
         return;
      }

      m_bot.cancelaTodasOrdens();
      m_bot.novaVenda(close[0] + entrada2, m_bot.m_qtd_contratos);
      
      cancelaTodasOrdens = false;
   }
   
   if (podeAbrir && m_bot.numPosicaoCompra() == m_bot.m_qtd_contratos){
      if(m_bot.numPosicao() == m_bot.m_qtd_contratos && m_bot.numOrdem() == 0) {
         m_bot.cancelaTodasOrdens();
         m_bot.novaCompra(m_bot.precoCompra() - entrada3, m_bot.m_qtd_contratos);
         
         cancelaTodasOrdens = false;
      }
   }
   
   if (podeAbrir && m_bot.numPosicaoVenda() == m_bot.m_qtd_contratos) {
      if(m_bot.numPosicao() == m_bot.m_qtd_contratos && m_bot.numOrdem() == 0) {
         m_bot.cancelaTodasOrdens();
         m_bot.novaVenda(m_bot.precoVenda() + entrada4, m_bot.m_qtd_contratos);
         
         cancelaTodasOrdens = false;
      }
   }
   
   if(cancelaTodasOrdens){
      m_bot.cancelaTodasOrdens();
   }
}

void OnTradeTransaction(const MqlTradeTransaction &trans,
                         const MqlTradeRequest &request,
                         const MqlTradeResult &result)
  {
   if(trans.type == TRADE_TRANSACTION_DEAL_ADD){

      if(!HistoryDealSelect(trans.deal))
         return;

      long entrada = HistoryDealGetInteger(trans.deal, DEAL_ENTRY);

      if(entrada == DEAL_ENTRY_IN)
        {
         if(!VerificaNaAberturaPertenceAoBot(trans.deal)){
            return;
         }

         // posição aberta -> captura o preço e adiciona ao array
         AdicionarPosicaoAbertaPorDeal(trans.deal);
        }
      else{
         if(entrada == DEAL_ENTRY_OUT || entrada == DEAL_ENTRY_OUT_BY)
           {
            // posição fechada (total ou parcialmente) -> remove do array
            // qualquer ticket que não exista mais como posição aberta
            RemoverPosicoesFechadas();
           }
      }
    }

  }

void ApplyTrailingStop(string symbol)
{
   //if(!m_novo_candle) return;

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
      double ultmTp  = -1;
      
      int idx = BuscarIndicePorTicket(ticket);
      if(idx < 0){
         continue;
      }
      
      if(posType == POSITION_TYPE_BUY)
      {
         tpDist = (currentTP - openPrice) / point;

         double tpUltmDist = g_posicoes[idx].ultmTP > 0 ? (bid - g_posicoes[idx].ultmTP) / point : (bid - openPrice) / point;
         ultmTp = bid;

         profit = (bid - openPrice) / point;
         double activation = tpDist * InpTrailingActivation / 100.0;
         double trailingActivationMax = InpTrailingActivationMax * m_bot.ticket();
         
         activation = activation < trailingActivationMax || trailingActivationMax <= 0 ? activation : trailingActivationMax;
         
         if(activation > trailingActivationMax && trailingActivationMax > 0 && tpUltmDist < trailingActivationMax) continue;
         if(profit < activation) continue;

         newSL = NormalizeDouble(bid - trailingStep * point, _Digits);
         newSL = MathMax(newSL, openPrice);
         if(newSL <= currentSL) continue;

         if(newSL <= bid) {
            if(profit < 0) {
               double n = bid - (2 * InpTrailingActivationMax * m_bot.ticket());
               newSL = MathMax(currentSL, n);
            } else {
               newSL = MathMax(currentSL, openPrice);
               double n = (newSL - bid) / 2;
               if(n>0 && n > InpTrailingActivationMax) {
                  newSL += n;
               }
            }
            
            if(newSL == currentSL){
               continue;
            }            
         }
      }
      else if(posType == POSITION_TYPE_SELL)
      {
         tpDist = (openPrice - currentTP) / point;
         
         double tpUltmDist = g_posicoes[idx].ultmTP > 0 ? (g_posicoes[idx].ultmTP - ask) / point : (openPrice - ask) / point;
         ultmTp = ask;
         
         profit = (openPrice - ask) / point;
         double activation = tpDist * InpTrailingActivation / 100.0;
         double trailingActivationMax = InpTrailingActivationMax * m_bot.ticket();
         
         activation = activation < trailingActivationMax || trailingActivationMax <= 0 ? activation : trailingActivationMax;
         
         if(activation > trailingActivationMax && trailingActivationMax > 0 && tpUltmDist < trailingActivationMax) continue;
         if(profit < activation) continue;
         
         newSL = NormalizeDouble(ask + trailingStep * point, _Digits);
         newSL = MathMin(newSL, openPrice);
         if(newSL >= currentSL || currentSL == 0) continue;
         
         if(newSL >= ask) {
            if(profit < 0) {
               double n = ask + (2 * InpTrailingActivationMax * m_bot.ticket());
               newSL = MathMin(currentSL, n);
            } else {
               newSL = MathMin(currentSL, openPrice);
               double n = (ask - newSL) / 2;
               if(n>0 && n > InpTrailingActivationMax) {
                  newSL -= n;
               }
            }

            if(newSL == currentSL){
               continue;
            }            
         }
      }
      else continue;
      
      newSL = m_bot.normaliza(newSL);

      if(!m_bot.m_trade.PositionModify(ticket, newSL, currentTP)) {
         Print("[" + m_bot.m_magic_number + "] - [Trailing] Erro ao mover SL: ", m_bot.m_trade.ResultRetcode());
         m_bot.m_trade.PositionClose(ticket);
      } else {
         PrintFormat("[" + m_bot.m_magic_number + "] - [Trailing] #%d SL movido %.0f -> %.0f (step=%.0f pts, lucro=%.0f pts / %.0f%% TP)",
                     ticket, currentSL, newSL, trailingStep, profit, profit / tpDist * 100.0);
         g_posicoes[idx].ultmTP = ultmTp;
      }
   }
}

bool VerificarSePosicaoEhMinha(long positionID)
{
   if(HistorySelectByPosition(positionID)) {
      ulong firstDealTicket = HistoryDealGetTicket(0); 
      if(firstDealTicket > 0) {
         return (HistoryDealGetInteger(firstDealTicket, DEAL_MAGIC) == m_bot.m_magic_number);
      }
   }
   return false;
}

void calc(int handle, int index, double &values[], int num = 4){
   CopyBuffer(handle, index, 1, num, values);
   ArraySetAsSeries(values, true);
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
   double avgGainValue = (gains > 0) ? TesterStatistics(STAT_GROSS_PROFIT) / gains : 0.0;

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
   double sharpe = sharpeRatio < 0.15 ? (MathAbs(sharpeRatio) - 0.15) * 100 : sharpeRatio >= 10 ? MathAbs(sharpeRatio+1) * -100 : 10000 * (sharpeRatio + 1);

   if(dd_abs < 0) dd_abs = 0;
   if(loss < 0) loss = 0;

   double score = (lucro         * 10000)          +
                  (recovery      * 100)            -
                  (dd_abs        * 1000)           +
                  (balac_min     * 100)            +
                  (equity_min    * 100)            -
                  (closs         * 1)              -
                  (loss          * 1)              +
                  (gainFac       * 1000)           +
                  (avgGainValue  * 10)             +
                  (cgainVScloss  * 1)              +
                  (winRate       * 1)              +
                  (trades        * 1)              +
                  sharpe;

   return score;
}

//+------------------------------------------------------------------+
//| Usada SOMENTE no OnInit, para popular o array com as posições    |
//| que já estavam abertas antes do EA ser carregado (o             |
//| OnTradeTransaction só reage a eventos futuros).                  |
//+------------------------------------------------------------------+
void AtualizarArrayPosicoes()
  {
   int total = PositionsTotal();
   for(int i = 0; i < total; i++)
     {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0)
         continue;
 
      if(!PositionSelectByTicket(ticket))
         continue;
 
      // Só processa se ainda não estiver no array
      if(BuscarIndicePorTicket(ticket) >= 0)
         continue;
 
      long   tipo = PositionGetInteger(POSITION_TYPE);
      double precoReferencia = ObterPrecoBidAskNaAbertura(ticket, tipo);
 
      AdicionarPosicao(ticket, precoReferencia, tipo);
     }
  }
  
 bool VerificaNaAtualizacaoPertenceAoBot(ulong positionTicket)
  {
   int idx = BuscarIndicePorTicket(positionTicket);
   if(idx < 0)
      return false;   // posição não está (ou ainda não está) no array
   if(!PositionSelectByTicket(positionTicket))
      return false;   // pode ter sido fechada entre o evento e esta checagem
   string ativo = PositionGetString(POSITION_SYMBOL);
   double mn = PositionGetInteger(POSITION_MAGIC);

   return m_bot.m_nomeAtivo == ativo && m_bot.m_magic_number == mn;
  }  
 
//+------------------------------------------------------------------+
//| Chamada a partir de OnTradeTransaction quando um deal de ENTRADA |
//| (DEAL_ENTRY_IN) é processado. Resolve a posição associada ao     |
//| deal e adiciona seu ticket ao array, se ainda não estiver nele.  |
//+------------------------------------------------------------------+
void AdicionarPosicaoAbertaPorDeal(ulong dealTicket)
  {
   ulong positionId = (ulong)HistoryDealGetInteger(dealTicket, DEAL_POSITION_ID);
   if(positionId == 0)
      return;
 
   if(!PositionSelectByTicket(positionId))
      return;   // posição pode já ter sido fechada (ex.: hedge/scalp muito rápido)
 
   if(BuscarIndicePorTicket(positionId) >= 0)
      return;   // já registrada
 
   long   tipo = PositionGetInteger(POSITION_TYPE);
   double precoReferencia = ObterPrecoBidAskNaAbertura(positionId, tipo);
 
   AdicionarPosicao(positionId, precoReferencia, tipo);
  }
 
//+------------------------------------------------------------------+
//| Remove do array qualquer item cujo ticket não seja mais uma      |
//| posição aberta (ou seja, a posição foi fechada).                 |
//+------------------------------------------------------------------+
void RemoverPosicoesFechadas()
  {
   for(int idx = ArraySize(g_posicoes) - 1; idx >= 0; idx--)
     {
      if(!PositionSelectByTicket(g_posicoes[idx].ticket))
        {
         RemoverPosicaoPorIndice(idx);
        }
     }
  }
 
//+------------------------------------------------------------------+
//| Retorna o preço Bid (se BUY) ou Ask (se SELL) vigente no MOMENTO |
//| exato em que a posição foi aberta, lendo o deal de entrada no    |
//| histórico (DEAL_ENTRY_IN). É o preço "oposto" ao tipo da posição |
//| e fica congelado — nunca é recalculado depois.                   |
//+------------------------------------------------------------------+
double ObterPrecoBidAskNaAbertura(ulong ticket, long tipo)
  {
   string symbol = PositionGetString(POSITION_SYMBOL);
 
//--- Busca no histórico o deal de entrada (DEAL_ENTRY_IN) desta posição
//    para pegar o Bid/Ask exatamente no instante da abertura.
   if(HistorySelectByPosition(PositionGetInteger(POSITION_IDENTIFIER)))
     {
      int totalDeals = HistoryDealsTotal();
      for(int d = 0; d < totalDeals; d++)
        {
         ulong dealTicket = HistoryDealGetTicket(d);
         if(dealTicket == 0)
            continue;
 
         if((ulong)HistoryDealGetInteger(dealTicket, DEAL_ENTRY) != DEAL_ENTRY_IN)
            continue;
 
         // MqlTick histórico não é acessível diretamente; usamos o
         // preço do deal (execução real) e derivamos Bid/Ask via
         // spread simbólico no instante do deal, quando disponível.
         datetime tempoDeal = (datetime)HistoryDealGetInteger(dealTicket, DEAL_TIME);
         double   precoDeal = HistoryDealGetDouble(dealTicket, DEAL_PRICE);
 
         MqlTick ticksAbertura[];
         int copiados = CopyTicks(symbol, ticksAbertura, COPY_TICKS_ALL, (ulong)tempoDeal * 1000, 1);
 
         if(copiados > 0)
           {
            if(tipo == POSITION_TYPE_BUY)
               return ticksAbertura[0].ask;   // BUY -> guarda o Bid na abertura
            else
               return ticksAbertura[0].bid;   // SELL -> guarda o Ask na abertura
           }
 
         // Fallback: se não houver histórico de ticks disponível,
         // usa o próprio preço de execução do deal.
         return precoDeal;
        }
     }
 
//--- Fallback final: usa o Bid/Ask atual (só ocorre se o histórico
//    de deals não estiver disponível, ex.: histórico não carregado).
   if(tipo == POSITION_TYPE_BUY)
      return SymbolInfoDouble(symbol, SYMBOL_ASK);
   else
      return SymbolInfoDouble(symbol, SYMBOL_BID);
  }
 
//+------------------------------------------------------------------+
//| Retorna o índice de um ticket no array, ou -1 se não encontrado  |
//+------------------------------------------------------------------+
int BuscarIndicePorTicket(ulong ticket)
  {
   for(int i = 0; i < ArraySize(g_posicoes); i++)
     {
      if(g_posicoes[i].ticket == ticket)
         return i;
     }
   return -1;
  }

 bool VerificaNaAberturaPertenceAoBot(ulong dealTicket){
    ulong positionId = (ulong)HistoryDealGetInteger(dealTicket, DEAL_POSITION_ID);
   if(positionId == 0)
      return false;
   if(!PositionSelectByTicket(positionId))
      return false;   // posição pode já ter sido fechada (ex.: hedge/scalp muito rápido)
   string ativo = PositionGetString(POSITION_SYMBOL);
   double mn = PositionGetInteger(POSITION_MAGIC);

   return m_bot.m_nomeAtivo == ativo && m_bot.m_magic_number == mn;
 }
 
//+------------------------------------------------------------------+
//| Adiciona uma nova posição ao array                               |
//+------------------------------------------------------------------+
void AdicionarPosicao(ulong ticket, double preco, long tipo)
  {
   int novoTamanho = ArraySize(g_posicoes) + 1;
   ArrayResize(g_posicoes, novoTamanho);
 
   g_posicoes[novoTamanho - 1].ticket = ticket;
   g_posicoes[novoTamanho - 1].preco  = preco;
   g_posicoes[novoTamanho - 1].tipo   = tipo;
   g_posicoes[novoTamanho - 1].profit = -999999999999;
   g_posicoes[novoTamanho - 1].ultmTP = -999999999999;
   g_posicoes[novoTamanho - 1].sl     = 0;
   g_posicoes[novoTamanho - 1].openSL = 0;
   g_posicoes[novoTamanho - 1].distSL = 0;
   g_posicoes[novoTamanho - 1].step   = -1;
 
   PrintFormat("[" + m_bot.m_magic_number + "] - Posição adicionada: ticket=%I64u tipo=%s preco_referencia=%.5f",
               ticket,
               (tipo == POSITION_TYPE_BUY ? "BUY" : "SELL"),
               preco);
  }
 
//+------------------------------------------------------------------+
//| Remove uma posição do array pelo índice                          |
//+------------------------------------------------------------------+
void RemoverPosicaoPorIndice(int idx)
  {
   int tamanho = ArraySize(g_posicoes);
   if(idx < 0 || idx >= tamanho)
      return;
 
   PrintFormat("[" + m_bot.m_magic_number + "] - Posição removida (fechada): ticket=%I64u", g_posicoes[idx].ticket);
 
   // desloca os elementos seguintes uma posição para trás
   for(int i = idx; i < tamanho - 1; i++)
      g_posicoes[i] = g_posicoes[i + 1];
 
   ArrayResize(g_posicoes, tamanho - 1);
  }