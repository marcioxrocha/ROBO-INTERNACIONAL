//+------------------------------------------------------------------+
//|                                                        BRAVO.mq5 |
//|  BRAVO v1 - absorcao de fluxo (esforco sem resultado)            |
//|                                                                  |
//|  Tese: quando entra volume muito acima do normal e o preco NAO   |
//|  avanca (corpo da barra pequeno), a agressao foi absorvida por   |
//|  liquidez passiva. Opera contra o lado que agrediu.              |
//|                                                                  |
//|  Por que CORPO e nao amplitude: no M1 do WIN volume e amplitude  |
//|  sao fortemente correlacionados — exigir "volume 2x E amplitude  |
//|  0.6x" da 1 barra em 440.921. O corpo (|close-open|) mede o      |
//|  resultado da barra sem carregar o mesmo vies: com 2x de volume  |
//|  e corpo <= 0.3x ATR sobram ~2.800 barras em 3 anos.             |
//|                                                                  |
//|  Direcao: o CLV (posicao do fechamento na faixa) e o proxy do    |
//|  lado agressor, porque na barra NAO existe flag de agressao.     |
//|  Fechou perto da maxima => comprador agrediu e foi absorvido =>  |
//|  vende. InpDirModo=1 inverte e testa o lado oposto.               |
//|                                                                  |
//|  Infra: BASE da casa (BaseBot, painel, gerencia de risco),        |
//|  OnTester composto inalterado, horarios em ENUM_TIMES.           |
//+------------------------------------------------------------------+
#property copyright "Expert Developer"
#property version   "1.2026.10.17"
#property description "BRAVO v1 - absorcao de fluxo no mini indice"
#property strict

#include "./../BASE/base.bot.mqh"

//=============================================================================
input group "--- Dados do bot ---"
//=============================================================================
input ENUM_TIMEFRAMES InpTimeFrame          = PERIOD_M1;   // Grafico de trabalho
input int             InpMagicNumber        = 20261018;    // Identificador unico
input string          InpOrderComment       = "BRAVO_v1";  // Comentario da ordem
input string          nmAtivo               = "";          // Ativo ("" = simbolo do grafico)

//=============================================================================
input group "--- Gestao Financeira ---"
//=============================================================================
input double          InpMaxFinancialRisk   = 100.0;   // Risco maximo por operacao (R$)
input double          InpValorPonto         = 0.20;    // R$ por ponto por contrato
input double          InpCustoPorContrato   = 0.51;    // Custo por contrato (R$)
input int             InpMaxContratos       = 10;      // Teto de contratos
input bool            InpCustoNoRisco       = true;    // Soma custo no dimensionamento

//=============================================================================
input group "--- Absorcao ---"
//=============================================================================
input double          InpAbsVolMult         = 2.00;    // Volume >= X x media
input double          InpAbsCorpoMult       = 0.30;    // Corpo <= Y x ATR
input int             InpAbsMediaBarras     = 20;      // Barras da media
input double          InpCLVMin             = 0.30;    // |CLV| minimo para definir lado
input int             InpAbsExtremoN        = 0;       // Perto de extremo de N barras (0=off)
input double          InpAbsExtremoATR      = 0.25;    // Tolerancia do extremo (x ATR)
input int             InpCooldownMin        = 30;      // Um sinal a cada N minutos
input int             InpDirModo            = 0;       // 0=contra o CLV, 1=a favor

//=============================================================================
input group "--- Entradas / Saidas ---"
//=============================================================================
input double          InpBuy                = 30;
input double          InpSell               = 30;
input double          InpStopATRMult        = 1.50;    // Stop em multiplos de ATR
input int             InpATRPeriodo         = 14;      // Periodo do ATR
input double          InpTPR                = 2.00;    // Alvo em R
input int             InpHorizonteMin       = 120;     // Saida por tempo (min, 0=off)
/*input int             InpTrailModo          = 1;       // 0=off, 1=distancia fixa, 2=candle anterior
input double          InpTrailAtivaR        = 1.00;    // R que liga o trailing
input double          InpTrailDistR         = 0.50;    // Distancia do trailing em R
*/

//=============================================================================
input group "--- Controle de Risco Diario ---"
//=============================================================================
input double                     ganho_maximo_diario                    = -1;
input double                     perda_maxima_diaria                    = -1;
input int                        inp_maximo_abertos                     = 1;

