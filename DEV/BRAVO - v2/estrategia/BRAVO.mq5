//+------------------------------------------------------------------+
//|                                                        BRAVO.mq5 |
//|  BRAVO v2 - absorcao de fluxo (esforco sem resultado)            |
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
#property version   "2.2026.10.17"
#property description "BRAVO v2 - absorcao de fluxo no mini indice"
#property strict

#include "./../BASE/base.bot.mqh"

//=============================================================================
input group "--- Dados do bot ---"
//=============================================================================
input ENUM_TIMEFRAMES InpTimeFrame          = PERIOD_M1;   // Grafico de trabalho
input int             InpMagicNumber        = 20261020;    // Identificador unico
input string          InpOrderComment       = "BRAVO_v2";  // Comentario da ordem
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
input double          InpBEemR              = 0.00;    // Break-even em R (0=off)
input int             InpTrailModo          = 0;       // 0=off, 1=distancia fixa, 2=candle anterior
input double          InpTrailAtivaR        = 1.00;    // R que liga o trailing
input double          InpTrailDistR         = 0.50;    // Distancia do trailing em R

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

BaseBot *m_bot = NULL;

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
bool     g_beFeito       = false;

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
int OnInit() {
   if(InpMaxFinancialRisk <= 0 || InpValorPonto <= 0 || InpMaxContratos < 1 ||
      InpAbsVolMult <= 0 || InpAbsCorpoMult <= 0 || InpAbsMediaBarras < 2 ||
      InpStopATRMult <= 0 || InpTPR <= 0 || InpATRPeriodo < 1)
      return(INIT_PARAMETERS_INCORRECT);

   m_bot = new BaseBot(nmAtivo, InpTimeFrame, (ulong)InpMagicNumber);
   if(m_bot == NULL) return(INIT_FAILED);

   m_bot.setBacktest(isbacktest, InpSlippage, InpSlippageMin, false,
                     a_cada, a_cada_ordens, perde_tantas_ordens);

   if(m_bot.m_nomeAtivo_original == "WIN") {
      if(!m_bot.AtualizaAtivoWINGrafico(true)) return(INIT_FAILED);
      if(!MQLInfoInteger(MQL_TESTER)) EventSetTimer(60);
   }

   m_bot.configuraContratos(1);
   m_bot.m_trade.SetExpertMagicNumber((ulong)InpMagicNumber);
   m_bot.m_trade.SetTypeFilling(ORDER_FILLING_RETURN);
   m_bot.m_trade.SetMarginMode();
   m_bot.m_trade.SetAsyncMode(false);
   m_bot.m_trade.SetDeviationInPoints((ulong)InpSlippage);

   g_diaAtual = 0; g_ultimoSinal = 0; g_dir = 0;

   PrintFormat("[%s] BRAVO v2 em %s | risco R$%.2f | vol>=%.2fx | corpo<=%.2fxATR | dir=%d",
               (string)InpMagicNumber, m_bot.m_nomeAtivo, InpMaxFinancialRisk,
               InpAbsVolMult, InpAbsCorpoMult, InpDirModo);
   return(INIT_SUCCEEDED);
}

//+------------------------------------------------------------------+
void OnDeinit(const int reason) {
   PrintFormat("DIAGBRAVO barras=%lld janela=%lld vol=%lld corpo=%lld clv=%lld sinais=%lld maiorVol=%.2f",
               g_nBarras, g_nJanela, g_nVol, g_nCorpo, g_nClv, (long)g_nBarras,
               g_maiorVol);
   if(MQLInfoInteger(MQL_TESTER) == 0) EventKillTimer();
   if(m_bot != NULL) { delete m_bot; m_bot = NULL; }
}

//+------------------------------------------------------------------+
void OnTimer() {
   if(m_bot == NULL) return;
   if(m_bot.m_nomeAtivo_original == "WIN") m_bot.AtualizaAtivoWINGrafico(true);
}

