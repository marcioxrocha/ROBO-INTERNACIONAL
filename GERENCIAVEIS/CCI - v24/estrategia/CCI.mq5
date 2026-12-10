//+------------------------------------------------------------------+
//|                                             estrategia 6 CCI.mq5 |
//|                                  Copyright 2025, MetaQuotes Ltd. |
//|                                             https://www.mql5.com |
//+------------------------------------------------------------------+
#property version   "24.2026.10.20"

#include "./../../BASE/types.mqh";
#include "./../../BASE/base.bot.mqh";
#include "filtro_externo.mqh";

//=============================================================================
input group "Dados do bot"
//=============================================================================
input ENUM_TIMEFRAMES            intervalo_tempo_grafico                = PERIOD_M5;
input int                        qtd                                    = 1;
input ulong                      magic_number                           = 0000001;
input double                     InpStopDiarioGerente = 0; // Gerenciador: stop diario em R$ contando resultado aberto (0 = desliga)

//=============================================================================
input group "Indicadores"
//=============================================================================

input double                     entrada1                               = 20;
input double                     entrada2                               = 20;
input double                     entrada3                               = 90;
input double                     entrada4                               = 130;

input double                     rsi_valor1                             = 55;
input double                     rsi_valor2                             = 55;

input int                        media1                                 = 18;

input int                        cci_media                              = 2;
input int                        cci_period                             = 15;
input int                        rsi_period1                            = 9;
input int                        rsi_period2                            = 9;

//=============================================================================
input group "--- Controle de Risco Diario ---"
//=============================================================================
input double                     saidaTP1                               = 95;
input double                     saidaSL2                               = 180;
input double                     saidaTP2                               = 100;
input double                     saidaTP3                               = 90;
input double                     saidaSL4                               = 180;
input double                     saidaTP4                               = 90;

//=============================================================================
input group "--- Controle de Risco Diario ---"
//=============================================================================
input double                     ganho_maximo_diario                    = 200;
input double                     perda_maxima_diaria                    = 300;
input int                        inp_maximo_abertos                     = 5;

//=============================================================================
input group "Horários"
//=============================================================================
input ENUM_TIMES                 entrada1_inicio                        = TIME_1430;
input ENUM_TIMES                 entrada1_termino                       = TIME_1530;
input ENUM_TIMES                 entrada2_inicio                        = TIME_1430;
input ENUM_TIMES                 entrada2_termino                       = TIME_1530;
input ENUM_TIMES                 termino                                = TIME_1730;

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
input bool   InpTrailingStop       = true;   // Ativar Trailing Stop automático
input double InpTrailingActivationMax  = 50;     // Ou Ativar se TP maior que em $
input double InpTrailingActivationMult = 2;      // SL move mult
input double InpTrailingSLProfitMove   = 200;    // SL Profit Move em $

//=============================================================================
input group "BREAK-EVEN"
//=============================================================================
input bool   InpBreakEven        = true;   // Ativar protecao break-even
input double InpBreakEvenTrigger = 150;    // Lucro em pontos para ativar
input double InpBreakEvenOffset  = 15;     // SL vai para entrada + pontos

//=============================================================================
input group "FILTRO DE HORARIO DE ENTRADA (v23)"
//=============================================================================
input bool InpFiltroHorario      = true;   // Bloquear novas entradas na janela
input int  InpHoraBloqueioInicio = 11;      // Hora inicial do bloqueio (cheia)
input int  InpHoraBloqueioFim    = 15;      // Hora final do bloqueio (exclusiva)

//=============================================================================
input group "STOP POR TEMPO (v24)"
//=============================================================================
input int  InpTimeStopMin        = 0;       // Fecha posicao apos N minutos (0 = desligado)
input bool InpTimeStopSoPerda    = false;   // true = fecha so se estiver no prejuizo

//=============================================================================
input group "FILTRO EXTERNO POR ARQUIVO (v24)"
//=============================================================================
input int    InpFiltroModo     = 0;             // 0=off 1=gravar sinais 2=aplicar decisoes
input string InpFiltroTag      = "run";         // sufixo dos arquivos gravados
input string InpFiltroDecisoes = "decisoes.csv"; // Common\Files\cci24\<arquivo> (modo 2)

bool breakMaxLoss;
datetime breakMaxLossDay;
int        maximo_abertos;
datetime   ultimo_aberto;

