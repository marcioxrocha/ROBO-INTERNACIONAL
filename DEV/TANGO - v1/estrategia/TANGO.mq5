//+------------------------------------------------------------------+
//|                                                        TANGO.mq5 |
//|  EA_Breakout_Pullback_WIN - hibrido Holy Grail (Raschke) +       |
//|  Larry Williams 9.3 + "Golden Tip": tendencia (MM20 + ADX),      |
//|  retracao ate a MM20 e entrada por rompimento (ordem STOP).      |
//|  Day trade estrito no mini indice (WIN), 1 posicao por vez.      |
//+------------------------------------------------------------------+
#property copyright "Expert Developer"
#property version   "1.2026.10.11"
#property description "EA_Breakout_Pullback_WIN"
#property strict

#include "./../../BASE/base.bot.mqh"

//=============================================================================
input group "--- Horarios de Negociacao (B3) ---"
//=============================================================================
input uchar             InpHourStart              = 9;    // Hora de inicio das entradas
input uchar             InpMinuteStart            = 15;   // Minuto de inicio (evita leilao de abertura)
input uchar             InpHourEnd                = 16;   // Hora limite para novas entradas
input uchar             InpMinuteEnd              = 30;   // Minuto limite para novas entradas
input uchar             InpHourCloseAll           = 17;   // Hora do fechamento forcado (day trade)
input uchar             InpMinuteCloseAll         = 30;   // Minuto do fechamento forcado

//=============================================================================
input group "--- Filtro de Tendencia e Pullback ---"
//=============================================================================
input ENUM_TIMEFRAMES   InpTimeFrame              = PERIOD_M5; // Tempo grafico operacional
input int               InpMAPeriod               = 20;   // Periodo da media movel de referencia
input ENUM_MA_METHOD    InpMAMethod               = MODE_SMA;
input int               InpADXPeriod              = 14;   // Periodo do ADX
input double            InpADXMinLevel            = 25.0; // ADX minimo para confirmar tendencia
input bool              InpADXAscendente          = true; // Exige ADX subindo (barra 1 > barra 2)
input int               InpLookbackDrop           = 5;    // Janela (velas) para achar o toque na MM

//=============================================================================
input group "--- Execucao e Ordens Pendentes ---"
//=============================================================================
input int               InpPendingExpirationBars  = 5;    // Validade da ordem pendente (velas)
input double            InpOffsetPoints           = 5.0;  // Margem alem da maxima/minima do gatilho (pts)

//=============================================================================
input group "--- Gestao de Risco e Saida ---"
//=============================================================================
input double            InpFixedVolume            = 1.0;  // Volume fixo (contratos)
input int               InpATRPeriod              = 14;   // Periodo do ATR
input int               InpSLModo                 = 2;    // SL: 0=ATR, 1=estrutural (extremo da retracao), 2=o mais largo dos dois
input double            InpATRMultiplierSL        = 1.5;  // Multiplo de ATR para o stop
input double            InpATRMultiplierTP        = 2.5;  // Multiplo de ATR para o alvo
input bool              InpUseTrailingStop        = true; // Ativa breakeven + trailing (1x por vela, no fechamento)
input double            InpTrailingTriggerR       = 1.0;  // Lucro (em R) para levar o stop ao preco de entrada
input double            InpTrailingDistanceATR    = 1.0;  // Distancia do trailing em ATR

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
input group "--- Geral ---"
//=============================================================================
input ulong             InpMagicNumber            = 20261011; // Identificador unico do robo
input string            InpOrderComment           = "Pullback_Breakout_B3";
input string            nmAtivo                   = "";   // Ativo ("" = simbolo do grafico)

//=============================================================================
input group "--- Otimizacao (OnTester) ---"
//=============================================================================
input double            InpCustoPorTrade          = 0.51; // Custo real por contrato (R$), descontado no criterio
input int               InpMinTradesOtim          = 30;   // Minimo de trades para o passe valer

//--- variaveis globais
BaseBot  *m_bot;
int       hMA = INVALID_HANDLE, hADX = INVALID_HANDLE, hATR = INVALID_HANDLE;
int       qtd = 1;

