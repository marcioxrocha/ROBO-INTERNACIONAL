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
#property version   "6.2026.12.18"
#property description "BRAVO v2 - absorcao de fluxo no mini indice"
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
input double          InpMaxContratos       = 10;      // Teto de contratos
input int             InpDecimaisContrato   = 0;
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

//=============================================================================
input group "--- Robustez OHLC x tick (tudo desligado = comportamento antigo) ---"
//=============================================================================
// O OHLC nao sabe a ordem dos precos DENTRO do candle. Estas opcoes fazem as
// decisoes usarem so o FECHAMENTO do candle anterior, que e igual nos 3 modos.
input bool            InpStopNoFechamento   = false;   // Stop logico: fecha se o candle FECHAR alem do stop
input double          InpStopEmergATR       = 3.0;     // Stop de emergencia no servidor (x ATR) quando o acima esta ligado
input bool            InpTrailNoFechamento  = false;   // Devolucao calculada pelo fechamento do candle anterior
input int             InpValidadeCandles    = 0;       // Cancela a limitada apos N candles sem executar (0=off)
input bool            InpVolumeReal         = false;   // Sinal com real_volume (contratos) no lugar de tick_volume

//--- valores efetivos das opcoes de robustez. Ao vivo = inputs. No TESTADOR podem
//    vir de Common\Files\bravo6\controle.txt ("stopFech;emergATR;trailFech;validade;volReal",
//    ex.: 1;3.0;1;2;1), porque o terminal guarda a lista antiga de inputs do EA e
//    descarta inputs novos do .set ate ser reiniciado.
bool   g_rStopFech  = InpStopNoFechamento;
double g_rEmergATR  = InpStopEmergATR;
bool   g_rTrailFech = InpTrailNoFechamento;
int    g_rValidade  = InpValidadeCandles;
bool   g_rVolReal   = InpVolumeReal;

void LerControleTester() {
   if(!MQLInfoInteger(MQL_TESTER)) return;
   int h = FileOpen("bravo6\\controle.txt", FILE_READ | FILE_TXT | FILE_ANSI | FILE_COMMON);
   if(h == INVALID_HANDLE) return;
   string linha = FileReadString(h);
   FileClose(h);
   string c[];
   if(StringSplit(linha, ';', c) < 5) { Print("ROBUSTEZ controle.txt invalido: ", linha); return; }
   g_rStopFech  = (StringToInteger(c[0]) != 0);
   g_rEmergATR  = StringToDouble(c[1]);
   g_rTrailFech = (StringToInteger(c[2]) != 0);
   g_rValidade  = (int)StringToInteger(c[3]);
   g_rVolReal   = (StringToInteger(c[4]) != 0);
   Print("ROBUSTEZ controle.txt aplicado: ", linha);
}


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

//=============================================================================
input group "PARÂMETROS DE TRAILING STOP"
//=============================================================================
input bool   InpTrailingStop       = true;   // Ativar Trailing Stop automático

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
   double   ultmMax;
   double   ultmMaxDiff;
   double   ultmMaxDiffMov;
   long ultmGainTime;
};

int numTime = 0;
 
//--- Array global que guarda as posições monitoradas
PosicaoInfo g_posicoes[];

BaseBot *m_bot = NULL;

bool breakMaxLoss;
datetime breakMaxLossDay;
int        maximo_abertos;
datetime   ultimo_aberto;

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
datetime g_ordemEm       = 0;   // quando a limitada pendente foi enviada (validade)
long     g_nStopFech     = 0;   // saidas pelo stop logico no fechamento
long     g_nValidade     = 0;   // limitadas canceladas pela validade

//+------------------------------------------------------------------+
//| Fechamento do candle anterior no tempo grafico do robo: e o mesmo |
//| numero no OHLC, no every tick e no tick real.                     |
//+------------------------------------------------------------------+
double fechamentoAnterior() {
   double c[];
   if(CopyClose(_Symbol, (ENUM_TIMEFRAMES)InpTimeFrame, 1, 1, c) != 1) return(0.0);
   return(c[0]);
}

