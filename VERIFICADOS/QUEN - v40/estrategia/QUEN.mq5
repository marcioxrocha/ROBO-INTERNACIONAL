//+------------------------------------------------------------------+
//|                                                         QUEN.mq5 |
//|                                  Copyright 2025, MetaQuotes Ltd. |
//|                                             https://www.mql5.com |
//+------------------------------------------------------------------+
#property version   "40.2026.11.16"

#include "./../BASE/types.mqh";
#include "./../BASE/base.bot.mqh";
#include "./../../INCLUDES/CDATA.mqh";

//=============================================================================
input group "Dados do bot"
//=============================================================================
input ENUM_TIMEFRAMES            intervalo_tempo_grafico                = PERIOD_M5;
input int                        qtd                                    = 1;
input ulong                      magic_number                           = 16028;
input double                     InpMaxAlemMercado                      = 500;   // v26: limite executavel aceito ate X pts alem do mercado (0 = recusa, como a BASE)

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
input double                     ganho_maximo_diario                    = 200;
input double                     perda_maxima_diaria                    = 300;
input int                        inp_maximo_abertos                     = 5;

//=============================================================================
input group "Horários"
//=============================================================================
input ENUM_TIMES                 inicio1                                = TIME_0930;
input ENUM_TIMES                 termino1                               = TIME_1530;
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
input ENUM_CALCULA_CONTRATOS                       calculaContratos                       = NAO_CALCULA;
input double                     maximoContratos                        = 8;
input int                        ganhos_consecutivos                    = 2;
input int                        perdas_consecutivas                    = 2;
input double                     InpSL                                  = 100;
input double                     InpTP                                  = 100;
input double                     contratos_fator                        = 0.04;
input bool                       salva_contratos                        = false;

input string                     nmAtivo                                = "";

input double                     perc_perda_maxima                      = 0.2;
input double                     perc_perda_maxima_retomada             = 0.03;
input bool                       backtest                               = true;

//=============================================================================
input group "PARÂMETROS DE TRAILING STOP"
//=============================================================================
input bool   InpTrailingStop       = true;   // Ativar Trailing Stop automático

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
   double   ultmMax;
  };
 
//--- Array global que guarda as posições monitoradas
PosicaoInfo g_posicoes[];

int numTime = 0;

int m1Handle;
int m2Handle;
int m3Handle;
int m4Handle;
int m5Handle;
int m6Handle;
int m7Handle;

int rsi1Handle;
int rsi2Handle;
int rsi3Handle;
int rsi4Handle;
int rsi5Handle;
int rsi6Handle;

bool breakMaxLoss;
datetime breakMaxLossDay;
int        maximo_abertos;
datetime   ultimo_aberto;

int candle_start = 1;

datetime g_lastBarTimeTrail = 0;   // v28: ultimo candle em que o trailing rodou

BaseBot *m_bot;

//--- v27: estado do calculo gradual lido do historico (InpSaldoPorHistorico)
double   g_pl              = 0;   // P/L realizado do magic (todas as series/contratos)
double   g_pico            = 0;   // maior P/L ja atingido
int      g_perdas_seq      = 0;   // perdas consecutivas (zera no ganho)
ulong    g_ult_deal        = 0;   // ultimo deal ja lido
datetime g_ult_deal_t      = 0;
double   g_qtd_ganho       = 1;
double   g_last_perda      = 0;
double   g_last_perda2     = 0;
double   g_last_perda_diff = 0;

