//+------------------------------------------------------------------+
//|                                                       FALCON.mq5 |
//|  FALCON v1 - Scalping de 15 segundos com Preco Medio Tecnico e   |
//|  Parcial de Protecao (WIN / XAUUSD)                              |
//|                                                                  |
//|  REESCRITO 24/11/2026 seguindo o roteiro LITERALMENTE.           |
//|  Inputs com os nomes do roteiro (inp_*). Nada de indicador:      |
//|  so OHLC, iHighest/iLowest, variacao percentual e volume.        |
//|                                                                  |
//|  Passo 1 CheckContextM5()      vies por topo/fundo + variacao %  |
//|  Passo 2 Update15sCandles()    candles de 15s (CopyTicks/timer)  |
//|          CheckTrigger15s()     rompimento de maxima/minima       |
//|          CheckVolumeFilter()   volume >= media x fator           |
//|  Passo 3 ManageAverageAndPartial()  lote adicional (medio)       |
//|  Passo 4 ExecutaParcial()      fecha o adicional, SL no medio    |
//|  Passo 5 UpdateTrailingStopM5() alvo OU trailing nas M5          |
//|                                                                  |
//|  O que NAO esta no roteiro e foi mantido por regra da casa:      |
//|  - BASE (rolagem do contrato WIN, PrecoSano, harness backtest)   |
//|  - inicio/termino em ENUM_TIMES; termino cancela E fecha         |
//|  - OnTester composto copiado literal do TANGO v5                 |
//|  - no testador o timer de 250ms nao roda (os ticks alimentam os  |
//|    candles); em conta ele roda como o roteiro pede               |
//|                                                                  |
//|  Precos: lidos SEMPRE do tick atual (SymbolInfoTick). NAO usar   |
//|  m_bot.compra()/venda(): na BASE compra()=BID, venda()=ASK e o   |
//|  valor so atualiza em barra nova do grafico (quote velho).       |
//+------------------------------------------------------------------+
#property copyright "Expert Developer"
#property version   "1.10"
#property description "FALCON v1 - scalp 15s: preco puro, variacao % e volume; medio tecnico + parcial de protecao"
#property strict

#include "./../BASE/base.bot.mqh"

//=============================================================================
// A. Configuracoes de Ativo e Timeframe
//=============================================================================
input group "A. Ativo e Timeframe"
input ENUM_TIMEFRAMES inp_TimeframeExecucao = PERIOD_CURRENT; // Execucao: ATUAL = candles de 15s | M1 = fallback (testador OHLC)
input ENUM_TIMEFRAMES inp_TimeframeContexto = PERIOD_M5;      // Contexto macro (topo/fundo)
input ulong           inp_MagicNumber       = 150015;         // Numero magico

//=============================================================================
// B. Identificacao de Topos, Fundos e Variacao (Filtro M5)
//=============================================================================
input group "B. Topos, Fundos e Variacao (Filtro M5)"
input bool   inp_UsarFiltroM5             = true;  // Ativar filtro de contexto M5
input int    inp_PeriodoEstruturaM5       = 50;    // Janela M5 (candles) do ultimo Topo e Fundo
input double inp_VariacaoMinimaPercentual = 0.5;   // Variacao minima % desde o Topo (compra) / Fundo (venda); 0 = desliga
input int    inp_ToleranciaZonaPontos     = 150;   // Tolerancia ao redor do Topo/Fundo (pontos)

//=============================================================================
// C. Filtro de Volume (15s / M5)
//=============================================================================
input group "C. Filtro de Volume"
input bool   inp_UsarFiltroVolume = true;  // Exigir volume acima da media no candle de gatilho
input int    inp_PeriodoVolume    = 10;    // Candles anteriores da media simples de volume
input double inp_FatorVolume      = 1.2;   // Multiplicador minimo sobre a media

//=============================================================================
// D. Gestao de Lotes e Posicao
//=============================================================================
input group "D. Lotes e Posicao"
input double inp_LoteInicial   = 1.0;  // Lote da entrada inicial
input double inp_LoteAdicional = 1.0;  // Lote da entrada de ajuste (medio)
input int    inp_MaxPosicoes   = 2;    // Maximo de entradas na operacao (inicial + adicionais)

//=============================================================================
// E. Gatilhos de Preco, Parciais e Alvos (15s)
//=============================================================================
input group "E. Gatilhos, Parciais e Alvos"
input int  inp_CandlesConfirmacao   = 3;     // Candles de 15s anteriores cuja maxima/minima deve ser rompida
input int  inp_DistanciaMedioPontos = 100;   // Recuo contra a posicao que autoriza o lote adicional (pontos)
input int  inp_ParcialPontos        = 80;    // Pontos a favor da entrada do lote adicional para a parcial
input int  inp_StopLossPontos       = 300;   // Stop Loss a partir do preco medio (pontos)
input int  inp_TakeProfitPontos     = 600;   // Take Profit a partir do preco medio (pontos)
input bool inp_TrailingM5           = false; // Passo 5 do residual: false = alvo TP | true = trailing nas min/max do M5

//=============================================================================
// F. Seguranca e Spread
//=============================================================================
input group "F. Seguranca e Spread"
input int inp_SpreadMaximo = 30;  // Spread maximo para enviar ordem (pontos)

