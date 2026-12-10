//+------------------------------------------------------------------+
//|                                     EA_ZScore_Correlacao_WIN_DOL |
//+------------------------------------------------------------------+
#property copyright "Expert Developer"
#property version   "24.2026.10.27"
#property strict

#include "./../../BASE/base.bot.mqh"

//=============================================================================
input group "--- Configurações do Bot ---"
//=============================================================================
input ENUM_TIMEFRAMES            InpTimeframe            = PERIOD_M5;
input double                     qtd                     = 1;
input ulong                      InpMagicNumber          = 4024;

//=============================================================================
input group "--- Estratégia Z-Score (Correlação) ---"
//=============================================================================
input string                     InpSimboloCorrelacao    = "WDO$";
input int                        InpPeriodoZScore        = 20;
input double                     InpSinalSensibilidade   = 1.5;
input double                     InpBuyDistanciaLimite   = 10;
input double                     InpSellDistanciaLimite  = 10;
input double                     InpMaxAlemMercado       = 300;   // Limite executável: aceita até X pts além do mercado (0 = recusa, como a BASE)
input int                        InpModoOperacao         = 0;     // 0 = reversão (v23: compra WIN esticado p/ baixo vs DOL), 1 = tendência (lado invertido)

//=============================================================================
input group "--- Gestão de Risco (Em Pontos) ---"
//=============================================================================
input double                     InpBuyStopLoss          = 250;
input double                     InpBuyTakeProfit        = 400;

input double                     InpSellStopLoss         = 250;
input double                     InpSellTakeProfit       = 400;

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
input int                        a_cada_ordens                          = 2;
input int                        perde_tantas_ordens                    = 1;
input bool                       isbacktest                             = false;

//=============================================================================
input group "--- AUTO Contratos (BaseBot) ---"
//=============================================================================
input ENUM_CALCULA_CONTRATOS     calculaContratos                       = NAO_CALCULA;
input int                        fake_order                             = -1;
input double                     maximoContratos                        = 8;
input double                     saldo_inicial                          = 4000;
input double                     perda_maxima                           = 4000;
input double                     slRef                                  = 0;
input double                     tpRef                                  = 0;
input double                     perda_maxima_perc                      = .5;
input int                        ganhos_consecutivos                    = 2;
input int                        perdas_consecutivas                    = 2;
input double                     contratos_fator                        = 0.04;
input double                     to_currency                            = 0.2;
input bool                       salva_contratos                        = false;

input string                     nmAtivo                                = "";

input double                     perc_perda_maxima                      = 0.2;
input double                     perc_perda_maxima_retomada             = 0.03;
input bool                       salva_dados_backtest                   = false;
input bool                       backtest                               = true;

//=============================================================================
input group "PARÂMETROS DE TRAILING STOP"
//=============================================================================
input bool   InpTrailingStop       = true;   // Ativar Trailing Stop automático
input double InpTrailingActivationMax  = 50;     // Ou Ativar se TP maior que em $
input double InpTrailingActivationMult = 2;      // SL move mult
input double InpTrailingSLProfitMove   = 200;    // SL Profit Move em $
input bool   InpTrailingPorCandle      = true;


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
};

int numTime = 0;
 
//--- Array global que guarda as posições monitoradas
PosicaoInfo g_posicoes[];

//--- VARIÁVEIS GLOBAIS
BaseBot     *m_bot;
double      dailyProfitPoints = 0;
int         candle_start = 1;
int         handleATR;
datetime    g_lastBarTimeTrail = 0;

