//+------------------------------------------------------------------+
//|                                                         QUEN.mq5 |
//|                                  Copyright 2025, MetaQuotes Ltd. |
//|                                             https://www.mql5.com |
//+------------------------------------------------------------------+
#property version   "10.6.3.2026.08.28"

#include "./../../BASE/types.mqh";
#include "./../../BASE/base.bot.mqh";
#include "./../../INCLUDES/CDATA.mqh";

//=============================================================================
input group "Dados do bot"
//=============================================================================
input ENUM_TIMEFRAMES            intervalo_tempo_grafico                = PERIOD_M5;
input int                        qtd                                    = 1;
input ulong                      magic_number                           = 80000011;

//=============================================================================
input group "Indicadores"
//=============================================================================
input int                        media1                                 = 1150;
input int                        media2                                 = 9;
input int                        media3                                 = 14;
input int                        media4                                 = 950;
input int                        media5                                 = 20;
input int                        media6                                 = 950;
input int                        media7                                 = 20;

//=============================================================================
input group "Filtro de Tendência"
//=============================================================================
input bool                       InpUsaFiltroTendencia                  = false; // Ativar filtro de tendência EMA
input int                        tend_fast                              = 60;
input int                        tend_slow                              = 120;

input int                        rsi_period1                            = 14;
input int                        rsi1                                   = 69;
input int                        rsi_period2                            = 13;
input int                        rsi2                                   = 75;
input int                        rsi_period3                            = 11;
input int                        rsi3                                   = 27;
input int                        rsi_period4                            = 13;
input int                        rsi4                                   = 26;
input int                        rsi_period5                            = 13;
input int                        rsi5                                   = 21;
input int                        rsi_period6                            = 14;
input int                        rsi6                                   = 19;

//=============================================================================
input group "Controle de Risco"
//=============================================================================
input int                        diffMaxMin                             = 280;

input double                     entrada1                               = 5;
input double                     entrada2                               = 10;
input double                     entrada3                               = 160;
input double                     entrada4                               = 5;
input double                     entrada5                               = 70;

input double                     saidaTP1                               = 350;
input double                     saidaSL1                               = 50;
input double                     saidaTP2                               = 160;
input double                     saidaSL2                               = 50;

//=============================================================================
input group "--- Controle de Risco Diario ---"
//=============================================================================
input int                        maximoPosicoesAbertas                  = 3;
input double                     ganho_maxima_diario                    = 300;
input double                     perda_maxima_diaria                    = 100;

//=============================================================================
input group "Horários"
//=============================================================================
input ENUM_TIMES                 inicio1                                = TIME_0930;
input ENUM_TIMES                 termino1                               = TIME_1530;
input ENUM_TIMES                 inicio2                                = TIME_NONE;
input ENUM_TIMES                 termino2                               = TIME_0925;
input ENUM_TIMES                 inicio3                                = TIME_0930;
input ENUM_TIMES                 termino3                               = TIME_1530;
input ENUM_TIMES                 inicio4                                = TIME_0930;
input ENUM_TIMES                 termino4                               = TIME_1530;

input ENUM_TIMES                 termino                                = TIME_1620;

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
input double                     perda_maxima                           = 6000;
input double                     perda_maxima_perc                      = .5;
input int                        ganhos_consecutivos                    = 2;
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
input double InpTrailingActivationMax  = 50;     // Ativar após $X atingido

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
  };
 
//--- Array global que guarda as posições monitoradas
PosicaoInfo g_posicoes[];

int m1Handle;
int m2Handle;
int m3Handle;
int m4Handle;
int m5Handle;
int m6Handle;
int m7Handle;

int maTendenciaFastHandle;
int maTendenciaSlowHandle;

int rsi1Handle;
int rsi2Handle;
int rsi3Handle;
int rsi4Handle;
int rsi5Handle;
int rsi6Handle;

double saldo_inicial = 10000;

bool breakMaxLoss;
datetime breakMaxLossDay;
int candle_start = 1;
      
