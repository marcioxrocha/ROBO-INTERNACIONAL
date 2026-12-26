//+------------------------------------------------------------------+
//| ALLIGATOR v1 - Williams Alligator 21/13/8 (8/5/3)                |
//| Fonte: youtube.com/watch?v=QvjkNusQsSk (GeekOnDaily, BTCUSD M1)  |
//|                                                                  |
//| Compra: fechamento cruza a linha azul para cima E a verde cruza  |
//| a vermelha para cima. Venda: o contrario. Decide so na abertura  |
//| de cada barra, com barras fechadas. SL e TP ficam no servidor.   |
//| O stop loss NAO esta no video: foi acrescentado aqui.            |
//+------------------------------------------------------------------+
#property version   "1.00"
#property strict

#include "..\BASE\alligator.execucao.mqh"
#include "..\BASE\alligator.risco.mqh"

enum ENUM_CRUZAMENTO
{
   CRUZ_PROJETADO, // Ponta projetada das linhas (como no video)
   CRUZ_EXIBIDO    // Linhas em cima do candle (mais tarde)
};
enum ENUM_SAIDA
{
   SAIDA_VERMELHA, // Verde cruza a vermelha de volta (operacoes ao vivo)
   SAIDA_VERDE,    // Fechamento cruza a linha verde (regra explicada)
   SAIDA_SO_ALVO   // So stop loss e take profit
};
enum ENUM_ALVO
{
   ALVO_SWING,  // Topo/fundo recente (suporte/resistencia, como no video)
   ALVO_ATR,    // Multiplo do ATR
   ALVO_NENHUM  // Sem take profit
};
enum ENUM_DIRECAO
{
   DIR_AMBAS,  // Compra e venda
   DIR_COMPRA, // So compra
   DIR_VENDA   // So venda
};

input group "Geral"
input ENUM_TIMEFRAMES InpTempo         = PERIOD_CURRENT; // Tempo grafico da estrategia (current = o do grafico)
input ulong           InpMagic         = 20261224;       // Numero magico
input ENUM_DIRECAO    InpDirecao       = DIR_AMBAS;      // Direcao das operacoes

input group "Alligator"
input int             InpAzulPeriodo   = 21;             // Azul (mandibula): periodo
input int             InpAzulDesloc    = 8;              // Azul (mandibula): deslocamento
input int             InpVermPeriodo   = 13;             // Vermelha (dentes): periodo
input int             InpVermDesloc    = 5;              // Vermelha (dentes): deslocamento
input int             InpVerdePeriodo  = 8;              // Verde (labios): periodo
input int             InpVerdeDesloc   = 3;              // Verde (labios): deslocamento

input group "Entrada"
input ENUM_CRUZAMENTO InpCruzamento    = CRUZ_PROJETADO; // Onde ler o cruzamento verde/vermelha
input int             InpJanela        = 5;              // Barras de tolerancia entre os dois cruzamentos
input bool            InpReentrada     = false;          // Reentrar quando o preco toca a verde e e rejeitado
input int             InpMaxPosicoes   = 1;              // Maximo de posicoes abertas ao mesmo tempo
input double          InpSpreadMaxAtr  = 0.0;            // Spread maximo em ATR (0 = sem filtro)

input group "Saida"
input ENUM_SAIDA      InpSaida         = SAIDA_VERMELHA; // Saida pelo indicador
input ENUM_ALVO       InpAlvo          = ALVO_SWING;     // Tipo de take profit
input int             InpSwingBarras   = 60;             // Topo/fundo: barras para tras
input double          InpAlvoMinAtr    = 1.0;            // Topo/fundo: distancia minima em ATR (mais perto usa o multiplo)
input double          InpAlvoAtr       = 3.0;            // Take profit em ATR
input double          InpStopAtr       = 2.0;            // Stop loss em ATR (nao existe no video)
input int             InpAtrPeriodo    = 14;             // Periodo do ATR

input group "Lote"
input double          InpRiscoPct      = 1.0;            // Risco por operacao (% do patrimonio)
input double          InpLoteFixo      = 0.0;            // Lote fixo (0 = usa o risco)

CAlligatorExecucao g_exec;
int      g_hAzul = INVALID_HANDLE, g_hVerm = INVALID_HANDLE, g_hVerde = INVALID_HANDLE, g_hAtr = INVALID_HANDLE;
datetime g_barra = 0;
bool     g_log = true;
double   g_azul[], g_verm[], g_verde[];   // medias SEM deslocamento; indice = barra (0 = em formacao)
MqlRates g_r[];

bool Valida(const bool ok, const string msg)
{
   if(!ok) Print("ALLIGATOR parametro invalido: ", msg);
   return ok;
}

