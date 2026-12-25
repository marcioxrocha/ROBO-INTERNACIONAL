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
//| Lote pelo risco (InpRiscoPct); abaixo do minimo da corretora usa |
//| o minimo so se o risco nele <= InpRiscoMaxPct do saldo.          |
//| Teto diario (InpMaxTradesDia) na DLL; no OnInit a EA conta as    |
//| entradas de hoje no historico e informa (ql_definir_trades_hoje).|
//+------------------------------------------------------------------+
#property copyright "ROBOS"
#property version   "1.00"
#property description "QLEARN v1: Q-Learning com cerebro em DLL Rust (qlearn_cerebro.dll)."
#property description "Precisa de 'Permitir importacao de DLL'. Conta hedging."

#include <Trade\Trade.mqh>
#include "..\BASE\qlearn.cerebro.mqh"
#include "..\BASE\qlearn.inputs.mqh"
#include "..\BASE\qlearn.indicadores.mqh"

//--- trailing stop como o do CCI v26 (lucro em pontos; fora do hash: nao invalida a tabela).
//--- Depois de passar de Start pontos de lucro, fecha se devolver Diff1 pontos do maximo
//--- (lucro ate Limit) ou Diff2 pontos (lucro acima de Limit); MaxTime = segundos sem novo
//--- maximo com lucro (0 desliga). O treinador (qlearn.exe) nao simula o trailing.
input group "Trailing stop (como CCI v26, em pontos)"
input bool        InpTrailingStop        = false;
input double      InpTrailingStopStart   = 50;
input double      InpTrailingStopLimit   = 250;
input double      InpTrailingStopDiff1   = 150;
input double      InpTrailingStopDiff2   = 400;
input int         InpTrailingStopMaxTime = 3200;

CTrade   g_trade;
ulong    g_tr_ticket = 0;      // posicao que o trailing acompanha
double   g_tr_max    = 0.0;    // maior lucro em pontos desde que passou de Start
datetime g_tr_tempo  = 0;      // hora do ultimo maximo (0 = ainda nao passou de Start)
QlConfig g_cfg;
int      g_h         = 0;      // handle da DLL (> 0 aberto)
int      g_amb       = -1;
bool     g_tester    = false;
bool     g_painel    = false;
string   g_chave     = "";
datetime g_barra     = 0;      // ultima barra em que a DLL decidiu
datetime g_barra_fech = 0;     // ultima barra em que o fechamento foi conferido
int      g_tentativas = 0;     // leituras de indicador falhas na barra atual
ulong    g_ticket    = 0;      // posicao do robo (0 = nenhuma)
int      g_lado      = QL_SEM_POSICAO; // lado da posicao rastreada
int      g_sem_saida = 0;      // barras com a posicao sumida e sem saida no historico
double   g_volume    = 0.0;    // volume da posicao (para resultado em pontos)
double   g_risco_pts = 0.0;    // |abertura - SL| / _Point
bool     g_pausado   = false;
bool     g_sem_trava = false;  // Real/Demo sem a trava (outra instancia usa a chave): nao opera
double   g_pk_geracao = -1.0;  // Real: geracao e data do pacote em uso (avisa quando muda)
double   g_pk_criado  = -1.0;
string   g_ult_aviso = "";     // ultimo aviso da DLL (painel)
long     g_dia_log_risco = -1; // ultimo dia com a linha "risco no lote minimo" (1 por dia)

#define QL_MAX_TENTATIVAS 10   // leituras de indicador por barra antes de desistir dela
#define QL_MAX_SEM_SAIDA  3    // barras esperando o historico confirmar a saida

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
      g_lado      = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY) ? QL_COMPRADO : QL_VENDIDO;
      g_volume    = PositionGetDouble(POSITION_VOLUME);
      g_risco_pts = (sl > 0.0) ? MathAbs(abertura - sl) / _Point : 0.0;
      g_sem_saida = 0;
      return true;
     }
   return false;
  }

//+------------------------------------------------------------------+
//| Posicao aberta do magic neste simbolo que NAO e a rastreada      |
//| (outro grafico, abertura manual com o magic...): 0 = nenhuma     |
//+------------------------------------------------------------------+
ulong QlOutraPosicaoDoMagic()
  {
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong t = PositionGetTicket(i);
      if(t == 0 || t == g_ticket)
         continue;
      if(PositionGetInteger(POSITION_MAGIC) == InpMagic && PositionGetString(POSITION_SYMBOL) == _Symbol)
         return t;
     }
   return 0;
  }

