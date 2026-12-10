//+------------------------------------------------------------------+
//|                                                  SMC_WIN_M15.mq5 |
//|                        Expert Advisor - Smart Money Concepts     |
//|                        Ativo: WIN (Mini Indice) - Timeframe: M15 |
//+------------------------------------------------------------------+
#property copyright "SMC EA - WIN M15"
#property version   "13.2026.10.21"
#property strict

#define ROMEO_TAG "v10"   // v10 = v8 + bloqueio de entradas apos a troca de contrato

#include "./../../BASE/types.mqh";
#include "./../../BASE/base.bot.mqh";
#include "./../../INCLUDES/CDATA.mqh";
#include <Trade\PositionInfo.mqh>
#include <Trade\SymbolInfo.mqh>

CPositionInfo  position;
CSymbolInfo    symInfo;

//=============================================================================
input group "=== Bot ==="
//=============================================================================
input ENUM_TIMEFRAMES InpHTF                    = PERIOD_H1;     // Timeframe de Contexto (HTF)
input ENUM_TIMEFRAMES InpLTF                    = PERIOD_M15;    // Timeframe de Entrada (LTF)
input int             InpMagic                  = 250509;        // Magic Number
input double          InpLots                   = 1.0;           // Volume fixo (contratos)

//=============================================================================
input group "=== Estrutura / Order Block ==="
//=============================================================================
input int    InpSwingLookback          = 10;            // Barras para identificar topo/fundo (swing)
input int    InpHTF_BarsScan           = 200;           // Barras a varrer no HTF para OB
input int    InpLTF_BarsScan           = 100;           // Barras a varrer no LTF para ChoCh
input double InpImpulseFactor          = 1.8;           // Fator do corpo da impulsao vs ATR (forca)
input int    InpATR_Period             = 14;            // Periodo do ATR

//=============================================================================
input group "=== Checklist SMC ==="
//=============================================================================
input bool   InpRequireFVG             = true;          // Exigir Ineficiencia (FVG)
input bool   InpRequireBOS             = true;          // Exigir Quebra de Estrutura (BOS)
input bool   InpRequireLiquidity       = true;          // Exigir Captura de Liquidez

//=============================================================================
input group "=== Saida / Stops ==="
//=============================================================================
input double InpRR_TakeProfit          = 3.0;           // Risco:Retorno do TP (ex.: 3 = 1:3)
input bool   InpUseLiquidityTP         = true;          // Usar liquidez macro como TP (sobrepoe RR se valida)
input int    InpSL_BufferPoints        = 50;            // Buffer (pontos) abaixo/acima da estrutura LTF
input int    InpMaxOB_AgeBars          = 80;            // Idade maxima do OB de HTF (barras)
input int    InpMitigationToleranceP   = 100;           // Tolerancia (pts) para "tocar" OB
input double InpBuyEntry               = 30;
input double InpSellEntry              = 30;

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
input group "--- Horario ---"
//=============================================================================
input ENUM_TIMES                 termino                 = TIME_1820;

//=============================================================================
input group "--- Controle de Risco Diario ---"
//=============================================================================
input double                     ganho_maximo_diario                    = 200;
input double                     perda_maxima_diaria                    = 300;
input int                        inp_maximo_abertos                     = 5;

//=============================================================================
input group "AUTO Contratos"
//=============================================================================
input ENUM_CALCULA_CONTRATOS                       calculaContratos                       = NAO_CALCULA;
input double                     maximoContratos                        = 8;
input int                        ganhos_consecutivos                    = 2;
input int                        perdas_consecutivas                    = 2;
input double                     contratos_fator                        = 0.01;
input double                     InpSL                                  = 100;
input double                     InpTP                                  = 100;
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

//=============================================================================
input group "FILTRO DE HORARIO DE ENTRADA (v8)"
//=============================================================================
input bool   InpFiltroHorario          = false;  // Bloquear novas entradas na janela
input int    InpHoraBloqueioInicio     = 16;     // Hora inicial do bloqueio (cheia)
input int    InpHoraBloqueioFim        = 17;     // Hora final do bloqueio (exclusiva)

//=============================================================================
input group "OTIMIZACAO (v8)"
//=============================================================================
input double InpCustoPorTrade          = 0.51;   // Custo por contrato (R$) usado no OnTester
input int    InpMinTradesOtim          = 100;    // Minimo de trades para o passe valer no OnTester

//=============================================================================
input group "BLOQUEIO APOS TROCA DE CONTRATO (v10/v11)"
//=============================================================================
input bool   InpBloqueioRolagem        = true;   // Sem entradas ate o historico do HTF ficar todo no contrato novo
input int    InpBarrasBloqueioRolagem  = 0;      // Barras do HTF bloqueadas apos a troca (0 = InpHTF_BarsScan)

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

//+------------------------------------------------------------------+
//| Estruturas de dados                                              |
//+------------------------------------------------------------------+
struct SwingPoint
{
   datetime time;
   double   price;
   int      shift;
   bool     isHigh;
};