//=============================================================================
// Casa (fora do roteiro)
//=============================================================================
input group "Casa: ativo, horario e backtest (fora do roteiro)"
input string     nmAtivo             = "";          // Ativo ("" = grafico; "WIN" = contrato vigente com rolagem)
input string     InpOrderComment     = "FALCON_v1"; // Comentario das ordens
input ENUM_TIMES inicio              = TIME_0905;   // Primeira entrada permitida (TIME_NONE = sem limite)
input ENUM_TIMES termino             = TIME_1730;   // Fim do dia: cancela pendentes E fecha posicao
input double     InpSlippage         = 10;
input double     InpSlippageMin      = 0;
input bool       slippage_rand       = false;
input bool       a_cada              = false;
input int        a_cada_ordens       = 3;
input int        perde_tantas_ordens = 0;
input bool       isbacktest          = false;       // Harness de slippage do backtest

//+------------------------------------------------------------------+
//| Estado                                                            |
//+------------------------------------------------------------------+
#define SEG_CANDLE 15

struct Candle {
   datetime t;
   double   o, h, l, c;
   double   v;
};

struct Operacao {
   int      dir;             // +1 comprado, -1 vendido, 0 sem operacao
   int      entradas;        // entradas executadas (inicial + adicionais)
   double   ultimaEntrada;   // preco de execucao da ultima entrada
   double   loteUltimo;      // lote da ultima entrada (o que a parcial fecha)
   ulong    ticketUltimo;    // ticket da ultima entrada (hedging)
   double   somaEnt, volEnt; // soma preco*lote e lotes das entradas
   double   somaSai, volSai; // soma preco*lote e lotes das saidas parciais
   double   sl, tp;          // SL/TP vigentes
   bool     recuoAtingido;   // preco ja recuou inp_DistanciaMedioPontos contra a ultima entrada
   bool     parcialFeita;
   double   slProtecao;      // novo preco medio (puxado) apos a parcial
   bool     protecaoAplicada;
};

BaseBot  *m_bot;
string    g_sym      = "";
bool      g_hedging  = false;

Candle    g_c[];               // g_c[0] = ultimo candle FECHADO
int       g_nc       = 0;
int       g_cap      = 0;
bool      g_candleNovo = false;  // fechou candle desde o ultimo processamento

bool      g_bkAberto = false;  // candle de 15s em formacao
datetime  g_bkT      = 0;
double    g_bkO = 0, g_bkH = 0, g_bkL = 0, g_bkC = 0, g_bkVolReal = 0;
long      g_bkTicks  = 0;
datetime  g_ultFechT = 0;
long      g_ultMsc   = 0;
int       g_ultMscQtd = 0;
bool      g_volumeReal = false;
datetime  g_nativoUlt = 0;

Operacao  g_op;
int       g_viesLogado = 99;

string Tag()    { return "[" + (string)inp_MagicNumber + "] - [FALCON] "; }
bool   Tester() { return MQLInfoInteger(MQL_TESTER) || MQLInfoInteger(MQL_OPTIMIZATION); }

//--- log repetitivo no maximo 1x por minuto por chave
void LogThr(string chave, string msg) {
   static string   ultChave = "";
   static datetime ultHora  = 0;
   if(chave == ultChave && TimeCurrent() - ultHora < 60) return;
   ultChave = chave; ultHora = TimeCurrent();
   Print(msg);
}

//+------------------------------------------------------------------+
//| Utilitarios de preco, lote e horario                              |
//+------------------------------------------------------------------+
double Pts(double p) { return p * SymbolInfoDouble(g_sym, SYMBOL_POINT); }

double TickSize() {
   double t = SymbolInfoDouble(g_sym, SYMBOL_TRADE_TICK_SIZE);
   if(t <= 0) t = SymbolInfoDouble(g_sym, SYMBOL_POINT);
   return t;
}

//--- arredonda ao tick: modo 0 = mais proximo, +1 = para cima, -1 = para baixo
double NormPreco(double p, int modo = 0) {
   double t = TickSize();
   if(t > 0) {
      double q = p / t;
      q = (modo > 0) ? MathCeil(q - 1e-9) : (modo < 0) ? MathFloor(q + 1e-9) : MathRound(q);
      p = q * t;
   }
   return NormalizeDouble(p, (int)SymbolInfoInteger(g_sym, SYMBOL_DIGITS));
}

double NormLote(double v) {
   double step = SymbolInfoDouble(g_sym, SYMBOL_VOLUME_STEP);
   double vmin = SymbolInfoDouble(g_sym, SYMBOL_VOLUME_MIN);
   double vmax = SymbolInfoDouble(g_sym, SYMBOL_VOLUME_MAX);
   if(step > 0) v = MathFloor(v / step + 1e-9) * step;
   if(vmin > 0 && v < vmin) v = vmin;
   if(vmax > 0 && v > vmax) v = vmax;
   return NormalizeDouble(v, 8);
}

bool Cotacao(double &bid, double &ask) {
   MqlTick t;
   if(!SymbolInfoTick(g_sym, t)) return false;
   bid = t.bid; ask = t.ask;
   return bid > 0 && ask > 0 && ask >= bid;
}

datetime InicioDoDia(datetime t) { return t - (t % 86400); }
int      MinutoDoDia(datetime t) { return (int)((t % 86400) / 60); }

datetime Hoje(ENUM_TIMES hora) {
   if(hora == TIME_NONE) return 0;
   return InicioDoDia(TimeCurrent()) + MinutoDoDia(retornaData(hora)) * 60;
}

bool EntradaPermitida(datetime agora) {
   if(inicio != TIME_NONE && agora < Hoje(inicio)) return false;
   if(termino != TIME_NONE && agora >= Hoje(termino)) return false;
   return true;
}