//=============================================================================
input group "PARÂMETROS DE TRAILING STOP"
//=============================================================================
input bool   InpTrailingStop       = true;   // Ativar Trailing Stop automático
input double InpTrailingActivationMax  = 50;     // Ou Ativar se TP maior que em $
input double InpTrailingActivationMult = 2;      // SL move mult
input double InpTrailingSLProfitMove   = 200;    // SL Profit Move em $

//=============================================================================
input group "--- Janelas ---"
//=============================================================================
input ENUM_TIMES      InpHoraInicio         = TIME_0905; // Inicio das entradas
input ENUM_TIMES      InpHoraFim            = TIME_1700; // Fim das entradas
input ENUM_TIMES      InpHoraFechaDia       = TIME_1750; // Fecha posicao do dia

//=============================================================================
input group "--- Backtest ---"
//=============================================================================
input bool            isbacktest            = false;   // Slippage aleatorio no backtest
input double          InpSlippage           = 10;      // Slippage maximo
input double          InpSlippageMin        = 0;       // Slippage minimo
input int             a_cada                = 5;       // Slippage a cada N
input int             a_cada_ordens         = 3;       //
input int             perde_tantas_ordens   = 1;       //
input bool            InpTravaParametros    = false;   // Recusa iniciar se mudar no meio

//=============================================================================
input group "AUTO Contratos"
//=============================================================================
input ENUM_CALCULA_CONTRATOS                       calculaContratos                       = NAO_CALCULA;
input double                     maximoContratos                        = 8;
input double                     perda_maxima_perc                      = .5;
input int                        ganhos_consecutivos                    = 2;
input int                        perdas_consecutivas                    = 2;
input double                     InpSL                                  = 100;
input double                     InpTP                                  = 100;
input double                     contratos_fator                        = 0.04;
input double                     perc_perda_maxima                      = 0.2;
input double                     perc_perda_maxima_retomada             = 0.03;
input bool                       backtest                               = true;

BaseBot *m_bot = NULL;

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
};
 
//--- Array global que guarda as posições monitoradas
PosicaoInfo g_posicoes[];

bool breakMaxLoss;
datetime breakMaxLossDay;
int        maximo_abertos;
datetime   ultimo_aberto;

datetime g_lastBarTimeTrail = 0;

//--- estado do dia
datetime g_diaAtual      = 0;
datetime g_ultimoSinal   = 0;
datetime g_abriuEm       = 0;
double   g_entrada       = 0.0;
double   g_stopPts       = 0.0;
double   g_tpPts         = 0.0;
int      g_dir           = 0;
long     g_nBarras = 0, g_nVol = 0, g_nCorpo = 0, g_nClv = 0, g_nJanela = 0;
double   g_maiorVol = 0.0;
datetime g_ultBarraTrail = 0;   // modo 2: ultimo candle M1 em que o trailing rodou
long     g_nTrail        = 0;   // quantas vezes o SL foi movido

//+------------------------------------------------------------------+
//| ENUM_TIMES da casa: indice de 5 min desde 09:00, e retornaData() |
//| (types.mqh) devolve o datetime de hoje naquele horario. Usar o   |
//| valor do enum como minuto do dia abre a janela na hora errada.   |
//+------------------------------------------------------------------+
datetime hoje(datetime t) { return t - (t % 86400); }

bool naJanela(datetime agora, ENUM_TIMES ini, ENUM_TIMES fim) {
   if(ini == TIME_NONE || fim == TIME_NONE) return true;
   datetime a = retornaData(ini);
   datetime b = retornaData(fim);
   return (agora >= a && agora <= b);
}

//+------------------------------------------------------------------+
double atrAtual() {
   double buf[];
   int h = iATR(_Symbol, PERIOD_M1, InpATRPeriodo);
   if(h == INVALID_HANDLE) return(0.0);
   if(CopyBuffer(h, 0, 1, 1, buf) != 1) return(0.0);
   return(buf[0]);
}

//+------------------------------------------------------------------+
int contratos(double stopPts) {
   if(stopPts <= 0) return(0);
   double riscoContrato = stopPts * InpValorPonto;
   if(InpCustoNoRisco) riscoContrato += InpCustoPorContrato;
   int q = (int)MathFloor(InpMaxFinancialRisk / riscoContrato);
   if(q > InpMaxContratos) q = InpMaxContratos;
   return(q);
}

