//+------------------------------------------------------------------+
//|                                                   FALCON v6     |
//|        Caixote (compressao ATR) + Barra de Ignicao | BTCUSD      |
//+------------------------------------------------------------------+
//| Roteiro colado pelo usuario em 06/12/2026 ("Parte 1: Roteiro      |
//| Adaptado com Regras Matematicas (MQL5 - Bitcoin)"). Robo NOVO:    |
//| nao herda nada do motor JUST do FALCON v2-v4.                     |
//|                                                                  |
//| 1. Avalia SO na abertura de uma barra nova do grafico (_Period): |
//|    indice 1 = candle de sinal fechado, 2.. = historico.          |
//| 2. Caixote: A) ATR(14)[2] < media(ATR[2..N+1]) x 0.85            |
//|             B) max-min das barras 2..K+1 <= atr_medio x 2.5      |
//| 3. Ignicao no candle 1: fecha fora do caixote a favor do corpo,  |
//|    amplitude >= atr_medio x 1.3 e corpo >= 55% da amplitude.     |
//|    Anti-exaustao: BLOQUEIA se (esticado antes do candle 1) E     |
//|    (amplitude do candle 1 > maior amplitude das barras 2..21).   |
//| 4. SL estrutural + 0.2 x atr_atual; TP = entrada +/- 3R.         |
//|    Trailing opcional: BE a 1.5R e depois max/min dos M candles.  |
//| 5. Lote pelo risco % (tick value/tick size), 1 posicao, sem      |
//|    martingale, filtro de spread, CTrade com magic e retcode.     |
//|                                                                  |
//| INTERPRETACOES (o roteiro nao fecha estes pontos):               |
//|  - "esticado antes do candle 1" = Close[2] afastado da MM20[2]   |
//|    mais de InpFatorEsticada x atr_medio NA DIRECAO do sinal      |
//|    (compra: acima da media; venda: abaixo). O "ou sem descanso   |
//|    previo" e sempre falso aqui, porque a entrada ja exige o      |
//|    caixote (descanso) pelos criterios A e B.                     |
//|  - SL "o que for mais seguro" = nivel estrutural MAIS DISTANTE   |
//|    (compra: menor entre Low[1] e BoxLow). InpModoStop=1 usa o    |
//|    mais proximo.                                                 |
//|  - Lote abaixo do minimo da corretora: o roteiro manda limitar   |
//|    ao minimo, mas isso aumenta o risco acima do RiskPercent.     |
//|    InpRecusarRiscoAcima=true recusa a entrada quando o lote      |
//|    minimo arrisca mais que RiskPercent x InpToleranciaRisco.     |
//|  - 1R do trailing = |TP - abertura| / PayoffRatio (o TP nunca e  |
//|    alterado pelo robo), entao sobrevive a reinicio do terminal.  |
//|  - Trailing estrutural so comeca depois do BE (roteiro: "apos o  |
//|    preco atingir 1.5x ... e, opcionalmente, acompanhar ...").    |
//|                                                                  |
//| OnTester composto da casa copiado literal do FALCON v4/TANGO v7. |
//|                                                                  |
//| 06/12: + trailing do TANGO v7 (pedido do usuario), bloco copiado |
//| do FALCON v4 (TANGO v7 L1051-1330 + QUEN v28 por candle + array  |
//| de tickets do QUEN v37 no OnTradeTransaction). E um trailing de  |
//| SAIDA: com lucro > Start (points), fecha a mercado se devolver   |
//| Diff1 (lucro <= Limit) ou Diff2 (lucro > Limit) desde o maximo.  |
//| Independente do BE/trailing do roteiro (InpUsarTrailingStop).    |
//+------------------------------------------------------------------+
//| v6 (06/12): v5 + alavancas de custo para scalper BTC: InpMinRSpread |
//| (R >= k x spread) e InpTipoEntrada=1 (limitada no Close[1], N     |
//| barras). Desligadas = v5. Magic 202606.                          |
//+------------------------------------------------------------------+
#property copyright "Expert Developer"
#property version   "6.00"
#property description "FALCON v6 - Caixote (compressao ATR) + Barra de Ignicao | BTCUSD"
#property strict

#include <Trade\Trade.mqh>

//--- 6. INPUTS (agrupados como o roteiro pede)
input group "=== Gestao de Risco ==="
input double InpRiskPercent        = 1.5;    // Risco fixo por operacao (% do saldo/equity)
input bool   InpRiscoSobreEquity   = false;  // false = ACCOUNT_BALANCE, true = ACCOUNT_EQUITY
input double InpPayoffRatio        = 3.0;    // TP = entrada +/- RiskDist x PayoffRatio (3:1)
input bool   InpRecusarRiscoAcima  = true;   // Recusa se o lote MINIMO ja arrisca mais que o permitido
input double InpToleranciaRisco    = 1.0;    // Risco maximo aceito = RiskPercent x este fator (so com a recusa ligada)