//+------------------------------------------------------------------+
//| Posicao agregada do robo (netting = 1 posicao; hedging = soma)    |
//+------------------------------------------------------------------+
bool PosicaoAtual(int &dir, double &vol, double &medio) {
   dir = 0; vol = 0; medio = 0;
   double somaP = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--) {
      ulong t = PositionGetTicket(i);
      if(t == 0 || !PositionSelectByTicket(t)) continue;
      if(PositionGetInteger(POSITION_MAGIC) != (long)inp_MagicNumber) continue;
      if(PositionGetString(POSITION_SYMBOL) != g_sym) continue;
      int d = PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY ? 1 : -1;
      if(dir == 0) dir = d;
      else if(dir != d) continue;
      double v = PositionGetDouble(POSITION_VOLUME);
      vol   += v;
      somaP += PositionGetDouble(POSITION_PRICE_OPEN) * v;
   }
   if(vol <= 0) { dir = 0; return false; }
   medio = somaP / vol;
   return true;
}

ulong TicketPosicao() {
   for(int i = PositionsTotal() - 1; i >= 0; i--) {
      ulong t = PositionGetTicket(i);
      if(t == 0 || !PositionSelectByTicket(t)) continue;
      if(PositionGetInteger(POSITION_MAGIC) != (long)inp_MagicNumber) continue;
      if(PositionGetString(POSITION_SYMBOL) != g_sym) continue;
      return t;
   }
   return 0;
}

//+------------------------------------------------------------------+
//| Passo 2a: candles de 15s (OHLC + volume) em buffer interno        |
//+------------------------------------------------------------------+
void ZeraCandles() {
   g_nc = 0; g_candleNovo = false;
   g_bkAberto = false; g_bkT = 0; g_ultFechT = 0;
   g_ultMsc = 0; g_ultMscQtd = 0; g_volumeReal = false; g_nativoUlt = 0;
}

void EmpurraCandle(const Candle &b) {
   for(int i = g_cap - 1; i >= 1; i--) g_c[i] = g_c[i - 1];
   g_c[0] = b;
   if(g_nc < g_cap) g_nc++;
}

void FechaCandle15s() {
   if(!g_bkAberto) return;
   Candle b;
   b.t = g_bkT; b.o = g_bkO; b.h = g_bkH; b.l = g_bkL; b.c = g_bkC;
   b.v = g_volumeReal ? g_bkVolReal : (double)g_bkTicks;
   EmpurraCandle(b);
   g_ultFechT   = g_bkT;
   g_bkAberto   = false;
   g_candleNovo = true;
}

//--- contaVolume=false: tick do SymbolInfoTick (sem garantia de volume do negocio)
void ProcessaTick(const MqlTick &t, bool contaVolume) {
   double px = (t.last > 0) ? t.last : t.bid;   // B3: ultimo negocio; forex: bid
   if(px <= 0) return;
   datetime bt = t.time - (t.time % SEG_CANDLE);
   if(g_ultFechT > 0 && bt <= g_ultFechT) return;   // tick atrasado de candle ja fechado

   if(g_bkAberto && bt != g_bkT) FechaCandle15s();
   if(!g_bkAberto) {
      g_bkAberto = true; g_bkT = bt;
      g_bkO = px; g_bkH = px; g_bkL = px; g_bkC = px;
      g_bkVolReal = 0; g_bkTicks = 0;
   }
   if(px > g_bkH) g_bkH = px;
   if(px < g_bkL) g_bkL = px;
   g_bkC = px;
   g_bkTicks++;
   if(contaVolume && ((t.flags & TICK_FLAG_VOLUME) != 0 || (t.flags & TICK_FLAG_LAST) != 0)) {
      double v = (t.volume_real > 0) ? t.volume_real : (double)t.volume;
      if(v > 0) { g_bkVolReal += v; g_volumeReal = true; }
   }
}

//--- fallback: candle nativo de inp_TimeframeExecucao (M1 no testador OHLC)
void AtualizaCandlesNativos() {
   datetime t0 = iTime(g_sym, inp_TimeframeExecucao, 0);
   if(t0 == 0 || t0 == g_nativoUlt) return;
   MqlRates r[];
   ArraySetAsSeries(r, true);
   int n = CopyRates(g_sym, inp_TimeframeExecucao, 1, g_cap, r);   // r[0] = ultimo fechado
   if(n <= 0) return;
   bool real = false;
   for(int i = 0; i < n; i++) if(r[i].real_volume > 0) { real = true; break; }
   for(int i = 0; i < n; i++) {
      g_c[i].t = r[i].time; g_c[i].o = r[i].open; g_c[i].h = r[i].high;
      g_c[i].l = r[i].low;  g_c[i].c = r[i].close;
      g_c[i].v = real ? (double)r[i].real_volume : (double)r[i].tick_volume;
   }
   g_nc = n;
   if(g_nativoUlt != 0) g_candleNovo = true;   // a carga inicial nao e sinal
   g_nativoUlt = t0;
}

void Update15sCandles() {
   if(inp_TimeframeExecucao != PERIOD_CURRENT) { AtualizaCandlesNativos(); return; }

   bool primeira = (g_ultMsc == 0);
   ulong de = primeira ? (ulong)(TimeCurrent() - SEG_CANDLE * (g_cap + 2)) * 1000 : (ulong)g_ultMsc;

   MqlTick tk[];
   int n = CopyTicks(g_sym, tk, COPY_TICKS_ALL, de, 100000);
   if(n > 0) {
      long msc0 = g_ultMsc;
      int  qtd0 = g_ultMscQtd, pulados = 0;
      for(int i = 0; i < n; i++) {
         if(tk[i].time_msc < msc0) continue;
         if(tk[i].time_msc == msc0 && pulados < qtd0) { pulados++; continue; }   // ja processado
         ProcessaTick(tk[i], true);
         if(tk[i].time_msc == g_ultMsc) g_ultMscQtd++;
         else { g_ultMsc = tk[i].time_msc; g_ultMscQtd = 1; }
      }
   } else {
      MqlTick t;
      if(SymbolInfoTick(g_sym, t) && t.time_msc > g_ultMsc) {
         ProcessaTick(t, false);
         g_ultMsc = t.time_msc; g_ultMscQtd = 1;
      }
   }
   if(primeira) g_candleNovo = false;   // historico de partida nao e sinal

   //--- em conta o candle fecha pelo relogio (timer 250ms), mesmo sem tick novo
   if(g_bkAberto && !Tester() && TimeTradeServer() >= g_bkT + SEG_CANDLE) FechaCandle15s();
}