// ordem armada (so uma por vez)
int       g_armDir      = 0;     // +1 compra stop, -1 venda stop, 0 nada
datetime  g_armBarTime  = 0;     // abertura da vela em que a ordem foi armada
double    g_armExtremo  = 0;     // minima (compra) / maxima (venda) da vela de retracao

// posicao aberta
ulong     g_posTicket   = 0;
double    g_posR        = 0;     // risco inicial em pontos (entrada -> SL inicial)
datetime  g_lastTrailBar = 0;

//+------------------------------------------------------------------+
int OnInit() {
   qtd = InpFixedVolume;

   m_bot = new BaseBot(nmAtivo, InpTimeFrame, InpMagicNumber);   
  
   m_bot.setBacktest(isbacktest, InpSlippage, InpSlippageMin, slippage_rand, a_cada, a_cada_ordens, perde_tantas_ordens);
   
   if(m_bot.m_nomeAtivo_original == "WIN") {
      if(!m_bot.AtualizaAtivoWINGrafico(true)) return(INIT_FAILED);
   }

   m_bot.configuraContratos(InpFixedVolume);
   m_bot.m_trade.SetExpertMagicNumber(InpMagicNumber);
   m_bot.m_trade.SetTypeFilling(ORDER_FILLING_RETURN);
   m_bot.m_trade.SetMarginMode();
   m_bot.m_trade.SetAsyncMode(false);

   string s = m_bot.m_nomeAtivo;
   hMA  = iMA(s, InpTimeFrame, InpMAPeriod, 0, InpMAMethod, PRICE_CLOSE);
   hADX = iADX(s, InpTimeFrame, InpADXPeriod);
   hATR = iATR(s, InpTimeFrame, InpATRPeriod);
   if(hMA == INVALID_HANDLE || hADX == INVALID_HANDLE || hATR == INVALID_HANDLE) {
      Print("[" + (string)InpMagicNumber + "] - [ERRO] - falha ao criar indicadores");
      return(INIT_FAILED);
   }
   if(InpLookbackDrop < 1 || InpPendingExpirationBars < 1) return(INIT_PARAMETERS_INCORRECT);
   
   
   m_bot.configuraContratos(qtd);
   m_bot.m_trade.SetTypeFilling(ORDER_FILLING_RETURN);
   m_bot.m_trade.SetMarginMode();
   m_bot.m_trade.SetAsyncMode(false);
   m_bot.m_trade.SetDeviationInPoints(InpSlippage);   

   PrintFormat("[%s] - TANGO v1 iniciado em %s %s", (string)InpMagicNumber, s, EnumToString(InpTimeFrame));
   return(INIT_SUCCEEDED);
}

void OnDeinit(const int reason) {
   if(hMA  != INVALID_HANDLE) IndicatorRelease(hMA);
   if(hADX != INVALID_HANDLE) IndicatorRelease(hADX);
   if(hATR != INVALID_HANDLE) IndicatorRelease(hATR);
   if(CheckPointer(m_bot) == POINTER_DYNAMIC) delete m_bot;
}

//+------------------------------------------------------------------+
//| Horario de hoje (hora:minuto) no relogio do servidor              |
//+------------------------------------------------------------------+
datetime Hoje(uchar h, uchar m) {
   MqlDateTime d;
   TimeToStruct(TimeCurrent(), d);
   d.hour = h; d.min = m; d.sec = 0;
   return StructToTime(d);
}

double NormalizePoints(double price) {
   return m_bot.normaliza(price);   // multiplo exato do tick (5 pts no WIN)
}

bool Ler(int handle, int buffer, int n, double &v[]) {
   ArraySetAsSeries(v, true);
   return CopyBuffer(handle, buffer, 0, n, v) == n;
}