input group "=== Caixote / Volatilidade ==="
input int    InpPeriodoATR         = 14;     // Periodo do ATR
input int    InpPeriodoMediaATR    = 20;     // N: barras da media simples do ATR (indices 2..N+1)
input double InpFatorCompressaoATR = 0.85;   // Criterio A: ATR[2] < atr_medio x fator
input int    InpBarrasCaixote      = 10;     // K: barras do caixote (indices 2..K+1)
input double InpFatorLarguraCaixa  = 2.5;    // Criterio B: BoxRange <= atr_medio x fator

input group "=== Ignicao / Exaustao ==="
input double InpFatorIgnicao       = 1.3;    // Amplitude do candle 1 >= atr_medio x fator
input double InpCorpoMinimo        = 0.55;   // Corpo do candle 1 >= amplitude x fator
input int    InpBarrasExaustao     = 20;     // Maior barra: compara com as barras 2..N+1
input int    InpPeriodoMMExaustao  = 20;     // Media movel simples usada para medir "esticado"
input double InpFatorEsticada      = 3.0;    // Esticado: |Close[2] - MM[2]| > atr_medio x fator (na direcao do sinal)
input bool   InpFiltroExaustao     = true;   // Liga o filtro anti-exaustao (obrigatorio no roteiro)

input group "=== Saidas ==="
input int    InpModoStop           = 0;      // SL: 0 = nivel estrutural mais distante, 1 = mais proximo
input double InpFolgaStopATR       = 0.2;    // Folga do SL alem do nivel estrutural (x atr_atual)
input bool   InpUsarTrailingStop   = false;  // Liga o BE + trailing estrutural
input double InpGatilhoBreakevenR  = 1.5;    // Move o SL para a entrada quando o preco anda X R a favor
input bool   InpTrailingEstrutural = true;   // Depois do BE, acompanha max/min dos ultimos M candles fechados
input int    InpTrailingBarras     = 3;      // M: candles fechados do trailing estrutural

input group "=== Execucao ==="
input int    InpMaxSpreadPoints    = 6000;   // Spread maximo em points (XM BTCUSD: 1 point = US$ 0,01; ~4000-5000 normal)
input ulong  InpMagicNumber        = 202606; // Magic Number exclusivo do EA
input int    InpDesvioPontos       = 1000;   // Desvio maximo na execucao a mercado (points)
input bool   InpLogDetalhado       = true;   // Loga sinais recusados

//--- v6 (06/12): alavancas de custo para scalper BTC (M1/M5). Desligadas = comportamento identico ao v5.
input group "=== Scalper BTC (v6) - custo do spread ==="
input double InpMinRSpread         = 0;      // Recusa se o stop (R) < k x spread atual (ask-bid); 0 = desliga
input int    InpTipoEntrada        = 0;      // 0 = mercado (v5); 1 = limitada no fechamento do candle de sinal
input double InpOffsetLimitadaPts  = 0;      // Limitada: compra em Close[1] - X points, venda em Close[1] + X points
input int    InpValidadeLimitada   = 3;      // Limitada: cancela apos N barras sem executar

//--- 06/12: trailing do TANGO v7 (pedido do usuario), copiado do FALCON v4 (= TANGO v7 + QUEN v28 por candle).
//--- Valores em POINTS (XM BTCUSD: 1 point = US$0,01 de preco). Calibrados pelo stop do v5 no H4
//--- (mediana 2.700 de preco = 270000 points) nas proporcoes do TANGO v7 XAU (stop ~US$4: 300/800/150/300
//--- = 0,75R / 2R / 0,375R / 0,75R).
input group "PARAMETROS DE TRAILING STOP (TANGO v7)"
input bool     InpTrailingStop            = true;
input double   InpTrailingStopStart       = 200000;
input double   InpTrailingStopLimit       = 550000;
input double   InpTrailingStopDiff1       = 100000;
input double   InpTrailingStopDiff2       = 200000;
input bool     InpTrailingPorCandle       = true;   // QUEN v28: avalia so na abertura do candle do grafico (ref = fechamento do candle anterior); false = por tick

//--- TANGO v7: Estrutura que representa cada item do array de controle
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
   double   ultmMaxDiff;
   double   ultmMaxDiffMov;
   long ultmGainTime;
};

int numTime = 0;

//--- Array global que guarda as posições monitoradas
PosicaoInfo g_posicoes[];