//+------------------------------------------------------------------+
//| Passo 2b: gatilho de rompimento                                   |
//| compra: maxima do candle fechado > maxima dos N anteriores        |
//| venda : minima do candle fechado < minima dos N anteriores        |
//+------------------------------------------------------------------+
bool CheckTrigger15s(int dir) {
   int N = inp_CandlesConfirmacao;
   if(g_nc < N + 1) return false;
   double mx = g_c[1].h, mn = g_c[1].l;
   for(int i = 2; i <= N; i++) {
      if(g_c[i].h > mx) mx = g_c[i].h;
      if(g_c[i].l < mn) mn = g_c[i].l;
   }
   if(dir > 0 && g_c[0].h > mx) {
      PrintFormat("%sgatilho COMPRA: maxima %.2f rompeu a maxima %.2f dos %d candles anteriores",
                  Tag(), g_c[0].h, mx, N);
      return true;
   }
   if(dir < 0 && g_c[0].l < mn) {
      PrintFormat("%sgatilho VENDA: minima %.2f rompeu a minima %.2f dos %d candles anteriores",
                  Tag(), g_c[0].l, mn, N);
      return true;
   }
   return false;
}

//+------------------------------------------------------------------+
//| Passo 2c: volume do candle de rompimento >= media x fator         |
//+------------------------------------------------------------------+
bool CheckVolumeFilter() {
   if(!inp_UsarFiltroVolume) return true;
   int P = inp_PeriodoVolume;
   if(g_nc < P + 1) return false;
   double soma = 0;
   for(int i = 1; i <= P; i++) soma += g_c[i].v;
   double media = soma / P;
   bool ok = media > 0 && g_c[0].v >= media * inp_FatorVolume;
   PrintFormat("%svolume %.0f vs media %.1f x %.2f = %.1f -> %s",
               Tag(), g_c[0].v, media, inp_FatorVolume, media * inp_FatorVolume, ok ? "VALIDO" : "insuficiente");
   return ok;
}

//+------------------------------------------------------------------+
//| Passo 1: vies por preco puro e variacao percentual (M5)           |
//| retorna +1 comprador, -1 vendedor, 0 sem vies                     |
//+------------------------------------------------------------------+
int CheckContextM5() {
   int N = inp_PeriodoEstruturaM5;
   int hi = iHighest(g_sym, inp_TimeframeContexto, MODE_HIGH, N, 1);   // candles M5 fechados
   int lo = iLowest(g_sym, inp_TimeframeContexto, MODE_LOW,  N, 1);
   if(hi < 0 || lo < 0) return 0;
   double topo  = iHigh(g_sym, inp_TimeframeContexto, hi);
   double fundo = iLow(g_sym, inp_TimeframeContexto, lo);
   double bid, ask;
   if(topo <= 0 || fundo <= 0 || !Cotacao(bid, ask)) return 0;
   double preco = (bid + ask) / 2.0;

   double queda = (topo - preco) / topo * 100.0;    // % abaixo do ultimo Topo
   double alta  = (preco - fundo) / fundo * 100.0;  // % acima do ultimo Fundo
   double tol   = Pts(inp_ToleranciaZonaPontos);

   bool compraPct  = inp_VariacaoMinimaPercentual > 0 && queda >= inp_VariacaoMinimaPercentual;
   bool compraZona = MathAbs(preco - fundo) <= tol;
   bool vendaPct   = inp_VariacaoMinimaPercentual > 0 && alta >= inp_VariacaoMinimaPercentual;
   bool vendaZona  = MathAbs(topo - preco) <= tol;

   bool compra = compraPct || compraZona;
   bool venda  = vendaPct  || vendaZona;

   //--- os dois liberados ao mesmo tempo: vence o criterio percentual ("prioritariamente");
   //--- se os dois satisfazem o percentual, vence a variacao maior; empate = sem vies
   int vies = 0;
   if(compra && !venda)       vies = 1;
   else if(venda && !compra)  vies = -1;
   else if(compra && venda) {
      if(compraPct && !vendaPct)      vies = 1;
      else if(vendaPct && !compraPct) vies = -1;
      else if(compraPct && vendaPct)  vies = (queda > alta) ? 1 : (alta > queda) ? -1 : 0;
   }

   if(vies != g_viesLogado) {
      g_viesLogado = vies;
      PrintFormat("%svies M5 = %s | topo %.2f fundo %.2f preco %.2f | queda desde topo %.2f%% alta desde fundo %.2f%% | zona fundo %s zona topo %s",
                  Tag(), vies > 0 ? "COMPRADOR" : vies < 0 ? "VENDEDOR" : "nenhum",
                  topo, fundo, preco, queda, alta, compraZona ? "sim" : "nao", vendaZona ? "sim" : "nao");
   }
   return vies;
}