//+------------------------------------------------------------------+
//| Avalia a barra FECHADA (shift 1) e devolve direcao ou 0.         |
//+------------------------------------------------------------------+
int avaliaAbsorcao(const MqlRates &r, double atr) {
   if(atr <= 0.0) return(0);

   MqlRates h[];
   if(CopyRates(_Symbol, PERIOD_M1, 2, InpAbsMediaBarras, h) < InpAbsMediaBarras)
      return(0);
      
   ArraySetAsSeries(h, true);

   double somaVol = 0.0, somaRange = 0.0, maior = -1e18, menor = 1e18;
   for(int i = 0; i < InpAbsMediaBarras; i++) {
      somaVol   += (double)h[i].tick_volume;
      somaRange += (h[i].high - h[i].low);
      if(h[i].high > maior) maior = h[i].high;
      if(h[i].low  < menor) menor = h[i].low;
   }
   double volMed = somaVol / InpAbsMediaBarras;
   double rngMed = somaRange / InpAbsMediaBarras;
   if(volMed <= 0.0 || rngMed <= 0.0) return(0);

   //--- esforco: volume acima do normal
   double razao = (double)r.tick_volume / volMed;
   if(razao > g_maiorVol) g_maiorVol = razao;
   if(razao < InpAbsVolMult) return(0);
   g_nVol++;

   //--- resultado: corpo pequeno
   double corpo = MathAbs(r.close - r.open);
   if(corpo > InpAbsCorpoMult * atr) return(0);
   g_nCorpo++;

   //--- filtro opcional de extremidade
   if(InpAbsExtremoN > 0) {
      bool topo  = MathAbs(r.high - maior) <= InpAbsExtremoATR * atr;
      bool fundo = MathAbs(r.low  - menor) <= InpAbsExtremoATR * atr;
      if(!topo && !fundo) return(0);
   }

   //--- lado que agrediu, pelo CLV
   double faixa = r.high - r.low;
   if(faixa <= 0.0) return(0);
   double clv = (((r.close - r.low) - (r.high - r.close)) / faixa);
   if(MathAbs(clv) < InpCLVMin) return(0);

   int ladoAgressor = (clv > 0.0) ? 1 : -1;
   int dir = (InpDirModo == 0) ? -ladoAgressor : ladoAgressor;
   return(dir);
}

//+------------------------------------------------------------------+
//| Trailing stop. 1R = g_stopPts (stop inicial). Liga quando o      |
//| ganho a favor, medido do preco REAL de abertura da posicao, chega |
//| a InpTrailAtivaR x R. So aperta o SL (nunca devolve) e preserva  |
//| o TP da posicao.                                                 |
//|   modo 1: SL a InpTrailDistR x R do bid (compra) / ask (venda),  |
//|           a cada tick                                            |
//|   modo 2: SL na minima (compra) / maxima (venda) do candle M1    |
//|           anterior, 1x por candle                                |
//+------------------------------------------------------------------+
/*void aplicaTrailing() {
   if(!m_bot.PrecoSano()) return;

   if(InpTrailModo == 0 || g_stopPts <= 0.0) return;

   string ativo = m_bot.m_nomeAtivo;
   double refBaixa = 0.0, refAlta = 0.0;

   double bid = m_bot.compra(), ask = m_bot.venda();
   if(bid <= 0.0 || ask <= 0.0) return;
   double tick = m_bot.ticket();

   for(int i = PositionsTotal() - 1; i >= 0; i--) {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0 || !PositionSelectByTicket(ticket)) continue;
      if(PositionGetString(POSITION_SYMBOL) != ativo) continue;
      if((ulong)PositionGetInteger(POSITION_MAGIC) != (ulong)InpMagicNumber) continue;

      bool   compra = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY);
      double abre   = PositionGetDouble(POSITION_PRICE_OPEN);
      double precoAtu = PositionGetDouble(POSITION_PRICE_CURRENT);
      double slAtu  = PositionGetDouble(POSITION_SL);
      double tpAtu  = PositionGetDouble(POSITION_TP);

      double ganho = compra ? (bid - abre) : (abre - ask);
      if(ganho < InpTrailAtivaR * g_stopPts) continue;

      double novoSL;
      if(compra) {
         novoSL = bid - InpTrailDistR * g_stopPts;
         novoSL = m_bot.normaliza(novoSL);
         if(novoSL >= bid || novoSL == tpAtu || bid == tpAtu || (novoSL - precoAtu) < 60) continue;                              // SL do lado errado do mercado
         if(slAtu > 0.0 && novoSL < slAtu + tick) continue;       // so aperta, >= 1 tick
      } else {
         novoSL = ask + InpTrailDistR * g_stopPts;
         novoSL = m_bot.normaliza(novoSL, true);
         if(novoSL <= ask || novoSL == tpAtu || ask == tpAtu || (novoSL - precoAtu) < 60) continue;
         if(slAtu > 0.0 && novoSL > slAtu - tick) continue;
      }

      if(!m_bot.m_trade.PositionModify(ticket, novoSL, tpAtu)) {
         PrintFormat("[%s] - [Trailing] Erro %u ao mover SL #%I64u %s: SL %.0f -> %.0f | TP %.0f | bid %.0f ask %.0f | stops_level %d",
                     (string)InpMagicNumber, m_bot.m_trade.ResultRetcode(), ticket,
                     compra ? "compra" : "venda", slAtu, novoSL, tpAtu, bid, ask,
                     (int)SymbolInfoInteger(ativo, SYMBOL_TRADE_STOPS_LEVEL));
         continue;
      }
      g_nTrail++;
      PrintFormat("[%s] - [Trailing] #%I64u %s SL %.0f -> %.0f | TP %.0f | ganho %.0f pts (%.2fR)",
                  (string)InpMagicNumber, ticket, compra ? "compra" : "venda",
                  slAtu, novoSL, tpAtu, ganho, ganho / g_stopPts);
   }
}*/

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