int        maximo_abertos;      // QUEN v37 (usados pelo OnTradeTransaction/RemoverPosicoesFechadas copiados)
datetime   ultimo_aberto;
datetime   g_lastBarTimeTrail = 0;   // QUEN v28: ultimo candle avaliado pelo trailing

//--- quote valido e spread dentro do limite (usado pelo trailing do TANGO, como no FALCON v4)
bool PrecoSano(MqlTick &t)
{
   if(!SymbolInfoTick(_Symbol, t)) return false;
   if(t.bid <= 0 || t.ask <= 0 || t.ask < t.bid) return false;
   if(InpMaxSpreadPoints > 0 && (t.ask - t.bid) > InpMaxSpreadPoints * _Point + 1e-9) return false;
   return true;
}

//--- globais
CTrade   trade;
int      hATR = INVALID_HANDLE;
int      hMA  = INVALID_HANDLE;
datetime g_ultimaBarra = 0;

// contadores para o diario do OnDeinit
int c_barras = 0, c_compressao = 0, c_ignicao = 0, c_exaustao = 0, c_spread = 0;
int c_posAberta = 0, c_lote = 0, c_stopInvalido = 0, c_margem = 0, c_entradas = 0, c_retcode = 0;
int c_be = 0, c_trail = 0;
int c_rSpread = 0, c_limEnviada = 0, c_limValidade = 0, c_limStop = 0, c_limAtravessada = 0;

//+------------------------------------------------------------------+
int OnInit()
{
   if(InpPeriodoATR < 1 || InpPeriodoMediaATR < 1 || InpBarrasCaixote < 1 || InpBarrasExaustao < 1 ||
      InpPeriodoMMExaustao < 1 || InpTrailingBarras < 1 || InpRiskPercent <= 0 || InpPayoffRatio <= 0 ||
      InpGatilhoBreakevenR <= 0 || InpToleranciaRisco < 1.0)
   {
      Print("FALCON v6: parametros invalidos");
      return INIT_PARAMETERS_INCORRECT;
   }

   hATR = iATR(_Symbol, _Period, InpPeriodoATR);
   hMA  = iMA(_Symbol, _Period, InpPeriodoMMExaustao, 0, MODE_SMA, PRICE_CLOSE);
   if(hATR == INVALID_HANDLE || hMA == INVALID_HANDLE)
   {
      Print("FALCON v6: falha ao criar ATR/MM, erro ", GetLastError());
      return INIT_FAILED;
   }

   trade.SetExpertMagicNumber(InpMagicNumber);
   trade.SetDeviationInPoints(InpDesvioPontos);
   trade.SetTypeFillingBySymbol(_Symbol);
   trade.SetMarginMode();

   PrintFormat("FALCON v6 Caixote+Ignicao iniciado | %s %s | magic %I64u | risco %.2f%% %s | payoff %.1f | trailing %s | %s | tick value %.5f tick size %.5f | lote min %.2f step %.2f",
               _Symbol, EnumToString(_Period), InpMagicNumber, InpRiskPercent,
               InpRiscoSobreEquity ? "equity" : "saldo", InpPayoffRatio, InpUsarTrailingStop ? "ON" : "OFF",
               AccountInfoString(ACCOUNT_CURRENCY),
               SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE), SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE),
               SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN), SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP));
   PrintFormat("FALCON v6 trailing TANGO v7 %s | start %.0f limit %.0f diff1 %.0f diff2 %.0f (points) | por candle %s",
               InpTrailingStop ? "LIGADO" : "desligado", InpTrailingStopStart, InpTrailingStopLimit,
               InpTrailingStopDiff1, InpTrailingStopDiff2, InpTrailingPorCandle ? "sim" : "nao");

   //--- TANGO v7: posicoes ja abertas antes do EA carregar entram no array do trailing
   AtualizarArrayPosicoes();
   return INIT_SUCCEEDED;
}

//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
   if(hATR != INVALID_HANDLE) IndicatorRelease(hATR);
   if(hMA  != INVALID_HANDLE) IndicatorRelease(hMA);
   PrintFormat("FALCON v6 resumo: barras %d | caixote ok %d | ignicao %d | bloqueado exaustao %d | spread alto %d | ja posicionado %d | lote recusado %d | stop invalido %d | margem %d | entradas %d | retcode %d | BE %d | trailing %d | fechados pelo trailing TANGO %d | R<k*spread %d | limitadas enviadas %d (vencidas %d, stop tocado %d, atravessadas->mercado %d)",
               c_barras, c_compressao, c_ignicao, c_exaustao, c_spread, c_posAberta, c_lote, c_stopInvalido,
               c_margem, c_entradas, c_retcode, c_be, c_trail, numTime, c_rSpread, c_limEnviada, c_limValidade, c_limStop, c_limAtravessada);
}