//+------------------------------------------------------------------+
//| Validacoes pre-ordem: spread, margem, stops                       |
//+------------------------------------------------------------------+
bool SpreadOK() {
   double bid, ask;
   if(!Cotacao(bid, ask)) return false;
   double pt = SymbolInfoDouble(g_sym, SYMBOL_POINT);
   double s  = (double)SymbolInfoInteger(g_sym, SYMBOL_SPREAD);
   if(pt > 0) s = MathMax(s, (ask - bid) / pt);
   if(s > inp_SpreadMaximo) {
      LogThr("spread", StringFormat("%sspread %.0f pts > maximo %d - ordem nao enviada", Tag(), s, inp_SpreadMaximo));
      return false;
   }
   return true;
}

bool MargemOK(int dir, double lote, double preco) {
   double m = 0;
   if(!OrderCalcMargin(dir > 0 ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, g_sym, lote, preco, m)) {
      PrintFormat("%sfalha ao calcular margem (erro %d)", Tag(), GetLastError());
      return false;
   }
   double livre = AccountInfoDouble(ACCOUNT_MARGIN_FREE);
   if(m > livre) {
      LogThr("margem", StringFormat("%smargem insuficiente: requer %.2f, livre %.2f", Tag(), m, livre));
      return false;
   }
   return true;
}

bool StopsValidos(int dir, double sl, double tp) {
   double bid, ask;
   if(!Cotacao(bid, ask)) return false;
   double minDist = (double)SymbolInfoInteger(g_sym, SYMBOL_TRADE_STOPS_LEVEL) * SymbolInfoDouble(g_sym, SYMBOL_POINT);
   if(minDist < TickSize()) minDist = TickSize();
   if(dir > 0) {
      if(sl > 0 && sl > bid - minDist) return false;
      if(tp > 0 && tp < bid + minDist) return false;
   } else {
      if(sl > 0 && sl < ask + minDist) return false;
      if(tp > 0 && tp > ask - minDist) return false;
   }
   return true;
}

bool AplicaSLTP(double sl, double tp) {
   bool tudoOk = true;
   for(int i = PositionsTotal() - 1; i >= 0; i--) {
      ulong t = PositionGetTicket(i);
      if(t == 0 || !PositionSelectByTicket(t)) continue;
      if(PositionGetInteger(POSITION_MAGIC) != (long)inp_MagicNumber) continue;
      if(PositionGetString(POSITION_SYMBOL) != g_sym) continue;
      double meio = TickSize() / 2;
      if(MathAbs(PositionGetDouble(POSITION_SL) - sl) < meio && MathAbs(PositionGetDouble(POSITION_TP) - tp) < meio) continue;
      if(!m_bot.m_trade.PositionModify(t, sl, tp)) {
         PrintFormat("%sfalha ao ajustar SL %.2f / TP %.2f: retcode %d", Tag(), sl, tp, m_bot.m_trade.ResultRetcode());
         tudoOk = false;
      }
   }
   return tudoOk;
}

//--- envia a mercado; devolve o preco executado
bool EnviaMercado(int dir, double lote, double sl, double tp, string comentario, double &fill) {
   if(m_bot.pulaOrdem()) return false;
   bool ok = (dir > 0) ? m_bot.m_trade.Buy(lote, g_sym, 0, sl, tp, comentario)
                       : m_bot.m_trade.Sell(lote, g_sym, 0, sl, tp, comentario);
   uint rc = m_bot.m_trade.ResultRetcode();
   if(!ok || (rc != TRADE_RETCODE_DONE && rc != TRADE_RETCODE_DONE_PARTIAL && rc != TRADE_RETCODE_PLACED)) {
      PrintFormat("%sordem recusada: retcode %d (%s)", Tag(), rc, m_bot.m_trade.ResultRetcodeDescription());
      return false;
   }
   fill = m_bot.m_trade.ResultPrice();
   if(fill <= 0) {
      double bid, ask;
      if(Cotacao(bid, ask)) fill = (dir > 0) ? ask : bid;
   }
   return true;
}

//--- SL e TP a partir do preco medio ponderado das entradas
void RecalculaSLTP() {
   if(g_op.volEnt <= 0) return;
   double medio = g_op.somaEnt / g_op.volEnt;
   g_op.sl = NormPreco(medio - g_op.dir * Pts(inp_StopLossPontos));
   g_op.tp = NormPreco(medio + g_op.dir * Pts(inp_TakeProfitPontos));
   if(StopsValidos(g_op.dir, g_op.sl, g_op.tp)) AplicaSLTP(g_op.sl, g_op.tp);
   else PrintFormat("%sSL %.2f / TP %.2f do medio %.2f invalidos frente ao preco atual - mantidos os da ordem",
                    Tag(), g_op.sl, g_op.tp, medio);
}

//+------------------------------------------------------------------+
//| Entrada inicial a mercado                                         |
//+------------------------------------------------------------------+
void AbreInicial(int dir) {
   if(!m_bot.PrecoSano() || !SpreadOK()) return;
   double bid, ask;
   if(!Cotacao(bid, ask)) return;
   double preco = (dir > 0) ? ask : bid;
   double lote  = NormLote(inp_LoteInicial);
   if(!MargemOK(dir, lote, preco)) return;

   double sl = NormPreco(preco - dir * Pts(inp_StopLossPontos));
   double tp = NormPreco(preco + dir * Pts(inp_TakeProfitPontos));
   if(!StopsValidos(dir, sl, tp)) {
      LogThr("stops", StringFormat("%sstops invalidos (preco %.2f SL %.2f TP %.2f) - nao envia", Tag(), preco, sl, tp));
      return;
   }

   double fill = 0;
   if(!EnviaMercado(dir, lote, sl, tp, InpOrderComment, fill)) return;

   ZeroMemory(g_op);
   g_op.dir           = dir;
   g_op.entradas      = 1;
   g_op.ultimaEntrada = fill;
   g_op.loteUltimo    = lote;
   g_op.ticketUltimo  = m_bot.m_trade.ResultOrder();
   g_op.somaEnt       = fill * lote;
   g_op.volEnt        = lote;
   g_op.sl = sl; g_op.tp = tp;
   RecalculaSLTP();   // reancora no preco realmente executado

   PrintFormat("%sENTRADA INICIAL %s %.2f @ %.2f | SL %.2f TP %.2f",
               Tag(), dir > 0 ? "COMPRA" : "VENDA", lote, fill, g_op.sl, g_op.tp);
}