struct OrderBlock
{
   bool     valid;
   bool     bullish;
   double   high;
   double   low;
   datetime time;
   int      shift;
   bool     hasFVG;
   bool     hasBOS;
   bool     hasLiquidity;
   double   liquidityLevel;   // alvo de liquidez oposto (TP institucional)
};

OrderBlock g_HTF_OB;        // OB ativo em HTF (contexto)
bool       g_HTF_OB_Mitigated = false;
datetime   g_lastBarTimeLTF  = 0;
datetime   g_lastBarTimeHTF  = 0;
datetime   g_lastBarTimeTrail = 0;     // v13: ultimo candle LTF em que o trailing rodou
double     g_pointSize       = 0.0;
int        g_atrHandleLTF    = INVALID_HANDLE;
int        g_atrHandleHTF    = INVALID_HANDLE;
datetime   g_rolagemAvisoDia = 0;      // v10/v11: dia do ultimo aviso de bloqueio (1 aviso por dia)
bool       g_rolagemBloqueado = false; // v10/v11: estado anterior, para avisar quando libera
datetime   g_rolagemCalcDia  = 0;      // v10/v11: cache diario da data de troca do BASE
datetime   g_rolagemInicio   = 0;
string     g_rolagemContrato = "";

// Estado da operacao
ulong      g_activeTicket    = 0;
double     g_activeEntry     = 0.0;
double     g_activeSL        = 0.0;
double     g_activeTP        = 0.0;
bool       g_activeIsBuy     = false;
bool       g_beAlreadyMoved  = false;
double     g_firstBOS_Level  = 0.0;   // alvo do 1o BOS para acionar BE

BaseBot    *m_bot;
bool       breakMaxLoss;
datetime   breakMaxLossDay;
int        maximo_abertos;
datetime   ultimo_aberto;

