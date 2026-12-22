//+------------------------------------------------------------------+
//|                                                     QLEARN v1    |
//|  Q-Learning com cerebro em DLL Rust (qlearn_cerebro.dll)         |
//+------------------------------------------------------------------+
//| Spec: docs/superpowers/specs/2026-12-22-qlearn-v1-design.md      |
//| Um robo por grafico. Primeiro preset: BTCUSD M15, magic 20261222.|
//|                                                                  |
//| O EA e o corpo, a DLL e o cerebro:                               |
//|  - EA: indicadores do MT5 na barra fechada, detecta o ambiente,  |
//|    executa a acao (SL/TP no servidor), informa o fechamento de   |
//|    cada trade (resultado e risco em pontos).                     |
//|  - DLL: regime, estado, acao (epsilon-greedy), multiplicadores,  |
//|    recompensa, tabela Q, pausa, arquivos .bin com trava.         |
//|                                                                  |
//| Ambientes: otimizacao (so le, nunca grava); Testador APRENDER    |
//| (grava o backtest no fim) ou AVALIAR (so le); conta demo (aprende|
//| e grava a demo); conta real (epsilon 0, le o pacote, so grava o  |
//| registro de trades e a pausa).                                   |
//| Arquivos: <TERMINAL_COMMONDATA_PATH>\Files\QLEARN\<chave>_*.bin  |
//|                                                                  |
//| Decisao so na abertura de barra nova; por tick o EA so testa     |
//| "barra nova?". Log no Testador so por trade (QLEARN trade);      |
//| decisoes barra a barra (QLDEC) so com InpLogDetalhado.           |
//|                                                                  |
//| Conta sempre hedging: em netting o OnInit recusa.                |
//| Uma posicao por magic+simbolo.                                   |
//+------------------------------------------------------------------+
#property copyright "ROBOS"
#property version   "1.00"
#property description "QLEARN v1: Q-Learning com cerebro em DLL Rust (qlearn_cerebro.dll)."
#property description "Precisa de 'Permitir importacao de DLL'. Conta hedging."

#include <Trade\Trade.mqh>
#include "..\BASE\qlearn.cerebro.mqh"
#include "..\BASE\qlearn.inputs.mqh"
#include "..\BASE\qlearn.indicadores.mqh"

CTrade   g_trade;
QlConfig g_cfg;
int      g_h         = 0;      // handle da DLL (> 0 aberto)
int      g_amb       = -1;
bool     g_tester    = false;
bool     g_painel    = false;
string   g_chave     = "";
datetime g_barra     = 0;      // abertura da ultima barra processada
ulong    g_ticket    = 0;      // posicao do robo (0 = nenhuma)
double   g_volume    = 0.0;    // volume da posicao (para resultado em pontos)
double   g_risco_pts = 0.0;    // |abertura - SL| / _Point
bool     g_pausado   = false;

//+------------------------------------------------------------------+
//| Valor de 1 ponto para 1 lote, na moeda da conta                  |
//+------------------------------------------------------------------+
double QlValorPonto()
  {
   double tv = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);
   double ts = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   if(tv <= 0.0 || ts <= 0.0)
      return 0.0;
   return tv * _Point / ts;
  }

//+------------------------------------------------------------------+
//| So para o log: espelho de recompensa.rs (a DLL calcula a sua)    |
//+------------------------------------------------------------------+
double QlRecompensaLog(const double res_pts, const double risco_pts)
  {
   if(risco_pts <= 0.0)
      return 0.0;
   double r = res_pts / risco_pts;
   if(r >= 0.0)
     {
      double b = MathSqrt(r);
      return (r > g_cfg.bonus_rr_limiar) ? b * g_cfg.bonus_rr_mult : b;
     }
   return -g_cfg.peso_perda * MathSqrt(-r);
  }

//+------------------------------------------------------------------+
//| Acha a posicao do magic neste simbolo; guarda ticket, volume e   |
//| risco (|PRICE_OPEN - SL| / _Point)                               |
//+------------------------------------------------------------------+
bool QlAcharPosicao()
  {
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong t = PositionGetTicket(i);
      if(t == 0)
         continue;
      if(PositionGetInteger(POSITION_MAGIC) != InpMagic || PositionGetString(POSITION_SYMBOL) != _Symbol)
         continue;
      double abertura = PositionGetDouble(POSITION_PRICE_OPEN);
      double sl = PositionGetDouble(POSITION_SL);
      g_ticket    = t;
      g_volume    = PositionGetDouble(POSITION_VOLUME);
      g_risco_pts = (sl > 0.0) ? MathAbs(abertura - sl) / _Point : 0.0;
      return true;
     }
   return false;
  }

