//+------------------------------------------------------------------+
//| FOCA v2 - Estrutura de Mercado + Analise de Volume               |
//|------------------------------------------------------------------|
//|   -> Identifica fundos/topos de mercado pela estrutura de preco  |
//|   -> Swing Low confirmado = fundo com lows maiores em volta      |
//|   -> Swing High confirmado = topo com highs menores em volta     |
//|   -> Vela de reversao no ponto (hammer, engulfing)               |
//|------------------------------------------------------------------|
//|   -> Volume alto no ponto de reversao = interesse institucional  |
//|   -> Volume decrescente na tendencia precedente = exaustao       |
//|   -> Spike de volume confirma o fundo/topo                       |
//+------------------------------------------------------------------+
#property version "12.01.2026.08.28"

#include "./../../BASE/types.mqh"
#include "./../../BASE/base.bot.mqh"
#include "./../../INCLUDES/CDATA.mqh"

//+------------------------------------------------------------------+
//| Parametros Gerais                                                |
//+------------------------------------------------------------------+
input ENUM_TIMEFRAMES  intervalo_tempo_grafico  = PERIOD_M5;
input int              qtd                      = 1;
input ulong            magic_number             = 100030;

input group "Estrutura de Mercado"
input int    swing_bars              = 3;    // velas cada lado para confirmar swing low/high
input bool   exigir_vela_reversao   = true; // exige vela de reversao (hammer/engulfing) apos o swing

input group "Analise de Volume"
input int    volume_ma_period        = 20;   // periodo da media de volume
input double volume_multiplier       = 1.5;  // volume do swing >= X * media
input bool   exigir_exaustao_volume  = true; // exige volume decrescente na tendencia anterior
input int    exaustao_lookback       = 5;    // quantas velas anteriores verificar exaustao

//+------------------------------------------------------------------+
//| Parametros de Saida                                              |
//+------------------------------------------------------------------+
input group "Saida"
input double sl_pontos               = 200;
input double tp_ratio                = 2.0;  // TP = distancia do SL * ratio

//+------------------------------------------------------------------+
//| Janelas de Horario                                               |
//+------------------------------------------------------------------+
input group "Horarios"
input ENUM_TIMES  entrada_inicio     = TIME_0930;
input ENUM_TIMES  entrada_termino    = TIME_1600;
input ENUM_TIMES  termino            = TIME_1730;

//=============================================================================
input group "--- Slippage ---"
//=============================================================================
input double                     InpSlippage             = 20;
input double                     InpSlippageMin          = 0;
input bool                       slippage_rand           = false;
input bool                       a_cada                  = false;
input int                        a_cada_ordens           = 2;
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

input bool                       salva_dados_backtest                   = false;

input double                     perc_perda_maxima                      = 0.2;
input double                     perc_perda_maxima_retomada             = 0.03;
input bool                       backtest                               = true;


//=============================================================================
input group "PARÂMETROS DE TRAILING STOP"
//=============================================================================
input bool   InpTrailingStop           = true;   // Ativar Trailing Stop automático
input double InpTrailingActivationMax  = 50;     // Ou Ativar se TP maior que em $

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
  };
 
//--- Array global que guarda as posições monitoradas
PosicaoInfo g_posicoes[];


//+------------------------------------------------------------------+
//| Variaveis Globais                                                |
//+------------------------------------------------------------------+
BaseBot *m_bot;
CData   *data;
int      handleATR;

// Numero de velas necessarias para analise
int totalBarsNecessarias;