int m1Handle;
int cciHandle;
int entrada1RSIHandle;
int entrada2RSIHandle;

BaseBot *m_bot;

//--- Estrutura que representa cada item do array de controle
struct PosicaoInfo{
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

int candle_start = 1;

//+------------------------------------------------------------------+
//| Expert initialization function                                   |
//+------------------------------------------------------------------+
int OnInit(){
   ArrayResize(g_posicoes, 0);
   

   double tp = saidaTP1 > saidaTP2 ? saidaTP1 : saidaTP2;
   tp = tp > saidaTP3 ? tp : saidaTP3;
   tp = tp > saidaTP4 ? tp : saidaTP4;
   
   double sl = saidaSL2 > saidaSL4 ? saidaSL2 : saidaSL4;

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
      // o onTick so troca o contrato com calculaContratos ligado e com tick: o timer garante a troca
      if(!MQLInfoInteger(MQL_TESTER)) EventSetTimer(60);
   }   
   GerenteInit((ulong)magic_number, InpStopDiarioGerente, "CCI v24");
   // so depois de criar o m_bot e trocar o contrato: antes do new dava 'invalid pointer access' com posicao aberta
   AtualizarArrayPosicoes();

   m1Handle = iMA(m_bot.m_nomeAtivo, m_bot.m_intervalo_tempo_grafico, media1, 0, MODE_SMA, PRICE_CLOSE);
   if(m1Handle == INVALID_HANDLE){
      Print("erro ao inicializar indicador média movel " + DoubleToString(media1) + ": " +  IntegerToString(GetLastError()));
      ResetLastError();
      return INIT_FAILED;
   }

   cciHandle = iCCI(m_bot.m_nomeAtivo, m_bot.m_intervalo_tempo_grafico, cci_period, PRICE_TYPICAL);
   if(cciHandle == INVALID_HANDLE){
      Print("erro ao inicializar indicador CCI " + DoubleToString(cci_period) + ": " +  IntegerToString(GetLastError()));
      ResetLastError();
      return INIT_FAILED;
   }
   
   entrada1RSIHandle = iRSI(m_bot.m_nomeAtivo, m_bot.m_intervalo_tempo_grafico, rsi_period1, PRICE_CLOSE);
   if(entrada1RSIHandle == INVALID_HANDLE){
      Print("erro ao inicializar indicador RSI:  " + DoubleToString(rsi_period1) + ": " + IntegerToString(GetLastError()));
      ResetLastError();
      return INIT_FAILED;
   }
   
   entrada2RSIHandle = iRSI(m_bot.m_nomeAtivo, m_bot.m_intervalo_tempo_grafico, rsi_period2, PRICE_CLOSE);
   if(entrada1RSIHandle == INVALID_HANDLE){
      Print("erro ao inicializar indicador RSI:  " + DoubleToString(rsi_period2) + ": " + IntegerToString(GetLastError()));
      ResetLastError();
      return INIT_FAILED;
   }
   
   m_bot.configuraContratos(qtd);
   m_bot.m_trade.SetTypeFilling(ORDER_FILLING_RETURN);
   m_bot.m_trade.SetMarginMode();
   m_bot.m_trade.SetAsyncMode(false);
   m_bot.m_trade.SetDeviationInPoints(InpSlippage);

   if(!FX_Init(InpFiltroModo, InpFiltroTag, InpFiltroDecisoes, m_bot.m_nomeAtivo, m_bot.m_intervalo_tempo_grafico))
      return INIT_FAILED;

   return(INIT_SUCCEEDED);
}
 
/*void OnTrade() {
   m_bot.risk.Update(true);
}*/

//+------------------------------------------------------------------+
//| Expert deinitialization function                                 |
//+------------------------------------------------------------------+
void OnDeinit(const int reason) {
    EventKillTimer();
    FX_Deinit(fx_modo);
    ArrayFree(g_posicoes);
    
    IndicatorRelease(m1Handle);
    IndicatorRelease(cciHandle);
    IndicatorRelease(entrada1RSIHandle);
    IndicatorRelease(entrada2RSIHandle);
    if(CheckPointer(m_bot) == POINTER_DYNAMIC) delete m_bot;
}