int QlLado()
  {
   if(g_ticket == 0 || !PositionSelectByTicket(g_ticket))
      return QL_SEM_POSICAO;
   return (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY) ? QL_COMPRADO : QL_VENDIDO;
  }

//+------------------------------------------------------------------+
//| Status da DLL; avisa quando passa a pausado                      |
//+------------------------------------------------------------------+
void QlConferirPausa()
  {
   QlStatus st;
   if(ql_status(g_h, st) != 0)
      return;
   bool p = st.pausado >= 0.5;
   if(p && !g_pausado)
     {
      string msg = StringFormat("QLEARN %s: PAUSADO por %s (ambiente %s). Para liberar: InpLiberarPausa=true.",
                                g_chave, QlNomeMotivoPausa((int)st.motivo), QlNomeAmbiente(g_amb));
      Print(msg);
      if(!g_tester)
        {
         Alert(msg);
         SendNotification(msg);
        }
     }
   g_pausado = p;
  }

//+------------------------------------------------------------------+
//| A posicao do robo sumiu: soma os deals e informa a DLL           |
//+------------------------------------------------------------------+
void QlVerificarFechamento()
  {
   if(g_ticket == 0 || PositionSelectByTicket(g_ticket))
      return;
   ulong ticket = g_ticket;
   double volume = g_volume, risco = g_risco_pts;
   g_ticket = 0;
   g_volume = 0.0;
   g_risco_pts = 0.0;
   // hedging: o ticket da posicao e o seu identificador
   if(!HistorySelectByPosition(ticket))
     {
      PrintFormat("QLEARN posicao %I64u fechou mas o historico nao veio (erro %d): recompensa perdida", ticket, GetLastError());
      return;
     }
   double lucro = 0.0;
   long tempo = 0;
   int n = HistoryDealsTotal();
   for(int i = 0; i < n; i++)
     {
      ulong d = HistoryDealGetTicket(i);
      if(d == 0)
         continue;
      lucro += HistoryDealGetDouble(d, DEAL_PROFIT) + HistoryDealGetDouble(d, DEAL_SWAP) +
               HistoryDealGetDouble(d, DEAL_COMMISSION);
      long t = HistoryDealGetInteger(d, DEAL_TIME);
      if(t > tempo)
         tempo = t;
     }
   double vp = QlValorPonto();
   double res_pts = (volume > 0.0 && vp > 0.0) ? lucro / (volume * vp) : 0.0;
   double saldo = AccountInfoDouble(ACCOUNT_BALANCE);
   int r = ql_trade_fechado(g_h, res_pts, risco, lucro, saldo, tempo);
   double rm = (risco > 0.0) ? res_pts / risco : 0.0;
   PrintFormat("QLEARN trade %I64u: R=%.3f recompensa=%.4f lucro=%.2f pts=%.1f risco_pts=%.1f ambiente=%s",
               ticket, rm, QlRecompensaLog(res_pts, risco), lucro, res_pts, risco, QlNomeAmbiente(g_amb));
   if(r < 0)
      PrintFormat("QLEARN ql_trade_fechado falhou (%d): %s", r, QlUltimoErro());
   QlConferirPausa();
  }