int OnInit()
{
   if(AccountInfoInteger(ACCOUNT_MARGIN_MODE) != ACCOUNT_MARGIN_MODE_RETAIL_HEDGING)
   {
      Print("ALLIGATOR: a conta precisa ser hedging");
      return INIT_FAILED;
   }
   if(!Valida(InpVerdePeriodo >= 1 && InpVerdePeriodo < InpVermPeriodo && InpVermPeriodo < InpAzulPeriodo, "periodos devem ser verde < vermelha < azul") ||
      !Valida(InpVerdeDesloc >= 0 && InpVerdeDesloc <= InpVermDesloc && InpAzulDesloc >= 0, "deslocamentos devem ser >= 0 e verde <= vermelha") ||
      !Valida(InpJanela >= 1, "Barras de tolerancia deve ser >= 1") ||
      !Valida(InpMaxPosicoes >= 1, "Maximo de posicoes deve ser >= 1") ||
      !Valida(InpStopAtr > 0, "Stop loss em ATR deve ser > 0") ||
      !Valida(InpAlvoAtr > 0, "Take profit em ATR deve ser > 0") ||
      !Valida(InpAlvoMinAtr >= 0 && InpSpreadMaxAtr >= 0, "distancia minima e spread maximo devem ser >= 0") ||
      !Valida(InpSwingBarras >= 2 && InpAtrPeriodo >= 1, "barras do topo/fundo >= 2 e periodo do ATR >= 1") ||
      !Valida(InpLoteFixo >= 0 && (InpLoteFixo > 0 || (InpRiscoPct > 0 && InpRiscoPct <= 100)), "risco deve ficar entre 0 e 100, ou lote fixo > 0"))
      return INIT_PARAMETERS_INCORRECT;

   //--- medias com deslocamento 0: o deslocamento e aplicado por indice, sem depender do CopyBuffer
   g_hAzul  = iMA(_Symbol, InpTempo, InpAzulPeriodo, 0, MODE_SMMA, PRICE_MEDIAN);
   g_hVerm  = iMA(_Symbol, InpTempo, InpVermPeriodo, 0, MODE_SMMA, PRICE_MEDIAN);
   g_hVerde = iMA(_Symbol, InpTempo, InpVerdePeriodo, 0, MODE_SMMA, PRICE_MEDIAN);
   g_hAtr   = iATR(_Symbol, InpTempo, InpAtrPeriodo);
   if(g_hAzul == INVALID_HANDLE || g_hVerm == INVALID_HANDLE || g_hVerde == INVALID_HANDLE || g_hAtr == INVALID_HANDLE)
   {
      Print("ALLIGATOR: falha ao criar indicadores, erro ", GetLastError());
      return INIT_FAILED;
   }
   ArraySetAsSeries(g_azul, true);
   ArraySetAsSeries(g_verm, true);
   ArraySetAsSeries(g_verde, true);
   ArraySetAsSeries(g_r, true);
   g_log = !MQLInfoInteger(MQL_OPTIMIZATION);
   g_exec.Init(InpMagic, _Symbol);
   g_exec.SetLog(g_log);
   g_barra = iTime(_Symbol, InpTempo, 0);   // espera a proxima barra; nao entra em sinal velho
   return INIT_SUCCEEDED;
}

void OnDeinit(const int reason)
{
   IndicatorRelease(g_hAzul);
   IndicatorRelease(g_hVerm);
   IndicatorRelease(g_hVerde);
   IndicatorRelease(g_hAtr);
}

//--- linha azul como aparece no grafico em cima da barra i
double Azul(const int i)  { return g_azul[i + InpAzulDesloc]; }
double Verde(const int i) { return g_verde[i + InpVerdeDesloc]; }

//--- verde menos vermelha na barra i. Projetado: no ultimo ponto desenhado da verde (a direita do candle),
//--- onde a vermelha ja foi calculada (desloc. vermelha - desloc. verde) barras antes.
double Boca(const int i)
{
   if(InpCruzamento == CRUZ_PROJETADO) return g_verde[i] - g_verm[i + InpVermDesloc - InpVerdeDesloc];
   return g_verde[i + InpVerdeDesloc] - g_verm[i + InpVermDesloc];
}

//--- os dois cruzamentos na direcao, ambos nas ultimas InpJanela barras, e ainda validos na barra i
bool Completo(const int dir, const int i)
{
   if(dir * (g_r[i].close - Azul(i)) <= 0 || dir * Boca(i) <= 0) return false;
   if(InpSaida == SAIDA_VERDE && dir * (g_r[i].close - Verde(i)) <= 0) return false;   // sairia na barra seguinte
   bool preco = false, linhas = false;
   for(int k = i; k < i + InpJanela; k++)
   {
      if(dir * (g_r[k + 1].close - Azul(k + 1)) <= 0) preco = true;
      if(dir * Boca(k + 1) <= 0) linhas = true;
   }
   return preco && linhas;
}