//+------------------------------------------------------------------+
//| Timer: troca do contrato WIN mesmo sem tick (calculaContratos    |
//| desligado, mercado fechado ou contrato vencido)                  |
//+------------------------------------------------------------------+
void OnTimer() {
   GerenteOnTick();
   if(m_bot.m_nomeAtivo_original == "WIN") m_bot.AtualizaAtivoWINGrafico();
}

//+------------------------------------------------------------------+
//| Expert tick function                                             |
//+------------------------------------------------------------------+
void OnTick(){
   GerenteOnTick();
   datetime time = TimeCurrent();
   
   if(calculaContratos) {
      m_bot.onTick();
   }
   
   MqlRates rates[];
   
   if(CopyRates(m_bot.m_nomeAtivo, m_bot.m_intervalo_tempo_grafico, candle_start, 4, rates) < 2) {
      Print("Não foi possível obter os dados dos candles.");
   }
   ArraySetAsSeries(rates, true);

   ApplyTimeStop(m_bot.m_nomeAtivo);
   ApplyTrailingStop(m_bot.m_nomeAtivo);

   if(!m_bot.novoCandle()){
      return;
   }
   
   breakMaxLoss = BreakMaxLoss(rates[0].time);

   double close[];
   double open[];

   m_bot.fechamentos(close);
   m_bot.aberturas(open);

   //--- indicadores (candles fechados)
   double m[];
   double mc[];
   double cc[];
   double rsi1[];
   double rsi2[];

   calc(m1Handle, 0, m);
   calc(cciHandle, 0, cc, (cci_media + 4)*3);
   calc(entrada1RSIHandle, 0, rsi1);
   calc(entrada2RSIHandle, 0, rsi2);

   ArrayResize(mc, 3);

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

   //--- v23: filtro de horario de entrada (bloqueia janela de hora ruim)
   bool entradaPermitida = true;
   if(InpFiltroHorario) {
      MqlDateTime st;
      TimeToStruct(time, st);
      if(st.hour >= InpHoraBloqueioInicio && st.hour < InpHoraBloqueioFim)
         entradaPermitida = false;
   }

   //--- v24: sinal PURO de mercado (sem travas de estado) -> filtro externo por arquivo
   bool depoisTermino = time > retornaData(termino);
   bool sinalCompra = close[0] < m[0] && cc[1] < mc[1] && cc[0] > mc[0] && time > retornaData(entrada1_inicio) && time < retornaData(entrada1_termino) && m[0] > m[2] && rsi1[0] < rsi_valor1 && entradaPermitida;
   bool sinalVenda  = close[0] > m[0] && cc[1] > mc[1] && cc[0] < mc[0] && time > retornaData(entrada2_inicio) && time < retornaData(entrada2_termino) && m[0] < m[2] && rsi2[0] > rsi_valor2 && entradaPermitida;
   bool operavel = !breakMaxLoss && !depoisTermino && m_bot.numPosicao() == 0;
   bool permiteCompra = true, permiteVenda = true;
   if(sinalCompra) permiteCompra = FX_Sinal(fx_modo, m_bot.m_nomeAtivo, m_bot.m_intervalo_tempo_grafico, rates[0].time, 1, operavel, close[0], m[0], m[2], cc[0], mc[0], cc[1], rsi1[0]);
   if(sinalVenda)  permiteVenda  = FX_Sinal(fx_modo, m_bot.m_nomeAtivo, m_bot.m_intervalo_tempo_grafico, rates[0].time, 2, operavel, close[0], m[0], m[2], cc[0], mc[0], cc[1], rsi2[0]);

   if(breakMaxLoss) {
      m_bot.cancelaTodasOrdens();
   }

   m_bot.configuraInfoCalculoContratosPorPerdaMaxima(
      calculaContratos,
      maximoContratos,
      saldo_inicial,
      perda_maxima,
      perda_maxima_perc,
      rates[0]
   );

   if(depoisTermino){

      m_bot.cancelaTodasOrdens();
      m_bot.fechaTodasPosicoes(rates[0]);

   } else {

      if (sinalCompra && m_bot.numPosicao() == 0 && permiteCompra) {
         m_bot.cancelaTodasOrdens();
         double price = close[0] - entrada1;
         FX_MapeiaOrdem(fx_modo, TicketDaUltimaOrdem(m_bot.novaCompra(price, m_bot.m_qtd_contratos, price - saidaSL2, price + saidaTP1)), (long)rates[0].time * 10 + 1);
      }

      if (sinalVenda && m_bot.numPosicao() == 0 && permiteVenda) {
         m_bot.cancelaTodasOrdens();
         double price = close[0] + entrada2;
         FX_MapeiaOrdem(fx_modo, TicketDaUltimaOrdem(m_bot.novaVenda(price, m_bot.m_qtd_contratos, price + saidaSL4, price - saidaTP3)), (long)rates[0].time * 10 + 2);
      }

      if (m_bot.numPosicaoCompra() == m_bot.m_qtd_contratos && entradaPermitida){
         m_bot.cancelaTodasOrdens();
         double price = m_bot.precoCompra() - entrada3;
         FX_MapeiaOrdem(fx_modo, TicketDaUltimaOrdem(m_bot.novaCompra(price, m_bot.m_qtd_contratos, price - saidaSL2, price + saidaTP2)), fx_cicloKey);
      }

      if (m_bot.numPosicaoVenda() == m_bot.m_qtd_contratos && entradaPermitida) {
         m_bot.cancelaTodasOrdens();
         double price = m_bot.precoVenda() + entrada4;
         FX_MapeiaOrdem(fx_modo, TicketDaUltimaOrdem(m_bot.novaVenda(price, m_bot.m_qtd_contratos, price + saidaSL4, price - saidaTP4)), fx_cicloKey);
      }
   }
   
   breakMaxLoss = BreakMaxLoss(rates[0].time);
   if(breakMaxLoss) {
      m_bot.cancelaTodasOrdens();
   }

}
//+------------------------------------------------------------------+