//+------------------------------------------------------------------+
//| Stop logico: na virada do candle, fecha a posicao se o candle     |
//| anterior FECHOU alem de entrada -/+ g_stopPts.                    |
//+------------------------------------------------------------------+
void StopNoFechamento() {
   if(!g_rStopFech || g_stopPts <= 0) return;
   double c = fechamentoAnterior();
   if(c <= 0) return;
   for(int i = PositionsTotal() - 1; i >= 0; i--) {
      ulong ticket = PositionGetTicket(i);
      if(!PositionSelectByTicket(ticket)) continue;
      if(PositionGetInteger(POSITION_MAGIC) != m_bot.m_magic_number) continue;
      if(PositionGetString(POSITION_SYMBOL) != m_bot.m_nomeAtivo) continue;
      double abertura = PositionGetDouble(POSITION_PRICE_OPEN);
      long   tipo     = PositionGetInteger(POSITION_TYPE);
      bool   estourou = (tipo == POSITION_TYPE_BUY)  ? (c <= abertura - g_stopPts)
                                                     : (c >= abertura + g_stopPts);
      if(estourou && m_bot.m_trade.PositionClose(ticket, InpSlippage)) {
         g_nStopFech++;
         PrintFormat("[%d] STOPFECH ticket=%I64u abertura=%.0f fechamento=%.0f stop=%.0f",
                     (int)m_bot.m_magic_number, ticket, abertura, c, g_stopPts);
      }
   }
}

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
   double q = NormalizeDouble(InpMaxFinancialRisk / riscoContrato, InpDecimaisContrato);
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
      somaVol   += g_rVolReal ? (double)h[i].real_volume : (double)h[i].tick_volume;
      somaRange += (h[i].high - h[i].low);
      if(h[i].high > maior) maior = h[i].high;
      if(h[i].low  < menor) menor = h[i].low;
   }
   double volMed = somaVol / InpAbsMediaBarras;
   double rngMed = somaRange / InpAbsMediaBarras;
   if(volMed <= 0.0 || rngMed <= 0.0) return(0);

   //--- esforco: volume acima do normal
   double razao = (g_rVolReal ? (double)r.real_volume : (double)r.tick_volume) / volMed;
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
   double fechAnt = g_rTrailFech ? fechamentoAnterior() : 0.0;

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
      
      if(posType == POSITION_TYPE_BUY)
      {
         tpDist = (currentTP - openPrice) / point;

         double tpUltmDist = g_posicoes[idx].ultmTP > 0 ? (bid - g_posicoes[idx].ultmTP) / point : (bid - openPrice) / point;
         ultmTp = bid;
                  
         profit = ((g_rTrailFech && fechAnt > 0 ? fechAnt : bid) - openPrice) / point;
         double ultmMaxDiff = (g_posicoes[idx].ultmMax == -999999999999 ? 0: 1)*(g_posicoes[idx].ultmMax>0 && profit<0 || g_posicoes[idx].ultmMax<0 && profit>0 || g_posicoes[idx].ultmMax>0 && profit>0 && profit < g_posicoes[idx].ultmMax?-1:1)*MathAbs(g_posicoes[idx].ultmMax - profit);

         
         if(profit > 50) {
         
            if(profit <= 250 && g_posicoes[idx].ultmMaxDiff <= -150) {
               if(m_bot.m_trade.PositionClose(ticket, InpSlippage)){
                  numTime++;
                  g_posicoes[idx].ultmMaxDiff = ultmMaxDiff;
                  continue;
               }
            } else if (profit > 250 && g_posicoes[idx].ultmMaxDiff <= -400) {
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

         } else {

            bool a = false;
         
            /*if(g_posicoes[idx].ultmMaxDiff <= -500 && g_posicoes[idx].ultmMax != -999999999999 && (g_posicoes[idx].ultmMaxDiffMov == -999999999999 || MathAbs(g_posicoes[idx].ultmMaxDiffMov - g_posicoes[idx].ultmMaxDiff)>100)) {
               newSL = MathMin(currentSL + 100, bid - 150);
               newSL = MathMax(currentSL, newSL);
               g_posicoes[idx].ultmMaxDiffMov = g_posicoes[idx].ultmMaxDiff;
               a = true;
            }*/   

            if(profit > g_posicoes[idx].ultmMax || g_posicoes[idx].ultmMax == -999999999999) {
               g_posicoes[idx].ultmMax = profit;
               g_posicoes[idx].ultmGainTime = time;
            }
            
            if(!a){
               g_posicoes[idx].ultmMaxDiff = ultmMaxDiff;
               continue;
            }
            
            g_posicoes[idx].ultmMaxDiff = ultmMaxDiff;
         }
      }
      else if(posType == POSITION_TYPE_SELL)
      {
         tpDist = (openPrice - currentTP) / point;
         
         double tpUltmDist = g_posicoes[idx].ultmTP > 0 ? (g_posicoes[idx].ultmTP - ask) / point : (openPrice - ask) / point;
         ultmTp = ask;
         
         profit = (openPrice - (g_rTrailFech && fechAnt > 0 ? fechAnt : ask)) / point;
         double ultmMaxDiff = (g_posicoes[idx].ultmMax == -999999999999 ? 0: 1)*(g_posicoes[idx].ultmMax>0 && profit<0 || g_posicoes[idx].ultmMax<0 && profit>0 || g_posicoes[idx].ultmMax>0 && profit>0 && profit < g_posicoes[idx].ultmMax?-1:1)*MathAbs(g_posicoes[idx].ultmMax - profit);

         if(profit > 50) {
         
            if(profit <= 250 && g_posicoes[idx].ultmMaxDiff <= -150) {
               if(m_bot.m_trade.PositionClose(ticket, InpSlippage)){
                  numTime++;
                  g_posicoes[idx].ultmMaxDiff = ultmMaxDiff;
                  continue;
               }
            } else if (profit > 250 && g_posicoes[idx].ultmMaxDiff <= -400) {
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

         } else {
            
            bool a = false;
         
            /*if(g_posicoes[idx].ultmMaxDiff <= -500 && g_posicoes[idx].ultmMax != -999999999999 && (g_posicoes[idx].ultmMaxDiffMov == -999999999999 || MathAbs(g_posicoes[idx].ultmMaxDiffMov - g_posicoes[idx].ultmMaxDiff)>100)) {
               newSL = MathMax(currentSL - 100, ask + 150);
               newSL = MathMin(currentSL, newSL);
               g_posicoes[idx].ultmMaxDiffMov = g_posicoes[idx].ultmMaxDiff;
               a = true;
            }*/  

            if(profit > g_posicoes[idx].ultmMax || g_posicoes[idx].ultmMax == -999999999999) {
               g_posicoes[idx].ultmMax = profit;
               g_posicoes[idx].ultmGainTime = time;
            }
            
            if(!a){
               g_posicoes[idx].ultmMaxDiff = ultmMaxDiff;
               continue;
            }
            
            g_posicoes[idx].ultmMaxDiff = ultmMaxDiff;
            
         }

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

//+------------------------------------------------------------------+
int OnInit() {
   ArrayResize(g_posicoes, 0);
   LerControleTester();
   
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

   AtualizarArrayPosicoes();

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
   PrintFormat("[%s] ROBUSTEZ stopFech=%s emergATR=%.2f trailFech=%s validade=%d volReal=%s",
               (string)InpMagicNumber, g_rStopFech ? "on" : "off", g_rEmergATR,
               g_rTrailFech ? "on" : "off", g_rValidade, g_rVolReal ? "on" : "off");
   return(INIT_SUCCEEDED);
}

//+------------------------------------------------------------------+
void OnDeinit(const int reason) {
   PrintFormat("DIAGBRAVO barras=%lld janela=%lld vol=%lld corpo=%lld clv=%lld sinais=%lld maiorVol=%.2f trail=%lld",
               g_nBarras, g_nJanela, g_nVol, g_nCorpo, g_nClv, (long)g_nBarras,
               g_maiorVol, g_nTrail);
   PrintFormat("DIAGROBUSTEZ stopFech=%lld validade=%lld", g_nStopFech, g_nValidade);
   if(MQLInfoInteger(MQL_TESTER) == 0) EventKillTimer();
   if(m_bot != NULL) { delete m_bot; m_bot = NULL; }
   ArrayFree(g_posicoes);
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

   if(!m_bot.novoCandle()) return;

   StopNoFechamento();
   ApplyTrailingStop(m_bot.m_nomeAtivo);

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
      if(InpHorizonteMin > 0 && g_abriuEm > 0 &&
         (long)(agora - g_abriuEm) >= (long)InpHorizonteMin * 60) {
            m_bot.fechaTodasPosicoes(r[0], (ulong)InpSlippage);
         g_dir = 0;
         return;
      }
      return;
   }

   //--- validade da limitada pendente (conta candles do tempo grafico do robo)
   if(g_rValidade > 0 && g_ordemEm > 0 &&
      (long)(agora - g_ordemEm) >= (long)g_rValidade * PeriodSeconds((ENUM_TIMEFRAMES)InpTimeFrame)) {
      m_bot.cancelaTodasOrdens();
      g_ordemEm = 0;
      g_nValidade++;
   }

   //--- janela de tempo
   if(!naJanela(agora, InpHoraInicio, InpHoraFim)) return;
   g_nJanela++;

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
   double q = contratos(stopPts);
   if(q < 0) return;
   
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
   // com o stop logico no fechamento, o SL do servidor vira so emergencia (bem mais longe)
   double slPts = stopPts;
   if(g_rStopFech) slPts = MathMax(stopPts, g_rEmergATR * atr);
   double sl = (dir > 0) ? preco - slPts : preco + slPts;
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
      g_ordemEm    = agora;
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
