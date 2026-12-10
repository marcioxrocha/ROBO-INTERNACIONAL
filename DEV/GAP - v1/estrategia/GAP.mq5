//+------------------------------------------------------------------+
//|                                                         QUEN.mq5 |
//|                                  Copyright 2025, MetaQuotes Ltd. |
//|                                             https://www.mql5.com |
//+------------------------------------------------------------------+
#property version   "01.2026.10.02"

#include "./../BASE/types.mqh";
#include "./../BASE/base.bot.mqh";

//=============================================================================
input group "Dados do bot"
//=============================================================================
input ENUM_TIMEFRAMES            intervalo_tempo_grafico                = PERIOD_M5;
input int                        qtd                                    = 1;
input ulong                      magic_number                           = 16024;

//=============================================================================
input group "Indicadores"
//=============================================================================
input int                        media1                                 = 37;
input int                        media2                                 = 80;

//=============================================================================
input group "Controle de Risco"
//=============================================================================
input double                     entrada1_valor1                        = 250;
input double                     entrada1_valor2                        = 550;
input double                     entrada2_valor                         = 550;
input double                     entrada3_valor                         = 310;
input double                     entrada4_valor                         = 325;
input double                     entrada1                               = 60;
input double                     entrada2                               = 30;
input double                     entrada3                               = 30;
input double                     entrada4                               = 60;
input double                     entrada5                               = 20;
input double                     entrada6                               = 40;
input double                     entrada7                               = 20;
input double                     entrada8                               = 160;
input double                     saida1                                 = 320;
input double                     saida2                                 = 280;
input double                     saida3                                 = 320;
input double                     saida4                                 = 770;
input double                     saida5                                 = 320;

//=============================================================================
input group "--- Controle de Risco Diario ---"
//=============================================================================


//=============================================================================
input group "Horários"
//=============================================================================
input ENUM_TIMES                 termino_entrada1_hora                  = TIME_0920;
input ENUM_TIMES                 termino_entrada2_hora                  = TIME_1030;
input ENUM_TIMES                 termino_entrada3_hora                  = TIME_1030;
input ENUM_TIMES                 termino_entrada4_hora                  = TIME_0930;
input ENUM_TIMES                 termino                                = TIME_1200;


//=============================================================================
input group "--- Controle de Risco Diario ---"
//=============================================================================
input double                     ganho_maximo_diario                    = 200;
input double                     perda_maxima_diaria                    = 300;
input int                        inp_maximo_abertos                     = 5;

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
input ENUM_CALCULA_CONTRATOS                       calculaContratos                       = NAO_CALCULA;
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
input bool     InpTrailingStop            = true;
input double   InpTrailingStopStart       = 50;
input double   InpTrailingStopLimit       = 250;
input double   InpTrailingStopDiff1       = 150;
input double   InpTrailingStopDiff2       = 400;


//--- Estrutura que representa cada item do array de controle
struct PosicaoInfo {
   ulong    ticket;   // ticket da posição
   double   preco;    // Bid (se BUY) ou Ask (se SELL) NO MOMENTO DA ABERTURA
   long     tipo;     // tipo da posição (POSITION_TYPE_BUY / POSITION_TYPE_SELL)
   double   profit;
   double   sl;
   double   openSL;
   double   distSL;
   double   step;
   double   ultmTP;
   double   ultmMax;
   double   ultmMaxDiff;
   double   ultmMaxDiffMov;
   long ultmGainTime;
};

int numTime = 0;
 
//--- Array global que guarda as posições monitoradas
PosicaoInfo g_posicoes[];

int mHandle;
int m2Handle;
int rsi9Handle;
int rsi13Handle;

bool breakMaxLoss;
datetime breakMaxLossDay;
int        maximo_abertos;
datetime   ultimo_aberto;

int no = 0;
int candle_start = 1;
      
BaseBot *m_bot;