//+------------------------------------------------------------------+
int OnInit() {
   ArrayResize(g_posicoes, 0);

   if(InpMaxFinancialRisk <= 0 || InpValorPonto <= 0 || InpMaxContratos < 1 ||
      InpAbsVolMult <= 0 || InpAbsCorpoMult <= 0 || InpAbsMediaBarras < 2 ||
      InpStopATRMult <= 0 || InpTPR <= 0 || InpATRPeriodo < 1)
      return(INIT_PARAMETERS_INCORRECT);
   /*if(InpTrailModo < 0 || InpTrailModo > 2 || InpTrailAtivaR < 0 ||
      (InpTrailModo == 1 && InpTrailDistR <= 0))
      return(INIT_PARAMETERS_INCORRECT);*/

   m_bot = new BaseBot(
      nmAtivo,
      (ENUM_TIMEFRAMES)InpTimeFrame,
      InpMagicNumber, 0.2, InpSL, InpTP, 
      ganhos_consecutivos, perdas_consecutivas, contratos_fator);   
  
   m_bot.setBacktest(isbacktest, InpSlippage, InpSlippageMin, false, a_cada, a_cada_ordens, perde_tantas_ordens);

   if(m_bot.m_nomeAtivo_original == "WIN") {
      if(!m_bot.AtualizaAtivoWINGrafico(true)) return(INIT_FAILED);
      if(!MQLInfoInteger(MQL_TESTER)) EventSetTimer(60);
   }

   m_bot.configuraContratos(InpMaxContratos);
   m_bot.m_trade.SetExpertMagicNumber((ulong)InpMagicNumber);
   m_bot.m_trade.SetTypeFilling(ORDER_FILLING_RETURN);
   m_bot.m_trade.SetMarginMode();
   m_bot.m_trade.SetAsyncMode(false);
   m_bot.m_trade.SetDeviationInPoints((ulong)InpSlippage);

   g_diaAtual = 0; g_ultimoSinal = 0; g_dir = 0;

   PrintFormat("[%s] BRAVO v1 em %s | risco R$%.2f | vol>=%.2fx | corpo<=%.2fxATR | dir=%d",
               (string)InpMagicNumber, m_bot.m_nomeAtivo, InpMaxFinancialRisk,
               InpAbsVolMult, InpAbsCorpoMult, InpDirModo);
   return(INIT_SUCCEEDED);
}