//+------------------------------------------------------------------+
//| Passo 3: lote adicional (preco medio tecnico)                     |
//+------------------------------------------------------------------+
void AbreAdicional() {
   int dir = g_op.dir;
   if(!m_bot.PrecoSano() || !SpreadOK()) return;
   double bid, ask;
   if(!Cotacao(bid, ask)) return;
   double preco = (dir > 0) ? ask : bid;
   double lote  = NormLote(inp_LoteAdicional);
   if(!MargemOK(dir, lote, preco)) return;

   double medioProj = (g_op.somaEnt + preco * lote) / (g_op.volEnt + lote);
   double sl = NormPreco(medioProj - dir * Pts(inp_StopLossPontos));
   double tp = NormPreco(medioProj + dir * Pts(inp_TakeProfitPontos));
   if(!StopsValidos(dir, sl, tp)) {
      LogThr("stopsAdd", StringFormat("%smedio: stops invalidos (SL %.2f TP %.2f) - nao envia", Tag(), sl, tp));
      return;
   }

   double fill = 0;
   if(!EnviaMercado(dir, lote, sl, tp, InpOrderComment + " medio", fill)) return;

   g_op.entradas++;
   g_op.ultimaEntrada = fill;
   g_op.loteUltimo    = lote;
   g_op.ticketUltimo  = m_bot.m_trade.ResultOrder();
   g_op.somaEnt      += fill * lote;
   g_op.volEnt       += lote;
   g_op.recuoAtingido = false;
   RecalculaSLTP();

   PrintFormat("%sLOTE ADICIONAL %s %.2f @ %.2f | entradas %d | preco medio ponderado %.2f | SL %.2f TP %.2f",
               Tag(), dir > 0 ? "COMPRA" : "VENDA", lote, fill, g_op.entradas,
               g_op.somaEnt / g_op.volEnt, g_op.sl, g_op.tp);
}

//+------------------------------------------------------------------+
//| Passo 4: parcial de protecao (puxar o medio)                      |
//| Fecha o volume do lote adicional e calcula o novo preco medio da  |
//| operacao: (soma das entradas - soma das saidas) / lote restante.  |
//| Com o SL nesse preco o resultado total da operacao fica zero.     |
//+------------------------------------------------------------------+
void AplicaProtecao() {
   if(!g_op.parcialFeita || g_op.protecaoAplicada) return;
   int dir = g_op.dir;
   double sl = g_op.slProtecao;
   //--- o SL atual ja e melhor que o medio puxado: nada a fazer
   if(g_op.sl > 0 && ((dir > 0 && sl <= g_op.sl) || (dir < 0 && sl >= g_op.sl))) { g_op.protecaoAplicada = true; return; }
   if(!StopsValidos(dir, sl, g_op.tp)) {
      LogThr("protecao", StringFormat("%sprotecao pendente: preco ainda nao passou do novo medio %.2f", Tag(), sl));
      return;
   }
   if(AplicaSLTP(sl, g_op.tp)) {
      g_op.sl = sl;
      g_op.protecaoAplicada = true;
      PrintFormat("%sRISCO ZERADO: SL do residual movido para o novo preco medio %.2f (TP %.2f)", Tag(), sl, g_op.tp);
   }
}

void ExecutaParcial() {
   int    dir = g_op.dir;
   double vol = g_op.loteUltimo;
   bool   ok;
   if(g_hedging) ok = m_bot.m_trade.PositionClose(g_op.ticketUltimo);
   else {
      ulong t = TicketPosicao();
      ok = (t > 0) && m_bot.m_trade.PositionClosePartial(t, vol);
   }
   uint rc = m_bot.m_trade.ResultRetcode();
   if(!ok || (rc != TRADE_RETCODE_DONE && rc != TRADE_RETCODE_DONE_PARTIAL && rc != TRADE_RETCODE_PLACED)) {
      LogThr("parcial", StringFormat("%sfalha na parcial: retcode %d", Tag(), rc));
      return;
   }
   double fill = m_bot.m_trade.ResultPrice();
   if(fill <= 0) {
      double bid, ask;
      if(Cotacao(bid, ask)) fill = (dir > 0) ? bid : ask;
   }

   g_op.somaSai     += fill * vol;
   g_op.volSai      += vol;
   g_op.parcialFeita = true;
   double resto = g_op.volEnt - g_op.volSai;

   if(resto <= 0) {
      PrintFormat("%sPARCIAL: fechou %.2f @ %.2f, sem residual", Tag(), vol, fill);
      return;
   }
   //--- novo preco medio: arredonda para o lado protegido
   g_op.slProtecao = NormPreco((g_op.somaEnt - g_op.somaSai) / resto, dir > 0 ? 1 : -1);
   if(inp_TrailingM5) g_op.tp = 0;   // Passo 5 com trailing: residual sem alvo fixo

   PrintFormat("%sPARCIAL DE PROTECAO: fechou %.2f @ %.2f (+%.0f pts sobre a entrada adicional %.2f) | residual %.2f | novo preco medio %.2f",
               Tag(), vol, fill, (fill - g_op.ultimaEntrada) * dir / SymbolInfoDouble(g_sym, SYMBOL_POINT),
               g_op.ultimaEntrada, resto, g_op.slProtecao);
   AplicaProtecao();
}

