//+------------------------------------------------------------------+
//|                                            QLEARN_exportar       |
//|  Exporta barras + indicadores e as M1 para o treinador qlearn    |
//+------------------------------------------------------------------+
//| Rodar no Testador (Model=1, OHLC M1), no simbolo/tf/periodo a    |
//| exportar, com os MESMOS inputs do QLEARN (o #config leva os 70   |
//| valores; o treinador recusa tabela de outro hash).               |
//| O dia da Obs nao e escrito: o treinador calcula pelo tempo.      |
//| Nao chama a DLL e nao cria arquivo de aprendizado.               |
//|                                                                  |
//| Arquivos (FILE_COMMON, ANSI, ';', ponto decimal):                |
//|  QLEARN\dados\[subpasta\]<chave>_barras.csv                      |
//|    #config=<70 valores %.17g>                                    |
//|    #ponto=<_Point>                                               |
//|    #stops=<SYMBOL_TRADE_STOPS_LEVEL em pontos>                   |
//|    tempo;abertura;maxima;minima;fechamento;spread_pts;ema_rapida;|
//|    ema_lenta;adx;atr;natr_media;rsi;bb_sup;bb_inf                |
//|  QLEARN\dados\[subpasta\]<chave>_m1.csv                          |
//|    tempo;abertura;maxima;minima;fechamento;spread_pts            |
//| Tempo = abertura da barra em segundos Unix (hora do servidor).   |
//| A linha de uma barra e escrita quando a barra seguinte abre      |
//| (barra fechada, shift 1), com as M1 dessa barra. Indicador sem   |
//| leitura (inicio do historico) -> "nan" nas 8 colunas (o          |
//| treinador trata como observacao invalida = manter).              |
//| Formato lido por cerebro/src/sim.rs::carregar.                   |
//|                                                                  |
//| Dois tempos (InpDoisTempos, grafico M1): a "barra" e a M1 que    |
//| abre em t_k; os indicadores sao os disponiveis no fim dela       |
//| (t_k+60): H1 com tempo+3600 <= t_k+60 (linhas HH:00..HH:58 usam  |
//| o H1 de HH-1; HH:59 usa o de HH; apos gap, o ultimo H1 fechado   |
//| antes dele), rsi e fechamento da propria M1. O _m1.csv traz as   |
//| mesmas M1. Tambem grava <chave>_h1.csv (tempo;fechamento;        |
//| ema_lenta;atr de cada H1 fechada) para o confere_h1.py.          |
//+------------------------------------------------------------------+
#property copyright "ROBOS"
#property version   "1.00"
#property description "QLEARN v1: exporta barras, indicadores e M1 para o treinador offline (qlearn treinar)."
#property description "Rodar no Testador com Model=1 (OHLC M1) e os mesmos inputs do QLEARN."

#include "..\BASE\qlearn.inputs.mqh"
#include "..\BASE\qlearn.indicadores.mqh"

input group "Exportador"
input string InpSubpasta = "";   // Subpasta em QLEARN\dados ("" = a propria)

#define QL_EXP_TENTATIVAS 10    // leituras de indicador por barra antes de gravar "nan"

QlConfig g_cfg;
int      g_fb = INVALID_HANDLE;   // barras
int      g_fm = INVALID_HANDLE;   // M1
datetime g_barra = 0;             // barra aberta atual (ultima vista)
bool     g_pend = false;          // ha barra fechada esperando a leitura dos indicadores
MqlRates g_pend_r;                // essa barra
int      g_tent = 0;
int      g_fh = INVALID_HANDLE;   // H1 (so dois tempos)
long     g_linhas = 0, g_linhas_m1 = 0, g_nan = 0;
datetime g_minuto = 0;            // minuto do tick atual (checagem do modelo)
int      g_ticks_minuto = 0;
bool     g_aviso_modelo = false;
datetime g_prim = 0, g_ult = 0, g_prim_valida = 0;

//+------------------------------------------------------------------+
string QlNum(const double x)
  {
   if(!MathIsValidNumber(x))
      return "nan";
   return StringFormat("%.17g", x);
  }

string QlPasta()
  {
   string p = "QLEARN\\dados\\";
   if(InpSubpasta != "")
      p += InpSubpasta + "\\";
   return p;
  }