//+------------------------------------------------------------------+
void OnTradeTransaction(const MqlTradeTransaction &trans, const MqlTradeRequest &req, const MqlTradeResult &res)
{
   //--- TANGO v7 / QUEN v37 (copiado sem alteracao): registra/remove os tickets do trailing stop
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
void OnTick()
{
   //--- trailing do TANGO v7 antes da gestao do roteiro (igual ao FALCON v4)
   ApplyTrailingStop(_Symbol);
   if(InpUsarTrailingStop) GerenciaTrailing();
   if(InpTipoEntrada == 1) GerenciaPendente();

   datetime t0 = iTime(_Symbol, _Period, 0);
   if(t0 == 0 || t0 == g_ultimaBarra) return;
   g_ultimaBarra = t0;
   AvaliaSinal();
}

//+------------------------------------------------------------------+
//| v6: limitada pendente do robo (ticket ou 0)                      |
//+------------------------------------------------------------------+
ulong OrdemDoRobo()
{
   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      ulong tk = OrderGetTicket(i);
      if(tk == 0) continue;
      if(OrderGetString(ORDER_SYMBOL) == _Symbol && (ulong)OrderGetInteger(ORDER_MAGIC) == InpMagicNumber)
         return tk;
   }
   return 0;
}

//+------------------------------------------------------------------+
//| v6: cancela a limitada vencida (N barras) ou com o stop tocado   |
//+------------------------------------------------------------------+
void GerenciaPendente()
{
   ulong tk = OrdemDoRobo();
   if(tk == 0 || !OrderSelect(tk)) return;
   MqlTick t;
   if(!SymbolInfoTick(_Symbol, t) || t.bid <= 0 || t.ask <= 0) return;

   long   tipo = OrderGetInteger(ORDER_TYPE);
   double sl   = OrderGetDouble(ORDER_SL);
   datetime setup = (datetime)OrderGetInteger(ORDER_TIME_SETUP);
   int barras = iBarShift(_Symbol, _Period, setup, false);

   string motivo = "";
   if(sl > 0 && tipo == ORDER_TYPE_BUY_LIMIT  && t.bid <= sl) { motivo = "stop tocado antes de executar"; c_limStop++; }
   else if(sl > 0 && tipo == ORDER_TYPE_SELL_LIMIT && t.ask >= sl) { motivo = "stop tocado antes de executar"; c_limStop++; }
   else if(barras >= InpValidadeLimitada) { motivo = StringFormat("validade de %d barras", InpValidadeLimitada); c_limValidade++; }
   if(motivo == "") return;

   if(trade.OrderDelete(tk))
   {
      if(InpLogDetalhado) PrintFormat("FALCON v6 limitada %I64u cancelada: %s", tk, motivo);
   }
   else
      PrintFormat("FALCON v6 ERRO ao cancelar limitada %I64u: retcode %u (%s)", tk, trade.ResultRetcode(), trade.ResultRetcodeDescription());
}

//+------------------------------------------------------------------+
//| Posicao do robo neste ativo (ticket ou 0)                        |
//+------------------------------------------------------------------+
ulong PosicaoDoRobo()
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong tk = PositionGetTicket(i);
      if(tk == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) == _Symbol && (ulong)PositionGetInteger(POSITION_MAGIC) == InpMagicNumber)
         return tk;
   }
   return 0;
}

//+------------------------------------------------------------------+
void LogRecusa(const string motivo)
{
   if(InpLogDetalhado) PrintFormat("FALCON v6 [%s] %s", TimeToString(iTime(_Symbol, _Period, 1)), motivo);
}