void ManageAverageAndPartial(bool candleNovo, datetime agora) {
   double bid, ask;
   if(!Cotacao(bid, ask)) return;
   int d = g_op.dir;

   //--- Passo 4: 2+ entradas e preco inp_ParcialPontos a favor da entrada adicional
   if(g_op.entradas >= 2 && !g_op.parcialFeita) {
      double px    = (d > 0) ? bid : ask;
      double ganho = (px - g_op.ultimaEntrada) * d;
      if(ganho >= Pts(inp_ParcialPontos) && m_bot.PrecoSano()) ExecutaParcial();
   }
   if(g_op.parcialFeita) { AplicaProtecao(); return; }

   //--- Passo 3: recuo de inp_DistanciaMedioPontos contra a posicao + novo gatilho a favor + volume
   if(g_op.entradas >= inp_MaxPosicoes) return;
   double pxEnt = (d > 0) ? ask : bid;
   double recuo = (g_op.ultimaEntrada - pxEnt) * d;
   if(!g_op.recuoAtingido && recuo >= Pts(inp_DistanciaMedioPontos)) {
      g_op.recuoAtingido = true;
      PrintFormat("%srecuo de %.0f pts contra a entrada %.2f: aguardando gatilho a favor para o lote adicional",
                  Tag(), recuo / SymbolInfoDouble(g_sym, SYMBOL_POINT), g_op.ultimaEntrada);
   }
   if(!g_op.recuoAtingido || !candleNovo || !EntradaPermitida(agora)) return;
   if(recuo <= 0) return;                 // preco ja voltou acima da entrada: nao e mais medio
   if(!CheckTrigger15s(d)) return;
   if(!CheckVolumeFilter()) return;
   AbreAdicional();
}

//+------------------------------------------------------------------+
//| Passo 5: trailing estrutural do residual (minima/maxima do        |
//| candle M5 anterior), so apertando                                 |
//+------------------------------------------------------------------+
void UpdateTrailingStopM5() {
   if(!inp_TrailingM5 || g_op.dir == 0 || !g_op.parcialFeita) return;
   if(!m_bot.PrecoSano()) return;
   int d = g_op.dir;
   double cand = (d > 0) ? iLow(g_sym, inp_TimeframeContexto, 1) : iHigh(g_sym, inp_TimeframeContexto, 1);
   if(cand <= 0) return;
   cand = NormPreco(cand);
   if(d > 0 && g_op.sl > 0 && cand <= g_op.sl) return;
   if(d < 0 && g_op.sl > 0 && cand >= g_op.sl) return;
   if(!StopsValidos(d, cand, g_op.tp)) return;
   if(AplicaSLTP(cand, g_op.tp)) {
      g_op.sl = cand;
      g_op.protecaoAplicada = true;
      PrintFormat("%strailing M5: SL do residual em %.2f", Tag(), cand);
   }
}

//+------------------------------------------------------------------+
//| Estado da operacao x posicao real                                 |
//+------------------------------------------------------------------+
bool SincronizaOperacao() {
   int d = 0; double v = 0, m = 0;
   if(!PosicaoAtual(d, v, m)) {
      if(g_op.dir != 0) {
         PrintFormat("%soperacao encerrada (SL/TP/manual) | entradas %d | parcial %s",
                     Tag(), g_op.entradas, g_op.parcialFeita ? "sim" : "nao");
         ZeroMemory(g_op);
      }
      return false;
   }
   if(g_op.dir != d) {
      //--- posicao que o EA nao abriu nesta sessao (reinicio): so SL/TP/trailing
      ZeroMemory(g_op);
      g_op.dir = d; g_op.entradas = inp_MaxPosicoes;
      g_op.somaEnt = m * v; g_op.volEnt = v; g_op.ultimaEntrada = m;
      g_op.parcialFeita = true; g_op.protecaoAplicada = true;
      if(PositionSelectByTicket(TicketPosicao())) {
         g_op.sl = PositionGetDouble(POSITION_SL);
         g_op.tp = PositionGetDouble(POSITION_TP);
      }
      PrintFormat("%sposicao existente adotada (%s %.2f @ %.2f): sem medio/parcial, so SL/TP/trailing",
                  Tag(), d > 0 ? "comprada" : "vendida", v, m);
   }
   return true;
}

//+------------------------------------------------------------------+
//| Fim do dia: cancela pendentes E fecha posicao (regra da casa)     |
//+------------------------------------------------------------------+
bool FechamentoDoDia(datetime agora) {
   if(termino == TIME_NONE || agora < Hoje(termino)) return false;
   m_bot.cancelaTodasOrdens();
   int d; double v, m;
   if(PosicaoAtual(d, v, m)) {
      MqlRates r[];
      if(CopyRates(g_sym, inp_TimeframeContexto, 0, 1, r) == 1) m_bot.fechaTodasPosicoes(r[0]);
      if(!PosicaoAtual(d, v, m)) PrintFormat("%sfechamento do dia executado", Tag());
   }
   if(g_op.dir != 0 && !PosicaoAtual(d, v, m)) ZeroMemory(g_op);
   return true;
}