//+------------------------------------------------------------------+
//| Expert initialization function                                   |
//+------------------------------------------------------------------+
int OnInit(){
   ArrayResize(g_posicoes, 0);
   
   AtualizarArrayPosicoes();

   double tp = saida1 > saida3 ? saida1 : saida3;
   tp = tp > saida5 ? tp : saida5;
   
   double sl = saida2 > saida4 ? saida2 : saida4;

   m_bot = new BaseBot(
      nmAtivo,
      (ENUM_TIMEFRAMES)intervalo_tempo_grafico,
      magic_number, to_currency, sl, tp, 
      2, 2, contratos_fator, fake_order, salva_contratos, 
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
   
   mHandle = iMA(m_bot.m_nomeAtivo, m_bot.m_intervalo_tempo_grafico, media1, 0, MODE_SMA, PRICE_CLOSE);
   if(mHandle == INVALID_HANDLE){
      Print("erro ao inicializar indicador média movel " + DoubleToString(media1) + ": " +  IntegerToString(GetLastError()));
      ResetLastError();
      return INIT_FAILED;
   }
   
   
   m2Handle = iMA(m_bot.m_nomeAtivo, m_bot.m_intervalo_tempo_grafico, media2, 0, MODE_SMA, PRICE_CLOSE);
   if(m2Handle == INVALID_HANDLE){
      Print("erro ao inicializar indicador média movel " + DoubleToString(media2) + ": " + IntegerToString(GetLastError()));
      ResetLastError();
      return INIT_FAILED;
   }
   
   rsi13Handle = iRSI(m_bot.m_nomeAtivo, m_bot.m_intervalo_tempo_grafico, 13, PRICE_CLOSE);
   if(rsi13Handle == INVALID_HANDLE){
      Print("erro ao inicializar indicador RSI: " + IntegerToString(GetLastError()));
      ResetLastError();
      return INIT_FAILED;
   }
   
   rsi9Handle = iRSI(m_bot.m_nomeAtivo, m_bot.m_intervalo_tempo_grafico, 9, PRICE_CLOSE);
   if(rsi9Handle == INVALID_HANDLE){
      Print("erro ao inicializar indicador RSI: " + IntegerToString(GetLastError()));
      ResetLastError();
      return INIT_FAILED;
   }
      
   m_bot.configuraContratos(qtd);
   m_bot.m_trade.SetTypeFilling(ORDER_FILLING_RETURN);
   m_bot.m_trade.SetMarginMode();
   m_bot.m_trade.SetAsyncMode(false);
   m_bot.m_trade.SetDeviationInPoints(InpSlippage);
   
   return(INIT_SUCCEEDED);
}

/*void OnTrade() {
   //m_bot.risk.Update(true);
}*/

//+------------------------------------------------------------------+
//| Expert deinitialization function                                 |
//+------------------------------------------------------------------+
void OnDeinit(const int reason){
    ArrayFree(g_posicoes);

    IndicatorRelease(mHandle);
    mHandle = INVALID_HANDLE;
    IndicatorRelease(m2Handle);
    m2Handle = INVALID_HANDLE;
    IndicatorRelease(rsi9Handle);
    rsi9Handle = INVALID_HANDLE;
    IndicatorRelease(rsi13Handle);
    rsi13Handle = INVALID_HANDLE;
    
    if(CheckPointer(m_bot) == POINTER_DYNAMIC) delete m_bot;
}

/*void OnTick() {

   datetime time = TimeCurrent();
   
   if(calculaContratos) {
      m_bot.onTick();
   }
   
   MqlRates rates[];
   
   if(CopyRates(m_bot.m_nomeAtivo, intervalo_tempo_grafico, candle_start, 4, rates) < 2) {
      Print("Não foi possível obter os dados dos candles.");
      return;
   }
   ArraySetAsSeries(rates, true);   

   if(!m_bot.novoCandle()){
      return;
   }

   ApplyTrailingStop(m_bot.m_nomeAtivo);
   
   breakMaxLoss = BreakMaxLoss(rates[0].time);
   if(breakMaxLoss) {
      m_bot.cancelaTodasOrdens();
      return;
   }   
   
   m_bot.configuraInfoCalculoContratosPorPerdaMaxima(
      calculaContratos,
      maximoContratos,
      saldo_inicial,
      4000,
      perda_maxima_perc,
      rates[0]
   );

   if(time > retornaData(termino)) {
      m_bot.cancelaTodasOrdens();
      m_bot.fechaTodasPosicoes(rates[0]);
      return;
   }
   
   double m = calcMediaMovel(mHandle);
   double m2 = calcMediaMovel(m2Handle);
   double rsi13 = calcRSI(rsi13Handle);
   double rsi9 = calcRSI(rsi9Handle);
   
   double opend[];
   double closed[];
   double lowd[];
   double highd[];
   double close[];
   double open[];
   
   m_bot.aberturas(PERIOD_D1, opend);
   m_bot.fechamentos(PERIOD_D1, closed);
   m_bot.baixas(PERIOD_D1, lowd);
   m_bot.altas(PERIOD_D1, highd);
   
   m_bot.fechamentos(close);
   m_bot.aberturas(open);
   
   if(m_bot.primeiroCandleDoDia()){
      no = 0;
   }
   
   double preco = 0;

   if(MathAbs(opend[0] - closed[1]) > entrada1_valor1 && time < retornaData(termino_entrada1_hora) && MathAbs(opend[0] - closed[1]) < entrada1_valor2 && opend[0] > closed[1] && lowd[0] > closed[1] && close[0] > m && m_bot.numHistoricoPosicoes() == 0 && rsi13 > 58){
      if(close[0] < open[0]){
         m_bot.cancelaTodasOrdens();
         preco = close[0] + entrada1;
         m_bot.novaVenda(preco, m_bot.m_qtd_contratos, 0, 0, ">>>> VENDA1");
      }
      if(close[0] > open[0]){
         m_bot.cancelaTodasOrdens();
         preco = close[0] + entrada2;
         m_bot.novaVenda(preco, m_bot.m_qtd_contratos, 0, 0, ">>>> VENDA2");
      }
   }
   
   if(MathAbs(opend[0] - closed[1]) > entrada2_valor && time < retornaData(termino_entrada2_hora) && opend[0] > closed[1] && lowd[0] > closed[1] && close[0] > m && m_bot.numHistoricoPosicoes() == 0 && rsi13 < 41){
      m_bot.cancelaTodasOrdens();
      preco = close[0] - entrada3;
      m_bot.novaCompra(preco, m_bot.m_qtd_contratos, 0, 0, ">>>> COMPRA1");
   }
   
   if(MathAbs(opend[0] - closed[1]) < entrada3_valor && time < retornaData(termino_entrada3_hora) && opend[0] < closed[1] && highd[0] < closed[1] && close[0] < m2 && m_bot.numHistoricoPosicoes() == 0){
      if(close[0] < open[0]){
         m_bot.cancelaTodasOrdens();
         preco = close[0] - entrada4;
         m_bot.novaCompra(preco, m_bot.m_qtd_contratos, 0, 0, ">>>> COMPRA2");
      }
      if(close[0] > open[0]){
         m_bot.cancelaTodasOrdens();
         preco = close[0] - entrada5;
         m_bot.novaCompra(preco, m_bot.m_qtd_contratos, 0, 0, ">>>> COMPRA3");
      }
   }
   
   if (MathAbs(opend[0] - closed[1]) > entrada4_valor && time < retornaData(termino_entrada4_hora) && opend[0] < closed[1] && highd[0] < closed[1] && close[0] < m2 && m_bot.numHistoricoPosicoes() == 0 && rsi9 > 66){
      if(close[0] < open[0]){
         m_bot.cancelaTodasOrdens();
         preco = close[0] + entrada6;
         m_bot.novaVenda(preco, m_bot.m_qtd_contratos, 0, 0, ">>>> VENDA3");
      }
      if(close[0] > open[0]){
         m_bot.cancelaTodasOrdens();
         preco = close[0] + entrada7;
         m_bot.novaVenda(preco, m_bot.m_qtd_contratos, 0, 0, ">>>> VENDA4");
      }
   }
   
   if(m_bot.numPosicaoCompra() == m_bot.m_qtd_contratos){
      m_bot.cancelaTodasOrdens();
      preco = m_bot.precoCompra() - entrada8;
      m_bot.novaCompra(preco, m_bot.m_qtd_contratos, 0, 0, ">>>> COMPRA4");
      double tp = m_bot.precoCompra() + saida1;
      m_bot.modificaPosicoesCompras(m_bot.m_qtd_contratos, 0, tp, false, true);
      no = 1;
   }
   
   if(m_bot.numPosicaoCompra() == 2*m_bot.m_qtd_contratos){
      double sl = m_bot.precoCompra() - saida2;
      double tp = m_bot.precoCompra() + saida3;
      m_bot.modificaPosicoesCompras(2*m_bot.m_qtd_contratos, sl, tp, true, false);
      no = 1;
   }
   
   if(m_bot.numPosicaoVenda() == m_bot.m_qtd_contratos){
      double sl = m_bot.precoVenda() + saida4;
      double tp = m_bot.precoVenda() - saida5;
      m_bot.modificaPosicoesVendas(m_bot.m_qtd_contratos, sl, tp, true, true);
      no = 1;
   }   
   
   breakMaxLoss = BreakMaxLoss(time);
   if(breakMaxLoss) {
      m_bot.cancelaTodasOrdens();
   }
}*/































void OnTick() {

   datetime time = TimeCurrent();
   
   if(calculaContratos) {
      m_bot.onTick();
   }
   
   MqlRates rates[];
   
   if(CopyRates(m_bot.m_nomeAtivo, intervalo_tempo_grafico, candle_start, 4, rates) < 2) {
      Print("Não foi possível obter os dados dos candles.");
      return;
   }
   ArraySetAsSeries(rates, true);   

   if(!m_bot.novoCandle()){
      return;
   }

   ApplyTrailingStop(m_bot.m_nomeAtivo);
   
   breakMaxLoss = BreakMaxLoss(rates[0].time);
   if(breakMaxLoss) {
      m_bot.cancelaTodasOrdens();
      return;
   }   
   
   m_bot.configuraInfoCalculoContratosPorPerdaMaxima(
      calculaContratos,
      maximoContratos,
      saldo_inicial,
      4000,
      perda_maxima_perc,
      rates[0]
   );

   if(time > retornaData(termino)) {
      m_bot.cancelaTodasOrdens();
      m_bot.fechaTodasPosicoes(rates[0]);
      return;
   }
   
   double m = calcMediaMovel(mHandle);
   double m2 = calcMediaMovel(m2Handle);
   double rsi13 = calcRSI(rsi13Handle);
   double rsi9 = calcRSI(rsi9Handle);
   
   double opend[];
   double closed[];
   double lowd[];
   double highd[];
   double close[];
   double open[];
   
   m_bot.aberturas(PERIOD_D1, opend);
   m_bot.fechamentos(PERIOD_D1, closed);
   m_bot.baixas(PERIOD_D1, lowd);
   m_bot.altas(PERIOD_D1, highd);
   
   m_bot.fechamentos(close);
   m_bot.aberturas(open);
   
   if(m_bot.primeiroCandleDoDia()){
      no = 0;
   }
   
   double preco = 0;
   double sl = 0;
   double tp = 0;

   if(MathAbs(opend[0] - closed[1]) > entrada1_valor1 && time < retornaData(termino_entrada1_hora) && MathAbs(opend[0] - closed[1]) < entrada1_valor2 && opend[0] > closed[1] && lowd[0] > closed[1] && close[0] > m && m_bot.numHistoricoPosicoes() == 0 && rsi13 > 58){
      if(close[0] < open[0]){
         m_bot.cancelaTodasOrdens();
         preco = close[0] + entrada1;
         sl = preco + saida4;
         tp = preco - saida5;
         m_bot.novaVenda(preco, m_bot.m_qtd_contratos, sl, tp, ">>>> VENDA1");
      }
      if(close[0] > open[0]){
         m_bot.cancelaTodasOrdens();
         preco = close[0] + entrada2;
         sl = preco + saida4;
         tp = preco - saida5;
         m_bot.novaVenda(preco, m_bot.m_qtd_contratos, sl, tp, ">>>> VENDA2");
      }
   }
   
   if(MathAbs(opend[0] - closed[1]) > entrada2_valor && time < retornaData(termino_entrada2_hora) && opend[0] > closed[1] && lowd[0] > closed[1] && close[0] > m && m_bot.numHistoricoPosicoes() == 0 && rsi13 < 41){
      m_bot.cancelaTodasOrdens();
      preco = close[0] - entrada3;
      sl = preco - saida2;
      tp = preco + saida1;
      m_bot.novaCompra(preco, m_bot.m_qtd_contratos, sl, tp, ">>>> COMPRA1");
   }
   
   if(MathAbs(opend[0] - closed[1]) < entrada3_valor && time < retornaData(termino_entrada3_hora) && opend[0] < closed[1] && highd[0] < closed[1] && close[0] < m2 && m_bot.numHistoricoPosicoes() == 0){
      if(close[0] < open[0]){
         m_bot.cancelaTodasOrdens();
         preco = close[0] - entrada4;
         sl = preco - saida2;
         tp = preco + saida1;
         m_bot.novaCompra(preco, m_bot.m_qtd_contratos, sl, tp, ">>>> COMPRA2");
      }
      if(close[0] > open[0]){
         m_bot.cancelaTodasOrdens();
         preco = close[0] - entrada5;
         sl = preco - saida2;
         tp = preco + saida1;         
         m_bot.novaCompra(preco, m_bot.m_qtd_contratos, sl, tp, ">>>> COMPRA3");
      }
   }
   
   if (MathAbs(opend[0] - closed[1]) > entrada4_valor && time < retornaData(termino_entrada4_hora) && opend[0] < closed[1] && highd[0] < closed[1] && close[0] < m2 && m_bot.numHistoricoPosicoes() == 0 && rsi9 > 66){
      if(close[0] < open[0]){
         m_bot.cancelaTodasOrdens();
         preco = close[0] + entrada6;
         sl = preco + saida4;
         tp = preco - saida5;
         m_bot.novaVenda(preco, m_bot.m_qtd_contratos, sl, tp, ">>>> VENDA3");
      }
      if(close[0] > open[0]){
         m_bot.cancelaTodasOrdens();
         preco = close[0] + entrada7;
         sl = preco + saida4;
         tp = preco - saida5;
         m_bot.novaVenda(preco, m_bot.m_qtd_contratos, sl, tp, ">>>> VENDA4");
      }
   }
   
   if(m_bot.numPosicaoCompra() == m_bot.m_qtd_contratos){
      m_bot.cancelaTodasOrdens();
      preco = m_bot.precoCompra() - entrada8;
      sl = preco - saida2;
      tp = preco + saida1;      
      m_bot.novaCompra(preco, m_bot.m_qtd_contratos, sl, tp, ">>>> COMPRA4");
      no = 1;
   }
   
   if(m_bot.numPosicaoCompra() == 2*m_bot.m_qtd_contratos && no == 1){
      sl = m_bot.precoCompra() - saida2;
      tp = m_bot.precoCompra() + saida3;
      m_bot.modificaPosicoesCompras(2*m_bot.m_qtd_contratos, sl, tp, true, false);
      no = 1;
   }
   
   if(m_bot.numPosicaoVenda() == m_bot.m_qtd_contratos){
      no = 1;
   }   
   
   breakMaxLoss = BreakMaxLoss(time);
   if(breakMaxLoss) {
      m_bot.cancelaTodasOrdens();
   }
}





void OnTradeTransaction(const MqlTradeTransaction &trans,
                         const MqlTradeRequest &request,
                         const MqlTradeResult &result) {
   if(trans.type == TRADE_TRANSACTION_DEAL_ADD){

      if(!HistoryDealSelect(trans.deal))
         return;

      long entrada = HistoryDealGetInteger(trans.deal, DEAL_ENTRY);

      if(entrada == DEAL_ENTRY_IN) {
         if(!VerificaNaAberturaPertenceAoBot(trans.deal)){
            return;
         }

         ultimo_aberto = TimeCurrent();
         maximo_abertos++;
         // posição aberta -> captura o preço e adiciona ao array
         AdicionarPosicaoAbertaPorDeal(trans.deal);
      } else {
         if(entrada == DEAL_ENTRY_OUT || entrada == DEAL_ENTRY_OUT_BY) {
            // posição fechada (total ou parcialmente) -> remove do array
            // qualquer ticket que não exista mais como posição aberta
            RemoverPosicoesFechadas();
         }
      }
    }
}

void ApplyTrailingStop(string symbol)
{
   if(!InpTrailingStop) return;
   if(!m_bot.PrecoSano(symbol)) return; // feed corrompido -> nao move SL

   double point = SymbolInfoDouble(symbol, SYMBOL_POINT);

   for(int i = PositionsTotal() - 1; i >= 0; i--) {
      ulong ticket = PositionGetTicket(i);
      if(!PositionSelectByTicket(ticket))              continue;
      if(PositionGetInteger(POSITION_MAGIC) != m_bot.m_magic_number) continue;
      if(PositionGetString(POSITION_SYMBOL) != symbol) continue;

      double openPrice = PositionGetDouble(POSITION_PRICE_OPEN);
      double currentPrice = PositionGetDouble(POSITION_PRICE_CURRENT);
      double currentSL = PositionGetDouble(POSITION_SL);
      double currentTP = PositionGetDouble(POSITION_TP);
      double bid       = SymbolInfoDouble(symbol, SYMBOL_BID);
      double ask       = SymbolInfoDouble(symbol, SYMBOL_ASK);
      long   posType   = PositionGetInteger(POSITION_TYPE);

      if(currentTP == 0) continue;

      double profit  = 0;
      double newSL   = 0;

      datetime time = TimeCurrent();
      
      MqlDateTime data;
      TimeToStruct(time, data);
      if(data.day == 19 && data.mon == 6 && data.year == 2026 && data.hour == 16 && data.min == 31 && data.sec == 13){
         Print("teste");
      }      
      
      int idx = BuscarIndicePorTicket(ticket);
      if(idx < 0){
         continue;
      }

      if(profit > 0 && g_posicoes[idx].ultmGainTime > 0 && time - g_posicoes[idx].ultmGainTime >= 3200) {
         if(m_bot.m_trade.PositionClose(ticket, InpSlippage)){
            numTime++;
            continue;
         }
      }
      
      if(posType == POSITION_TYPE_BUY){
      
         profit = (bid - openPrice) / point;

      } else if(posType == POSITION_TYPE_SELL) {
      
         profit = (openPrice - ask) / point;

      }
      
      double ultmMaxDiff = (g_posicoes[idx].ultmMax == -999999999999 ? 0: 1)*(g_posicoes[idx].ultmMax>0 && profit<0 || g_posicoes[idx].ultmMax<0 && profit>0 || g_posicoes[idx].ultmMax>0 && profit>0 && profit < g_posicoes[idx].ultmMax?-1:1)*MathAbs(g_posicoes[idx].ultmMax - profit);
      
      if(profit > InpTrailingStopStart) {
      
         if(profit <= InpTrailingStopLimit && ultmMaxDiff <= -1*MathAbs(InpTrailingStopDiff1)) {
            if(m_bot.m_trade.PositionClose(ticket, InpSlippage)){
               numTime++;
               g_posicoes[idx].ultmMaxDiff = ultmMaxDiff;
               continue;
            }
         } else if (profit > InpTrailingStopLimit && ultmMaxDiff <= -1*MathAbs(InpTrailingStopDiff2)) {
            if(m_bot.m_trade.PositionClose(ticket, InpSlippage)){
               numTime++;
               g_posicoes[idx].ultmMaxDiff = ultmMaxDiff;
               continue;
            }
         }
         
         if(profit > g_posicoes[idx].ultmMax || g_posicoes[idx].ultmMax == -999999999999) {
            g_posicoes[idx].ultmMax = profit;
            g_posicoes[idx].ultmGainTime = time;
         }
         
         g_posicoes[idx].ultmMaxDiff = ultmMaxDiff;            
         continue;

      }   
   }
}

//+------------------------------------------------------------------+

void calc(int handle, int index, double &values[]){
   CopyBuffer(handle, index, 1, 4, values);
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
                  (dd_abs        * 10000)          -
                  (balac_min     * 100)            -
                  (equity_min    * 100)            -
                  (closs         * 1)              -
                  (loss          * 1)              +
                  (gainFac       * 1000)           +
                  (avgGainValue  * 10)             +
                  (cgainVScloss  * 1)              +
                  (winRate       * 1)              +
                  (trades        * 1000)            +
                  sharpe;

   return score;
}

//+------------------------------------------------------------------+
//| Usada SOMENTE no OnInit, para popular o array com as posições    |
//| que já estavam abertas antes do EA ser carregado (o             |
//| OnTradeTransaction só reage a eventos futuros).                  |
//+------------------------------------------------------------------+
void AtualizarArrayPosicoes(){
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
  
bool VerificaNaAtualizacaoPertenceAoBot(ulong positionTicket){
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
void AdicionarPosicaoAbertaPorDeal(ulong dealTicket){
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
void RemoverPosicoesFechadas(){
      for(int idx = ArraySize(g_posicoes) - 1; idx >= 0; idx--) {
         if(!PositionSelectByTicket(g_posicoes[idx].ticket)){
            maximo_abertos--;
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
double ObterPrecoBidAskNaAbertura(ulong ticket, long tipo){
   string symbol = PositionGetString(POSITION_SYMBOL);
 
//--- Busca no histórico o deal de entrada (DEAL_ENTRY_IN) desta posição
//    para pegar o Bid/Ask exatamente no instante da abertura.
   if(HistorySelectByPosition(PositionGetInteger(POSITION_IDENTIFIER))){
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
int BuscarIndicePorTicket(ulong ticket){
   for(int i = 0; i < ArraySize(g_posicoes); i++){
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
   g_posicoes[novoTamanho - 1].ultmMax = -999999999999;
   g_posicoes[novoTamanho - 1].ultmMaxDiff = -999999999999;
   g_posicoes[novoTamanho - 1].ultmMaxDiffMov = -999999999999;
   g_posicoes[novoTamanho - 1].ultmGainTime = -1;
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
void RemoverPosicaoPorIndice(int idx){
   int tamanho = ArraySize(g_posicoes);
   if(idx < 0 || idx >= tamanho)
      return;
 
   PrintFormat("[" + m_bot.m_magic_number + "] - Posição removida (fechada): ticket=%I64u", g_posicoes[idx].ticket);
 
   // desloca os elementos seguintes uma posição para trás
   for(int i = idx; i < tamanho - 1; i++)
      g_posicoes[i] = g_posicoes[i + 1];
 
   ArrayResize(g_posicoes, tamanho - 1);
}

bool BreakMaxLoss(datetime time) {
   int total_deals = HistoryDealsTotal();

   MqlRates rates[];
   
   if(CopyRates(m_bot.m_nomeAtivo, m_bot.m_intervalo_tempo_grafico, 0, 2, rates) < 2) {
      Print("[" + m_bot.m_magic_number + "] - Não foi possível obter os dados dos candles.");
      return breakMaxLoss;
   }
   ArraySetAsSeries(rates, true); 

   MqlDateTime data;
   TimeToStruct(time, data);
   
   data.hour = 0;
   data.min = 0;
   data.sec = 0;
   
   datetime today = StructToTime(data);

   double loss = 0;
   double profit = 0;
   double p = 0;

   int tradesToday = 0;

   if(!HistorySelect(today, time)) return false;
   total_deals = HistoryDealsTotal();

   for(int i = total_deals - 1; i >= 0; i--) {
      ulong ticket = HistoryDealGetTicket(i);
      
      if(HistoryDealGetInteger(ticket, DEAL_ENTRY) != DEAL_ENTRY_OUT) continue;

      double deal = HistoryDealGetDouble(ticket, DEAL_PROFIT) + 
                      HistoryDealGetDouble(ticket, DEAL_COMMISSION) + 
                      HistoryDealGetDouble(ticket, DEAL_SWAP);
                      
      p += deal;

      if(HistoryDealGetInteger(ticket, DEAL_MAGIC) != m_bot.m_magic_number) continue;
      if(HistoryDealGetString(ticket, DEAL_SYMBOL) != m_bot.m_nomeAtivo) continue;
                      
      tradesToday++;
      
      if(deal<0){
         loss += deal;
      }
                      
      profit += deal;
   }
   
   int total_positions = PositionsTotal();
   
   for(int i=0; i<total_positions; i++){
      ulong ticket = PositionGetTicket(i);
      
      if(!PositionSelectByTicket(ticket)) continue;
      
      double deal = 0;
      
      if(PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY) deal = (PositionGetDouble(POSITION_PRICE_CURRENT) - PositionGetDouble(POSITION_PRICE_OPEN)) * m_bot.m_to_currency;
      else if(PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_SELL) deal = (PositionGetDouble(POSITION_PRICE_OPEN) - PositionGetDouble(POSITION_PRICE_CURRENT)) * m_bot.m_to_currency;
      
      p += deal;
   }   
   
   bool maximoGanho = p >= MathAbs(ganho_maximo_diario)*(m_bot.m_qtd_contratos>1?m_bot.m_qtd_contratos/2:1);
   bool maximoPerda = profit <= -1*MathAbs(perda_maxima_diaria)*(m_bot.m_qtd_contratos>1?m_bot.m_qtd_contratos/2:1);// || loss <= -1*MathAbs(perda_maxima_diaria)*(m_bot.m_qtd_contratos>1?m_bot.m_qtd_contratos/2:1);

   bool result = false;

   if(ganho_maximo_diario > 0 && maximoGanho){
      result = result || maximoGanho;
   }
   
   if(perda_maxima_diaria > 0 && maximoPerda){
      result = result || maximoPerda;
   }
   
   double t = MathAbs((TimeCurrent() - ultimo_aberto)/60);
   int intervalo = m_bot.m_intervalo_tempo_grafico;
   if(inp_maximo_abertos > 0 && (maximo_abertos >= inp_maximo_abertos || (t > 0  && t < intervalo))) {
      result = result || true;
   }

   if(breakMaxLossDay != today){
      breakMaxLoss = false;
      breakMaxLossDay = today;
      maximo_abertos = 0;
   }

   if(!breakMaxLoss && result) {
      if(maximoGanho) {
         m_bot.cancelaTodasOrdens();
         m_bot.fechaTodasPosicoes(rates[0]);
      }
      breakMaxLoss = true;
   }
   
   return breakMaxLoss;
}

double calcMediaMovel(int handle){
   double values[];

   CopyBuffer(handle, 0, 1, 2, values);
   ArraySetAsSeries(values, true);

   return values[0];
}

double calcRSI(int handle){
   double values[];

   CopyBuffer(handle, 0, 1, 2, values);
   ArraySetAsSeries(values, true);

   return values[0];
}