BaseBot *m_bot;
CData*   data;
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
   double sl = saidaSL1 > saidaSL2 ? saidaSL1 : saidaSL2;

   m_bot = new BaseBot(
      nmAtivo,
      (ENUM_TIMEFRAMES)intervalo_tempo_grafico,
      magic_number, to_currency, sl, tp, 
      ganhos_consecutivos, perdas_consecutivas, contratos_fator, fake_order, salva_contratos, 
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
   
   m1Handle = iMA(m_bot.m_nomeAtivo, m_bot.m_intervalo_tempo_grafico, media1, 0, MODE_SMA, PRICE_CLOSE);
   if(m1Handle == INVALID_HANDLE){
      Print("[" + m_bot.m_magic_number + "] - erro ao inicializar indicador média movel " + DoubleToString(media1) + ": " +  IntegerToString(GetLastError()));
      ResetLastError();
      return INIT_FAILED;
   }
   
   m2Handle = iMA(m_bot.m_nomeAtivo, m_bot.m_intervalo_tempo_grafico, media2, 0, MODE_SMA, PRICE_CLOSE);
   if(m2Handle == INVALID_HANDLE){
      Print("[" + m_bot.m_magic_number + "] - erro ao inicializar indicador média movel " + DoubleToString(media2) + ": " +  IntegerToString(GetLastError()));
      ResetLastError();
      return INIT_FAILED;
   }
   
   m3Handle = iMA(m_bot.m_nomeAtivo, m_bot.m_intervalo_tempo_grafico, media3, 0, MODE_SMA, PRICE_CLOSE);
   if(m3Handle == INVALID_HANDLE){
      Print("[" + m_bot.m_magic_number + "] - erro ao inicializar indicador média movel " + DoubleToString(media3) + ": " +  IntegerToString(GetLastError()));
      ResetLastError();
      return INIT_FAILED;
   }
   
   m4Handle = iMA(m_bot.m_nomeAtivo, m_bot.m_intervalo_tempo_grafico, media4, 0, MODE_SMA, PRICE_CLOSE);
   if(m4Handle == INVALID_HANDLE){
      Print("[" + m_bot.m_magic_number + "] - erro ao inicializar indicador média movel " + DoubleToString(media4) + ": " +  IntegerToString(GetLastError()));
      ResetLastError();
      return INIT_FAILED;
   }
   
   m5Handle = iMA(m_bot.m_nomeAtivo, m_bot.m_intervalo_tempo_grafico, media5, 0, MODE_SMA, PRICE_CLOSE);
   if(m5Handle == INVALID_HANDLE){
      Print("[" + m_bot.m_magic_number + "] - erro ao inicializar indicador média movel " + DoubleToString(media5) + ": " +  IntegerToString(GetLastError()));
      ResetLastError();
      return INIT_FAILED;
   }
   
   m6Handle = iMA(m_bot.m_nomeAtivo, m_bot.m_intervalo_tempo_grafico, media6, 0, MODE_SMA, PRICE_CLOSE);
   if(m6Handle == INVALID_HANDLE){
      Print("[" + m_bot.m_magic_number + "] - erro ao inicializar indicador média movel " + DoubleToString(media6) + ": " +  IntegerToString(GetLastError()));
      ResetLastError();
      return INIT_FAILED;
   }
   
   m7Handle = iMA(m_bot.m_nomeAtivo, m_bot.m_intervalo_tempo_grafico, media7, 0, MODE_SMA, PRICE_CLOSE);
   if(m7Handle == INVALID_HANDLE){
      Print("[" + m_bot.m_magic_number + "] - erro ao inicializar indicador média movel " + DoubleToString(media7) + ": " +  IntegerToString(GetLastError()));
      ResetLastError();
      return INIT_FAILED;
   }

   maTendenciaFastHandle = iMA(m_bot.m_nomeAtivo, PERIOD_M5, tend_fast, 0, MODE_EMA, PRICE_CLOSE);
   if(maTendenciaFastHandle == INVALID_HANDLE){
      Print("[" + m_bot.m_magic_number + "] - erro ao inicializar EMA filtro tendência fast: " + IntegerToString(GetLastError()));
      ResetLastError();
      return INIT_FAILED;
   }

   maTendenciaSlowHandle = iMA(m_bot.m_nomeAtivo, PERIOD_M5, tend_slow, 0, MODE_EMA, PRICE_CLOSE);
   if(maTendenciaSlowHandle == INVALID_HANDLE){
      Print("[" + m_bot.m_magic_number + "] - erro ao inicializar EMA filtro tendência slow: " + IntegerToString(GetLastError()));
      ResetLastError();
      return INIT_FAILED;
   }

   rsi1Handle = iRSI(m_bot.m_nomeAtivo, m_bot.m_intervalo_tempo_grafico, rsi_period1, PRICE_CLOSE);
   if(rsi1Handle == INVALID_HANDLE){
      Print("[" + m_bot.m_magic_number + "] - erro ao inicializar indicador RSI " + DoubleToString(rsi_period1) + ": " +  IntegerToString(GetLastError()));
      ResetLastError();
      return INIT_FAILED;
   }
   
   rsi2Handle = iRSI(m_bot.m_nomeAtivo, m_bot.m_intervalo_tempo_grafico, rsi_period2, PRICE_CLOSE);
   if(rsi2Handle == INVALID_HANDLE){
      Print("[" + m_bot.m_magic_number + "] - erro ao inicializar indicador RSI " + DoubleToString(rsi_period2) + ": " +  IntegerToString(GetLastError()));
      ResetLastError();
      return INIT_FAILED;
   }
   
   rsi3Handle = iRSI(m_bot.m_nomeAtivo, m_bot.m_intervalo_tempo_grafico, rsi_period3, PRICE_CLOSE);
   if(rsi3Handle == INVALID_HANDLE){
      Print("[" + m_bot.m_magic_number + "] - erro ao inicializar indicador RSI " + DoubleToString(rsi_period3) + ": " +  IntegerToString(GetLastError()));
      ResetLastError();
      return INIT_FAILED;
   }
   
   rsi4Handle = iRSI(m_bot.m_nomeAtivo, m_bot.m_intervalo_tempo_grafico, rsi_period4, PRICE_CLOSE);
   if(rsi4Handle == INVALID_HANDLE){
      Print("[" + m_bot.m_magic_number + "] - erro ao inicializar indicador RSI " + DoubleToString(rsi_period4) + ": " +  IntegerToString(GetLastError()));
      ResetLastError();
      return INIT_FAILED;
   }
   
   rsi5Handle = iRSI(m_bot.m_nomeAtivo, m_bot.m_intervalo_tempo_grafico, rsi_period5, PRICE_CLOSE);
   if(rsi5Handle == INVALID_HANDLE){
      Print("[" + m_bot.m_magic_number + "] - erro ao inicializar indicador RSI " + DoubleToString(rsi_period5) + ": " +  IntegerToString(GetLastError()));
      ResetLastError();
      return INIT_FAILED;
   }

   rsi6Handle = iRSI(m_bot.m_nomeAtivo, m_bot.m_intervalo_tempo_grafico, rsi_period6, PRICE_CLOSE);
   if(rsi6Handle == INVALID_HANDLE){
      Print("[" + m_bot.m_magic_number + "] - erro ao inicializar indicador RSI " + DoubleToString(rsi_period6) + ": " +  IntegerToString(GetLastError()));
      ResetLastError();
      return INIT_FAILED;
   }

   saldo_inicial = AccountInfoDouble(ACCOUNT_BALANCE);
      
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
    IndicatorRelease(m1Handle);
    m1Handle = INVALID_HANDLE;
    IndicatorRelease(m2Handle);
    m2Handle = INVALID_HANDLE;
    IndicatorRelease(m3Handle);
    m3Handle = INVALID_HANDLE;
    IndicatorRelease(m4Handle);
    m4Handle = INVALID_HANDLE;
    IndicatorRelease(m5Handle);
    m5Handle = INVALID_HANDLE;
    IndicatorRelease(m6Handle);
    m6Handle = INVALID_HANDLE;
    IndicatorRelease(m7Handle);
    m7Handle = INVALID_HANDLE;
    IndicatorRelease(maTendenciaFastHandle);
    maTendenciaFastHandle = INVALID_HANDLE;
    IndicatorRelease(maTendenciaSlowHandle);
    maTendenciaSlowHandle = INVALID_HANDLE;
    IndicatorRelease(rsi1Handle);
    rsi1Handle = INVALID_HANDLE;
    IndicatorRelease(rsi2Handle);
    rsi2Handle = INVALID_HANDLE;
    IndicatorRelease(rsi3Handle);
    rsi3Handle = INVALID_HANDLE;
    IndicatorRelease(rsi4Handle);
    rsi4Handle = INVALID_HANDLE;
    IndicatorRelease(rsi5Handle);
    rsi5Handle = INVALID_HANDLE;
    IndicatorRelease(rsi6Handle);
    rsi6Handle = INVALID_HANDLE;
    
    if(CheckPointer(m_bot) == POINTER_DYNAMIC) delete m_bot;
}
 