//+------------------------------------------------------------------+
//| Grava a barra r; com_ind=false -> indicadores "nan"              |
//+------------------------------------------------------------------+
void QlGravarBarra(const MqlRates &r, const bool com_ind, const QlObs &o)
  {
   string l = StringFormat("%I64d;%s;%s;%s;%s;%d;", (long)r.time, QlNum(r.open), QlNum(r.high),
                           QlNum(r.low), QlNum(r.close), r.spread);
   if(com_ind)
      l += QlNum(o.ema_rapida) + ";" + QlNum(o.ema_lenta) + ";" + QlNum(o.adx) + ";" + QlNum(o.atr) + ";" +
           QlNum(o.natr_media) + ";" + QlNum(o.rsi) + ";" + QlNum(o.bb_sup) + ";" + QlNum(o.bb_inf);
   else
      l += "nan;nan;nan;nan;nan;nan;nan;nan";
   FileWriteString(g_fb, l + "\n");
   g_linhas++;
   if(!com_ind)
      g_nan++;
   else if(g_prim_valida == 0)
      g_prim_valida = r.time;
   if(g_prim == 0)
      g_prim = r.time;
   g_ult = r.time;

   // M1 da barra: [t, t + periodo - 1]
   MqlRates m[];
   int n = CopyRates(_Symbol, PERIOD_M1, r.time, r.time + PeriodSeconds(_Period) - 1, m);
   for(int i = 0; i < n; i++)
     {
      FileWriteString(g_fm, StringFormat("%I64d;%s;%s;%s;%s;%d\n", (long)m[i].time, QlNum(m[i].open),
                                         QlNum(m[i].high), QlNum(m[i].low), QlNum(m[i].close), m[i].spread));
      g_linhas_m1++;
     }
  }

//+------------------------------------------------------------------+
//| Dois tempos: indice (shift) da barra H1 que vale para a linha da |
//| M1 aberta em tk: a de maior tempo com tempo + 3600 <= tk + 60.   |
//| -1 se nao ha.                                                    |
//+------------------------------------------------------------------+
int QlShiftH1(const datetime tk)
  {
   datetime lim = tk + 60;   // fim da M1
   int s = iBarShift(_Symbol, PERIOD_H1, tk - 3540, false);
   if(s < 0)
      return -1;
   // acerta para a regra exata, qualquer que seja o arredondamento do iBarShift
   while(s > 0 && iTime(_Symbol, PERIOD_H1, s - 1) + 3600 <= lim)
      s--;
   while(iTime(_Symbol, PERIOD_H1, s) + 3600 > lim)
     {
      s++;
      if(iTime(_Symbol, PERIOD_H1, s) == 0)
         return -1;
     }
   return s;
  }

//+------------------------------------------------------------------+
//| Grava o H1 fechado de cada barra no fim (verificacao)            |
//+------------------------------------------------------------------+
void QlGravarH1()
  {
   if(g_fh == INVALID_HANDLE || g_prim == 0)
      return;
   datetime ini = g_prim - 3600 * 24 * 3;
   datetime fim = g_ult + 60 - 3600;   // so H1 fechado no fim da ultima linha
   MqlRates h[];
   int n = CopyRates(_Symbol, PERIOD_H1, ini, fim, h);
   if(n <= 0)
     {
      PrintFormat("QLEARN_exportar: _h1.csv sem barras (CopyRates %d, erro %d)", n, GetLastError());
      return;
     }
   double e[], a[];
   if(CopyBuffer(g_ql_ema_l, 0, ini, fim, e) != n || CopyBuffer(g_ql_atr, 0, ini, fim, a) != n)
     {
      PrintFormat("QLEARN_exportar: _h1.csv sem indicador (erro %d)", GetLastError());
      return;
     }
   double nan = MathArcsin(2.0);
   for(int i = 0; i < n; i++)
      FileWriteString(g_fh, StringFormat("%I64d;%s;%s;%s\n", (long)h[i].time, QlNum(h[i].close),
                                         QlNum(e[i] == EMPTY_VALUE ? nan : e[i]), QlNum(a[i] == EMPTY_VALUE ? nan : a[i])));
   PrintFormat("QLEARN_exportar: %d barras H1 em _h1.csv", n);
  }