//+------------------------------------------------------------------+
//| Inicialização                                                    |
//+------------------------------------------------------------------+
int OnInit() {
   ArrayResize(g_posicoes, 0);
   

    // Validar se o símbolo de correlação existe
    SymbolSelect(InpSimboloCorrelacao, true);
    
    double sl = slRef > 0 ? slRef : (InpBuyStopLoss > InpSellStopLoss ? InpBuyStopLoss : InpSellStopLoss);
    double tp = tpRef > 0 ? tpRef : (InpBuyTakeProfit > InpSellTakeProfit ? InpBuyTakeProfit : InpSellTakeProfit);
    
    m_bot = new BaseBot(
       nmAtivo,
       (ENUM_TIMEFRAMES)InpTimeframe,
       InpMagicNumber, to_currency, sl, tp, 
       ganhos_consecutivos, perdas_consecutivas, contratos_fator, fake_order, salva_contratos, 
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
    // so depois de criar o m_bot e trocar o contrato: antes do new dava 'invalid pointer access' com posicao aberta
    AtualizarArrayPosicoes();
   
    m_bot.configuraContratos(qtd);
    m_bot.m_trade.SetTypeFilling(ORDER_FILLING_RETURN);
    m_bot.m_trade.SetMarginMode();
    m_bot.m_trade.SetAsyncMode(false);
    m_bot.m_trade.SetDeviationInPoints(InpSlippage);
    
    return(INIT_SUCCEEDED);
}

void OnTrade() {
}

void OnDeinit(const int reason) {
    EventKillTimer();
    ArrayFree(g_posicoes);
    if(CheckPointer(m_bot) == POINTER_DYNAMIC) delete m_bot;
}

//+------------------------------------------------------------------+
//| Timer: troca do contrato WIN mesmo sem tick (calculaContratos    |
//| desligado, mercado fechado ou contrato vencido)                  |
//+------------------------------------------------------------------+
void OnTimer() {
   if(m_bot.m_nomeAtivo_original == "WIN") m_bot.AtualizaAtivoWINGrafico();
}

//+------------------------------------------------------------------+
//| Loop Principal                                                   |
//+------------------------------------------------------------------+
void OnTick() {
   datetime time = TimeCurrent();
   
   if(calculaContratos) {
      m_bot.onTick();
   }
   
   ApplyTrailingStop(m_bot.m_nomeAtivo);
   
   if(!m_bot.novoCandle()){
      return;
   }   

   MqlRates rates[];
   
   if(CopyRates(m_bot.m_nomeAtivo, m_bot.m_intervalo_tempo_grafico, candle_start, 4, rates) < 2) {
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
    
   if(((retornaData(entrada1_inicio) <= time && time <= retornaData(entrada1_termino)) || (!somente_entrada1 && retornaData(entrada2_inicio) <= time && time <= retornaData(entrada2_termino)))){

       // 2. Cálculo do Z-Score para WIN e DOL
       double zScoreWIN = CalcularZScore(m_bot.m_nomeAtivo, m_bot.m_intervalo_tempo_grafico, InpPeriodoZScore);
       double zScoreDOL = CalcularZScore(InpSimboloCorrelacao, m_bot.m_intervalo_tempo_grafico, InpPeriodoZScore);
   
       if(zScoreWIN == 0.0 || zScoreDOL == 0.0) return; // Evita erro de cálculo
   
       double diff = zScoreWIN - zScoreDOL;
       double volume = limite > 0 ? contratos : 1;
       double priceClose = rates[1].close;

       // v24: modo 1 opera a favor do movimento (WIN caindo vs DOL subindo -> vende)
       bool sinalCompra = InpModoOperacao == 1 ? (diff >  InpSinalSensibilidade) : (diff < -InpSinalSensibilidade);
       bool sinalVenda  = InpModoOperacao == 1 ? (diff < -InpSinalSensibilidade) : (diff >  InpSinalSensibilidade);

       // 3. Lógica de Sinais e Ordens Limite
       // Compra WIN: WIN subvalorizado em relação ao DOL (Z-Score WIN muito menor que DOL)
       if(sinalCompra && m_bot.numPosicao() == 0 && m_bot.numOrdem() == 0) {
           double entryPrice = m_bot.normaliza(priceClose - InpBuyDistanciaLimite);
           double slPrice    = m_bot.normaliza(entryPrice - InpBuyStopLoss);
           double tpPrice    = m_bot.normaliza(entryPrice + InpBuyTakeProfit);
           
           m_bot.cancelaTodasOrdens();
           
           if(m_bot.numPosicao() > 0 || m_bot.numOrdem() > 0){
               return;
           }
           
           EnviaLimite(true, entryPrice, volume, slPrice, tpPrice);
       }
   
       // Venda WIN: WIN sobrevalorizado em relação ao DOL (Z-Score WIN muito maior que DOL)
       if(sinalVenda && m_bot.numPosicao() == 0 && m_bot.numOrdem() == 0) {
           double entryPrice = m_bot.normaliza(priceClose + InpSellDistanciaLimite);
           double slPrice    = m_bot.normaliza(entryPrice + InpSellStopLoss);
           double tpPrice    = m_bot.normaliza(entryPrice - InpSellTakeProfit);
           
           m_bot.cancelaTodasOrdens();
           
           if(m_bot.numPosicao() > 0 || m_bot.numOrdem() > 0){
               return;
           }
           
           EnviaLimite(false, entryPrice, volume, slPrice, tpPrice);
       }

   } else {
      m_bot.cancelaTodasOrdens();
   }

}

//+------------------------------------------------------------------+
//| v23: ordem limite com teto de distancia                          |
//| Limite do lado normal do mercado -> BASE (novaCompra/novaVenda). |
//| Limite ja executavel (compra >= ask / venda <= bid): a BASE      |
//| recusa; aqui envia direto se o mercado passou ate                |
//| InpMaxAlemMercado pts do limite (executa a preco igual/melhor).  |
//| Alem disso o sinal e considerado velho e e descartado.           |
//+------------------------------------------------------------------+
void EnviaLimite(bool compra, double price, double volume, double sl, double tp) {
   MqlTick t;
   if(!m_bot.PrecoSano(m_bot.m_nomeAtivo) || !SymbolInfoTick(m_bot.m_nomeAtivo, t)) {
      Print("[" + m_bot.m_magic_number + "] - [ERRO] - Feed corrompido (quote invalido); ordem nao enviada");
      return;
   }

   double mercado   = compra ? t.ask : t.bid;
   bool   executavel = compra ? (price >= mercado) : (price <= mercado);

   if(!executavel) {
      if(compra) m_bot.novaCompra(price, volume, sl, tp);
      else       m_bot.novaVenda(price, volume, sl, tp);
      return;
   }

   double alem = MathAbs(price - mercado);
   if(InpMaxAlemMercado <= 0 || alem > InpMaxAlemMercado) {
      PrintFormat("[%s] - [LIMITE] sinal descartado: limite %.0f esta %.0f pts alem do mercado %.0f (max %.0f)",
                  (string)m_bot.m_magic_number, price, alem, mercado, InpMaxAlemMercado);
      return;
   }

   // SL precisa ficar do lado certo do mercado atual
   if(sl > 0 && (compra ? sl >= t.bid : sl <= t.ask)) return;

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
   req.comment      = compra ? "COMPRA" : "VENDA";
   req.type_time    = ORDER_TIME_DAY;
   req.type_filling = ORDER_FILLING_RETURN;

   if(!m_bot.m_trade.OrderSend(req, res)) {
      PrintFormat("[%s] - [LIMITE] erro ao enviar limite executavel: retcode %d", (string)m_bot.m_magic_number, res.retcode);
   } else {
      PrintFormat("[%s] - [LIMITE] %s limite executavel %.0f (mercado %.0f, %.0f pts alem)",
                  (string)m_bot.m_magic_number, compra ? "COMPRA" : "VENDA", price, mercado, alem);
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

   double saidaSL = InpBuyStopLoss < InpSellStopLoss ? InpBuyStopLoss : InpSellStopLoss;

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
//| Funções Auxiliares de Cálculo                                    |
//+------------------------------------------------------------------+

// Calcula o Z-Score: (Preço - Média) / Desvio Padrão
double CalcularZScore(string symbol, ENUM_TIMEFRAMES tf, int periodo) {
    double closePrices[];
    ArraySetAsSeries(closePrices, true);
    
    if(CopyClose(symbol, tf, 1, periodo, closePrices) < periodo) return 0.0;
    
    double soma = 0;
    for(int i=0; i<periodo; i++) soma += closePrices[i];
    double media = soma / periodo;
    
    double somaQuadrados = 0;
    for(int i=0; i<periodo; i++) somaQuadrados += MathPow(closePrices[i] - media, 2);
    double desvioPadrao = MathSqrt(somaQuadrados / periodo);
    
    if(desvioPadrao == 0) return 0.0;
    
    return (closePrices[0] - media) / desvioPadrao;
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