//+------------------------------------------------------------------+
//| Expert tick function                                             |
//+------------------------------------------------------------------+
void OnTick() {

   datetime time = TimeCurrent();
   
   if(time < retornaData(TIME_0900)){
      return;
   }

   bool breakMaxLoss = BreakMaxLoss(time);
   if(breakMaxLoss) {
      m_bot.cancelaTodasOrdens();
   }
   
   if(calculaContratos != NAO_CALCULA) {
      m_bot.onTick();
   }
   
   int total_positions = PositionsTotal();   
   int pos = 0;
   bool m = false;

   for(int i=0; i<total_positions; i++){
      ulong ticket = PositionGetTicket(i);
      
      if(!PositionSelectByTicket(ticket)) continue;
      
      if(PositionGetInteger(POSITION_MAGIC) != m_bot.m_magic_number) continue;
      if(PositionGetString(POSITION_SYMBOL) != m_bot.m_nomeAtivo) continue;
      
      double sl = PositionGetDouble(POSITION_SL);
      double tp = PositionGetDouble(POSITION_TP);
      
      if(sl == 0 || tp == 0) {
         m = true;
         break;
      }
   }   
   
   if(m){
      if(m_bot.numPosicaoVenda() > 0) {
         double price = m_bot.precoVenda();
         m_bot.modificaPosicoesVendas(-1, price + saidaSL1, price - saidaTP1);
      }
   
      if(m_bot.numPosicaoCompra() > 0) {
         double price = m_bot.precoCompra();
         m_bot.modificaPosicoesCompras(-1, price - saidaSL2, price + saidaTP2);
      }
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

   int limite = m_bot.numConsecutivasDisponiveis();
   int contratos = m_bot.configuraInfoCalculoContratosPorPerdaMaxima(
      calculaContratos,
      maximoContratos,
      saldo_inicial,
      perda_maxima,
      perda_maxima_perc,
      rates[0]
   );
   
   if(time > retornaData(termino)){
      m_bot.cancelaTodasOrdens();
      m_bot.fechaTodasPosicoes(rates[0]);
      return;
   }

   double close[];
   double open[];
   double max[];
   double min[];
   
   m_bot.fechamentos(close, 4);
   m_bot.aberturas(open, 4);
   m_bot.altas(max, 4);
   m_bot.baixas(min, 4);
   
   double m1[];
   double m2[];
   double m3[];
   double m4[];
   double m5[];
   double m6[];
   double m7[];   
   
   calc(m1Handle, 0, m1);
   calc(m2Handle, 0, m2);
   calc(m3Handle, 0, m3);
   calc(m4Handle, 0, m4);
   calc(m5Handle, 0, m5);
   calc(m6Handle, 0, m6);
   calc(m7Handle, 0, m7);

   double vrsi1[];
   double vrsi2[];
   double vrsi3[];
   double vrsi4[];
   double vrsi5[];
   double vrsi6[];
   
   calc(rsi1Handle, 0, vrsi1);
   calc(rsi2Handle, 0, vrsi2);
   calc(rsi3Handle, 0, vrsi3);
   calc(rsi4Handle, 0, vrsi4);
   calc(rsi5Handle, 0, vrsi5);
   calc(rsi6Handle, 0, vrsi6);

   double tFast[];
   double tSlow[];
   calc(maTendenciaFastHandle, 0, tFast);
   calc(maTendenciaSlowHandle, 0, tSlow);

   bool tFiltro = InpUsaFiltroTendencia;
   bool tUp = !tFiltro || tFast[0] > tSlow[0];
   bool tDn = !tFiltro || tFast[0] < tSlow[0];

   int cancelaTodasOrdens = 0;
   
   if(
      !breakMaxLoss &&
      tDn &&
      time < retornaData(termino1) &&
      time > retornaData(inicio1)
   ) {
      if(
         
         close[0] > open[0] &&
         close[0] > m1[0] &&
         vrsi1[0] > rsi1 &&
         close[0] > m2[0] &&
         m_bot.numPosicao() < maximoPosicoesAbertas
      ){
         m_bot.cancelaTodasOrdens();
         if(m_bot.numOrdem() == 0){
            m_bot.novaVendaStop(min[0] - entrada1, limite > 0 ? contratos : 1, 0, 0, "Venda STOP");
            limite--;
         }
      }   
   } else {
      cancelaTodasOrdens += 1;
   }
   
   if(
      !breakMaxLoss &&
      tUp &&
      time < retornaData(termino2) &&
      (inicio2 == TIME_NONE || time > retornaData(inicio2))
   ){
      if(
         close[0] > open[0] &&
         vrsi2[0] < rsi2 &&
         vrsi3[0] > rsi3 &&
         max[0] - min[0] < diffMaxMin &&
         close[0] < m3[0] &&
         !m_bot.temPosicao()
      ){
         m_bot.cancelaTodasOrdens();
         if(m_bot.numOrdem() == 0){
            if(m_bot.novaCompraStop(max[0] + entrada2, limite > 0 ? contratos : 1, 0, 0, "Compra STOP") > 0) {; //buystop(maxima + 10, 1);
               limite--;
               m_bot.novaCompra(min[0] - entrada3, limite > 0 ? contratos : 1, 0, 0, "Compra Limitada"); //buylimit(minima - 160, 1);
               limite--;
            }
         }
      }   
   } else {
      cancelaTodasOrdens += 1;
   }

   if(
      !breakMaxLoss &&
      tDn &&
      time < retornaData(termino3) &&
      time > retornaData(inicio3)
   ){
      if(
         close[0] < open[0] &&
         close[0] < m4[0] &&
         vrsi4[0] < rsi4 && vrsi5[0] > rsi5 &&
         close[0] < m5[0] &&
         m_bot.numPosicao() < maximoPosicoesAbertas
      ){
         m_bot.cancelaTodasOrdens();
         if(m_bot.numOrdem() == 0){
            m_bot.novaVenda(max[0] + entrada4, limite > 0 ? contratos : 1, 0, 0, "Venda Limitada"); //sellshortlimit(maxima + 5, 1);
            limite--;
         }
      }   
   } else {
      cancelaTodasOrdens += 1;
   }
   
   if(
      !breakMaxLoss &&
      tUp &&
      time < retornaData(termino4) &&
      time > retornaData(inicio4)
   ){
      if(
         close[0] < open[0] &&
         close[0] < m6[0] &&
         vrsi6[0] < rsi6 &&
         close[0] < m7[0] &&
         m_bot.numPosicao() < maximoPosicoesAbertas
      ){
         m_bot.cancelaTodasOrdens();
         if(m_bot.numOrdem() == 0){
            m_bot.novaCompra(min[0] - entrada5, limite > 0 ? contratos : 1, 0, 0, "Compra Limitada"); //buylimit(minima - 70, 1);
            limite--;
         }
      }   
   } else {
      cancelaTodasOrdens += 1;
   }
   
   if(cancelaTodasOrdens>=4) {
      m_bot.cancelaTodasOrdens();
   }
   
   if(salva_dados_backtest) {
      data.Atualizar();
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
   if(!InpTrailingStop) return;
   if(!m_bot.PrecoSano(symbol)) return; // feed corrompido -> nao move SL

   double point = SymbolInfoDouble(symbol, SYMBOL_POINT);

   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(!PositionSelectByTicket(ticket))                            continue;
      if(PositionGetInteger(POSITION_MAGIC) != m_bot.m_magic_number) continue;
      if(PositionGetString(POSITION_SYMBOL) != symbol)               continue;

      double openPrice = PositionGetDouble(POSITION_PRICE_OPEN);
      double currentSL = PositionGetDouble(POSITION_SL);
      double currentTP = PositionGetDouble(POSITION_TP);
      double bid       = SymbolInfoDouble(symbol, SYMBOL_BID);
      double ask       = SymbolInfoDouble(symbol, SYMBOL_ASK);
      double sl        = PositionGetDouble(POSITION_SL);
      long   posType   = PositionGetInteger(POSITION_TYPE);
      
      double openSL    = sl;

      if(currentTP == 0) continue;

      double dist    = 0;
      double profit  = 0;
      double newSL   = 0;
      datetime time  = TimeCurrent();
      int    idx     = -1; 
      double price   = 0;
      
      MqlDateTime data;
      TimeToStruct(time, data);
      
      bool t = true;
      
      if(data.hour == 9 && data.min == 30 && data.sec == 42){
         t = false;
      }
      
      if(sl == 0 || InpTrailingActivationMax <= 0) {
         continue;
      }

      if(posType == POSITION_TYPE_BUY)
      {  
         idx = BuscarIndicePorTicket(ticket);
         if(idx < 0){
            continue;
         }
         
         if(g_posicoes[idx].sl == 0 && openSL != 0){
            g_posicoes[idx].sl = openSL;
            g_posicoes[idx].distSL = MathAbs(openSL - sl);
            g_posicoes[idx].openSL = openSL;
         }
      
         price = bid;
         profit = (price - openPrice) / point;
         dist = g_posicoes[idx].profit > 0 ? profit - g_posicoes[idx].profit : profit;
         double activation = InpTrailingActivationMax * m_bot.ticket();         
         
         if(profit < activation || profit <= 0) continue;

         if(profit <= g_posicoes[idx].profit) {
            continue;
         }
         
         double step = MathFloor(profit/InpTrailingActivationMax);
         if(g_posicoes[idx].step >= step){
            continue;
         }
         g_posicoes[idx].step = step;
         
         g_posicoes[idx].sl += dist;
         double n = g_posicoes[idx].sl;
         if(price <= n) {
            n = price - dist;
         }
         newSL = n;

         if(g_posicoes[idx].openSL > 0 && profit >= 0.4*g_posicoes[idx].distSL){
            newSL = MathMax(newSL, openPrice);
         }
         
         newSL = MathMax(newSL, currentSL);
         
         if(newSL == currentSL) {
            continue;
         }
      }
      else if(posType == POSITION_TYPE_SELL)
      {
         idx = BuscarIndicePorTicket(ticket);
         if(idx < 0){
            continue;
         }
         
         if(g_posicoes[idx].sl == 0 && openSL != 0){
            g_posicoes[idx].sl = openSL;
            g_posicoes[idx].distSL = MathAbs(openSL - sl);
            g_posicoes[idx].openSL = openSL;
         }
      
         price = ask;
         profit = (openPrice - price) / point;
         dist = g_posicoes[idx].profit > 0 ? profit - g_posicoes[idx].profit : profit;
         double activation = InpTrailingActivationMax * m_bot.ticket();
         
         if(profit < activation || profit <= 0) continue;
         
         if(profit <= g_posicoes[idx].profit) {
            continue;
         }
         
         double step = MathFloor(profit/InpTrailingActivationMax);
         if(g_posicoes[idx].step >= step){
            continue;
         }
         g_posicoes[idx].step = step;         
         
         g_posicoes[idx].sl -= dist;
         double n = g_posicoes[idx].sl;
         if(price >= n) {
            n = price + dist;
         }
         newSL = n;
         
         if(g_posicoes[idx].openSL > 0 && profit >= 0.4*g_posicoes[idx].distSL){
            newSL = MathMin(newSL, openPrice);
         }
         
         newSL = MathMin(newSL, currentSL);
         
         if(newSL == currentSL || newSL == 0) {
            continue;
         }
      }
      else continue;
      
      newSL = m_bot.normaliza(newSL);

      if(!m_bot.m_trade.PositionModify(ticket, newSL, currentTP)) {
         Print("[" + m_bot.m_magic_number + "] - [Trailing] Erro ao mover SL: ", m_bot.m_trade.ResultRetcode());
         
         if(posType == POSITION_TYPE_BUY) {
            Print("[" + m_bot.m_magic_number + "] - [Trailing] Close BUY");
            if(newSL >= price)
               m_bot.m_trade.PositionClose(ticket);
         } else if(posType == POSITION_TYPE_SELL) {
            Print("[" + m_bot.m_magic_number + "] - [Trailing] Close SELL");
            if(newSL <= price)
               m_bot.m_trade.PositionClose(ticket);
         }
      }
      
      g_posicoes[idx].profit = profit;
   }
}

bool BreakMaxLoss(datetime time) {
   MqlRates rates[];
   
   if(CopyRates(m_bot.m_nomeAtivo, intervalo_tempo_grafico, candle_start, 4, rates) < 2) {
      Print("[" + m_bot.m_magic_number + "] - Não foi possível obter os dados dos candles.");
      return false;
   }
   ArraySetAsSeries(rates, true);   


   int total_deals = HistoryDealsTotal();

   MqlDateTime data;
   TimeToStruct(time, data);
   
   data.hour = 0;
   data.min = 0;
   data.sec = 0;
   
   datetime today = StructToTime(data);

   double loss = 0;
   double gain = 0;
   double tloss = 0;
   double tgain = 0;
   int trades = 0;
   double profit = 0;

   if(!HistorySelect(today, time)) return false;
   total_deals = HistoryDealsTotal();

   for(int i = 0; i < total_deals; i++) {
      ulong ticket = HistoryDealGetTicket(i);
      
      if(HistoryDealGetInteger(ticket, DEAL_MAGIC) != m_bot.m_magic_number) continue;
      if(HistoryDealGetString(ticket, DEAL_SYMBOL) != m_bot.m_nomeAtivo) continue;
      if(HistoryDealGetInteger(ticket, DEAL_ENTRY) != DEAL_ENTRY_OUT) continue;

      trades++;

      double deal = HistoryDealGetDouble(ticket, DEAL_PROFIT) + 
                      HistoryDealGetDouble(ticket, DEAL_COMMISSION) + 
                      HistoryDealGetDouble(ticket, DEAL_SWAP);
                      
      if(deal<0){
         tloss++;
         loss += deal;
      }
      
      if(deal>0){
         tgain++;
         gain += deal;
      }
                      
      profit += deal;
   }
   
   double ploss = 0;
   double pgain = 0;
   double pprofit = 0;   
   
   int total_positions = PositionsTotal();
   
   for(int i=0; i<total_positions; i++){
      ulong ticket = PositionGetTicket(i);
      
      if(!PositionSelectByTicket(ticket)) continue;
      
      if(PositionGetInteger(POSITION_MAGIC) != m_bot.m_magic_number) continue;
      if(PositionGetString(POSITION_SYMBOL) != m_bot.m_nomeAtivo) continue;
      
      double deal = 0;
      
      if(PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY) deal = (PositionGetDouble(POSITION_PRICE_CURRENT) - PositionGetDouble(POSITION_PRICE_OPEN)) * m_bot.m_to_currency;
      else if(PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_SELL) deal = (PositionGetDouble(POSITION_PRICE_OPEN) - PositionGetDouble(POSITION_PRICE_CURRENT)) * m_bot.m_to_currency;
      
      if(deal<0){
         ploss += deal;
      }

      if(deal>0){
         pgain += deal;
      }
      
      pprofit += deal;
   }
   
   if(breakMaxLossDay != today){
      breakMaxLoss = false;
      breakMaxLossDay = today;
      tloss = 0;
      loss = 0;
      tgain = 0;
      gain = 0;
   }
   
   if(ganho_maxima_diario < 0 || perda_maxima_diaria < 0){
      return breakMaxLoss;
   }
   
   bool closeAll = (tgain >= 0 && ((gain >= 20 && pprofit <= -0.7*profit && pprofit < 0 && profit > 0) || pprofit < -90));

   bool result = (perda_maxima_diaria > 0 && profit <= -1*MathAbs(perda_maxima_diaria)*(m_bot.m_qtd_contratos>1?m_bot.m_qtd_contratos/2:1)) ||
                 (ganho_maxima_diario > 0 && profit > MathAbs(ganho_maxima_diario)*(m_bot.m_qtd_contratos>1?m_bot.m_qtd_contratos/2:1));

   if(!breakMaxLoss && result) {
      breakMaxLoss = true;
   }
   
   if(closeAll){
      m_bot.cancelaTodasOrdens();
      m_bot.fechaTodasPosicoes(rates[0]);
      tloss = 0;
      loss = 0;
      tgain = 0;
      gain = 0;
   }
   
   return breakMaxLoss;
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