//+------------------------------------------------------------------+
void OnTick() {
   datetime agora = TimeCurrent();

   //--- A. fechamento compulsorio (day trade flat)
   if(agora >= Hoje(InpHourCloseAll, InpMinuteCloseAll)) {
      if(m_bot.numOrdem() > 0) m_bot.cancelaTodasOrdens();
      if(m_bot.numPosicao() > 0) {
         MqlRates r[];
         if(CopyRates(m_bot.m_nomeAtivo, InpTimeFrame, 0, 1, r) == 1) m_bot.fechaTodasPosicoes(r[0]);
      }
      g_armDir = 0;
      return;
   }

   GerenciaPosicao();

   if(!m_bot.novoCandle()) return;

   //--- dados da vela fechada (indice 1) e anteriores
   int n = MathMax(InpLookbackDrop, 2) + 2;
   MqlRates rt[];
   ArraySetAsSeries(rt, true);
   if(CopyRates(m_bot.m_nomeAtivo, InpTimeFrame, 0, n, rt) != n) return;
   double ma[], adx[], atr[];
   if(!Ler(hMA, 0, n, ma) || !Ler(hADX, 0, 3, adx) || !Ler(hATR, 0, 2, atr)) return;
   double atrPts = atr[1];
   if(atrPts <= 0) return;

   //--- com posicao aberta nao arma nada; ordem que virou posicao sai do controle
   if(m_bot.numPosicao() > 0) { g_armDir = 0; return; }

   //--- expiracao / substituicao da ordem armada
   if(g_armDir != 0) {
      if(m_bot.numOrdem() == 0) {
         g_armDir = 0;                                  // cancelada pela corretora/fim do dia
      } else {
         int idade = iBarShift(m_bot.m_nomeAtivo, InpTimeFrame, g_armBarTime);
         if(idade >= InpPendingExpirationBars) {
            m_bot.cancelaTodasOrdens();
            PrintFormat("[%s] - [TANGO] ordem expirou apos %d velas", (string)InpMagicNumber, idade);
            g_armDir = 0;
         }
      }
   }

   //--- B. janela de entradas
   bool janela = agora >= Hoje(InpHourStart, InpMinuteStart) && agora <= Hoje(InpHourEnd, InpMinuteEnd);
   if(!janela) {
      if(m_bot.numOrdem() > 0) m_bot.cancelaTodasOrdens();
      g_armDir = 0;
      return;
   }

   bool adxOk = adx[1] > InpADXMinLevel && (!InpADXAscendente || adx[1] > adx[2]);
   if(!adxOk) return;

   //--- toque na MM dentro da janela de retracao
   bool tocouCompra = false, tocouVenda = false;
   for(int k = 1; k <= InpLookbackDrop; k++) {
      if(rt[k].low  <= ma[k]) tocouCompra = true;
      if(rt[k].high >= ma[k]) tocouVenda  = true;
   }

   //--- C. COMPRA: fechamento acima da MM, retracao tocou a MM, vela 1 fez minima mais baixa
   bool sinalCompra = rt[1].close > ma[1] && tocouCompra && rt[1].low < rt[2].low;
   //--- VENDA espelhada: fechamento abaixo da MM, retracao tocou a MM, vela 1 fez maxima mais alta
   bool sinalVenda  = rt[1].close < ma[1] && tocouVenda  && rt[1].high > rt[2].high;

   if(sinalCompra) {
      // ordem pendente ja armada: so substitui se a nova retracao for mais baixa
      if(g_armDir == +1 && rt[1].low >= g_armExtremo) return;
      Arma(+1, rt[1], atrPts);
   } else if(sinalVenda) {
      if(g_armDir == -1 && rt[1].high <= g_armExtremo) return;
      Arma(-1, rt[1], atrPts);
   }
}