//+------------------------------------------------------------------+
//| OnInit                                                            |
//+------------------------------------------------------------------+
int OnInit()
{
   ArrayResize(g_posicoes, 0);
   

   m_bot = new BaseBot(
      nmAtivo,
      (ENUM_TIMEFRAMES)InpLTF,
      InpMagic, 0.2, InpSL, InpTP, 
      ganhos_consecutivos, perdas_consecutivas, contratos_fator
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

   if(!symInfo.Name(m_bot.m_nomeAtivo))
   {
      Print("Falha ao carregar symbol info");
      return(INIT_FAILED);
   }
   symInfo.RefreshRates();
   g_pointSize = symInfo.Point();

   g_atrHandleLTF = iATR(m_bot.m_nomeAtivo, m_bot.m_intervalo_tempo_grafico, InpATR_Period);
   g_atrHandleHTF = iATR(m_bot.m_nomeAtivo, InpHTF, InpATR_Period);

   if(g_atrHandleLTF == INVALID_HANDLE || g_atrHandleHTF == INVALID_HANDLE)
   {
      Print("Falha ao criar ATR handle");
      return(INIT_FAILED);
   }

   g_HTF_OB.valid = false;
   g_HTF_OB_Mitigated = false;
   
   m_bot.configuraContratos(InpLots);
   m_bot.m_trade.SetTypeFilling(ORDER_FILLING_RETURN);
   m_bot.m_trade.SetMarginMode();
   m_bot.m_trade.SetAsyncMode(false);
   m_bot.m_trade.SetDeviationInPoints(InpSlippage);   

   PrintFormat("SMC_WIN_M15 inicializado | Symbol=%s HTF=%s LTF=%s",
               m_bot.m_nomeAtivo, EnumToString(InpHTF), EnumToString(m_bot.m_intervalo_tempo_grafico));
   PrintFormat("[ROLAGEM %s] bloqueio pos-troca %s | %d barras %s",
               ROMEO_TAG, InpBloqueioRolagem ? "LIGADO" : "desligado",
               (InpBarrasBloqueioRolagem > 0) ? InpBarrasBloqueioRolagem : InpHTF_BarsScan, EnumToString(InpHTF));
   return(INIT_SUCCEEDED);
}

/*void OnTrade() {
   m_bot.risk.Update(true);
}*/

//+------------------------------------------------------------------+
//| OnDeinit                                                          |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
   EventKillTimer();
   ArrayFree(g_posicoes);

   if(g_atrHandleLTF != INVALID_HANDLE) IndicatorRelease(g_atrHandleLTF);
   if(g_atrHandleHTF != INVALID_HANDLE) IndicatorRelease(g_atrHandleHTF);
   if(CheckPointer(m_bot) == POINTER_DYNAMIC) delete m_bot;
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

         ultimo_aberto = TimeCurrent();
         maximo_abertos++;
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

//+------------------------------------------------------------------+
//| ATR helper                                                        |
//+------------------------------------------------------------------+
double GetATR(int handle, int shift = 1)
{
   double buf[];
   if(CopyBuffer(handle, 0, shift, 1, buf) <= 0) return 0.0;
   return buf[0];
}

//+------------------------------------------------------------------+
//| Coleta swings (topos/fundos) do timeframe                        |
//+------------------------------------------------------------------+
int CollectSwings(ENUM_TIMEFRAMES tf, int barsToScan, int lookback, SwingPoint &out[])
{
   ArrayResize(out, 0);
   MqlRates rates[];
   ArraySetAsSeries(rates, true);
   int copied = CopyRates(m_bot.m_nomeAtivo, tf, 0, barsToScan, rates);
   if(copied <= 2*lookback + 2) return 0;

   for(int i = lookback; i < copied - lookback; i++)
   {
      // Topo: high[i] maior que vizinhos
      bool isHigh = true;
      bool isLow  = true;
      for(int j = 1; j <= lookback; j++)
      {
         if(rates[i].high <= rates[i+j].high || rates[i].high <= rates[i-j].high) isHigh = false;
         if(rates[i].low  >= rates[i+j].low  || rates[i].low  >= rates[i-j].low ) isLow  = false;
      }
      if(isHigh)
      {
         SwingPoint sp;
         sp.time   = rates[i].time;
         sp.price  = rates[i].high;
         sp.shift  = i;
         sp.isHigh = true;
         int n = ArraySize(out); ArrayResize(out, n+1); out[n] = sp;
      }
      if(isLow)
      {
         SwingPoint sp;
         sp.time   = rates[i].time;
         sp.price  = rates[i].low;
         sp.shift  = i;
         sp.isHigh = false;
         int n = ArraySize(out); ArrayResize(out, n+1); out[n] = sp;
      }
   }
   return ArraySize(out);
}

//+------------------------------------------------------------------+
//| Detecta Order Block valido (HTF)                                 |
//| - Bullish OB: ultima vela de baixa antes de impulsao de alta     |
//|   que rompe topo anterior, deixando FVG.                         |
//| - Bearish OB: simetrico                                           |
//+------------------------------------------------------------------+
bool DetectOrderBlock(ENUM_TIMEFRAMES tf, int barsToScan, OrderBlock &ob)
{
   ob.valid = false;
   MqlRates rates[];
   ArraySetAsSeries(rates, true);
   int copied = CopyRates(m_bot.m_nomeAtivo, tf, 0, barsToScan, rates);
   if(copied < 30) return false;

   double atr = GetATR((tf == InpHTF) ? g_atrHandleHTF : g_atrHandleLTF, 1);
   if(atr <= 0) return false;

   SwingPoint swings[];
   CollectSwings(tf, barsToScan, InpSwingLookback, swings);
   int sCount = ArraySize(swings);
   if(sCount < 4) return false;

   // Varre da barra mais recente para tras procurando impulsao
   for(int i = 2; i < copied - 5; i++)
   {
      if(i > InpMaxOB_AgeBars) break;

      double bodyImpulse = MathAbs(rates[i].close - rates[i].open);
      bool   isBullImp   = rates[i].close > rates[i].open;
      bool   isBearImp   = rates[i].close < rates[i].open;
      bool   strong      = (bodyImpulse >= atr * InpImpulseFactor);
      if(!strong) continue;

      // FVG: gap entre rates[i+1].high e rates[i-1].low (bull) ou inverso (bear)
      bool fvgBull = (rates[i-1].low  > rates[i+1].high);
      bool fvgBear = (rates[i-1].high < rates[i+1].low);

      if(isBullImp)
      {
         // Procura ultima vela de baixa antes (rates[i+1] ou anterior)
         for(int k = i+1; k < MathMin(i+6, copied-1); k++)
         {
            if(rates[k].close < rates[k].open) // vela de baixa
            {
               // Verifica se a impulsao quebrou topo anterior
               double brokenHigh = 0.0;
               bool   bos = false;
               for(int s = 0; s < sCount; s++)
               {
                  if(swings[s].isHigh && swings[s].shift > i && swings[s].shift < i+30)
                  {
                     if(rates[i].high > swings[s].price)
                     {
                        bos = true;
                        brokenHigh = swings[s].price;
                        break;
                     }
                  }
               }

               // Liquidez: existem topos duplos/triplos antes do toque (varejo)
               bool liq = HasLiquiditySweepBelow(rates, copied, k, true);

               bool ok = true;
               if(InpRequireFVG       && !fvgBull) ok = false;
               if(InpRequireBOS       && !bos)     ok = false;
               if(InpRequireLiquidity && !liq)     ok = false;

               if(ok)
               {
                  ob.valid           = true;
                  ob.bullish         = true;
                  ob.high            = rates[k].high;
                  ob.low             = rates[k].low;
                  ob.time            = rates[k].time;
                  ob.shift           = k;
                  ob.hasFVG          = fvgBull;
                  ob.hasBOS          = bos;
                  ob.hasLiquidity    = liq;
                  ob.liquidityLevel  = FindOppositeLiquidity(swings, sCount, true, rates[k].high);
                  return true;
               }
               break;
            }
         }
      }
      else if(isBearImp)
      {
         for(int k = i+1; k < MathMin(i+6, copied-1); k++)
         {
            if(rates[k].close > rates[k].open) // vela de alta
            {
               double brokenLow = 0.0;
               bool   bos = false;
               for(int s = 0; s < sCount; s++)
               {
                  if(!swings[s].isHigh && swings[s].shift > i && swings[s].shift < i+30)
                  {
                     if(rates[i].low < swings[s].price)
                     {
                        bos = true;
                        brokenLow = swings[s].price;
                        break;
                     }
                  }
               }

               bool liq = HasLiquiditySweepBelow(rates, copied, k, false);

               bool ok = true;
               if(InpRequireFVG       && !fvgBear) ok = false;
               if(InpRequireBOS       && !bos)     ok = false;
               if(InpRequireLiquidity && !liq)     ok = false;

               if(ok)
               {
                  ob.valid           = true;
                  ob.bullish         = false;
                  ob.high            = rates[k].high;
                  ob.low             = rates[k].low;
                  ob.time            = rates[k].time;
                  ob.shift           = k;
                  ob.hasFVG          = fvgBear;
                  ob.hasBOS          = bos;
                  ob.hasLiquidity    = liq;
                  ob.liquidityLevel  = FindOppositeLiquidity(swings, sCount, false, rates[k].low);
                  return true;
               }
               break;
            }
         }
      }
   }
   return false;
}

//+------------------------------------------------------------------+
//| Detecta captura de liquidez de varejo (topos/fundos duplos)      |
//+------------------------------------------------------------------+
bool HasLiquiditySweepBelow(MqlRates &rates[], int total, int idx, bool bullishContext)
{
   // bullishContext = true  -> procurar fundos duplos/triplos antes do OB
   // bullishContext = false -> procurar topos duplos/triplos antes do OB
   double tol = GetATR(g_atrHandleHTF, 1) * 0.3;
   int matches = 0;
   double ref = bullishContext ? rates[idx].low : rates[idx].high;

   for(int i = idx+1; i < MathMin(idx+30, total-1); i++)
   {
      if(bullishContext)
      {
         if(MathAbs(rates[i].low - ref) <= tol) matches++;
      }
      else
      {
         if(MathAbs(rates[i].high - ref) <= tol) matches++;
      }
      if(matches >= 1) return true;
   }
   return false;
}

//+------------------------------------------------------------------+
//| Procura liquidez oposta (alvo TP institucional)                  |
//+------------------------------------------------------------------+
double FindOppositeLiquidity(SwingPoint &swings[], int sCount, bool bullish, double refPrice)
{
   double best = 0.0;
   for(int i = 0; i < sCount; i++)
   {
      if(bullish && swings[i].isHigh && swings[i].price > refPrice)
      {
         if(best == 0.0 || swings[i].price > best) best = swings[i].price;
      }
      else if(!bullish && !swings[i].isHigh && swings[i].price < refPrice)
      {
         if(best == 0.0 || swings[i].price < best) best = swings[i].price;
      }
   }
   return best;
}

//+------------------------------------------------------------------+
//| Verifica se preco mitigou (tocou) o OB                           |
//+------------------------------------------------------------------+
bool PriceMitigatedOB(const OrderBlock &ob)
{
   if(!ob.valid) return false;
   double price = (ob.bullish) ? SymbolInfoDouble(m_bot.m_nomeAtivo, SYMBOL_BID)
                               : SymbolInfoDouble(m_bot.m_nomeAtivo, SYMBOL_ASK);
   double tol = InpMitigationToleranceP * g_pointSize;

   if(ob.bullish)
   {
      // tocou se bid <= high do OB (entrou na zona)
      return (price <= ob.high + tol && price >= ob.low - tol);
   }
   else
   {
      return (price >= ob.low - tol && price <= ob.high + tol);
   }
}

//+------------------------------------------------------------------+
//| Detecta ChoCh (Change of Character) no LTF                       |
//| Para compra: depois do toque no OB de HTF, identifica ultimo     |
//| fundo no LTF e verifica se o preco rompe o ultimo topo do LTF    |
//| (mudanca de carater de baixa para alta).                         |
//+------------------------------------------------------------------+
bool DetectChoChLTF(bool wantBullish, double &chochLevel, double &structureLow, double &structureHigh)
{
   chochLevel    = 0.0;
   structureLow  = 0.0;
   structureHigh = 0.0;

   SwingPoint swings[];
   CollectSwings(m_bot.m_intervalo_tempo_grafico, InpLTF_BarsScan, InpSwingLookback, swings);
   int sCount = ArraySize(swings);
   if(sCount < 4) return false;

   // Pegamos os ultimos swings (mais recentes)
   // Estrategia: para BUY, achar ultimo topo (LH) e verificar se preco rompeu acima
   double lastClose = iClose(m_bot.m_nomeAtivo, m_bot.m_intervalo_tempo_grafico, 1);

   if(wantBullish)
   {
      // Procura ultimo topo recente
      double lastHigh = 0.0; double lastLow = 0.0;
      datetime lastHighT = 0; datetime lastLowT = 0;
      for(int i = 0; i < sCount; i++)
      {
         if(swings[i].isHigh)
         {
            if(swings[i].time > lastHighT) { lastHigh = swings[i].price; lastHighT = swings[i].time; }
         }
         else
         {
            if(swings[i].time > lastLowT)  { lastLow  = swings[i].price; lastLowT  = swings[i].time; }
         }
      }
      if(lastHigh == 0.0 || lastLow == 0.0) return false;

      // ChoCh bullish: preco rompeu o ultimo topo (anterior ao fundo)
      // Aproximacao: lastClose > lastHigh
      if(lastClose > lastHigh)
      {
         chochLevel    = lastHigh;
         structureLow  = lastLow;
         structureHigh = lastHigh;
         return true;
      }
   }
   else
   {
      double lastHigh = 0.0; double lastLow = 0.0;
      datetime lastHighT = 0; datetime lastLowT = 0;
      for(int i = 0; i < sCount; i++)
      {
         if(swings[i].isHigh)
         {
            if(swings[i].time > lastHighT) { lastHigh = swings[i].price; lastHighT = swings[i].time; }
         }
         else
         {
            if(swings[i].time > lastLowT)  { lastLow  = swings[i].price; lastLowT  = swings[i].time; }
         }
      }
      if(lastHigh == 0.0 || lastLow == 0.0) return false;

      if(lastClose < lastLow)
      {
         chochLevel    = lastLow;
         structureLow  = lastLow;
         structureHigh = lastHigh;
         return true;
      }
   }
   return false;
}

//+------------------------------------------------------------------+
//| Reteste da nova estrutura LTF (zona de entrada)                  |
//+------------------------------------------------------------------+
bool LTF_Retest(bool isBuy, double chochLevel)
{
   double price = (isBuy) ? SymbolInfoDouble(m_bot.m_nomeAtivo, SYMBOL_ASK)
                          : SymbolInfoDouble(m_bot.m_nomeAtivo, SYMBOL_BID);
   double atr = GetATR(g_atrHandleLTF, 1);
   double tol = MathMax(atr * 0.5, 50 * g_pointSize);

   if(isBuy)  return (price <= chochLevel + tol && price >= chochLevel - tol);
   else       return (price >= chochLevel - tol && price <= chochLevel + tol);
}

//+------------------------------------------------------------------+
//| Calcula SL e TP                                                   |
//+------------------------------------------------------------------+
void CalcStops(bool isBuy, double entry, double structureLow, double structureHigh,
               double liquidityTarget, double &sl, double &tp)
{
   double buf = InpSL_BufferPoints * g_pointSize;
   if(isBuy)
   {
      sl = structureLow - buf;
      double risk = entry - sl;
      double tpRR = entry + risk * InpRR_TakeProfit;
      tp = tpRR;
      if(InpUseLiquidityTP && liquidityTarget > entry && liquidityTarget > tpRR)
         tp = liquidityTarget;
   }
   else
   {
      sl = structureHigh + buf;
      double risk = sl - entry;
      double tpRR = entry - risk * InpRR_TakeProfit;
      tp = tpRR;
      if(InpUseLiquidityTP && liquidityTarget > 0 && liquidityTarget < entry && liquidityTarget < tpRR)
         tp = liquidityTarget;
   }
}

//+------------------------------------------------------------------+
//| Verifica nova barra                                              |
//+------------------------------------------------------------------+
bool IsNewBar(ENUM_TIMEFRAMES tf, datetime &lastTime)
{
   datetime t[];
   if(CopyTime(_Symbol, tf, 0, 1, t) <= 0) return false;
   if(t[0] != lastTime)
   {
      lastTime = t[0];
      return true;
   }
   return false;
}

//+------------------------------------------------------------------+
//| Tenta abrir operacao seguindo o fluxo SMC                        |
//+------------------------------------------------------------------+
void TryOpenTrade()
{
   if(m_bot.numPosicao() > 1 && maximo_abertos >= inp_maximo_abertos) return;

   //--- v8: filtro de horario de entrada (so bloqueia NOVAS entradas; posicoes abertas seguem geridas)
   if(InpFiltroHorario && InpHoraBloqueioFim > InpHoraBloqueioInicio)
   {
      MqlDateTime st;
      TimeToStruct(TimeCurrent(), st);
      if(st.hour >= InpHoraBloqueioInicio && st.hour < InpHoraBloqueioFim) return;
   }

   // PASSO 1: contexto - OB valido em HTF
   if(IsNewBar(InpHTF, g_lastBarTimeHTF) || !g_HTF_OB.valid)
   {
      OrderBlock ob;
      if(DetectOrderBlock(InpHTF, InpHTF_BarsScan, ob))
      {
         g_HTF_OB = ob;
         g_HTF_OB_Mitigated = false;
         PrintFormat("[HTF OB] %s | high=%.2f low=%.2f FVG=%d BOS=%d LIQ=%d alvoLiq=%.2f",
                     ob.bullish ? "BULL" : "BEAR", ob.high, ob.low,
                     ob.hasFVG, ob.hasBOS, ob.hasLiquidity, ob.liquidityLevel);
      }
   }
   if(!g_HTF_OB.valid) return;

   // PASSO 2: mitigacao - preco voltou ao OB
   if(!g_HTF_OB_Mitigated)
   {
      if(PriceMitigatedOB(g_HTF_OB))
      {
         g_HTF_OB_Mitigated = true;
         PrintFormat("[MITIGACAO] preco entrou na zona do OB de HTF.");
      }
   }
   if(!g_HTF_OB_Mitigated) return;

   // PASSO 3: ChoCh no LTF a favor da zona de HTF
   double chochLevel = 0.0, sLow = 0.0, sHigh = 0.0;
   bool chochOK = DetectChoChLTF(g_HTF_OB.bullish, chochLevel, sLow, sHigh);
   if(!chochOK) return;

   // PASSO 4: reteste da nova estrutura no LTF
   if(!LTF_Retest(g_HTF_OB.bullish, chochLevel)) return;

   // ENTRADA
   double entry = (g_HTF_OB.bullish) ? m_bot.venda()
                                     : m_bot.compra();
   double sl = 0.0, tp = 0.0;
   CalcStops(g_HTF_OB.bullish, entry, sLow, sHigh, g_HTF_OB.liquidityLevel, sl, tp);

   m_bot.cancelaTodasOrdens();

   bool sent = false;
   if(g_HTF_OB.bullish)
      sent = m_bot.novaCompra(entry - InpBuyEntry, m_bot.m_qtd_contratos, sl, tp, "SMC BUY");
   else
      sent = m_bot.novaVenda(entry +  InpSellEntry, m_bot.m_qtd_contratos, sl, tp, "SMC SELL");

   if(sent)
   {
      // alvo do 1o BOS (para acionar BE) = topo/fundo da estrutura LTF
      g_firstBOS_Level = (g_HTF_OB.bullish) ? sHigh : sLow;
      g_beAlreadyMoved = false;
      PrintFormat("[ORDEM] %s entry=%.2f SL=%.2f TP=%.2f BOS_BE=%.2f",
                  g_HTF_OB.bullish ? "BUY" : "SELL", entry, sl, tp, g_firstBOS_Level);
      // Invalida OB para nao reentrar antes de novo contexto
      g_HTF_OB.valid = false;
      g_HTF_OB_Mitigated = false;
   }
   else
   {
      PrintFormat("[ERRO ORDEM] %d - %s", m_bot.m_trade.ResultRetcode(), m_bot.m_trade.ResultRetcodeDescription());
   }
}

//+------------------------------------------------------------------+
//| v10/v11: dia em que o BASE passou para o contrato atual. Usa a   |
//| propria regra de troca do BASE (m_bot.CalcularAtivoWIN: 1 dia    |
//| util antes do vencimento): volta dia a dia ate o contrato mudar. |
//| Calculado 1x por dia.                                            |
//+------------------------------------------------------------------+
datetime InicioContratoBASE(datetime agora, string &contrato)
{
   datetime hoje = agora - agora % 86400;
   if(hoje == g_rolagemCalcDia)
   {
      contrato = g_rolagemContrato;
      return g_rolagemInicio;
   }
   contrato = m_bot.CalcularAtivoWIN(hoje);
   datetime inicio = 0;
   for(datetime d = hoje; d > hoje - 100 * 86400; d -= 86400)
   {
      if(m_bot.CalcularAtivoWIN(d - 86400) != contrato) { inicio = d; break; }
   }
   g_rolagemCalcDia  = hoje;
   g_rolagemContrato = contrato;
   g_rolagemInicio   = inicio;
   return inicio;
}

//+------------------------------------------------------------------+
//| v10/v11: bloqueia entradas desde o dia em que o BASE troca de    |
//| contrato ate existirem barras do HTF suficientes so desse        |
//| contrato. Antes disso o OB/swings/alvo saem do historico de antes |
//| da troca.                                                        |
//+------------------------------------------------------------------+
bool BloqueioPosRolagem(datetime agora)
{
   if(!InpBloqueioRolagem) return false;

   string contrato = "";
   datetime inicio = InicioContratoBASE(agora, contrato);
   if(inicio == 0) return false;

   int necessarias = (InpBarrasBloqueioRolagem > 0) ? InpBarrasBloqueioRolagem : InpHTF_BarsScan;
   int desde = Bars(m_bot.m_nomeAtivo, InpHTF, inicio, agora);
   bool bloqueia = (desde < necessarias);

   datetime dia = agora - agora % 86400;
   if(bloqueia && dia != g_rolagemAvisoDia)
   {
      g_rolagemAvisoDia = dia;
      PrintFormat("[ROLAGEM %s] entradas bloqueadas: %d de %d barras %s desde a troca do BASE para %s em %s",
                  ROMEO_TAG, desde, necessarias, EnumToString(InpHTF), contrato, TimeToString(inicio, TIME_DATE));
   }
   if(!bloqueia && g_rolagemBloqueado)
      PrintFormat("[ROLAGEM %s] entradas liberadas: %d barras %s desde a troca para %s", ROMEO_TAG, desde, EnumToString(InpHTF), contrato);
   g_rolagemBloqueado = bloqueia;
   return bloqueia;
}

//+------------------------------------------------------------------+
//| Timer: troca do contrato WIN mesmo sem tick (calculaContratos    |
//| desligado, mercado fechado ou contrato vencido)                  |
//+------------------------------------------------------------------+
void OnTimer() {
   if(m_bot.m_nomeAtivo_original == "WIN") m_bot.AtualizaAtivoWINGrafico();
}

//+------------------------------------------------------------------+
//| OnTick                                                            |
//+------------------------------------------------------------------+
void OnTick()
{
   datetime time = TimeCurrent();

   if(calculaContratos) m_bot.onTick();
   
   ApplyTrailingStop(m_bot.m_nomeAtivo);

   if(!m_bot.novoCandle()){
      return;
   }
   
   MqlRates rates[];
   
   if(CopyRates(m_bot.m_nomeAtivo, m_bot.m_intervalo_tempo_grafico, 1, 2, rates) < 2) {
      Print("Não foi possível obter os dados dos candles.");
   }

   m_bot.configuraInfoCalculoContratosPorPerdaMaxima(
      calculaContratos,
      maximoContratos,
      0,
      0,
      0,
      rates[0]
   );
   
   if(time > retornaData(termino)) {
      m_bot.cancelaTodasOrdens();
      m_bot.fechaTodasPosicoes(rates[0]);
      return;
   }   
   
   breakMaxLoss = BreakMaxLoss(rates[0].time);
   if(breakMaxLoss) {
      m_bot.cancelaTodasOrdens();
      return;
   }

   //--- v10/v11: sem entradas enquanto o historico do HTF ainda tem barras do contrato anterior
   if(BloqueioPosRolagem(time)) {
      m_bot.cancelaTodasOrdens();
      return;
   }

   TryOpenTrade();
   
   breakMaxLoss = BreakMaxLoss(rates[0].time);
   if(breakMaxLoss) {
      m_bot.cancelaTodasOrdens();
   }   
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
         
         if(profit > 20) {
            if(g_posicoes[idx].ultmMax > 0) {
               if(profit <= 50 && g_posicoes[idx].ultmMax - profit >= 200) {
                  m_bot.m_trade.PositionClose(ticket);
                  continue;
               } else if (profit <= 200 && g_posicoes[idx].ultmMax - profit >= 500) {
                  m_bot.m_trade.PositionClose(ticket);
                  continue;
               } else if (profit <= 500 && g_posicoes[idx].ultmMax - profit >= 750) {
                  m_bot.m_trade.PositionClose(ticket);
                  continue;
               } else if (profit <= 750 && g_posicoes[idx].ultmMax - profit >= 1100) {
                  m_bot.m_trade.PositionClose(ticket);
                  continue;
               } else if (profit <= 1100 && g_posicoes[idx].ultmMax - profit >= 1500) {
                  m_bot.m_trade.PositionClose(ticket);
                  continue;
               } else if (profit <= 1500 && g_posicoes[idx].ultmMax - profit >= 2000) {
                  m_bot.m_trade.PositionClose(ticket);
                  continue;
               } else if (profit <= 2000 && g_posicoes[idx].ultmMax - profit >= 2500) {
                  m_bot.m_trade.PositionClose(ticket);
                  continue;
               } else if (profit <= 2500 && g_posicoes[idx].ultmMax - profit >= 3000) {
                  m_bot.m_trade.PositionClose(ticket);
                  continue;
               } else if (profit <= 3000 && g_posicoes[idx].ultmMax - profit >= 3500) {
                  m_bot.m_trade.PositionClose(ticket);
                  continue;
               } else if (profit <= 3500 && g_posicoes[idx].ultmMax - profit >= 4000) {
                  m_bot.m_trade.PositionClose(ticket);
                  continue;
               }
            } else {
               if(MathAbs(g_posicoes[idx].ultmMax - profit) >= 100) {
                  m_bot.m_trade.PositionClose(ticket);
                  continue;
               }
            }
            
            if(profit > g_posicoes[idx].ultmMax || (g_posicoes[idx].ultmMax>0 && profit<0)) {
               g_posicoes[idx].ultmMax = profit;
            }
            
            continue;  
         } else if(g_posicoes[idx].ultmMax < 0 || (profit < 0 && g_posicoes[idx].ultmMax > profit)) {
            bool proc = false;
            
            if(g_posicoes[idx].ultmMax - profit >= 200) {
               newSL = currentSL + 50;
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
               if(profit <= 50 && g_posicoes[idx].ultmMax - profit >= 150) {
                  m_bot.m_trade.PositionClose(ticket);
                  continue;
               } else if (profit <= 150 && g_posicoes[idx].ultmMax - profit >= 500) {
                  m_bot.m_trade.PositionClose(ticket);
                  continue;
               } else if (profit <= 500 && g_posicoes[idx].ultmMax - profit >= 750) {
                  m_bot.m_trade.PositionClose(ticket);
                  continue;
               } else if (profit <= 750 && g_posicoes[idx].ultmMax - profit >= 1100) {
                  m_bot.m_trade.PositionClose(ticket);
                  continue;
               } else if (profit <= 1100 && g_posicoes[idx].ultmMax - profit >= 1500) {
                  m_bot.m_trade.PositionClose(ticket);
                  continue;
               } else if (profit <= 1500 && g_posicoes[idx].ultmMax - profit >= 2000) {
                  m_bot.m_trade.PositionClose(ticket);
                  continue;
               } else if (profit <= 2000 && g_posicoes[idx].ultmMax - profit >= 2500) {
                  m_bot.m_trade.PositionClose(ticket);
                  continue;
               } else if (profit <= 2500 && g_posicoes[idx].ultmMax - profit >= 3000) {
                  m_bot.m_trade.PositionClose(ticket);
                  continue;
               } else if (profit <= 3000 && g_posicoes[idx].ultmMax - profit >= 3500) {
                  m_bot.m_trade.PositionClose(ticket);
                  continue;
               } else if (profit <= 3500 && g_posicoes[idx].ultmMax - profit >= 4000) {
                  m_bot.m_trade.PositionClose(ticket);
                  continue;
               }
            } else {
               if(MathAbs(g_posicoes[idx].ultmMax - profit) >= 100) {
                  m_bot.m_trade.PositionClose(ticket);
                  continue;
               }
            }
            
            if(profit > g_posicoes[idx].ultmMax || (g_posicoes[idx].ultmMax>0 && profit<0)) {
               g_posicoes[idx].ultmMax = profit;
            }
            
            continue;
         } else if(g_posicoes[idx].ultmMax < 0 || (profit < 0 && g_posicoes[idx].ultmMax > profit)) {
            bool proc = false;
            
            if(g_posicoes[idx].ultmMax - profit >= 200) {
               newSL = currentSL - 50;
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

      if(!m_bot.m_trade.PositionModify(ticket, newSL, currentTP)) {
         Print("[" + m_bot.m_magic_number + "] - [Trailing] Erro ao mover SL: ", m_bot.m_trade.ResultRetcode());
         m_bot.m_trade.PositionClose(ticket);
      } else {
         PrintFormat("[" + m_bot.m_magic_number + "] - [Trailing] #%d SL movido %.0f -> %.0f (step=%.0f pts, lucro=%.0f pts / %.0f%% TP)",
                     ticket, currentSL, newSL, 0, profit, profit / tpDist * 100.0);
         g_posicoes[idx].ultmTP = ultmTp;
      }
   }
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

      //--- v8: considera apenas deals DESTE robo (antes somava o ganho de outros EAs da conta)
      if(HistoryDealGetInteger(ticket, DEAL_MAGIC) != m_bot.m_magic_number) continue;
      if(HistoryDealGetString(ticket, DEAL_SYMBOL) != m_bot.m_nomeAtivo) continue;

      double deal = HistoryDealGetDouble(ticket, DEAL_PROFIT) +
                      HistoryDealGetDouble(ticket, DEAL_COMMISSION) +
                      HistoryDealGetDouble(ticket, DEAL_SWAP);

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
      //--- v8: apenas posicoes DESTE robo
      if(PositionGetInteger(POSITION_MAGIC) != m_bot.m_magic_number) continue;
      if(PositionGetString(POSITION_SYMBOL) != m_bot.m_nomeAtivo) continue;

      double deal = 0;

      if(PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY) deal = (PositionGetDouble(POSITION_PRICE_CURRENT) - PositionGetDouble(POSITION_PRICE_OPEN)) * m_bot.m_to_currency;
      else if(PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_SELL) deal = (PositionGetDouble(POSITION_PRICE_OPEN) - PositionGetDouble(POSITION_PRICE_CURRENT)) * m_bot.m_to_currency;
      
      p += deal;
   }   
   
   bool maximoGanho = p >= MathAbs(ganho_maximo_diario)*(m_bot.m_qtd_contratos>1?m_bot.m_qtd_contratos/2:1);
   bool maximoPerda = profit <= -1*MathAbs(perda_maxima_diaria)*(m_bot.m_qtd_contratos>1?m_bot.m_qtd_contratos/2:1);

   bool result = false;

   if(ganho_maximo_diario > 0 && maximoGanho){
      result = result || maximoGanho;
   }
   
   if(perda_maxima_diaria > 0 && maximoPerda){
      result = result || maximoPerda;
   }
   
   if(inp_maximo_abertos > 0 && maximo_abertos >= inp_maximo_abertos) {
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