//+------------------------------------------------------------------+
//| Secoes 2 e 3: caixote, ignicao e anti-exaustao no candle fechado |
//+------------------------------------------------------------------+
void AvaliaSinal()
{
   int N = InpPeriodoMediaATR, K = InpBarrasCaixote, E = InpBarrasExaustao;
   int precisa = MathMax(MathMax(N, K), MathMax(E, InpPeriodoMMExaustao)) + InpPeriodoATR + 3;
   if(Bars(_Symbol, _Period) < precisa) return;
   c_barras++;

   //--- ATR: indices 2..N+1
   double atr[];
   ArraySetAsSeries(atr, true);
   if(CopyBuffer(hATR, 0, 2, N, atr) != N) return;
   double atr_atual = atr[0];
   double soma = 0;
   for(int i = 0; i < N; i++) soma += atr[i];
   double atr_medio = soma / N;
   if(atr_medio <= 0) return;

   //--- Criterio A: compressao de ATR
   bool critA = (atr_atual < atr_medio * InpFatorCompressaoATR);

   //--- Criterio B: caixote estreito (indices 2..K+1)
   int iH = iHighest(_Symbol, _Period, MODE_HIGH, K, 2);
   int iL = iLowest(_Symbol, _Period, MODE_LOW, K, 2);
   if(iH < 0 || iL < 0) return;
   double boxHigh  = iHigh(_Symbol, _Period, iH);
   double boxLow   = iLow(_Symbol, _Period, iL);
   double boxRange = boxHigh - boxLow;
   bool critB = (boxRange <= atr_medio * InpFatorLarguraCaixa);

   if(!(critA && critB)) return;   // sem descanso, sem setup (maioria das barras: nao loga)
   c_compressao++;

   //--- Candle de sinal (indice 1)
   double o1 = iOpen(_Symbol, _Period, 1), h1 = iHigh(_Symbol, _Period, 1);
   double l1 = iLow(_Symbol, _Period, 1),  c1 = iClose(_Symbol, _Period, 1);
   double range1 = h1 - l1;
   double body1  = MathAbs(c1 - o1);

   int dir = 0;
   if(c1 > boxHigh && c1 > o1) dir = 1;
   else if(c1 < boxLow && c1 < o1) dir = -1;
   if(dir == 0) return;   // caixote sem rompimento

   if(!(range1 >= atr_medio * InpFatorIgnicao && body1 >= range1 * InpCorpoMinimo))
   {
      LogRecusa(StringFormat("rompimento %s sem forca: amplitude %.2f (min %.2f) corpo %.2f (min %.2f)",
                dir > 0 ? "COMPRA" : "VENDA", range1, atr_medio * InpFatorIgnicao, body1, range1 * InpCorpoMinimo));
      return;
   }
   c_ignicao++;

   //--- Filtro anti-exaustao
   if(InpFiltroExaustao)
   {
      double ma[];
      ArraySetAsSeries(ma, true);
      if(CopyBuffer(hMA, 0, 2, 1, ma) != 1) return;
      double c2 = iClose(_Symbol, _Period, 2);
      double afast = (c2 - ma[0]) * dir;              // > 0 = esticado na direcao do sinal
      bool esticado = (afast > atr_medio * InpFatorEsticada);

      double maxRange = 0;
      for(int i = 2; i <= E + 1; i++)
         maxRange = MathMax(maxRange, iHigh(_Symbol, _Period, i) - iLow(_Symbol, _Period, i));
      bool maiorBarra = (range1 > maxRange);

      if(esticado && maiorBarra)
      {
         c_exaustao++;
         LogRecusa(StringFormat("EXAUSTAO bloqueada (%s): Close[2] a %.2f da MM (limite %.2f) e amplitude %.2f > maior das %d (%.2f)",
                   dir > 0 ? "COMPRA" : "VENDA", afast, atr_medio * InpFatorEsticada, range1, E, maxRange));
         return;
      }
   }

   //--- Secao 5: uma posicao por vez
   if(PosicaoDoRobo() != 0 || OrdemDoRobo() != 0)
   {
      c_posAberta++;
      LogRecusa("ignicao valida, mas ja existe posicao aberta ou limitada pendente");
      return;
   }

   //--- Spread
   long spread = SymbolInfoInteger(_Symbol, SYMBOL_SPREAD);
   if(spread > InpMaxSpreadPoints)
   {
      c_spread++;
      LogRecusa(StringFormat("spread %d > %d points", spread, InpMaxSpreadPoints));
      return;
   }

   Entra(dir, boxHigh, boxLow, h1, l1, atr_atual, atr_medio);
}