//+------------------------------------------------------------------+
//| Tenta gravar a barra pendente; forcar = grava "nan" se nao ler   |
//+------------------------------------------------------------------+
void QlResolverPendente(const bool forcar)
  {
   if(!g_pend)
      return;
   QlObs o;
   ZeroMemory(o);
   bool ok = false;
   // a leitura (shift 1) so vale enquanto a pendente ainda e a barra 1
   if(iTime(_Symbol, _Period, 1) == g_pend_r.time)
     {
      if(InpDoisTempos)
        {
         int s = QlShiftH1(g_pend_r.time);
         ok = (s >= 1) && QlIndLerDT(g_cfg, o, s);
        }
      else
         ok = QlIndLer(g_cfg, o);
     }
   if(!ok)
     {
      g_tent++;
      if(!forcar && g_tent < QL_EXP_TENTATIVAS)
         return;
     }
   QlGravarBarra(g_pend_r, ok, o);
   g_pend = false;
  }

//+------------------------------------------------------------------+
int OnInit()
  {
   if(MQLInfoInteger(MQL_TESTER) == 0 || MQLInfoInteger(MQL_OPTIMIZATION) != 0)
     {
      Print("QLEARN_exportar: rodar no Testador (teste unico, Model=1), nao em grafico nem otimizacao");
      return INIT_FAILED;
     }
   if(!QlTamanhosOk())
     {
      Print("QLEARN_exportar: structs com tamanho errado");
      return INIT_FAILED;
     }
   // subpasta so dentro de QLEARN\dados: nada de "..", unidade ou caminho absoluto
   if(StringFind(InpSubpasta, "..") >= 0 || StringFind(InpSubpasta, ":") >= 0 ||
      StringFind(InpSubpasta, "\\") == 0 || StringFind(InpSubpasta, "/") == 0)
     {
      PrintFormat("QLEARN_exportar: InpSubpasta invalida '%s' (sem '..', ':' ou barra no inicio)", InpSubpasta);
      return INIT_PARAMETERS_INCORRECT;
     }
   if(InpDoisTempos && _Period != PERIOD_M1)
     {
      Print("QLEARN_exportar: Dois tempos exige o grafico M1 (regime vem do H1, entrada no M1)");
      return INIT_PARAMETERS_INCORRECT;
     }
   // o MQL5 nao informa o modelo do Testador; o OnTick avisa se vierem mais ticks que o OHLC M1 gera
   Print("QLEARN_exportar: rodar com Model=1 (OHLC M1); em outros modelos os CSVs podem diferir; use Model=1");
   QlPreencherConfig(g_cfg);
   QlConfigVetor cv;
   if(!QlConfigParaVetor(g_cfg, cv))
     {
      Print("QLEARN_exportar: falha ao converter a configuracao");
      return INIT_FAILED;
     }
   if(!QlIndCriar(g_cfg))
     {
      PrintFormat("QLEARN_exportar: falha ao criar indicadores (erro %d)", GetLastError());
      QlIndSoltar();
      return INIT_FAILED;
     }

   string base = QlPasta() + QlChave();
   int flags = FILE_COMMON | FILE_WRITE | FILE_TXT | FILE_ANSI;
   g_fb = FileOpen(base + "_barras.csv", flags);
   g_fm = FileOpen(base + "_m1.csv", flags);
   g_fh = InpDoisTempos ? FileOpen(base + "_h1.csv", flags) : 0;
   if(g_fb == INVALID_HANDLE || g_fm == INVALID_HANDLE || g_fh == INVALID_HANDLE)
     {
      PrintFormat("QLEARN_exportar: nao abriu %s_*.csv em Common\\Files (erro %d)", base, GetLastError());
      if(g_fb != INVALID_HANDLE) FileClose(g_fb);
      if(g_fm != INVALID_HANDLE) FileClose(g_fm);
      if(g_fh != INVALID_HANDLE && g_fh != 0) FileClose(g_fh);
      g_fb = g_fm = g_fh = INVALID_HANDLE;
      QlIndSoltar();
      return INIT_FAILED;
     }

   string cfg = "#config=";
   for(int i = 0; i < QL_N_CAMPOS; i++)
      cfg += (i > 0 ? ";" : "") + QlNum(cv.v[i]);
   FileWriteString(g_fb, cfg + "\n");
   FileWriteString(g_fb, "#ponto=" + QlNum(_Point) + "\n");
   // o treinador nao abre se SL/TP < stops level (a corretora recusaria), como a EA
   long stops = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL);
   FileWriteString(g_fb, StringFormat("#stops=%I64d\n", stops));
   FileWriteString(g_fb, "#colunas=tempo;abertura;maxima;minima;fechamento;spread_pts;ema_rapida;ema_lenta;adx;atr;natr_media;rsi;bb_sup;bb_inf\n");
   FileWriteString(g_fm, "#colunas=tempo;abertura;maxima;minima;fechamento;spread_pts\n");
   if(InpDoisTempos)
      FileWriteString(g_fh, "#colunas=tempo;fechamento;ema_lenta;atr\n");

   PrintFormat("QLEARN_exportar init: chave=%s arquivos=%s\\%s_barras.csv / _m1.csv COMMONDATA=%s pausa_ativa=%.0f ponto=%s stops=%I64d",
               QlChave(), TerminalInfoString(TERMINAL_COMMONDATA_PATH) + "\\Files\\" + QlPasta(), QlChave(),
               TerminalInfoString(TERMINAL_COMMONDATA_PATH), g_cfg.pausa_ativa, QlNum(_Point), stops);
   g_barra = 0;
   g_pend = false;
   return INIT_SUCCEEDED;
  }