//+------------------------------------------------------------------+
//| Rotina principal (OnTick e, em conta, OnTimer)                    |
//+------------------------------------------------------------------+
void TentaEntrada() {
   int dir = 0;
   if(inp_UsarFiltroM5) {
      int vies = CheckContextM5();
      if(vies == 0) return;                 // regra de ouro: sem vies nao ha gatilho
      if(!CheckTrigger15s(vies)) return;
      dir = vies;
   } else {
      bool c = CheckTrigger15s(1);
      bool v = CheckTrigger15s(-1);
      if(c == v) return;                    // nenhum ou os dois lados: nao opera
      dir = c ? 1 : -1;
   }
   if(!CheckVolumeFilter()) return;
   AbreInicial(dir);
}

void Processa() {
   datetime agora = TimeCurrent();
   if(FechamentoDoDia(agora)) { g_candleNovo = false; return; }

   bool novo = g_candleNovo;
   g_candleNovo = false;

   if(!SincronizaOperacao()) {
      if(novo && EntradaPermitida(agora)) TentaEntrada();
      return;
   }
   ManageAverageAndPartial(novo, agora);
   UpdateTrailingStopM5();
}

void VerificaTrocaAtivo() {
   if(g_sym == m_bot.m_nomeAtivo) return;
   PrintFormat("%sativo trocado %s -> %s: candles reiniciados", Tag(), g_sym, m_bot.m_nomeAtivo);
   g_sym = m_bot.m_nomeAtivo;
   ZeraCandles();
}

//+------------------------------------------------------------------+
int OnInit() {
   if(inp_PeriodoEstruturaM5 < 1 || inp_CandlesConfirmacao < 1 || inp_PeriodoVolume < 1 ||
      inp_FatorVolume <= 0 || inp_LoteInicial <= 0 || inp_LoteAdicional <= 0 || inp_MaxPosicoes < 1 ||
      inp_StopLossPontos <= 0 || inp_TakeProfitPontos <= 0 || inp_ParcialPontos <= 0 ||
      inp_DistanciaMedioPontos <= 0 || inp_ToleranciaZonaPontos < 0 || inp_VariacaoMinimaPercentual < 0)
      return(INIT_PARAMETERS_INCORRECT);

   m_bot = new BaseBot(nmAtivo, inp_TimeframeContexto, inp_MagicNumber);
   m_bot.setBacktest(isbacktest, InpSlippage, InpSlippageMin, slippage_rand, a_cada, a_cada_ordens, perde_tantas_ordens);
   if(m_bot.m_nomeAtivo_original == "WIN") {
      if(!m_bot.AtualizaAtivoWINGrafico(true)) return(INIT_FAILED);
   }
   g_sym = m_bot.m_nomeAtivo;

   m_bot.configuraContratos(1);
   m_bot.m_trade.SetExpertMagicNumber(inp_MagicNumber);
   if(SymbolInfoInteger(g_sym, SYMBOL_TRADE_EXEMODE) == SYMBOL_TRADE_EXECUTION_EXCHANGE)
      m_bot.m_trade.SetTypeFilling(ORDER_FILLING_RETURN);
   else
      m_bot.m_trade.SetTypeFillingBySymbol(g_sym);
   m_bot.m_trade.SetMarginMode();
   m_bot.m_trade.SetAsyncMode(false);
   m_bot.m_trade.SetDeviationInPoints((ulong)InpSlippage);
   g_hedging = AccountInfoInteger(ACCOUNT_MARGIN_MODE) == ACCOUNT_MARGIN_MODE_RETAIL_HEDGING;

   g_cap = (int)MathMax(inp_CandlesConfirmacao, inp_PeriodoVolume) + 2;
   ArrayResize(g_c, g_cap);
   ZeraCandles();
   ZeroMemory(g_op);

   //--- roteiro: timer de 250ms para os candles de 15s. No testador fica em 60s
   //--- (so rolagem do WIN): 250ms ao longo de anos inviabiliza a passada e os
   //--- ticks do OnTick ja alimentam os candles.
   if(!MQLInfoInteger(MQL_TESTER)) EventSetMillisecondTimer(250);
   else                           EventSetTimer(60);

   PrintFormat("%siniciado em %s (%s) | execucao %s | contexto %s | point %g tick %g digits %d",
               Tag(), g_sym, g_hedging ? "hedging" : "netting",
               inp_TimeframeExecucao == PERIOD_CURRENT ? "candles de 15s" : EnumToString(inp_TimeframeExecucao),
               EnumToString(inp_TimeframeContexto), SymbolInfoDouble(g_sym, SYMBOL_POINT), TickSize(),
               (int)SymbolInfoInteger(g_sym, SYMBOL_DIGITS));
   return(INIT_SUCCEEDED);
}

void OnDeinit(const int reason) {
   EventKillTimer();
   if(CheckPointer(m_bot) == POINTER_DYNAMIC) delete m_bot;
}

void OnTimer() {
   static datetime ultimoCheckContrato = 0;
   if(m_bot.m_nomeAtivo_original == "WIN" && TimeCurrent() - ultimoCheckContrato >= 60) {
      ultimoCheckContrato = TimeCurrent();
      m_bot.AtualizaAtivoWINGrafico();
      VerificaTrocaAtivo();
   }
   if(!MQLInfoInteger(MQL_TESTER)) {
      Update15sCandles();
      Processa();
   }
}

void OnTick() {
   Update15sCandles();
   Processa();
}

//+------------------------------------------------------------------+
//| OnTester da casa - copiado literal do TANGO v5                    |
//+------------------------------------------------------------------+
bool IsFiniteMQL5(double x){
   if(x != x) return false;
   const double LIM = 1e290;
   if(x > LIM || x < -LIM) return false;
   return true;
}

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