//+------------------------------------------------------------------+
//| Secoes 4 e 5: SL, TP, lote e envio                               |
//+------------------------------------------------------------------+
void Entra(int dir, double boxHigh, double boxLow, double h1, double l1, double atr_atual, double atr_medio)
{
   MqlTick tk;
   if(!SymbolInfoTick(_Symbol, tk) || tk.bid <= 0 || tk.ask <= 0 || tk.ask < tk.bid) return;

   int    digits   = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
   double point    = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   double minDist  = (double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * point;
   double folga    = InpFolgaStopATR * atr_atual;

   double entry = (dir > 0) ? tk.ask : tk.bid;

   //--- v6: limitada no fechamento do candle de sinal (Close[1] e preco BID). Se ja estiver
   //--- atravessada (compra: ask <= limite; venda: bid >= limite), vai a mercado: o preco
   //--- de mercado e igual ou melhor que o da limitada.
   bool limitada = false;
   if(InpTipoEntrada == 1)
   {
      double c1  = iClose(_Symbol, _Period, 1);
      double lim = (dir > 0) ? c1 - InpOffsetLimitadaPts * point : c1 + InpOffsetLimitadaPts * point;
      lim = NormalizeDouble(lim, digits);
      if((dir > 0 && lim < tk.ask) || (dir < 0 && lim > tk.bid)) { entry = lim; limitada = true; }
      else c_limAtravessada++;
   }

   double nivel;
   if(dir > 0) nivel = (InpModoStop == 0) ? MathMin(l1, boxLow)  : MathMax(l1, boxLow);
   else        nivel = (InpModoStop == 0) ? MathMax(h1, boxHigh) : MathMin(h1, boxHigh);
   double sl = (dir > 0) ? nivel - folga : nivel + folga;

   // respeita SYMBOL_TRADE_STOPS_LEVEL (SL de compra e disparado pelo bid; de venda pelo ask)
   if(dir > 0 && tk.bid - sl < minDist) sl = tk.bid - minDist;
   if(dir < 0 && sl - tk.ask < minDist) sl = tk.ask + minDist;
   sl = NormalizeDouble(sl, digits);

   if((dir > 0 && sl >= tk.bid) || (dir < 0 && sl <= tk.ask) || (dir > 0 && sl >= entry) || (dir < 0 && sl <= entry))
   {
      c_stopInvalido++;
      LogRecusa(StringFormat("preco ja alem do stop (gap): entrada %.2f SL %.2f", entry, sl));
      return;
   }

   double riskDist = MathAbs(entry - sl);

   //--- v6: stop pequeno demais perto do spread = custo come o trade
   double spreadPreco = tk.ask - tk.bid;
   if(InpMinRSpread > 0 && riskDist < InpMinRSpread * spreadPreco)
   {
      c_rSpread++;
      LogRecusa(StringFormat("R %.2f < %.1f x spread %.2f", riskDist, InpMinRSpread, spreadPreco));
      return;
   }
   double tp = NormalizeDouble(entry + dir * riskDist * InpPayoffRatio, digits);

   //--- lote pelo risco
   double tickValue = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);
   double tickSize  = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   double vMin  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double vMax  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   double vStep = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   if(tickValue <= 0 || tickSize <= 0 || vStep <= 0) return;

   double base      = InpRiscoSobreEquity ? AccountInfoDouble(ACCOUNT_EQUITY) : AccountInfoDouble(ACCOUNT_BALANCE);
   double riskMoney = base * InpRiskPercent / 100.0;
   double lossPerLot = riskDist / tickSize * tickValue;
   if(lossPerLot <= 0) return;

   double lot = MathFloor((riskMoney / lossPerLot) / vStep) * vStep;
   if(lot < vMin)
   {
      double riscoMinPct = (base > 0) ? vMin * lossPerLot / base * 100.0 : 999;
      if(InpRecusarRiscoAcima && riscoMinPct > InpRiskPercent * InpToleranciaRisco)
      {
         c_lote++;
         LogRecusa(StringFormat("lote minimo %.2f arrisca %.2f%% (> %.2f%%): stop %.2f de preco, conta %.2f",
                   vMin, riscoMinPct, InpRiskPercent * InpToleranciaRisco, riskDist, base));
         return;
      }
      lot = vMin;
   }
   if(lot > vMax) lot = vMax;
   int volDig = (int)MathMax(0, MathCeil(-MathLog10(vStep)));
   lot = NormalizeDouble(lot, volDig);

   //--- margem
   double margem = 0;
   ENUM_ORDER_TYPE ot = (dir > 0) ? ORDER_TYPE_BUY : ORDER_TYPE_SELL;
   if(!OrderCalcMargin(ot, _Symbol, lot, entry, margem) || margem > AccountInfoDouble(ACCOUNT_MARGIN_FREE))
   {
      c_margem++;
      LogRecusa(StringFormat("margem insuficiente: lote %.2f precisa %.2f, livre %.2f", lot, margem, AccountInfoDouble(ACCOUNT_MARGIN_FREE)));
      return;
   }

   string cmt = StringFormat("F6 R=%.2f", riskDist);
   bool ok;
   if(limitada)
      ok = (dir > 0) ? trade.BuyLimit(lot, entry, _Symbol, sl, tp, ORDER_TIME_GTC, 0, cmt)
                     : trade.SellLimit(lot, entry, _Symbol, sl, tp, ORDER_TIME_GTC, 0, cmt);
   else
      ok = (dir > 0) ? trade.Buy(lot, _Symbol, 0, sl, tp, cmt) : trade.Sell(lot, _Symbol, 0, sl, tp, cmt);
   if(ok && limitada) c_limEnviada++;
   uint rc = trade.ResultRetcode();
   if(!ok || (rc != TRADE_RETCODE_DONE && rc != TRADE_RETCODE_PLACED && rc != TRADE_RETCODE_DONE_PARTIAL))
   {
      c_retcode++;
      PrintFormat("FALCON v6 ERRO ao enviar %s %.2f: retcode %u (%s) erro %d",
                  dir > 0 ? "COMPRA" : "VENDA", lot, rc, trade.ResultRetcodeDescription(), GetLastError());
      return;
   }
   c_entradas++;
   PrintFormat("FALCON v6 %s%s %.2f @ %.2f | SL %.2f TP %.2f | R %.2f de preco = %.2f %s (%.2f%%) | caixote %.2f-%.2f | ATR %.2f medio %.2f",
               dir > 0 ? "COMPRA" : "VENDA", limitada ? " LIMITADA" : "", lot, limitada ? entry : trade.ResultPrice(), sl, tp, riskDist,
               lot * lossPerLot, AccountInfoString(ACCOUNT_CURRENCY), (base > 0 ? lot * lossPerLot / base * 100.0 : 0),
               boxLow, boxHigh, atr_atual, atr_medio);
}