//+------------------------------------------------------------------+
//| Expert initialization function                                   |
//+------------------------------------------------------------------+
int OnInit(){
   ArrayResize(g_posicoes, 0);

   m_bot = new BaseBot(
      nmAtivo,
      (ENUM_TIMEFRAMES)intervalo_tempo_grafico,
      magic_number, 0.2, InpSL, InpTP, 
      ganhos_consecutivos, perdas_consecutivas, 
      contratos_fator
   );   
  
   m_bot.setBacktest(isbacktest, InpSlippage, InpSlippageMin, slippage_rand, a_cada, a_cada_ordens, perde_tantas_ordens);
   
   if(m_bot.m_nomeAtivo_original == "WIN") {
      if(!m_bot.AtualizaAtivoWINGrafico(true)){
         return(INIT_FAILED);
      }
      // o onTick so troca o contrato com calculaContratos ligado e com tick: o timer garante a troca
      if(!MQLInfoInteger(MQL_TESTER)) EventSetTimer(60);
   }   
   // so depois de criar o m_bot e trocar o contrato: antes do new dava 'invalid pointer access' com posicao aberta
   AtualizarArrayPosicoes();
   
   if(!m_bot.verificaInputs()){
      return INIT_FAILED;
   }
   
   m1Handle = iMA(m_bot.m_nomeAtivo, m_bot.m_intervalo_tempo_grafico, media1, 0, MODE_SMA, PRICE_CLOSE);
   if(m1Handle == INVALID_HANDLE){
      Print("erro ao inicializar indicador média movel " + DoubleToString(media1) + ": " +  IntegerToString(GetLastError()));
      ResetLastError();
      return INIT_FAILED;
   }
   
   m2Handle = iMA(m_bot.m_nomeAtivo, m_bot.m_intervalo_tempo_grafico, media2, 0, MODE_SMA, PRICE_CLOSE);
   if(m2Handle == INVALID_HANDLE){
      Print("erro ao inicializar indicador média movel " + DoubleToString(media2) + ": " +  IntegerToString(GetLastError()));
      ResetLastError();
      return INIT_FAILED;
   }
   
   m3Handle = iMA(m_bot.m_nomeAtivo, m_bot.m_intervalo_tempo_grafico, media3, 0, MODE_SMA, PRICE_CLOSE);
   if(m3Handle == INVALID_HANDLE){
      Print("erro ao inicializar indicador média movel " + DoubleToString(media3) + ": " +  IntegerToString(GetLastError()));
      ResetLastError();
      return INIT_FAILED;
   }
   
   m4Handle = iMA(m_bot.m_nomeAtivo, m_bot.m_intervalo_tempo_grafico, media4, 0, MODE_SMA, PRICE_CLOSE);
   if(m4Handle == INVALID_HANDLE){
      Print("erro ao inicializar indicador média movel " + DoubleToString(media4) + ": " +  IntegerToString(GetLastError()));
      ResetLastError();
      return INIT_FAILED;
   }
   
   m5Handle = iMA(m_bot.m_nomeAtivo, m_bot.m_intervalo_tempo_grafico, media5, 0, MODE_SMA, PRICE_CLOSE);
   if(m5Handle == INVALID_HANDLE){
      Print("erro ao inicializar indicador média movel " + DoubleToString(media5) + ": " +  IntegerToString(GetLastError()));
      ResetLastError();
      return INIT_FAILED;
   }
   
   m6Handle = iMA(m_bot.m_nomeAtivo, m_bot.m_intervalo_tempo_grafico, media6, 0, MODE_SMA, PRICE_CLOSE);
   if(m6Handle == INVALID_HANDLE){
      Print("erro ao inicializar indicador média movel " + DoubleToString(media6) + ": " +  IntegerToString(GetLastError()));
      ResetLastError();
      return INIT_FAILED;
   }
   
   m7Handle = iMA(m_bot.m_nomeAtivo, m_bot.m_intervalo_tempo_grafico, media7, 0, MODE_SMA, PRICE_CLOSE);
   if(m7Handle == INVALID_HANDLE){
      Print("erro ao inicializar indicador média movel " + DoubleToString(media7) + ": " +  IntegerToString(GetLastError()));
      ResetLastError();
      return INIT_FAILED;
   }

   rsi1Handle = iRSI(m_bot.m_nomeAtivo, m_bot.m_intervalo_tempo_grafico, rsi_period1, PRICE_CLOSE);
   if(rsi1Handle == INVALID_HANDLE){
      Print("erro ao inicializar indicador RSI " + DoubleToString(rsi_period1) + ": " +  IntegerToString(GetLastError()));
      ResetLastError();
      return INIT_FAILED;
   }
   
   rsi2Handle = iRSI(m_bot.m_nomeAtivo, m_bot.m_intervalo_tempo_grafico, rsi_period2, PRICE_CLOSE);
   if(rsi2Handle == INVALID_HANDLE){
      Print("erro ao inicializar indicador RSI " + DoubleToString(rsi_period2) + ": " +  IntegerToString(GetLastError()));
      ResetLastError();
      return INIT_FAILED;
   }
   
   rsi3Handle = iRSI(m_bot.m_nomeAtivo, m_bot.m_intervalo_tempo_grafico, rsi_period3, PRICE_CLOSE);
   if(rsi3Handle == INVALID_HANDLE){
      Print("erro ao inicializar indicador RSI " + DoubleToString(rsi_period3) + ": " +  IntegerToString(GetLastError()));
      ResetLastError();
      return INIT_FAILED;
   }
   
   rsi4Handle = iRSI(m_bot.m_nomeAtivo, m_bot.m_intervalo_tempo_grafico, rsi_period4, PRICE_CLOSE);
   if(rsi4Handle == INVALID_HANDLE){
      Print("erro ao inicializar indicador RSI " + DoubleToString(rsi_period4) + ": " +  IntegerToString(GetLastError()));
      ResetLastError();
      return INIT_FAILED;
   }
   
   rsi5Handle = iRSI(m_bot.m_nomeAtivo, m_bot.m_intervalo_tempo_grafico, rsi_period5, PRICE_CLOSE);
   if(rsi5Handle == INVALID_HANDLE){
      Print("erro ao inicializar indicador RSI " + DoubleToString(rsi_period5) + ": " +  IntegerToString(GetLastError()));
      ResetLastError();
      return INIT_FAILED;
   }

   rsi6Handle = iRSI(m_bot.m_nomeAtivo, m_bot.m_intervalo_tempo_grafico, rsi_period6, PRICE_CLOSE);
   if(rsi6Handle == INVALID_HANDLE){
      Print("erro ao inicializar indicador RSI " + DoubleToString(rsi_period6) + ": " +  IntegerToString(GetLastError()));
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

//+------------------------------------------------------------------+
//| Expert deinitialization function                                 |
//+------------------------------------------------------------------+
void OnDeinit(const int reason){
    EventKillTimer();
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
//| Timer: troca do contrato WIN mesmo sem tick (calculaContratos    |
//| desligado, mercado fechado ou contrato vencido)                  |
//+------------------------------------------------------------------+
void OnTimer() {
   if(m_bot.m_nomeAtivo_original == "WIN") m_bot.AtualizaAtivoWINGrafico();
}

void OnTick() {
   datetime time = TimeCurrent();
   
   if(calculaContratos) {
      m_bot.onTick();
   }
   
   MqlRates rates[];
   if(CopyRates(m_bot.m_nomeAtivo, intervalo_tempo_grafico, candle_start, 4, rates) < 2) {
      Print("Não foi possível obter os dados dos candles.");
   }
   ArraySetAsSeries(rates, true);   

   if(time > retornaData(termino)){
      m_bot.cancelaTodasOrdens();
      m_bot.fechaTodasPosicoes(rates[0]);
      return;
   }

   MqlDateTime data;
   TimeToStruct(time, data);     
   
   if(!m_bot.novoCandle()){
      ApplyTrailingStop(m_bot.m_nomeAtivo);
      numTime = 0;
      return;
   } else if(numTime == 0) {
      if(data.sec >= 20 && data.sec < 40){
         ApplyTrailingStop(m_bot.m_nomeAtivo);
      } else {
         numTime++;
      }
   } else if(numTime == 1) {
      if(data.sec >= 40 && data.sec < 55){
         ApplyTrailingStop(m_bot.m_nomeAtivo);
      } else {
         numTime++;
      }
   } else if(numTime == 2) {
      if(data.sec >= 55){
         ApplyTrailingStop(m_bot.m_nomeAtivo);
      } else {
         numTime++;
      }
   }
   
   breakMaxLoss = BreakMaxLoss(rates[0].time);
   if(breakMaxLoss) {
      m_bot.cancelaTodasOrdens();
   }   
   
   if(calculaContratos == CALCULA_GRADUAL) {
      CalculoGradualHistorico();
   } else {
      m_bot.configuraInfoCalculoContratosPorPerdaMaxima(
         calculaContratos,
         maximoContratos,
         0,
         0,
         0,
         rates[0]
      );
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
   
   if(!m_bot.PrecoSano()) {
      return;
   }   
   
   int cancelaTodasOrdens = 0;
   
   if(
      time > retornaData(inicio1) && time < retornaData(termino1)
   ) {
      if(
         
         close[0] > open[0] &&
         close[0] > m1[0] &&
         vrsi1[0] > rsi1 &&
         close[0] > m2[0]
      ){
         m_bot.cancelaTodasOrdens();
         if(m_bot.numOrdem() == 0){
            double price = min[0] - entrada1;
            m_bot.novaVendaStop(price, m_bot.numPosicao()>0 || m_bot.numOrdem()>0 ? 1 : m_bot.m_qtd_contratos, price + saidaSL1, price - saidaTP1, "Venda STOP");
         }
      }   
   } else {
      cancelaTodasOrdens += 1;
   }
   
   if(
      time < retornaData(termino2)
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
            double price1 = max[0] + entrada2;
            double price2 = min[0] - entrada3;
            double price = price1 + price2/2;
            m_bot.novaCompraStop(price1, m_bot.numPosicao()>0 || m_bot.numOrdem()>0 ? 1 : m_bot.m_qtd_contratos, price - saidaSL2, price + saidaTP2, "Compra STOP"); //buystop(maxima + 10, 1);
            EnviaLimite(true, price2, m_bot.numPosicao()>0 || m_bot.numOrdem()>0 ? 1 : m_bot.m_qtd_contratos, price - saidaSL2, price + saidaTP2, "Compra Limitada"); //buylimit(minima - 160, 1);
         }
      }   
   } else {
      cancelaTodasOrdens += 1;
   }

   if(
      time > retornaData(inicio3) && time < retornaData(termino3)
   ){
      if(
         close[0] < open[0] &&
         close[0] < m4[0] &&
         vrsi4[0] < rsi4 && vrsi5[0] > rsi5 &&
         close[0] < m5[0]
      ){
         m_bot.cancelaTodasOrdens();
         if(m_bot.numOrdem() == 0){
            double price = max[0] + entrada4;
            EnviaLimite(false, price, m_bot.numPosicao()>0 || m_bot.numOrdem()>0 ? 1 : m_bot.m_qtd_contratos, price + saidaSL1, price - saidaTP1, "Venda Limitada"); //sellshortlimit(maxima + 5, 1);
         }
      }   
   } else {
      cancelaTodasOrdens += 1;
   }
   
   if(
      time > retornaData(inicio4) && time < retornaData(termino4)
   ){
      if(
         close[0] < open[0] &&
         close[0] < m6[0] &&
         vrsi6[0] < rsi6 &&
         close[0] < m7[0]
      ){
         m_bot.cancelaTodasOrdens();
         if(m_bot.numOrdem() == 0){
            double price = min[0] - entrada5;
            EnviaLimite(true, price, m_bot.numPosicao()>0 || m_bot.numOrdem()>0 ? 1 : m_bot.m_qtd_contratos, price - saidaSL2, price + saidaTP2, "Compra Limitada"); //buylimit(minima - 70, 1);
         }
      }   
   } else {
      cancelaTodasOrdens += 1;
   }
   
   breakMaxLoss = BreakMaxLoss(time);
   if(breakMaxLoss) {
      m_bot.cancelaTodasOrdens();
   }
   
   if(cancelaTodasOrdens>=4) {
      m_bot.cancelaTodasOrdens();
   }
}

//+------------------------------------------------------------------+
//| v26: ordem limite com teto de distancia (licao DELTA v23/CCI v26)|
//| Limite do lado normal do mercado -> BASE (novaCompra/novaVenda). |
//| Limite ja executavel (compra >= ask / venda <= bid): a BASE      |
//| recusa; aqui envia direto se o mercado passou ate                |
//| InpMaxAlemMercado pts do limite (executa a preco igual/melhor).  |
//| Alem disso o sinal e considerado velho e e descartado.           |
//| Ordens STOP continuam pela BASE (a trava delas = regra da bolsa).|
//+------------------------------------------------------------------+
ulong EnviaLimite(bool compra, double price, double volume, double sl, double tp, string descricao) {
   MqlTick t;
   if(!m_bot.PrecoSano(m_bot.m_nomeAtivo) || !SymbolInfoTick(m_bot.m_nomeAtivo, t)) {
      Print("[" + (string)m_bot.m_magic_number + "] - [ERRO] - Feed corrompido (quote invalido); ordem nao enviada");
      return 0;
   }

   double mercado    = compra ? t.ask : t.bid;
   bool   executavel = compra ? (price >= mercado) : (price <= mercado);

   if(!executavel)
      return compra ? m_bot.novaCompra(price, volume, sl, tp, descricao) : m_bot.novaVenda(price, volume, sl, tp, descricao);

   double alem = MathAbs(price - mercado);
   if(InpMaxAlemMercado <= 0 || alem > InpMaxAlemMercado) {
      PrintFormat("[%s] - [LIMITE] sinal descartado: limite %.0f esta %.0f pts alem do mercado %.0f (max %.0f)",
                  (string)m_bot.m_magic_number, price, alem, mercado, InpMaxAlemMercado);
      return 0;
   }

   price = m_bot.normaliza(price);
   sl    = sl != 0 ? m_bot.normaliza(sl) : 0;
   tp    = tp != 0 ? m_bot.normaliza(tp) : 0;

   // SL precisa ficar do lado certo do mercado atual
   if(sl > 0 && (compra ? sl >= t.bid : sl <= t.ask)) return 0;

   MqlTradeRequest req;
   MqlTradeResult  res;
   ZeroMemory(req);
   ZeroMemory(res);
   req.action       = TRADE_ACTION_PENDING;
   req.symbol       = m_bot.m_nomeAtivo;
   req.volume       = volume;
   req.type         = compra ? ORDER_TYPE_BUY_LIMIT : ORDER_TYPE_SELL_LIMIT;
   req.price        = price;
   req.sl           = sl;
   req.tp           = tp;
   req.magic        = m_bot.m_magic_number;
   req.comment      = descricao;
   req.type_time    = ORDER_TIME_DAY;
   req.type_filling = ORDER_FILLING_RETURN;

   if(!m_bot.m_trade.OrderSend(req, res)) {
      PrintFormat("[%s] - [LIMITE] erro ao enviar limite executavel: retcode %d", (string)m_bot.m_magic_number, res.retcode);
      return (ulong)-1;
   }
   PrintFormat("[%s] - [LIMITE] %s limite executavel %.0f (mercado %.0f, %.0f pts alem)",
               (string)m_bot.m_magic_number, compra ? "COMPRA" : "VENDA", price, mercado, alem);
   return 1;
}

//+------------------------------------------------------------------+
//| v27: P/L realizado do magic lido direto do historico de deals.   |
//| Incremental (so deals novos). Sem filtro de simbolo: o magic e   |
//| exclusivo e assim a rolagem do WIN nao zera a conta. Ao vivo, o  |
//| 1o calculo le o historico inteiro -> reinicio nao volta a 1.     |
//+------------------------------------------------------------------+
void AtualizaSaldoHistorico() {
   if(!HistorySelect(g_ult_deal_t, TimeCurrent() + 60)) return;
   int total = HistoryDealsTotal();
   for(int i = 0; i < total; i++) {
      ulong tk = HistoryDealGetTicket(i);
      if(tk == 0 || tk <= g_ult_deal) continue;
      g_ult_deal   = tk;
      g_ult_deal_t = (datetime)HistoryDealGetInteger(tk, DEAL_TIME);
      if((ulong)HistoryDealGetInteger(tk, DEAL_MAGIC) != m_bot.m_magic_number) continue;
      long entry = HistoryDealGetInteger(tk, DEAL_ENTRY);
      if(entry != DEAL_ENTRY_OUT && entry != DEAL_ENTRY_OUT_BY && entry != DEAL_ENTRY_INOUT) continue;
      double p = HistoryDealGetDouble(tk, DEAL_PROFIT) + HistoryDealGetDouble(tk, DEAL_SWAP)
               + HistoryDealGetDouble(tk, DEAL_COMMISSION) + HistoryDealGetDouble(tk, DEAL_FEE);
      g_pl += p;
      if(p > 0) g_perdas_seq = 0;
      else if(p < 0) g_perdas_seq++;
      if(g_pl > g_pico) g_pico = g_pl;
   }
}

//+------------------------------------------------------------------+
//| v27: mesma regra do calculoContratosGradual da BASE (saldo_inicial|
//| = 0), trocando so a fonte do P/L/pico/perdas e usando de fato os |
//| inputs perc_perda_maxima e perc_perda_maxima_retomada (no v26    |
//| eles nao chegavam ao BaseBot -> valiam os padroes 0,2 e 0,03).   |
//+------------------------------------------------------------------+
void CalculoGradualHistorico() {
   AtualizaSaldoHistorico();
   double antes   = m_bot.m_qtd_contratos;
   double balance = g_pl;

   if(balance > 0 && g_perdas_seq == perdas_consecutivas) {
      g_qtd_ganho++;
      if(InpSL > 0 && InpSL*g_qtd_ganho > (balance/m_bot.m_to_currency)*contratos_fator) {
         double q = MathRound(((balance/m_bot.m_to_currency)*contratos_fator)/InpSL);
         g_qtd_ganho = q > 0 ? q : 1;
         if(g_qtd_ganho > maximoContratos) g_qtd_ganho = maximoContratos;
         m_bot.m_qtd_contratos = g_qtd_ganho;
      }
   }

   if(balance < 0) m_bot.m_qtd_contratos = 1;

   double dd = g_pico - balance;
   if(m_bot.m_qtd_contratos > 1 && dd > (balance > 0 ? balance : 0)*perc_perda_maxima && dd > g_last_perda2) {
      if(g_last_perda == 0) g_last_perda = dd;
      double diff = g_last_perda - dd;
      double part = g_last_perda*perc_perda_maxima_retomada;
      if(diff > g_last_perda || diff >= part || (g_last_perda_diff != 0 && MathAbs(diff - g_last_perda_diff) > part)) {
         g_last_perda      = 0;
         g_last_perda_diff = 0;
         g_last_perda2     = dd;
      } else {
         m_bot.m_qtd_contratos = 1;
         if(g_last_perda_diff == 0) g_last_perda_diff = diff;
      }
   }

   if(m_bot.m_qtd_contratos < qtd) m_bot.m_qtd_contratos = qtd;
   if(m_bot.m_qtd_contratos > maximoContratos) m_bot.m_qtd_contratos = maximoContratos;

   if(m_bot.m_qtd_contratos != antes)
      PrintFormat("[%s] - [CONTRATOS] %.0f -> %.0f (P/L %.2f, pico %.2f, perdas seguidas %d)",
                  (string)m_bot.m_magic_number, antes, m_bot.m_qtd_contratos, g_pl, g_pico, g_perdas_seq);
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

   double saidaSL = saidaSL1 < saidaSL2 ? saidaSL1 : saidaSL2;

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
         
         if(profit > 20) {
            if(g_posicoes[idx].ultmMax > 0) {
               if(profit <= 50 && g_posicoes[idx].ultmMax - profit >= 300) {
                  m_bot.m_trade.PositionClose(ticket);
                  continue;
               } else if (profit <= 200 && g_posicoes[idx].ultmMax - profit >= 500) {
                  if(m_bot.m_trade.PositionClose(ticket, InpSlippage)){
                     numTime++;
                  }
                  continue;
               } else if (profit <= 500 && g_posicoes[idx].ultmMax - profit >= 750) {
                  if(m_bot.m_trade.PositionClose(ticket, InpSlippage)){
                     numTime++;
                  }
                  continue;
               } else if (profit <= 750 && g_posicoes[idx].ultmMax - profit >= 1100) {
                  if(m_bot.m_trade.PositionClose(ticket, InpSlippage)){
                     numTime++;
                  }
                  continue;
               } else if (profit <= 1100 && g_posicoes[idx].ultmMax - profit >= 1500) {
                  if(m_bot.m_trade.PositionClose(ticket, InpSlippage)){
                     numTime++;
                  }
                  continue;
               } else if (profit <= 1500 && g_posicoes[idx].ultmMax - profit >= 2000) {
                  if(m_bot.m_trade.PositionClose(ticket, InpSlippage)){
                     numTime++;
                  }
                  continue;
               } else if (profit <= 2000 && g_posicoes[idx].ultmMax - profit >= 2500) {
                  if(m_bot.m_trade.PositionClose(ticket, InpSlippage)){
                     numTime++;
                  }
                  continue;
               } else if (profit <= 2500 && g_posicoes[idx].ultmMax - profit >= 3000) {
                  if(m_bot.m_trade.PositionClose(ticket, InpSlippage)){
                     numTime++;
                  }
                  continue;
               } else if (profit <= 3000 && g_posicoes[idx].ultmMax - profit >= 3500) {
                  if(m_bot.m_trade.PositionClose(ticket, InpSlippage)){
                     numTime++;
                  }
                  continue;
               } else if (profit <= 3500 && g_posicoes[idx].ultmMax - profit >= 4000) {
                  if(m_bot.m_trade.PositionClose(ticket, InpSlippage)){
                     numTime++;
                  }
                  continue;
               }
            } else {
               if(MathAbs(g_posicoes[idx].ultmMax - profit) >= 100) {
                  if(m_bot.m_trade.PositionClose(ticket, InpSlippage)){
                     numTime++;
                  }
                  continue;
               }
            }
            
            if(profit > g_posicoes[idx].ultmMax || (g_posicoes[idx].ultmMax>0 && profit<0)) {
               g_posicoes[idx].ultmMax = profit;
            }
            
            continue;  
         } else if(g_posicoes[idx].ultmMax < 0 || (profit < 0 && g_posicoes[idx].ultmMax > profit)) {
            bool proc = false;
            
            if(g_posicoes[idx].ultmMax - profit >= saidaSL/3) {
               newSL = m_bot.normaliza(currentSL + (saidaSL/10));
               proc = true;
            }
            
            if(profit > g_posicoes[idx].ultmMax || (g_posicoes[idx].ultmMax>0 && profit<0)) {
               g_posicoes[idx].ultmMax = profit;
            }           
            
            if(!proc) {
               continue;
            }
         } else {
            if(profit > g_posicoes[idx].ultmMax || (g_posicoes[idx].ultmMax>0 && profit<0)) {
               g_posicoes[idx].ultmMax = profit;
            }
                     
            continue;
         }

         if(newSL <= 0) {
            continue;
         }
         
         if(bid - newSL < 60){
            if(bid - 60 > currentSL) {
               newSL = bid - 60;
            } else {
               continue;
            }
         }
         
         if(MathAbs(newSL - currentSL) <= 10 || MathAbs(newSL - currentPrice) <= 10){
            continue;
         }
      }
      else if(posType == POSITION_TYPE_SELL)
      {
         tpDist = (openPrice - currentTP) / point;
         
         double tpUltmDist = g_posicoes[idx].ultmTP > 0 ? (g_posicoes[idx].ultmTP - ask) / point : (openPrice - ask) / point;
         ultmTp = ask;
         
         profit = (openPrice - ask) / point;

         if(profit > 20) {
            if(g_posicoes[idx].ultmMax > 0) {
               if(profit <= 50 && g_posicoes[idx].ultmMax - profit >= 300) {
                  m_bot.m_trade.PositionClose(ticket);
                  continue;
               } else if (profit <= 150 && g_posicoes[idx].ultmMax - profit >= 500) {
                  if(m_bot.m_trade.PositionClose(ticket, InpSlippage)){
                     numTime++;
                  }
                  continue;
               } else if (profit <= 500 && g_posicoes[idx].ultmMax - profit >= 750) {
                  if(m_bot.m_trade.PositionClose(ticket, InpSlippage)){
                     numTime++;
                  }
                  continue;
               } else if (profit <= 750 && g_posicoes[idx].ultmMax - profit >= 1100) {
                  if(m_bot.m_trade.PositionClose(ticket, InpSlippage)){
                     numTime++;
                  }
                  continue;
               } else if (profit <= 1100 && g_posicoes[idx].ultmMax - profit >= 1500) {
                  if(m_bot.m_trade.PositionClose(ticket, InpSlippage)){
                     numTime++;
                  }
                  continue;
               } else if (profit <= 1500 && g_posicoes[idx].ultmMax - profit >= 2000) {
                  if(m_bot.m_trade.PositionClose(ticket, InpSlippage)){
                     numTime++;
                  }
                  continue;
               } else if (profit <= 2000 && g_posicoes[idx].ultmMax - profit >= 2500) {
                  if(m_bot.m_trade.PositionClose(ticket, InpSlippage)){
                     numTime++;
                  }
                  continue;
               } else if (profit <= 2500 && g_posicoes[idx].ultmMax - profit >= 3000) {
                  if(m_bot.m_trade.PositionClose(ticket, InpSlippage)){
                     numTime++;
                  }
                  continue;
               } else if (profit <= 3000 && g_posicoes[idx].ultmMax - profit >= 3500) {
                  if(m_bot.m_trade.PositionClose(ticket, InpSlippage)){
                     numTime++;
                  }
                  continue;
               } else if (profit <= 3500 && g_posicoes[idx].ultmMax - profit >= 4000) {
                  if(m_bot.m_trade.PositionClose(ticket, InpSlippage)){
                     numTime++;
                  }
                  continue;
               }
            } else {
               if(MathAbs(g_posicoes[idx].ultmMax - profit) >= 100) {
                  if(m_bot.m_trade.PositionClose(ticket, InpSlippage)){
                     numTime++;
                  }
                  continue;
               }
            }
            
            if(profit > g_posicoes[idx].ultmMax || (g_posicoes[idx].ultmMax>0 && profit<0)) {
               g_posicoes[idx].ultmMax = profit;
            }
            
            continue;
         } else if(g_posicoes[idx].ultmMax < 0 || (profit < 0 && g_posicoes[idx].ultmMax > profit)) {
            bool proc = false;
            
            if(g_posicoes[idx].ultmMax - profit >= saidaSL/3) {
               newSL = m_bot.normaliza(currentSL - (saidaSL/10));
               proc = true;
            }
            
            if(profit > g_posicoes[idx].ultmMax || (g_posicoes[idx].ultmMax>0 && profit<0)) {
               g_posicoes[idx].ultmMax = profit;
            }
            
            if(!proc) {
               continue;
            }
         } else {
            if(profit > g_posicoes[idx].ultmMax || (g_posicoes[idx].ultmMax>0 && profit<0)) {
               g_posicoes[idx].ultmMax = profit;
            }         
            continue;
         }
         
         if(newSL <= 0) {
            continue;
         }
         
         if(newSL - ask < 60){
            if(ask + 60 < currentSL) {
               newSL = ask + 60;
            } else {
               continue;
            }
         }
         
         if(MathAbs(newSL - currentSL) <= 10 || MathAbs(newSL - currentPrice) <= 10){
            continue;
         }         
      }
      else continue;
      
      newSL = m_bot.normaliza(newSL);

      if(m_bot.m_trade.PositionModify(ticket, newSL, currentTP)) {
         PrintFormat("[" + m_bot.m_magic_number + "] - [Trailing] #%d SL movido %.0f -> %.0f (step=%.0f pts, lucro=%.0f pts / %.0f%% TP)",
                     ticket, currentSL, newSL, 0, profit, profit / tpDist * 100.0);
         g_posicoes[idx].ultmTP = ultmTp;
         numTime++;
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
                  (trades        * 1)              +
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
void AdicionarPosicao(ulong ticket, double preco, long tipo){
   int novoTamanho = ArraySize(g_posicoes) + 1;
   ArrayResize(g_posicoes, novoTamanho);
 
   g_posicoes[novoTamanho - 1].ticket = ticket;
   g_posicoes[novoTamanho - 1].preco  = preco;
   g_posicoes[novoTamanho - 1].tipo   = tipo;
   g_posicoes[novoTamanho - 1].profit = -999999999999;
   g_posicoes[novoTamanho - 1].ultmTP = -999999999999;
   g_posicoes[novoTamanho - 1].ultmMax = -999999999999;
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
      if(ganho_maximo_diario > 0 && maximoGanho) {
         m_bot.cancelaTodasOrdens();
         m_bot.fechaTodasPosicoes(rates[0]);
      }
      breakMaxLoss = true;
   }
   
   return breakMaxLoss;
}