//+------------------------------------------------------------------+
//| Arma a ordem STOP no extremo da vela de retracao                  |
//+------------------------------------------------------------------+
void Arma(int dir, const MqlRates &bar, double atrPts) {
   if(!m_bot.PrecoSano()) return;

   double entrada = dir > 0 ? NormalizePoints(bar.high + InpOffsetPoints)
                            : NormalizePoints(bar.low  - InpOffsetPoints);
   double slAtr   = dir > 0 ? entrada - InpATRMultiplierSL * atrPts : entrada + InpATRMultiplierSL * atrPts;
   double slEstr  = dir > 0 ? bar.low - InpOffsetPoints              : bar.high + InpOffsetPoints;
   double sl;
   if(InpSLModo == 0)      sl = slAtr;
   else if(InpSLModo == 1) sl = slEstr;
   else                    sl = dir > 0 ? MathMin(slAtr, slEstr) : MathMax(slAtr, slEstr);   // o mais largo
   sl = NormalizePoints(sl);
   double tp = NormalizePoints(dir > 0 ? entrada + InpATRMultiplierTP * atrPts : entrada - InpATRMultiplierTP * atrPts);

   if(MathAbs(entrada - sl) < 2 * m_bot.ticket()) return;   // risco degenerado

   if(m_bot.numOrdem() > 0) m_bot.cancelaTodasOrdens();

   ulong ok = dir > 0 ? m_bot.novaCompraStop(entrada, m_bot.m_qtd_contratos, sl, tp, InpOrderComment)
                      : m_bot.novaVendaStop(entrada, m_bot.m_qtd_contratos, sl, tp, InpOrderComment);
   if(ok == 1) {
      g_armDir     = dir;
      g_armBarTime = iTime(m_bot.m_nomeAtivo, InpTimeFrame, 0);
      g_armExtremo = dir > 0 ? bar.low : bar.high;
      PrintFormat("[%s] - [TANGO] %s STOP %.0f  SL %.0f  TP %.0f  (ATR %.0f)", (string)InpMagicNumber,
                  dir > 0 ? "COMPRA" : "VENDA", entrada, sl, tp, atrPts);
   } else {
      g_armDir = 0;   // rompimento ja ocorreu (stop do lado errado) ou erro -> nao arma
   }
}

//+------------------------------------------------------------------+
//| D. Breakeven + trailing, 1x por vela, referencia = fechamento     |
//|    da vela anterior (mesmo resultado no teste e ao vivo)          |
//+------------------------------------------------------------------+
void GerenciaPosicao() {
   ulong tk = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--) {
      ulong t = PositionGetTicket(i);
      if(t == 0 || !PositionSelectByTicket(t)) continue;
      if(PositionGetInteger(POSITION_MAGIC) != (long)InpMagicNumber) continue;
      if(PositionGetString(POSITION_SYMBOL) != m_bot.m_nomeAtivo) continue;
      tk = t; break;
   }
   if(tk == 0) { g_posTicket = 0; g_posR = 0; return; }

   double abre = PositionGetDouble(POSITION_PRICE_OPEN);
   double sl   = PositionGetDouble(POSITION_SL);
   double tp   = PositionGetDouble(POSITION_TP);
   long   tipo = PositionGetInteger(POSITION_TYPE);

   if(tk != g_posTicket) {                       // posicao nova: guarda o risco inicial (R)
      g_posTicket = tk;
      g_posR = sl > 0 ? MathAbs(abre - sl) : 0;
      g_lastTrailBar = 0;
   }
   if(!InpUseTrailingStop || g_posR <= 0) return;

   datetime barra = iTime(m_bot.m_nomeAtivo, InpTimeFrame, 0);
   if(barra == 0 || barra == g_lastTrailBar) return;
   g_lastTrailBar = barra;
   if(!m_bot.PrecoSano()) return;

   double px = iClose(m_bot.m_nomeAtivo, InpTimeFrame, 1);
   double atr[];
   if(px <= 0 || !Ler(hATR, 0, 2, atr) || atr[1] <= 0) return;

   double lucro = tipo == POSITION_TYPE_BUY ? px - abre : abre - px;
   if(lucro < InpTrailingTriggerR * g_posR) return;

   double novo;
   if(tipo == POSITION_TYPE_BUY) {
      novo = MathMax(abre, px - InpTrailingDistanceATR * atr[1]);
      novo = NormalizePoints(novo);
      if(novo <= sl + m_bot.ticket() || novo >= SymbolInfoDouble(m_bot.m_nomeAtivo, SYMBOL_BID)) return;
   } else {
      novo = MathMin(abre, px + InpTrailingDistanceATR * atr[1]);
      novo = NormalizePoints(novo);
      if((sl > 0 && novo >= sl - m_bot.ticket()) || novo <= SymbolInfoDouble(m_bot.m_nomeAtivo, SYMBOL_ASK)) return;
   }

   if(m_bot.m_trade.PositionModify(tk, novo, tp))
      PrintFormat("[%s] - [TANGO] SL %.0f -> %.0f (lucro %.0f pts = %.1fR)", (string)InpMagicNumber, sl, novo, lucro, lucro / g_posR);
   else
      PrintFormat("[%s] - [TANGO] falha ao mover SL: retcode %d", (string)InpMagicNumber, m_bot.m_trade.ResultRetcode());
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