//+------------------------------------------------------------------+
//| Secao 4: BE a X R e trailing pelas max/min dos M candles fechados|
//+------------------------------------------------------------------+
void GerenciaTrailing()
{
   ulong tkt = PosicaoDoRobo();
   if(tkt == 0 || !PositionSelectByTicket(tkt)) return;

   MqlTick tk;
   if(!SymbolInfoTick(_Symbol, tk) || tk.bid <= 0 || tk.ask <= 0 || tk.ask < tk.bid) return;

   long   tipo  = PositionGetInteger(POSITION_TYPE);
   double open  = PositionGetDouble(POSITION_PRICE_OPEN);
   double sl    = PositionGetDouble(POSITION_SL);
   double tp    = PositionGetDouble(POSITION_TP);
   if(tp <= 0) return;
   double R = MathAbs(tp - open) / InpPayoffRatio;   // 1R original (o robo nunca muda o TP)
   if(R <= 0) return;

   int    digits  = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
   double point   = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   double minDist = (double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * point;
   double tickSz  = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   bool   compra  = (tipo == POSITION_TYPE_BUY);

   bool beFeito = compra ? (sl >= open) : (sl > 0 && sl <= open);
   double novo  = sl;

   if(!beFeito)
   {
      double favor = compra ? (tk.bid - open) : (open - tk.ask);
      if(favor < InpGatilhoBreakevenR * R) return;
      novo = open;
   }
   else
   {
      if(!InpTrailingEstrutural) return;
      int M = InpTrailingBarras;
      if(compra)
      {
         int il = iLowest(_Symbol, _Period, MODE_LOW, M, 1);
         if(il < 0) return;
         novo = MathMax(sl, iLow(_Symbol, _Period, il));
      }
      else
      {
         int ih = iHighest(_Symbol, _Period, MODE_HIGH, M, 1);
         if(ih < 0) return;
         novo = MathMin(sl, iHigh(_Symbol, _Period, ih));
      }
   }

   // STOPS_LEVEL: compra precisa SL <= bid - minDist; venda SL >= ask + minDist
   if(compra) novo = MathMin(novo, tk.bid - minDist);
   else       novo = MathMax(novo, tk.ask + minDist);
   novo = NormalizeDouble(novo, digits);

   bool melhora = compra ? (novo > sl + tickSz / 2) : (sl <= 0 || novo < sl - tickSz / 2);
   if(!melhora) return;
   if(compra ? (novo >= tk.bid) : (novo <= tk.ask)) return;

   if(trade.PositionModify(tkt, novo, tp))
   {
      if(!beFeito) c_be++; else c_trail++;
      if(InpLogDetalhado)
         PrintFormat("FALCON v6 %s: SL %.2f -> %.2f (entrada %.2f, R %.2f)", beFeito ? "trailing" : "breakeven", sl, novo, open, R);
   }
   else
      PrintFormat("FALCON v6 ERRO ao mover SL: retcode %u (%s)", trade.ResultRetcode(), trade.ResultRetcodeDescription());
}

//+------------------------------------------------------------------+
//| Trailing stop do TANGO v7 (linhas 1051-1330). Trocas so de nome: |
//| m_bot.m_trade->trade, InpSlippage->InpDesvioPontos,              |
//| m_bot.m_magic_number->InpMagicNumber, m_nomeAtivo->_Symbol,      |
//| m_bot.PrecoSano(symbol)->PrecoSano(tick) do FALCON               |
//| No v5 LIGADO por padrao (pedido do usuario 06/12).              |
//+------------------------------------------------------------------+
void ApplyTrailingStop(string symbol)
{
   if(!InpTrailingStop) return;
   MqlTick tkTrail; if(!PrecoSano(tkTrail)) return; // FALCON v6: PrecoSano proprio (feed corrompido -> nao move SL)

   //--- QUEN v28 (copiado): por candle, o trailing roda 1x na abertura de cada candle e usa o
   //    fechamento do candle anterior como preco de referencia (igual no teste e
   //    ao vivo; por tick o resultado depende de quantos ticks o terminal recebe)
   double refClose = 0;
   if(InpTrailingPorCandle)
   {
      ENUM_TIMEFRAMES tfTrail = (ENUM_TIMEFRAMES)_Period;   // FALCON v6: timeframe do grafico (QUEN: m_intervalo_tempo_grafico)
      datetime barTime = iTime(symbol, tfTrail, 0);
      if(barTime == 0 || barTime == g_lastBarTimeTrail) return;
      refClose = iClose(symbol, tfTrail, 1);
      if(refClose <= 0) return;
      g_lastBarTimeTrail = barTime;
   }

   double point = SymbolInfoDouble(symbol, SYMBOL_POINT);

   for(int i = PositionsTotal() - 1; i >= 0; i--) {
      ulong ticket = PositionGetTicket(i);
      if(!PositionSelectByTicket(ticket))              continue;
      if(PositionGetInteger(POSITION_MAGIC) != InpMagicNumber) continue;
      if(PositionGetString(POSITION_SYMBOL) != symbol) continue;

      double openPrice = PositionGetDouble(POSITION_PRICE_OPEN);
      double currentPrice = PositionGetDouble(POSITION_PRICE_CURRENT);
      double currentSL = PositionGetDouble(POSITION_SL);
      double currentTP = PositionGetDouble(POSITION_TP);
      double bid       = SymbolInfoDouble(symbol, SYMBOL_BID);
      double ask       = SymbolInfoDouble(symbol, SYMBOL_ASK);
      long   posType   = PositionGetInteger(POSITION_TYPE);

      if(currentTP == 0) continue;

      double profit  = 0;
      double newSL   = 0;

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
         if(trade.PositionClose(ticket, InpDesvioPontos)){
            numTime++;
            continue;
         }
      }
      
      if(posType == POSITION_TYPE_BUY){
      
         double px = InpTrailingPorCandle ? refClose : bid;   // QUEN v28: referencia do trailing
         profit = (px - openPrice) / point;

      } else if(posType == POSITION_TYPE_SELL) {
      
         double px = InpTrailingPorCandle ? refClose : ask;   // QUEN v28: referencia do trailing
         profit = (openPrice - px) / point;

      }
      
      double ultmMaxDiff = (g_posicoes[idx].ultmMax == -999999999999 ? 0: 1)*(g_posicoes[idx].ultmMax>0 && profit<0 || g_posicoes[idx].ultmMax<0 && profit>0 || g_posicoes[idx].ultmMax>0 && profit>0 && profit < g_posicoes[idx].ultmMax?-1:1)*MathAbs(g_posicoes[idx].ultmMax - profit);
      
      if(profit > InpTrailingStopStart) {
      
         if(profit <= InpTrailingStopLimit && ultmMaxDiff <= -1*MathAbs(InpTrailingStopDiff1)) {
            if(trade.PositionClose(ticket, InpDesvioPontos)){
               numTime++;
               g_posicoes[idx].ultmMaxDiff = ultmMaxDiff;
               continue;
            }
         } else if (profit > InpTrailingStopLimit && ultmMaxDiff <= -1*MathAbs(InpTrailingStopDiff2)) {
            if(trade.PositionClose(ticket, InpDesvioPontos)){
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

   return _Symbol == ativo && InpMagicNumber == mn;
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

   return _Symbol == ativo && InpMagicNumber == mn;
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
   g_posicoes[novoTamanho - 1].ultmMaxDiff = -999999999999;
   g_posicoes[novoTamanho - 1].ultmMaxDiffMov = -999999999999;
   g_posicoes[novoTamanho - 1].ultmGainTime = -1;
   g_posicoes[novoTamanho - 1].sl     = 0;
   g_posicoes[novoTamanho - 1].openSL = 0;
   g_posicoes[novoTamanho - 1].distSL = 0;
   g_posicoes[novoTamanho - 1].step   = -1;
 
   PrintFormat("[" + (string)InpMagicNumber + "] - Posição adicionada: ticket=%I64u tipo=%s preco_referencia=%.5f",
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
 
   PrintFormat("[" + (string)InpMagicNumber + "] - Posição removida (fechada): ticket=%I64u", g_posicoes[idx].ticket);
 
   // desloca os elementos seguintes uma posição para trás
   for(int i = idx; i < tamanho - 1; i++)
      g_posicoes[i] = g_posicoes[i + 1];
 
   ArrayResize(g_posicoes, tamanho - 1);
}

//+------------------------------------------------------------------+
//| OnTester composto da casa (copiado literal do FALCON v4/TANGO v7)|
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