void QlEsquecerPosicao()
  {
   g_ticket    = 0;
   g_lado      = QL_SEM_POSICAO;
   g_volume    = 0.0;
   g_risco_pts = 0.0;
   g_sem_saida = 0;
  }

// Lado da posicao rastreada. Enquanto ha ticket (mesmo sumido e sem saida confirmada) o lado
// continua o da posicao: nunca abre uma segunda posicao enquanto rastreia uma.
int QlLado()
  {
   if(g_ticket == 0)
      return QL_SEM_POSICAO;
   if(PositionSelectByTicket(g_ticket))
      g_lado = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY) ? QL_COMPRADO : QL_VENDIDO;
   return g_lado;
  }

//+------------------------------------------------------------------+
//| ql_status com conferencia; falha -> log do erro da DLL           |
//+------------------------------------------------------------------+
bool QlStatusOk(QlStatus &st, const string onde)
  {
   int r = ql_status(g_h, st);
   if(r == 0)
      return true;
   PrintFormat("QLEARN ql_status falhou (%d) em %s: %s", r, onde, QlUltimoErro());
   return false;
  }

//+------------------------------------------------------------------+
//| Status da DLL; avisa quando passa a pausado                      |
//+------------------------------------------------------------------+
void QlConferirPausa()
  {
   QlStatus st;
   if(!QlStatusOk(st, "pausa"))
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
//| A posicao do robo sumiu: so informa a DLL quando o historico     |
//| confirma a saida (deal OUT/OUT_BY); senao segue rastreando e     |
//| tenta de novo na proxima barra                                   |
//+------------------------------------------------------------------+
void QlVerificarFechamento()
  {
   if(g_ticket == 0 || PositionSelectByTicket(g_ticket))
      return;
   ulong ticket = g_ticket;
   double volume = g_volume, risco = g_risco_pts;
   // hedging: o ticket da posicao e o seu identificador
   bool saiu = false;
   double lucro = 0.0;
   long tempo = 0;
   if(HistorySelectByPosition(ticket))
     {
      int n = HistoryDealsTotal();
      for(int i = 0; i < n; i++)
        {
         ulong d = HistoryDealGetTicket(i);
         if(d == 0)
            continue;
         ENUM_DEAL_ENTRY e = (ENUM_DEAL_ENTRY)HistoryDealGetInteger(d, DEAL_ENTRY);
         if(e == DEAL_ENTRY_OUT || e == DEAL_ENTRY_OUT_BY || e == DEAL_ENTRY_INOUT)
            saiu = true;
         lucro += HistoryDealGetDouble(d, DEAL_PROFIT) + HistoryDealGetDouble(d, DEAL_SWAP) +
                  HistoryDealGetDouble(d, DEAL_COMMISSION);
         long t = HistoryDealGetInteger(d, DEAL_TIME);
         if(t > tempo)
            tempo = t;
        }
     }
   if(!saiu)
     {
      // posicao fora da lista e sem saida no historico (atraso do servidor?): segue rastreando
      g_sem_saida++;
      if(g_sem_saida < QL_MAX_SEM_SAIDA)
        {
         PrintFormat("QLEARN posicao %I64u nao aparece e o historico ainda nao tem a saida; nova tentativa na proxima barra (%d/%d)",
                     ticket, g_sem_saida, QL_MAX_SEM_SAIDA);
         return;
        }
      // desiste deste ticket; se houver outra posicao do magic, passa a rastrea-la
      QlEsquecerPosicao();
      if(QlAcharPosicao())
         PrintFormat("QLEARN posicao %I64u sem saida no historico apos %d barras; rastreando a posicao %I64u do magic",
                     ticket, QL_MAX_SEM_SAIDA, g_ticket);
      else
         PrintFormat("QLEARN posicao %I64u sem saida no historico apos %d barras: esquecida, recompensa perdida",
                     ticket, QL_MAX_SEM_SAIDA);
      return;
     }
   QlEsquecerPosicao();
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
//| Reinicio no meio do dia: conta as entradas de hoje (deals IN do  |
//| magic+simbolo desde 00:00 do servidor) e informa a DLL, para o   |
//| teto diario continuar valendo                                    |
//+------------------------------------------------------------------+
void QlInformarTradesHoje()
  {
   datetime inicio = iTime(_Symbol, PERIOD_D1, 0);
   if(inicio <= 0)
      inicio = (datetime)(((long)TimeCurrent() / 86400) * 86400);
   long dia = (long)MathFloor((double)inicio / 86400.0);
   int n = 0;
   if(HistorySelect(inicio, TimeCurrent() + 60))
     {
      int total = HistoryDealsTotal();
      for(int i = 0; i < total; i++)
        {
         ulong d = HistoryDealGetTicket(i);
         if(d == 0)
            continue;
         if(HistoryDealGetInteger(d, DEAL_ENTRY) == DEAL_ENTRY_IN &&
            HistoryDealGetInteger(d, DEAL_MAGIC) == InpMagic &&
            HistoryDealGetString(d, DEAL_SYMBOL) == _Symbol)
            n++;
        }
     }
   else
      PrintFormat("QLEARN %s: HistorySelect falhou (erro %d); entradas de hoje contadas como 0", g_chave, GetLastError());
   int r = ql_definir_trades_hoje(g_h, dia, n);
   if(r < 0)
      PrintFormat("QLEARN ql_definir_trades_hoje falhou (%d): %s", r, QlUltimoErro());
   PrintFormat("QLEARN %s: entradas hoje (desde %s): %d; teto por dia %s; limiar de entrada %.4f; minimo de visitas %d; risco maximo no lote minimo %.2f%%",
               g_chave, TimeToString(inicio, TIME_DATE | TIME_MINUTES), n,
               (InpMaxTradesDia > 0) ? IntegerToString(InpMaxTradesDia) : "sem teto", InpLimiarEntrada, InpMinVisitas, InpRiscoMaxPct);
  }

//+------------------------------------------------------------------+
//| Abre a posicao decidida; false = nao executada                   |
//+------------------------------------------------------------------+
bool QlAbrirPosicao(const int acao, const double atr, const QlDecisao &d)
  {
   if(g_sem_trava)
      return false;
   // uma posicao por magic+simbolo: nunca dobra a posicao de outra instancia
   ulong outra = QlOutraPosicaoDoMagic();
   if(outra != 0)
     {
      PrintFormat("QLEARN %s: ja existe a posicao %I64u do magic %I64d em %s (nao e a deste grafico); nao abre",
                  g_chave, outra, InpMagic, _Symbol);
      return false;
     }
   double dist_sl = g_cfg.k_sl * d.mult_sl * atr;
   double dist_tp = g_cfg.k_tp * d.mult_tp * atr;
   double vp = QlValorPonto();
   if(dist_sl <= 0.0 || dist_tp <= 0.0 || vp <= 0.0)
      return false;
   MqlTick tk;
   if(!SymbolInfoTick(_Symbol, tk))
      return false;
   // mesma regra do treinador (sim.rs::stops_validos): SL dentro do spread ou SL/TP abaixo do
   // stops level = a corretora recusaria ("invalid stops") -> nao envia
   double spread = tk.ask - tk.bid;
   double stops = (double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * _Point;
   if(dist_sl <= spread || dist_sl < stops || dist_tp < stops)
     {
      if(!g_tester || InpLogDetalhado)
         PrintFormat("QLEARN nao abre: SL %.1f pts / TP %.1f pts contra spread %.1f pts e stops level %.0f pts",
                     dist_sl / _Point, dist_tp / _Point, spread / _Point, stops / _Point);
      return false;
     }

   double saldo = AccountInfoDouble(ACCOUNT_BALANCE);
   double lote = saldo * InpRiscoPct / 100.0 * d.mult_lote / (dist_sl / _Point * vp);
   double passo = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   double vmin  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double vmax  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   if(passo <= 0.0)
      return false;
   lote = MathFloor(lote / passo + 1e-9) * passo;   // para baixo
   if(vmax > 0.0 && lote > vmax)
      lote = MathFloor(vmax / passo + 1e-9) * passo;
   int dig_lote = (int)MathMax(0.0, MathCeil(-MathLog10(passo) - 1e-9));
   lote = NormalizeDouble(lote, dig_lote);
   if(lote < vmin && d.mult_lote <= 0.0)
     {
      // mult_lote 0 = regime desligado: nunca usa o lote minimo (recusa como antes)
      if(!g_tester || InpLogDetalhado)
         PrintFormat("QLEARN nao abre: mult_lote %.2f no regime %s", d.mult_lote, QlNomeRegime((int)d.regime));
      return false;
     }
   if(lote < vmin)
     {
      // conta pequena: o lote pelo risco fica abaixo do minimo da corretora. Usa o minimo so se o
      // risco nele (ate o SL) cabe no teto InpRiscoMaxPct do saldo; senao nao abre
      double risco_min = vmin * dist_sl / _Point * vp;
      double teto      = saldo * InpRiscoMaxPct / 100.0;
      if(risco_min > teto)
        {
         // sempre registra, no maximo 1 linha por dia do servidor (em todos os ambientes)
         long hoje = (long)TimeCurrent() / 86400;
         if(hoje != g_dia_log_risco)
           {
            g_dia_log_risco = hoje;
            PrintFormat("QLEARN nao abre: risco no lote minimo %.2f > teto %.2f (lote minimo %.4f, saldo %.2f, InpRiscoMaxPct %.2f%%)",
                        risco_min, teto, vmin, saldo, InpRiscoMaxPct);
           }
         return false;
        }
      lote = NormalizeDouble(vmin, dig_lote);
      if(!g_tester || InpLogDetalhado)
         PrintFormat("QLEARN lote minimo: risco %.2f (%.2f%% do saldo)", risco_min,
                     (saldo > 0.0) ? risco_min / saldo * 100.0 : 0.0);
     }
   if(lote <= 0.0)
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
      g_lado      = (acao == QL_COMPRAR) ? QL_COMPRADO : QL_VENDIDO;
      g_volume    = lote;
      g_risco_pts = dist_sl / _Point;
      g_sem_saida = 0;
     }
   return true;
  }

//+------------------------------------------------------------------+
//| Avisos da DLL que o usuario precisa ver (0 ok, 1 obs invalida,   |
//| 2 pausado, 3 releitura recusada, 4 recomecou do zero)            |
//+------------------------------------------------------------------+
void QlTratarAviso(const QlDecisao &d)
  {
   int aviso = (int)MathRound(d.aviso);
   string msg = "";
   if(aviso == 4)
      msg = StringFormat("QLEARN %s: a configuracao mudou (inputs de indicadores/regime/recompensa = outro hash). "
                         "O aprendizado anterior foi para .bak e o ambiente %s RECOMECOU DO ZERO.",
                         g_chave, QlNomeAmbiente(g_amb));
   else if(aviso == 3)
      msg = StringFormat("QLEARN %s: arquivo novo (%s) recusado na releitura (corrompido, incompleto ou de outro hash); "
                         "segue com o anterior.", g_chave, (g_amb == QL_AMB_REAL) ? "pacote" : "backtest");
   if(msg != "")
     {
      Print(msg);
      if(!g_tester)
         Alert(msg);
      g_ult_aviso = (aviso == 4) ? "recomecou do zero (hash mudou)" : "releitura recusada; usando o anterior";
     }
   else if(aviso == 2)
      g_ult_aviso = "pausado: decisao = manter";
   else if(aviso == 0 && StringFind(g_ult_aviso, "pausado") == 0)
      g_ult_aviso = "";   // os avisos 3/4 ficam no painel ate reiniciar o EA
  }

//+------------------------------------------------------------------+
//| Real: a DLL rele o pacote quando o arquivo muda; avisa quando um |
//| pacote novo entrou (geracao ou data diferente)                   |
//+------------------------------------------------------------------+
void QlConferirPacote()
  {
   QlStatus st;
   if(!QlStatusOk(st, "pacote"))
      return;
   if(st.geracao == g_pk_geracao && st.pacote_criado_em == g_pk_criado)
      return;
   PrintFormat("QLEARN %s: pacote novo carregado: geracao %.0f de %s (antes: geracao %.0f de %s)", g_chave,
               st.geracao, TimeToString((datetime)(long)st.pacote_criado_em, TIME_DATE | TIME_MINUTES),
               g_pk_geracao, TimeToString((datetime)(long)g_pk_criado, TIME_DATE | TIME_MINUTES));
   g_pk_geracao = st.geracao;
   g_pk_criado  = st.pacote_criado_em;
  }

//+------------------------------------------------------------------+
//| Painel (fora do Testador ou no visual)                           |
//+------------------------------------------------------------------+
void QlPainel(const QlDecisao &d, const bool tem_decisao)
  {
   if(!g_painel)
      return;
   string txt = StringFormat("QLEARN v1  %s  chave %s\n", QlNomeAmbiente(g_amb), g_chave);
   if(g_sem_trava)
      txt += "SEM TRAVA - nao opera (outra instancia usa esta chave)\n";
   QlStatus st;
   if(ql_status(g_h, st) != 0)
     {
      Comment(txt + "status da DLL indisponivel: " + QlUltimoErro());
      return;
     }
   if(tem_decisao)
      txt += StringFormat("regime: %s   estado: %d   ultima acao: %d%s\n",
                          QlNomeRegime((int)d.regime), (int)d.estado, (int)d.acao,
                          (d.exploracao >= 0.5) ? " (exploracao)" : "");
   else
      txt += "regime: (sem leitura dos indicadores)\n";
   txt += StringFormat("epsilon: %.4f   episodios backtest %.0f / demo %.0f\n",
                       st.epsilon, st.episodios_backtest, st.episodios_demo);
   txt += StringFormat("pausa: %s\n", (st.pausado >= 0.5) ? "SIM (" + QlNomeMotivoPausa((int)st.motivo) + ")" : "nao");
   txt += StringFormat("limiar de entrada: %.4f   teto por dia: %s   risco max. no lote minimo: %.2f%%\n",
                       InpLimiarEntrada, (InpMaxTradesDia > 0) ? IntegerToString(InpMaxTradesDia) : "sem teto",
                       InpRiscoMaxPct);
   if(g_ult_aviso != "")
      txt += "aviso: " + g_ult_aviso + "\n";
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
   if(InpMaxTradesDia < 0)
     {
      PrintFormat("QLEARN: InpMaxTradesDia invalido (%d); use 0 (sem teto) ou mais", InpMaxTradesDia);
      return INIT_PARAMETERS_INCORRECT;
     }
   if(InpMinVisitas < 0)
     {
      PrintFormat("QLEARN: InpMinVisitas invalido (%d); use 0 (sem minimo) ou mais", InpMinVisitas);
      return INIT_PARAMETERS_INCORRECT;
     }
   if(!MathIsValidNumber(InpRiscoMaxPct) || InpRiscoMaxPct <= 0.0 || InpRiscoMaxPct > 100.0)
     {
      PrintFormat("QLEARN: InpRiscoMaxPct invalido (%.4f); use mais que 0 e ate 100", InpRiscoMaxPct);
      return INIT_PARAMETERS_INCORRECT;
     }
   if(!MathIsValidNumber(InpLimiarEntrada))
     {
      Print("QLEARN: InpLimiarEntrada invalido (nao e numero)");
      return INIT_PARAMETERS_INCORRECT;
     }
   if(InpDoisTempos && _Period != PERIOD_M1)
      PrintFormat("QLEARN: Dois tempos ligado: decide nas velas M1 e le o regime do H1 (o grafico %s so mostra)",
                  EnumToString((ENUM_TIMEFRAMES)_Period));
   if(!InpCompra && !InpVenda)
      Print("QLEARN: \"Fazer compras\" e \"Fazer vendas\" desligados: o robo nao abre nenhuma posicao");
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
   bool st_ok = QlStatusOk(st, "OnInit");
   if(st_ok)
     {
      g_pausado = st.pausado >= 0.5;
      PrintFormat("QLEARN init: ambiente=%s chave=%s COMMONDATA=%s geracao=%.0f episodios backtest=%.0f demo=%.0f epsilon=%.4f gravando=%s%s",
                  QlNomeAmbiente(g_amb), g_chave, comum, st.geracao, st.episodios_backtest, st.episodios_demo,
                  st.epsilon, (st.gravando >= 0.5) ? "sim" : "nao",
                  g_pausado ? " PAUSADO por " + QlNomeMotivoPausa((int)st.motivo) : "");
     }
   else
      PrintFormat("QLEARN init: ambiente=%s chave=%s COMMONDATA=%s (status indisponivel)",
                  QlNomeAmbiente(g_amb), g_chave, comum);

   // trava: so uma instancia por chave grava. Em Real/Demo a instancia sem trava NAO opera
   // (dois graficos na mesma chave dobrariam a posicao). Status indisponivel = sem trava.
   bool tem_trava = st_ok && st.gravando >= 0.5;
   if(!tem_trava && (g_amb == QL_AMB_REAL || g_amb == QL_AMB_DEMO))
     {
      g_sem_trava = true;
      string msg = StringFormat("QLEARN %s: outra instancia (outro grafico ou terminal) usa esta chave; "
                                "esta NAO abre posicoes (so le e decide). Remova o robo deste grafico.", g_chave);
      Print(msg);
      Alert(msg);
     }
   else if(!tem_trava && g_amb == QL_AMB_APRENDER)
      PrintFormat("QLEARN %s: sem a trava (outro Testador/agente usa esta chave): este run NAO grava o aprendizado", g_chave);

   if(st_ok)
     {
      string aviso = "";
      // InpLiberarPausa zera a pausa a cada OnInit: avisa quando soltou uma pausa de verdade
      if(st.pausa_liberada >= 0.5)
         aviso = StringFormat("QLEARN %s: a pausa (ambiente %s) foi LIBERADA por InpLiberarPausa=true. "
                              "Volte InpLiberarPausa para false, senao toda reinicializacao solta a pausa de novo.",
                              g_chave, QlNomeAmbiente(g_amb));
      if(aviso != "")
        {
         Print(aviso);
         if(!g_tester)
            Alert(aviso);
        }
      // Demo sem o arquivo de backtest: decide so pela tabela da demo (vazia no comeco)
      if(g_amb == QL_AMB_DEMO && st.episodios_backtest < 0.5)
        {
         aviso = StringFormat("QLEARN %s: sem aprendizado de backtest nesta maquina; a demo comeca com a tabela vazia. "
                              "Traga o pacote e use 'qlearn desempacotar'.", g_chave);
         Print(aviso);
         Alert(aviso);
        }
      // Real: qual pacote esta em uso
      if(g_amb == QL_AMB_REAL)
        {
         g_pk_geracao = st.geracao;
         g_pk_criado  = st.pacote_criado_em;
         PrintFormat("QLEARN %s: pacote em uso: geracao %.0f de %s", g_chave, st.geracao,
                     TimeToString((datetime)(long)st.pacote_criado_em, TIME_DATE | TIME_MINUTES));
        }
     }

   // EA reiniciado com posicao aberta: reencontra pelo magic e recalcula o risco pelo SL
   // (sem trava nao adota posicao: ela e da outra instancia)
   if(!g_sem_trava && QlAcharPosicao())
      PrintFormat("QLEARN posicao reencontrada: ticket=%I64u %s volume=%.2f risco_pts=%.1f%s",
                  g_ticket, (QlLado() == QL_COMPRADO) ? "compra" : "venda", g_volume, g_risco_pts,
                  (g_risco_pts > 0.0) ? "" : " (sem SL: recompensa sera 0)");

   // teto diario apos reinicio: so quando esta instancia opera (fora da otimizacao)
   if(g_amb != QL_AMB_OTIMIZACAO && !g_sem_trava)
      QlInformarTradesHoje();

   g_barra = iTime(_Symbol, QlTfDecisao(), 0);   // decide so a partir da proxima barra nova
   g_barra_fech = g_barra;
   g_tentativas = 0;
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
//| Trailing stop do CCI v26, a cada tick, so na posicao rastreada.  |
//| O resultado do fechamento chega a DLL pelo QlVerificarFechamento |
//| na barra seguinte, como qualquer fechamento do robo.             |
//+------------------------------------------------------------------+
void QlTrailing()
  {
   if(!InpTrailingStop || g_sem_trava || g_ticket == 0 || g_lado == QL_SEM_POSICAO)
      return;
   if(g_tr_ticket != g_ticket)
     {
      g_tr_ticket = g_ticket;
      g_tr_max    = 0.0;
      g_tr_tempo  = 0;
     }
   if(!PositionSelectByTicket(g_ticket))
      return;
   double abertura = PositionGetDouble(POSITION_PRICE_OPEN);
   double lucro = (g_lado == QL_COMPRADO)
                  ? (SymbolInfoDouble(_Symbol, SYMBOL_BID) - abertura) / _Point
                  : (abertura - SymbolInfoDouble(_Symbol, SYMBOL_ASK)) / _Point;
   datetime agora = TimeCurrent();
   bool fechar = false;
   if(InpTrailingStopMaxTime > 0 && g_tr_tempo > 0 && lucro > 0 && agora - g_tr_tempo >= InpTrailingStopMaxTime)
      fechar = true;
   else if(lucro > InpTrailingStopStart)
     {
      double devolvido = (g_tr_tempo > 0) ? g_tr_max - lucro : 0.0;
      if(lucro <= InpTrailingStopLimit && devolvido >= MathAbs(InpTrailingStopDiff1))
         fechar = true;
      else if(lucro > InpTrailingStopLimit && devolvido >= MathAbs(InpTrailingStopDiff2))
         fechar = true;
      else if(g_tr_tempo == 0 || lucro > g_tr_max)
        {
         g_tr_max   = lucro;
         g_tr_tempo = agora;
        }
     }
   if(!fechar)
      return;
   if(!g_trade.PositionClose(g_ticket))
      PrintFormat("QLEARN trailing: fechamento da posicao %I64u recusado: retcode %u (%s)",
                  g_ticket, g_trade.ResultRetcode(), g_trade.ResultRetcodeDescription());
  }

//+------------------------------------------------------------------+
void OnTick()
  {
   QlTrailing();
   datetime t0 = iTime(_Symbol, QlTfDecisao(), 0);
   if(t0 == g_barra || t0 == 0)
      return;

   // 1. trade fechado desde a ultima barra (SL/TP ou fechamento do robo): uma vez por barra
   //    (sem trava nao rastreia posicao: nada a conferir)
   if(t0 != g_barra_fech)
     {
      g_barra_fech = t0;
      g_tentativas = 0;
      if(!g_sem_trava)
         QlVerificarFechamento();
     }

   // 2. sem leitura dos indicadores nao chama a DLL; tenta de novo nos proximos ticks da
   //    mesma barra (ate QL_MAX_TENTATIVAS, para nao pesar no Testador)
   QlObs o;
   if(!QlIndLer(g_cfg, o))
     {
      g_tentativas++;
      if(g_tentativas >= QL_MAX_TENTATIVAS)
         g_barra = t0;   // desiste desta barra
      QlDecisao vazio;
      ZeroMemory(vazio);
      QlPainel(vazio, false);
      return;
     }
   // leitura ok: a DLL decide no maximo uma vez por barra (falha da DLL nao repete a cada tick)
   g_barra = t0;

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
   QlTratarAviso(d);
   if(g_amb == QL_AMB_REAL)
      QlConferirPacote();

   // sem trava (Real/Demo): so le e decide; nenhuma ordem e nenhuma chamada de trade a DLL
   int acao = g_sem_trava ? QL_MANTER : (int)MathRound(d.acao);
   if((acao == QL_COMPRAR || acao == QL_VENDER) && lado == QL_SEM_POSICAO)
     {
      // direcao escolhida pelo usuario: o lado bloqueado vira "manter", como uma ordem recusada
      bool bloqueada = (acao == QL_COMPRAR && !InpCompra) || (acao == QL_VENDER && !InpVenda);
      if(bloqueada || !QlAbrirPosicao(acao, o.atr, d))
         ql_acao_nao_executada(g_h);
     }
   else if(acao == QL_FECHAR && lado != QL_SEM_POSICAO)
     {
      bool ok = g_trade.PositionClose(g_ticket);
      uint rc = g_trade.ResultRetcode();
      if(!ok || (rc != TRADE_RETCODE_DONE && rc != TRADE_RETCODE_PLACED))
        {
         // a posicao segue rastreada; a decisao "fechar" vira "manter"
         PrintFormat("QLEARN fechamento da posicao %I64u recusado: retcode %u (%s)",
                     g_ticket, rc, g_trade.ResultRetcodeDescription());
         ql_acao_nao_executada(g_h);
        }
     }

   // 4. painel
   QlPainel(d, true);
  }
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