//+------------------------------------------------------------------+
//| Expert initialization function                                   |
//+------------------------------------------------------------------+
int OnInit() {
   data = new CData("", "", "backtest.csv");

   if(salva_dados_backtest) {
      data.ClearFile();
   }

      m_bot = new BaseBot(
            nmAtivo,
            (ENUM_TIMEFRAMES)intervalo_tempo_grafico,
            magic_number, to_currency, sl_pontos, sl_pontos * tp_ratio,
            perdas_consecutivas, contratos_fator, fake_order, salva_contratos,
            perc_perda_maxima, perc_perda_maxima_retomada, backtest
      );
   
      m_bot.setBacktest(isbacktest, InpSlippage, InpSlippageMin, slippage_rand);

      if(m_bot.m_nomeAtivo_original == "WIN") {
            if(!m_bot.AtualizaAtivoWINGrafico(true)) {
                  return(INIT_FAILED);
            }
      }

      if(!m_bot.verificaInputs()) {
            return INIT_FAILED;
      }

      // Calcula total de velas necessarias:
      // swing_bars (cada lado) + exaustao_lookback + volume_ma_period + margem
      totalBarsNecessarias = swing_bars * 2 + MathMax(exaustao_lookback, volume_ma_period) + 10;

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
void OnDeinit(const int reason) {
    IndicatorRelease(handleATR);
    if(CheckPointer(m_bot) == POINTER_DYNAMIC) delete m_bot;
    if(CheckPointer(data) == POINTER_DYNAMIC) delete data;;
}

//+------------------------------------------------------------------+
//| Expert tick function                                             |
//+------------------------------------------------------------------+
void OnTick() {
      if(calculaContratos) m_bot.onTick();

      ApplyTrailingStop(m_bot.m_nomeAtivo);

      if(!m_bot.novoCandle()) return;

      MqlRates rates[];
      if(CopyRates(m_bot.m_nomeAtivo, intervalo_tempo_grafico, 1, totalBarsNecessarias, rates) < totalBarsNecessarias) {
            Print("[" + m_bot.m_magic_number + "] - Nao foi possivel obter dados suficientes.");
            return;
      }
      ArraySetAsSeries(rates, true);
      // rates[0] = candle mais recente fechado
      // rates[swing_bars] = candle candidato a swing (ja confirmado pelos vizinhos)

      m_bot.configuraInfoCalculoContratosPorPerdaMaxima(
            calculaContratos, maximoContratos, saldo_inicial,
            perda_maxima, perda_maxima_perc, rates[0]
      );

      datetime time = rates[0].time;

      // --- Encerramento por horario
      if(time > retornaData(termino)) {
            m_bot.cancelaTodasOrdens();
            m_bot.fechaTodasPosicoes(rates[0]);
            return;
      }

      // --- Verifica se ja operou neste candle
      if(m_bot.hasOperationInCurrentCandle(rates[0])) return;

      // --- Verificacao de horario de entrada
      bool dentroHorario = time > retornaData(entrada_inicio) && time < retornaData(entrada_termino);
      
      if(!dentroHorario || m_bot.numPosicao() != 0){
         return;
      }

      //+------------------------------------------------------------------+
      //| ANALISE: o swing fica em rates[swing_bars]                       |
      //| rates[0..swing_bars-1] sao as velas que confirmam o lado direito |
      //| rates[swing_bars+1..] confirmam o lado esquerdo                  |
      //+------------------------------------------------------------------+
      int swingIdx = swing_bars; // index do candle pivot

      // --- VIDEO 1: Estrutura de Mercado ---
      bool isSwingLow  = VerificaSwingLow(rates, swingIdx);
      bool isSwingHigh = VerificaSwingHigh(rates, swingIdx);

      if(!isSwingLow && !isSwingHigh) return;

      // --- VIDEO 2: Analise de Volume ---
      // 2a) Volume do candle de swing esta acima da media? (spike de volume)
      bool spikeVolume = VerificaSpikeVolume(rates, swingIdx);
      if(!spikeVolume) return;

      // 2b) Volume estava decrescendo antes do swing? (exaustao da tendencia anterior)
      if(exigir_exaustao_volume) {
            if(isSwingLow  && !VerificaExaustaoVolume(rates, swingIdx)) return;
            if(isSwingHigh && !VerificaExaustaoVolume(rates, swingIdx)) return;
      }

      // --- VIDEO 1: Vela de reversao apos o swing ---
      // rates[0] eh a vela de confirmacao (apos o pivot ter sido formado)
      if(exigir_vela_reversao) {
            if(isSwingLow  && !VelaReversaoAlta(rates, 0))  return;
            if(isSwingHigh && !VelaReversaoBaixa(rates, 0)) return;
      }

      //+------------------------------------------------------------------+
      //| SINAL DE COMPRA                                                  |
      //| - Fundo de mercado confirmado (swing low)                        |
      //| - Spike de volume no fundo (acumulacao institucional)            |
      //| - Exaustao do volume na queda anterior                           |
      //| - Vela de reversao de alta apos o fundo                          |
      //+------------------------------------------------------------------+
      if(isSwingLow) {
            m_bot.cancelaTodasOrdens();
            if(m_bot.numPosicao() == 0 && m_bot.numOrdem() == 0) {
                  double preco      = rates[0].close;
                  double swingLow   = rates[swingIdx].low;
                  double sl_price   = swingLow - sl_pontos;
                  double distSL     = preco - sl_price;
                  double tp_price   = distSL > 0 ? preco + distSL * tp_ratio : preco + sl_pontos * tp_ratio;

                  m_bot.novaCompra(preco, m_bot.m_qtd_contratos, sl_price, tp_price);
            }
      }

      //+------------------------------------------------------------------+
      //| SINAL DE VENDA                                                   |
      //| - Topo de mercado confirmado (swing high)                        |
      //| - Spike de volume no topo (distribuicao institucional)           |
      //| - Exaustao do volume na alta anterior                            |
      //| - Vela de reversao de baixa apos o topo                          |
      //+------------------------------------------------------------------+
      if(isSwingHigh) {
            m_bot.cancelaTodasOrdens();
            if(m_bot.numPosicao() == 0 && m_bot.numOrdem() == 0) {
                  double preco      = rates[0].close;
                  double swingHigh  = rates[swingIdx].high;
                  double sl_price   = swingHigh + sl_pontos;
                  double distSL     = sl_price - preco;
                  double tp_price   = distSL > 0 ? preco - distSL * tp_ratio : preco - sl_pontos * tp_ratio;

                  m_bot.novaVenda(preco, m_bot.m_qtd_contratos, sl_price, tp_price);
            }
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

//+------------------------------------------------------------------+
//| VIDEO 1 — Verifica Swing Low                                     |
//| O candle em idx tem low menor que todos os swing_bars vizinhos   |
//+------------------------------------------------------------------+
bool VerificaSwingLow(const MqlRates &rates[], int idx) {
      double pivotLow = rates[idx].low;
      for(int i = 1; i <= swing_bars; i++) {
            int leftIdx  = idx + i;  // passado (series invertida)
            int rightIdx = idx - i;  // mais recente
            if(leftIdx  >= ArraySize(rates)) return false;
            if(rightIdx < 0)                 return false;
            if(rates[leftIdx].low  <= pivotLow) return false;
            if(rates[rightIdx].low <= pivotLow) return false;
      }
      return true;
}

//+------------------------------------------------------------------+
//| VIDEO 1 — Verifica Swing High                                    |
//| O candle em idx tem high maior que todos os swing_bars vizinhos  |
//+------------------------------------------------------------------+
bool VerificaSwingHigh(const MqlRates &rates[], int idx) {
      double pivotHigh = rates[idx].high;
      for(int i = 1; i <= swing_bars; i++) {
            int leftIdx  = idx + i;
            int rightIdx = idx - i;
            if(leftIdx  >= ArraySize(rates)) return false;
            if(rightIdx < 0)                 return false;
            if(rates[leftIdx].high  >= pivotHigh) return false;
            if(rates[rightIdx].high >= pivotHigh) return false;
      }
      return true;
}

//+------------------------------------------------------------------+
//| VIDEO 1 — Vela de reversao de alta                               |
//| Candle bullish: close > open, e corpo significativo              |
//| Tambem aceita hammer: sombra inferior >= 2x o corpo              |
//+------------------------------------------------------------------+
bool VelaReversaoAlta(const MqlRates &rates[], int idx) {
      double open  = rates[idx].open;
      double close = rates[idx].close;
      double high  = rates[idx].high;
      double low   = rates[idx].low;
      double corpo = MathAbs(close - open);
      double sombra_inf = MathMin(open, close) - low;

      bool bullishEngulfing = close > open;                // vela de alta
      bool hammer          = sombra_inf >= 2.0 * corpo && corpo > 0; // hammer

      return bullishEngulfing || hammer;
}

//+------------------------------------------------------------------+
//| VIDEO 1 — Vela de reversao de baixa                              |
//| Candle bearish: close < open                                     |
//| Tambem aceita shooting star: sombra superior >= 2x o corpo       |
//+------------------------------------------------------------------+
bool VelaReversaoBaixa(const MqlRates &rates[], int idx) {
      double open  = rates[idx].open;
      double close = rates[idx].close;
      double high  = rates[idx].high;
      double low   = rates[idx].low;
      double corpo = MathAbs(close - open);
      double sombra_sup = high - MathMax(open, close);

      bool bearishEngulfing = close < open;
      bool shootingStar     = sombra_sup >= 2.0 * corpo && corpo > 0;

      return bearishEngulfing || shootingStar;
}

//+------------------------------------------------------------------+
//| VIDEO 2 — Spike de volume no candle do swing                     |
//| Volume do pivot >= volume_multiplier * media dos anteriores      |
//+------------------------------------------------------------------+
bool VerificaSpikeVolume(const MqlRates &rates[], int idx) {
      int startAvg = idx + 1;
      int endAvg   = startAvg + volume_ma_period - 1;
      if(endAvg >= ArraySize(rates)) return false;

      double sumVol = 0;
      for(int i = startAvg; i <= endAvg; i++) {
            sumVol += (double)rates[i].tick_volume;
      }
      double avgVol    = sumVol / volume_ma_period;
      double pivotVol  = (double)rates[idx].tick_volume;

      return pivotVol >= avgVol * volume_multiplier;
}

//+------------------------------------------------------------------+
//| VIDEO 2 — Exaustao de volume antes do swing                      |
//| Volume decrescente nas velas anteriores ao pivot = tendencia     |
//| perdendo forca (vendedores/compradores se esgotando)             |
//| Verifica se a media das 2 ultimas velas < media das primeiras    |
//+------------------------------------------------------------------+
bool VerificaExaustaoVolume(const MqlRates &rates[], int idx) {
      int start = idx + 1;           // velas imediatamente antes do pivot
      int end   = start + exaustao_lookback - 1;
      if(end >= ArraySize(rates)) return false;
      if(exaustao_lookback < 2)   return true;

      // Divide as velas em 2 metades: mais antigas vs mais recentes (antes do pivot)
      int meio = exaustao_lookback / 2;

      double volRecente  = 0;  // mais perto do pivot
      double volAnterior = 0;  // mais longe do pivot

      for(int i = 0; i < meio; i++) {
            volRecente  += (double)rates[start + i].tick_volume;
            volAnterior += (double)rates[start + meio + i].tick_volume;
      }

      // Exaustao: volume recente < volume anterior (tendencia perdendo forca)
      return volRecente < volAnterior;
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