//--- v24: novaCompra/novaVenda devolvem 1 (ok) / -1 / 0, nao o ticket, e o base.bot usa
//--- o proprio MqlTradeResult -> pega a ordem pendente mais recente (maior ticket) deste robo
ulong TicketDaUltimaOrdem(ulong ret){
   if(ret != 1) return 0;
   ulong maior = 0;
   for(int i = OrdersTotal() - 1; i >= 0; i--) {
      ulong t = OrderGetTicket(i);
      if(t == 0) continue;
      if(OrderGetInteger(ORDER_MAGIC) != (long)m_bot.m_magic_number) continue;
      if(OrderGetString(ORDER_SYMBOL) != m_bot.m_nomeAtivo) continue;
      if(t > maior) maior = t;
   }
   return maior;
}

void calc(int handle, int index, double &values[], int num = 4){
   CopyBuffer(handle, index, 1, num, values);
   ArraySetAsSeries(values, true);
}

void OnTradeTransaction(const MqlTradeTransaction &trans,
                         const MqlTradeRequest &request,
                         const MqlTradeResult &result) {
   if(trans.type == TRADE_TRANSACTION_DEAL_ADD){

      if(!HistoryDealSelect(trans.deal))
         return;

      long entrada = HistoryDealGetInteger(trans.deal, DEAL_ENTRY);

      //--- v24: registro de resultado por sinal (filtro externo)
      if(HistoryDealGetInteger(trans.deal, DEAL_MAGIC) == (long)m_bot.m_magic_number &&
         HistoryDealGetString(trans.deal, DEAL_SYMBOL) == m_bot.m_nomeAtivo)
         FX_Deal(fx_modo, trans.deal);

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

//--- v24: stop por tempo - trade que nao resolveu em N minutos e sinal falho
void ApplyTimeStop(string symbol)
{
   if(InpTimeStopMin <= 0) return;

   datetime agora = TimeCurrent();
   for(int i = PositionsTotal() - 1; i >= 0; i--) {
      ulong ticket = PositionGetTicket(i);
      if(!PositionSelectByTicket(ticket))              continue;
      if(PositionGetInteger(POSITION_MAGIC) != m_bot.m_magic_number) continue;
      if(PositionGetString(POSITION_SYMBOL) != symbol) continue;

      datetime aberta = (datetime)PositionGetInteger(POSITION_TIME);
      if(agora - aberta < InpTimeStopMin * 60) continue;
      if(InpTimeStopSoPerda && PositionGetDouble(POSITION_PROFIT) > 0) continue;

      if(m_bot.m_trade.PositionClose(ticket))
         PrintFormat("[%I64d] - [TimeStop] #%d fechada apos %d min", m_bot.m_magic_number, ticket, (int)((agora - aberta) / 60));
   }
}

void ApplyTrailingStop(string symbol)
{
   if(!InpTrailingStop) return;
   if(!m_bot.PrecoSano(symbol)) return; // feed corrompido (ask=0, mercado cruzado, spread absurdo) → não move SL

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

         //--- v23: break-even - trava o capital no preco de entrada apos gatilho
         if(InpBreakEven && currentSL < openPrice && profit >= InpBreakEvenTrigger) {
            double beSL = m_bot.normaliza(openPrice + InpBreakEvenOffset);
            if(beSL > currentSL + 10) {
               if(m_bot.m_trade.PositionModify(ticket, beSL, currentTP)) {
                  PrintFormat("[%I64d] - [BE] #%d SL -> %.0f (trava capital)", m_bot.m_magic_number, ticket, beSL);
                  continue;
               }
            }
         }

         double trailingActivationMax = InpTrailingActivationMax * m_bot.ticket();
         double trailingSLProfitMove = InpTrailingSLProfitMove * m_bot.ticket();
         
         double a = currentSL + (InpTrailingActivationMult * tpUltmDist);
         newSL = a;         
         
         if(tpUltmDist < trailingActivationMax) {
            double n = bid - (0.5 * trailingSLProfitMove);
            if(profit >= trailingSLProfitMove) {
               newSL = MathMax(n, newSL);
               newSL = MathMax(currentSL, newSL);
            } else {
               continue;
            }
         }

         if(newSL >= bid) {
            if(MathAbs(newSL - bid) > 40) {
               double n = bid - (MathAbs(currentSL - bid)/2);
               newSL = MathMax(currentSL, n);            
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

         //--- v23: break-even - trava o capital no preco de entrada apos gatilho
         if(InpBreakEven && profit >= InpBreakEvenTrigger) {
            double beSL = m_bot.normaliza(openPrice - InpBreakEvenOffset);
            if(currentSL == 0 || beSL < currentSL - 10) {
               if(m_bot.m_trade.PositionModify(ticket, beSL, currentTP)) {
                  PrintFormat("[%I64d] - [BE] #%d SL -> %.0f (trava capital)", m_bot.m_magic_number, ticket, beSL);
                  continue;
               }
            }
         }

         double trailingActivationMax = InpTrailingActivationMax * m_bot.ticket();
         double trailingSLProfitMove = InpTrailingSLProfitMove * m_bot.ticket();

         double a = currentSL - (InpTrailingActivationMult * tpUltmDist);
         newSL = a;

         if(tpUltmDist < trailingActivationMax) {
            double n = ask + (0.5 * trailingSLProfitMove);
            if(profit >= trailingSLProfitMove) {
               newSL = MathMin(n, newSL);
               newSL = MathMin(currentSL, newSL);
            } else {
               continue;
            }
         }

         if(newSL <= ask) {
            if(MathAbs(newSL - ask) > 40) {
               double n = ask + (MathAbs(currentSL - ask)/2);
               newSL = MathMin(currentSL, n);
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

      if(!m_bot.m_trade.PositionModify(ticket, newSL, currentTP)) {
         Print("[" + m_bot.m_magic_number + "] - [Trailing] Erro ao mover SL: ", m_bot.m_trade.ResultRetcode());
         m_bot.m_trade.PositionClose(ticket);
      } else {
         PrintFormat("[" + m_bot.m_magic_number + "] - [Trailing] #%d SL movido %.0f -> %.0f (step=%.0f pts, lucro=%.0f pts / %.0f%% TP)",
                     ticket, currentSL, newSL, InpTrailingActivationMax, profit, profit / tpDist * 100.0);
         g_posicoes[idx].ultmTP = ultmTp;
      }
   }
}

//+------------------------------------------------------------------+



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
   for(int i = 0; i < total; i++){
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
                      
      if(HistoryDealGetInteger(ticket, DEAL_MAGIC) != m_bot.m_magic_number) continue;
      if(HistoryDealGetString(ticket, DEAL_SYMBOL) != m_bot.m_nomeAtivo) continue;

      p += deal;
                      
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

      //--- v23: considera apenas posicoes DESTE robo (nao somar PnL de outros EAs)
      if(PositionGetInteger(POSITION_MAGIC) != m_bot.m_magic_number) continue;
      if(PositionGetString(POSITION_SYMBOL) != m_bot.m_nomeAtivo) continue;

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