//+------------------------------------------------------------------+
void OnTick() {
   if(m_bot == NULL) return;

   MqlTick tk;
   if(!SymbolInfoTick(_Symbol, tk)) return;
   if(tk.bid <= 0.0 || tk.ask <= 0.0) return;     // guarda de quote podre

   datetime agora = tk.time;
   if(hoje(agora) != g_diaAtual) {
      g_diaAtual = hoje(agora);
      g_ultimoSinal = 0;
   }

   //--- fim do dia: a partir de InpHoraFechaDia cancela as pendentes e zera a
   //--- posicao (padrao da casa: cancelaTodasOrdens + fechaTodasPosicoes).
   //--- Roda a cada tick ate nao sobrar nada: os laços da BASE andam para a
   //--- frente apagando e podem pular um item numa unica passada.
   if(InpHoraFechaDia != TIME_NONE && agora >= retornaData(InpHoraFechaDia)) {
      m_bot.cancelaTodasOrdens();
      if(m_bot.temPosicao() > 0) {
         MqlRates r[];
         if(CopyRates(_Symbol, PERIOD_M1, 0, 1, r) == 1)
            m_bot.fechaTodasPosicoes(r[0], (ulong)InpSlippage);
      }
      g_dir = 0;
      return;
   }

   //--- gestao da posicao aberta
   if(m_bot.temPosicao() > 0) {
      if(InpHorizonteMin > 0 && g_abriuEm > 0 &&
         (long)(agora - g_abriuEm) >= (long)InpHorizonteMin * 60) {
         MqlRates r[];
         if(CopyRates(_Symbol, PERIOD_M1, 0, 1, r) == 1)
            m_bot.fechaTodasPosicoes(r[0], (ulong)InpSlippage);
         g_dir = 0;
         return;
      }

      //--- break-even
      if(InpBEemR > 0 && !g_beFeito && g_entrada > 0 && g_stopPts > 0) {
         double mov = (g_dir > 0) ? (tk.bid - g_entrada) : (g_entrada - tk.ask);
         if(mov >= InpBEemR * g_stopPts) {
            double novoSL = g_entrada;
            if(m_bot.m_trade.PositionModify(_Symbol, novoSL, 0))
               g_beFeito = true;
         }
      }
      return;
   }

   //--- janela de tempo
   if(!naJanela(agora, InpHoraInicio, InpHoraFim)) return;
   g_nJanela++;
   if(InpHoraFechaDia != TIME_NONE && agora >= retornaData(InpHoraFechaDia)) return;

   //--- so na virada de barra M1, avaliando a barra FECHADA
   if(!m_bot.novoCandle()) return;

   //--- anti-agrupamento
   if(g_ultimoSinal > 0 && (long)(agora - g_ultimoSinal) < (long)InpCooldownMin * 60)
      return;

   MqlRates barra[];
   if(CopyRates(_Symbol, PERIOD_M1, 1, 1, barra) != 1) return;
   g_nBarras++;

   double atr = atrAtual();
   if(atr <= 0) return;
   int dir = avaliaAbsorcao(barra[0], atr);
   if(dir == 0) return;

   g_nClv++;
   double stopPts = InpStopATRMult * atr;
   int q = contratos(stopPts);
   if(q < 1) return;

   //--- a BASE recusa compra com price >= ask e venda com price <= bid
   //--- (trava historica do base.bot.mqh). Entrar pelo lado permitido:
   //--- compra no bid, venda no ask. Spread zero nao tem lado valido.
   if(tk.ask - tk.bid <= 0.0) return;
   double preco = (dir > 0) ? tk.bid : tk.ask;
   double sl = (dir > 0) ? preco - stopPts : preco + stopPts;
   double tp = (dir > 0) ? preco + InpTPR * stopPts : preco - InpTPR * stopPts;

   sl = m_bot.normaliza(sl);
   tp = m_bot.normaliza(tp);

   ulong ticket = 0;
   if(dir > 0) ticket = m_bot.novaCompra(preco - InpBuy, (double)q, sl, tp, InpOrderComment);
   else        ticket = m_bot.novaVenda(preco + InpSell, (double)q, sl, tp, InpOrderComment);

   if(ticket > 0) {
      g_ultimoSinal = agora;
      g_abriuEm    = agora;
      g_entrada    = preco;
      g_stopPts    = stopPts;
      g_tpPts      = InpTPR * stopPts;
      g_dir        = dir;
      g_beFeito    = false;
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
