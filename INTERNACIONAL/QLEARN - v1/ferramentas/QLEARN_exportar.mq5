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
      ok = QlIndLer(g_cfg, o);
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
   if(g_fb == INVALID_HANDLE || g_fm == INVALID_HANDLE)
     {
      PrintFormat("QLEARN_exportar: nao abriu %s_*.csv em Common\\Files (erro %d)", base, GetLastError());
      if(g_fb != INVALID_HANDLE) FileClose(g_fb);
      if(g_fm != INVALID_HANDLE) FileClose(g_fm);
      g_fb = g_fm = INVALID_HANDLE;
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
      FileClose(g_fb);
      FileClose(g_fm);
      g_fb = g_fm = INVALID_HANDLE;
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