//--- tendencia formada (verde, vermelha e azul em ordem), barra toca a verde e fecha do lado da tendencia
bool Rejeicao(const int dir)
{
   double verde = Verde(1), verm = g_verm[1 + InpVermDesloc];
   if(dir * (verde - verm) <= 0 || dir * (verm - Azul(1)) <= 0 || dir * Boca(1) <= 0) return false;
   double extremo = dir > 0 ? g_r[1].low : g_r[1].high;
   return dir * (extremo - verde) <= 0 && dir * (g_r[1].close - verde) > 0 && dir * (g_r[2].close - Verde(2)) > 0;
}

bool Carrega(double &atr)
{
   int n = MathMax(InpJanela + 4 + MathMax(InpAzulDesloc, InpVermDesloc), InpSwingBarras + 1);
   int minimo = n + InpAzulPeriodo * 5;
   if(Bars(_Symbol, InpTempo) < minimo) return false;
   double a[1];
   if(CopyRates(_Symbol, InpTempo, 0, n, g_r) != n || CopyBuffer(g_hAzul, 0, 0, n, g_azul) != n ||
      CopyBuffer(g_hVerm, 0, 0, n, g_verm) != n || CopyBuffer(g_hVerde, 0, 0, n, g_verde) != n ||
      CopyBuffer(g_hAtr, 0, 1, 1, a) != 1) return false;
   atr = a[0];
   return atr > 0 && atr != EMPTY_VALUE;
}

void Sai()
{
   if(InpSaida == SAIDA_SO_ALVO) return;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong tk = PositionGetTicket(i);
      if(tk == 0 || !g_exec.Minha()) continue;
      int dir = PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY ? 1 : -1;
      bool sai = InpSaida == SAIDA_VERMELHA ? dir * Boca(1) < 0 : dir * (g_r[1].close - Verde(1)) < 0;
      if(sai) g_exec.Fechar(tk, 0, InpSaida == SAIDA_VERMELHA ? "verde cruzou a vermelha" : "preco cruzou a verde");
   }
}

void Entra(const int dir, const double atr, const string motivoEntrada)
{
   MqlTick t;
   if(!SymbolInfoTick(_Symbol, t) || t.ask <= 0 || t.bid <= 0) return;
   if(InpSpreadMaxAtr > 0 && t.ask - t.bid > InpSpreadMaxAtr * atr) return;

   string motivo = "";
   double entrada = dir > 0 ? t.ask : t.bid;
   double minimo = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * _Point + (t.ask - t.bid);
   double sl = entrada - dir * MathMax(InpStopAtr * atr, minimo), tp = 0;
   if(InpAlvo != ALVO_NENHUM)
   {
      double dist = InpAlvoAtr * atr;
      if(InpAlvo == ALVO_SWING)
      {
         double nivel = dir > 0 ? g_r[1].high : g_r[1].low;
         for(int i = 2; i <= InpSwingBarras; i++) nivel = dir > 0 ? MathMax(nivel, g_r[i].high) : MathMin(nivel, g_r[i].low);
         double d = dir * (nivel - entrada);
         if(d > 0 && d >= InpAlvoMinAtr * atr) dist = d;
      }
      tp = CAlligatorExecucao::Ajusta(_Symbol, entrada + dir * MathMax(dist, minimo));
   }
   sl = CAlligatorExecucao::Ajusta(_Symbol, sl);

   double lote = 0;
   if(!CAlligatorExecucao::NegociacaoLiberada(_Symbol, dir, motivo) ||
      !CAlligatorRisco::Lote(_Symbol, dir, entrada, sl, InpLoteFixo, AccountInfoDouble(ACCOUNT_EQUITY) * InpRiscoPct / 100.0, lote, motivo))
   {
      if(g_log) Print("ALLIGATOR sinal recusado: ", motivo);
      return;
   }
   g_exec.Abrir(dir, sl, tp, lote, MathMax(t.ask - t.bid, 0.1 * atr), "ALLIGATOR " + motivoEntrada);
}

void OnTick()
{
   datetime barra = iTime(_Symbol, InpTempo, 0);
   if(barra == 0 || barra == g_barra) return;
   double atr = 0;
   if(!Carrega(atr)) return;                // historico/indicador ainda carregando: tenta no proximo tick
   g_barra = barra;

   Sai();
   if(g_exec.Quantidade() >= InpMaxPosicoes) return;
   for(int dir = 1; dir >= -1; dir -= 2)
   {
      if((InpDirecao == DIR_COMPRA && dir < 0) || (InpDirecao == DIR_VENDA && dir > 0)) continue;
      if(g_exec.Quantidade(-dir) > 0) continue;
      if(Completo(dir, 1) && !Completo(dir, 2)) { Entra(dir, atr, "cruzamento"); return; }
      if(InpReentrada && Rejeicao(dir)) { Entra(dir, atr, "reentrada"); return; }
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