//+------------------------------------------------------------------+
void OnDeinit(const int reason)
  {
   if(g_fb != INVALID_HANDLE)
     {
      // barra fechada ainda sem linha (nunca escrita): grava; a barra aberta nao entra
      QlResolverPendente(true);
      int nb  = (g_prim > 0) ? Bars(_Symbol, _Period, g_prim, g_ult) : 0;
      int nm1 = (g_prim > 0) ? Bars(_Symbol, PERIOD_M1, g_prim, g_ult + PeriodSeconds(_Period) - 1) : 0;
      PrintFormat("QLEARN_exportar fim: %I64d barras (%I64d sem indicador) de %s a %s; Bars() no periodo = %d; "
                  "%I64d M1 (Bars M1 = %d); primeira barra com indicador %s",
                  g_linhas, g_nan, TimeToString(g_prim), TimeToString(g_ult), nb,
                  g_linhas_m1, nm1, TimeToString(g_prim_valida));
      if(InpDoisTempos)
         QlGravarH1();
      FileClose(g_fb);
      FileClose(g_fm);
      if(g_fh != INVALID_HANDLE && g_fh != 0)
         FileClose(g_fh);
      g_fb = g_fm = g_fh = INVALID_HANDLE;
     }
   QlIndSoltar();
  }

//+------------------------------------------------------------------+
void OnTick()
  {
   // OHLC M1 gera no maximo 4 ticks por minuto; mais que isso = outro modelo (aviso unico)
   if(!g_aviso_modelo)
     {
      datetime m = (datetime)(((long)TimeCurrent() / 60) * 60);
      if(m != g_minuto)
        {
         g_minuto = m;
         g_ticks_minuto = 0;
        }
      if(++g_ticks_minuto > 4)
        {
         g_aviso_modelo = true;
         Print("QLEARN_exportar AVISO: mais de 4 ticks num minuto; o Testador nao esta em Model=1 (OHLC M1). "
               "Os CSVs podem diferir; use Model=1.");
        }
     }

   datetime t0 = iTime(_Symbol, _Period, 0);
   if(t0 == 0)
      return;
   if(t0 != g_barra)
     {
      // a pendente anterior nao conseguiu ler na sua vez: grava com "nan" (nunca pula barra)
      if(g_pend)
         QlResolverPendente(true);
      g_barra = t0;
      MqlRates r[];
      if(CopyRates(_Symbol, _Period, 1, 1, r) == 1 && r[0].time > g_ult)
        {
         g_pend_r = r[0];
         g_pend = true;
         g_tent = 0;
        }
     }
   QlResolverPendente(false);
  }
//+------------------------------------------------------------------+