//+------------------------------------------------------------------+
void OnDeinit(const int reason) {
   ArrayFree(g_posicoes);
   PrintFormat("DIAGBRAVO barras=%lld janela=%lld vol=%lld corpo=%lld clv=%lld sinais=%lld maiorVol=%.2f trail=%lld",
               g_nBarras, g_nJanela, g_nVol, g_nCorpo, g_nClv, (long)g_nBarras,
               g_maiorVol, g_nTrail);
   if(MQLInfoInteger(MQL_TESTER) == 0) EventKillTimer();
   if(m_bot != NULL) { delete m_bot; m_bot = NULL; }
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

//+------------------------------------------------------------------+
void OnTimer() {
   if(m_bot == NULL) return;
   if(m_bot.m_nomeAtivo_original == "WIN") m_bot.AtualizaAtivoWINGrafico(true);
}

//+------------------------------------------------------------------+
void OnTick() {
   if(m_bot == NULL) return;

   if(calculaContratos != NAO_CALCULA) {
      m_bot.onTick();
   }

   MqlTick tk;
   SymbolInfoTick(_Symbol, tk);

   datetime agora = tk.time;
   if(hoje(agora) != g_diaAtual) {
      g_diaAtual = hoje(agora);
      g_ultimoSinal = 0;
   }
   
   MqlRates r[];
   CopyRates(_Symbol, PERIOD_M1, 0, 1, r);
   ArraySetAsSeries(r, true);   

   m_bot.configuraInfoCalculoContratosPorPerdaMaxima(
      calculaContratos,
      maximoContratos,
      2600,
      2600,
      perda_maxima_perc,
      r[0]
   );   
   
   if(InpHoraFechaDia != TIME_NONE && agora >= retornaData(InpHoraFechaDia)){
    m_bot.cancelaTodasOrdens();
    m_bot.fechaTodasPosicoes(r[0], (ulong)InpSlippage);
    return;
   };   

   //--- gestao da posicao aberta
   if(m_bot.temPosicao() > 0) {
      //aplicaTrailing();
      ApplyTrailingStop(m_bot.m_nomeAtivo);

      if(InpHorizonteMin > 0 && g_abriuEm > 0 &&
         (long)(agora - g_abriuEm) >= (long)InpHorizonteMin * 60) {
            m_bot.fechaTodasPosicoes(r[0], (ulong)InpSlippage);
         g_dir = 0;
         return;
      }
      return;
   }

   //--- janela de tempo
   if(!naJanela(agora, InpHoraInicio, InpHoraFim)) return;
   g_nJanela++;

   //--- so na virada de barra M1, avaliando a barra FECHADA
   if(!m_bot.novoCandle()) return;

   //--- anti-agrupamento
   if(g_ultimoSinal > 0 && (long)(agora - g_ultimoSinal) < (long)InpCooldownMin * 60)
      return;

   MqlRates barra[];
   if(CopyRates(_Symbol, PERIOD_M1, 1, 1, barra) != 1) return;
   ArraySetAsSeries(barra, true);
   g_nBarras++;

   double atr = atrAtual();
   if(atr <= 0) return;
   int dir = avaliaAbsorcao(barra[0], atr);
   if(dir == 0) return;

   g_nClv++;
   double stopPts = InpStopATRMult * atr;
   int q = contratos(stopPts);
   if(q < 1) return;
   
   if(!m_bot.PrecoSano()) {
      return;
   }
   
   if(m_bot.m_qtd_contratos < q) {
      m_bot.configuraContratos(q);
   }
   
   if(InpTPR * stopPts < 10 || stopPts < 10) {
      return;
   }

   double preco = (dir > 0) ? tk.bid - InpBuy : tk.ask + InpSell;
   double sl = (dir > 0) ? preco - stopPts : preco + stopPts;
   double tp = (dir > 0) ? preco + InpTPR * stopPts : preco - InpTPR * stopPts;

   sl = m_bot.normaliza(sl);
   tp = m_bot.normaliza(tp);

   m_bot.cancelaTodasOrdens();

   ulong ticket = 0;
   if(dir > 0) ticket = m_bot.novaCompra(preco, (double)m_bot.m_qtd_contratos, sl, tp, InpOrderComment);
   else        ticket = m_bot.novaVenda(preco, (double)m_bot.m_qtd_contratos, sl, tp, InpOrderComment);

   if(ticket > 0) {
      g_ultimoSinal = agora;
      g_abriuEm    = agora;
      g_entrada    = preco;
      g_stopPts    = stopPts;
      g_tpPts      = InpTPR * stopPts;
      g_dir        = dir;
      g_ultBarraTrail = 0;
   }
}

//+------------------------------------------------------------------+
bool IsFiniteMQL5(double x) {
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