//+------------------------------------------------------------------+
//| Abre a posicao decidida; false = nao executada                   |
//+------------------------------------------------------------------+
bool QlAbrirPosicao(const int acao, const double atr, const QlDecisao &d)
  {
   double dist_sl = g_cfg.k_sl * d.mult_sl * atr;
   double dist_tp = g_cfg.k_tp * d.mult_tp * atr;
   double vp = QlValorPonto();
   if(dist_sl <= 0.0 || dist_tp <= 0.0 || vp <= 0.0)
      return false;
   double stops = (double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * _Point;
   if(dist_sl < stops || dist_tp < stops)
      return false;

   double saldo = AccountInfoDouble(ACCOUNT_BALANCE);
   double lote = saldo * InpRiscoPct / 100.0 * d.mult_lote / (dist_sl / _Point * vp);
   double passo = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   double vmin  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double vmax  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   if(passo <= 0.0)
      return false;
   lote = MathFloor(lote / passo + 1e-9) * passo;   // para baixo; nunca forca o minimo
   if(vmax > 0.0 && lote > vmax)
      lote = MathFloor(vmax / passo + 1e-9) * passo;
   int dig_lote = (int)MathMax(0.0, MathCeil(-MathLog10(passo) - 1e-9));
   lote = NormalizeDouble(lote, dig_lote);
   if(lote < vmin || lote <= 0.0)
      return false;

   MqlTick tk;
   if(!SymbolInfoTick(_Symbol, tk))
      return false;
   bool ok;
   if(acao == QL_COMPRAR)
     {
      double sl = NormalizeDouble(tk.ask - dist_sl, _Digits);
      double tp = NormalizeDouble(tk.ask + dist_tp, _Digits);
      ok = g_trade.Buy(lote, _Symbol, 0.0, sl, tp, "QLEARN");
     }
   else
     {
      double sl = NormalizeDouble(tk.bid + dist_sl, _Digits);
      double tp = NormalizeDouble(tk.bid - dist_tp, _Digits);
      ok = g_trade.Sell(lote, _Symbol, 0.0, sl, tp, "QLEARN");
     }
   uint rc = g_trade.ResultRetcode();
   if(!ok || (rc != TRADE_RETCODE_DONE && rc != TRADE_RETCODE_PLACED))
     {
      if(!g_tester || InpLogDetalhado)
         PrintFormat("QLEARN envio recusado: retcode %u (%s)", rc, g_trade.ResultRetcodeDescription());
      return false;
     }
   if(!QlAcharPosicao())
     {
      // nao deveria acontecer (OrderSend e sincrono); segue com o ticket da ordem
      g_ticket    = g_trade.ResultOrder();
      g_volume    = lote;
      g_risco_pts = dist_sl / _Point;
     }
   return true;
  }

//+------------------------------------------------------------------+
//| Painel (fora do Testador ou no visual)                           |
//+------------------------------------------------------------------+
void QlPainel(const QlDecisao &d, const bool tem_decisao)
  {
   if(!g_painel)
      return;
   QlStatus st;
   if(ql_status(g_h, st) != 0)
      return;
   string txt = StringFormat("QLEARN v1  %s  chave %s\n", QlNomeAmbiente(g_amb), g_chave);
   if(tem_decisao)
      txt += StringFormat("regime: %s   estado: %d   ultima acao: %d%s\n",
                          QlNomeRegime((int)d.regime), (int)d.estado, (int)d.acao,
                          (d.exploracao >= 0.5) ? " (exploracao)" : "");
   else
      txt += "regime: (sem leitura dos indicadores)\n";
   txt += StringFormat("epsilon: %.4f   episodios backtest %.0f / demo %.0f\n",
                       st.epsilon, st.episodios_backtest, st.episodios_demo);
   txt += StringFormat("pausa: %s\n", (st.pausado >= 0.5) ? "SIM (" + QlNomeMotivoPausa((int)st.motivo) + ")" : "nao");
   if(g_amb == QL_AMB_REAL)
      txt += StringFormat("pacote: geracao %.0f de %s\n", st.geracao,
                          TimeToString((datetime)(long)st.pacote_criado_em, TIME_DATE | TIME_MINUTES));
   else
      txt += StringFormat("geracao: %.0f   gravando: %s\n", st.geracao, (st.gravando >= 0.5) ? "sim" : "nao");
   Comment(txt);
  }

//+------------------------------------------------------------------+
int OnInit()
  {
   if(!QlTamanhosOk())
     {
      Print("QLEARN: structs da DLL com tamanho errado (QlConfig/QlObs/QlDecisao/QlStatus)");
      return INIT_FAILED;
     }
   if(AccountInfoInteger(ACCOUNT_MARGIN_MODE) != ACCOUNT_MARGIN_MODE_RETAIL_HEDGING)
     {
      Print("QLEARN: a conta precisa ser HEDGING (netting nao e suportado)");
      return INIT_FAILED;
     }
   g_tester = MQLInfoInteger(MQL_TESTER) != 0;
   g_painel = !g_tester || MQLInfoInteger(MQL_VISUAL_MODE) != 0;
   // otimizacao antes do Testador: na otimizacao os dois sao verdadeiros
   if(MQLInfoInteger(MQL_OPTIMIZATION))
      g_amb = QL_AMB_OTIMIZACAO;
   else if(g_tester)
      g_amb = (int)InpModoTeste + 1;
   else
      g_amb = (AccountInfoInteger(ACCOUNT_TRADE_MODE) == ACCOUNT_TRADE_MODE_REAL) ? QL_AMB_REAL : QL_AMB_DEMO;

   QlPreencherConfig(g_cfg);
   g_chave = QlChave();
   string comum = TerminalInfoString(TERMINAL_COMMONDATA_PATH);
   string pasta = comum + "\\Files\\QLEARN";
   g_h = ql_abrir(pasta, InpPastaPacote, g_chave, g_amb, g_cfg);
   if(g_h <= 0)
     {
      int cod = g_h;
      g_h = 0;
      PrintFormat("QLEARN ql_abrir falhou (%d) ambiente=%s chave=%s: %s", cod, QlNomeAmbiente(g_amb), g_chave, QlUltimoErro());
      if(g_amb == QL_AMB_OTIMIZACAO && cod == QL_ERRO_HASH)
         return INIT_PARAMETERS_INCORRECT;
      return INIT_FAILED;
     }
   if(!QlIndCriar(g_cfg))
     {
      PrintFormat("QLEARN: falha ao criar indicadores (erro %d)", GetLastError());
      ql_fechar(g_h);
      g_h = 0;
      QlIndSoltar();
      return INIT_FAILED;
     }
   g_trade.SetExpertMagicNumber((ulong)InpMagic);
   g_trade.SetTypeFillingBySymbol(_Symbol);
   // log no Testador so por trade (logs de GB)
   g_trade.LogLevel((g_tester && !InpLogDetalhado) ? LOG_LEVEL_NO : LOG_LEVEL_ERRORS);

   QlStatus st;
   ql_status(g_h, st);
   g_pausado = st.pausado >= 0.5;
   PrintFormat("QLEARN init: ambiente=%s chave=%s COMMONDATA=%s geracao=%.0f episodios backtest=%.0f demo=%.0f epsilon=%.4f gravando=%s%s",
               QlNomeAmbiente(g_amb), g_chave, comum, st.geracao, st.episodios_backtest, st.episodios_demo,
               st.epsilon, (st.gravando >= 0.5) ? "sim" : "nao",
               g_pausado ? " PAUSADO por " + QlNomeMotivoPausa((int)st.motivo) : "");

   // EA reiniciado com posicao aberta: reencontra pelo magic e recalcula o risco pelo SL
   if(QlAcharPosicao())
      PrintFormat("QLEARN posicao reencontrada: ticket=%I64u %s volume=%.2f risco_pts=%.1f%s",
                  g_ticket, (QlLado() == QL_COMPRADO) ? "compra" : "venda", g_volume, g_risco_pts,
                  (g_risco_pts > 0.0) ? "" : " (sem SL: recompensa sera 0)");

   g_barra = iTime(_Symbol, _Period, 0);   // decide so a partir da proxima barra nova
   QlDecisao vazio;
   ZeroMemory(vazio);
   QlPainel(vazio, false);
   return INIT_SUCCEEDED;
  }

//+------------------------------------------------------------------+
void OnDeinit(const int reason)
  {
   if(g_h > 0)
     {
      int r = ql_fechar(g_h);
      if(r < 0)
         PrintFormat("QLEARN ql_fechar falhou (%d): %s", r, QlUltimoErro());
      g_h = 0;
     }
   QlIndSoltar();
   if(g_painel)
      Comment("");
  }

//+------------------------------------------------------------------+
void OnTick()
  {
   datetime t0 = iTime(_Symbol, _Period, 0);
   if(t0 == g_barra || t0 == 0)
      return;
   g_barra = t0;

   // 1. trade fechado desde a ultima barra (SL/TP ou fechamento do robo)
   QlVerificarFechamento();

   // 2. sem leitura dos indicadores nao chama a DLL
   QlObs o;
   if(!QlIndLer(g_cfg, o))
     {
      QlDecisao vazio;
      ZeroMemory(vazio);
      QlPainel(vazio, false);
      return;
     }

   // 3. decide e executa
   int lado = QlLado();
   QlDecisao d;
   int r = ql_decidir(g_h, o, lado, d);
   if(r < 0)
     {
      PrintFormat("QLEARN ql_decidir falhou (%d): %s", r, QlUltimoErro());
      return;
     }
   if(InpLogDetalhado)
      PrintFormat("QLDEC %I64d;%d;%d;%d;%d", (long)t0, lado, (int)d.estado, (int)d.acao, (int)d.exploracao);

   int acao = (int)MathRound(d.acao);
   if((acao == QL_COMPRAR || acao == QL_VENDER) && lado == QL_SEM_POSICAO)
     {
      if(!QlAbrirPosicao(acao, o.atr, d))
         ql_acao_nao_executada(g_h);
     }
   else if(acao == QL_FECHAR && lado != QL_SEM_POSICAO)
     {
      if(!g_trade.PositionClose(g_ticket))
        {
         if(!g_tester || InpLogDetalhado)
            PrintFormat("QLEARN fechamento recusado: retcode %u (%s)", g_trade.ResultRetcode(), g_trade.ResultRetcodeDescription());
         ql_acao_nao_executada(g_h);
        }
     }

   // 4. painel
   QlPainel(d, true);
  }
//+------------------------------------------------------------------+
