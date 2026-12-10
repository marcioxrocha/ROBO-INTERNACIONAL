//+------------------------------------------------------------------+
//|                                          bot_smc_fibo.mq5        |
//|     Estratégia: Smart Money Concepts + Teoria de Dow + Fibonacci |
//|     Mercado: WIN (Mini Índice) - Multi-Timeframe (Macro + Micro) |
//+------------------------------------------------------------------+
#property strict
#property version   "22.2026.10.02"

#include "./../../BASE/base.bot.mqh";
#include "./../../BASE/types.mqh";
#include "./../../INCLUDES/CDATA.mqh";

//=============================================================================
// CONSTANTES FIXAS (Conforme roteiro SMC/Fibo - NÃO parametrizadas)
//=============================================================================
// Níveis OTE de retração (zonas de desconto/premium)
#define FIB_OTE_62      0.620
#define FIB_OTE_705     0.705
#define FIB_OTE_79      0.790

// Níveis de extensão (alvos dinâmicos)
#define FIB_EXT_100     1.000
#define FIB_EXT_127     1.270
#define FIB_EXT_161     1.610

// Limites de profundidade para escolha do alvo
#define DEPTH_SHALLOW   0.50    // retração até 50% -> alvo 100%
#define DEPTH_MID       0.78    // retração até 78% -> alvo 127%
                                // retração > 78%  -> alvo 161%

//=============================================================================
input group "--- Configurações do Bot ---"
//=============================================================================
input ENUM_TIMEFRAMES   intervalo_tempo_grafico   = PERIOD_M2;     // TF Micro (gatilho/entrada)
input ENUM_TIMEFRAMES   InpMacroTimeframe         = PERIOD_M15;    // TF Macro (estrutura/POI)
input ulong             magic_number              = 6022;
input int               qtd                       = 1;

//=============================================================================
input group "--- SMC / Estrutura ---"
//=============================================================================
input int    InpSwingLookback         = 200;   // Candles para varrer estrutura (macro/micro)
input int    InpSwingStrength         = 2;     // Força do swing (candles cada lado) - fractal
input int    InpPOILookback           = 120;   // Lookback para buscar POIs (OB/FVG) no macro
input bool   InpRequireLiquiditySweep = false; // Exigir varredura de liquidez (PDH/PDL / topos-fundos duplos)
input double InpEqualLevelTolPts      = 250;   // Tolerância (pts) para topos/fundos "iguais". RECALIBRADO 03/10/2026 (era 50): ruido de barra M15 do WIN ~100-300 pts, entao 50 nunca detectava niveis iguais. 250 pts ~ 1 barra de ruido.
input bool   InpRequireFVGOnChoCh     = false; // Exigir FVG (ineficiência) no rompimento do ChoCh
input int    InpChoChMinDisplacePts   = 1000;  // Deslocamento mínimo (pts) do ChoCh. RECALIBRADO 03/10/2026: valor antigo (50) era da epoca do WIN a ~100k — hoje o WIN vale ~190k e impulsos reais tem 500-2000 pts, entao 50 nunca filtrava nada.
input bool   InpSplitOTE              = true;  // Escalonar ordens nas 3 zonas OTE (62/70.5/79)

//--- State machine de setup --------------------------------------------------
input int    InpPOIArmedCandles       = 20;    // Candles que o POI fica "armado" após ser tocado
input int    InpMinValidSwingsBias    = 1;     // Mín. swings válidos p/ definir bias (1=permissivo, 2=estrito)
input bool   InpAllowTrendContinuation = true; // Operar pullbacks OTE em tendência (sem exigir POI macro)
input int    InpDiagnosticLog         = 1;     // 0=off, 1=resumo a cada N candles, 2=verboso

//=============================================================================
input group "--- Playbooks de Entrada (gatilhos paralelos) ---"
//=============================================================================
input bool   InpEnablePlaybook1       = true;  // PB1: POI macro + ChoCh micro (alta qualidade, baixa frequência)
input bool   InpEnablePlaybook2       = true;  // PB2: OTE Pullback no micro (média qualidade, ALTA frequência)
input bool   InpEnablePlaybook3       = false; // PB3: Reversão em PDH/PDL com sweep+retest

//--- Parâmetros do Playbook 2 (OTE Pullback simples) -------------------------
input int    InpImpulseLookback       = 15;    // Candles micro p/ detectar perna impulsiva
input int    InpImpulseMinPts         = 800;   // Tamanho mínimo da perna impulsiva (pts). RECALIBRADO 03/10/2026 (era 80, escala antiga do WIN): gradiente validado em tick real — 50/80 PF 1,54 → 600 PF 1,63 → 800 PF 1,71 → 1200 PF 1,80.
input double InpImpulseRetraceMin     = 0.50;  // Retração mínima atual p/ considerar pullback (50%)
input double InpImpulseRetraceMax     = 0.85;  // Retração máxima (85% - acima disso é reversão)
input bool   InpPB2RequireMacroAlign  = true;  // PB2 só opera alinhado ao bias macro

//=============================================================================
input group "--- Risco e Gestão ---"
//=============================================================================
input bool   InpBreakEvenOnT1        = true;  // Mover SL p/ entrada ao atingir alvo 100%
input bool   InpBreakEvenOnMicroBOS  = true;  // Mover SL p/ entrada em novo BOS no micro
input double InpStopBufferPts        = 30;    // Buffer (pts) abaixo/acima da estrutura p/ SL. VALIDADO em tick real 03/10/2026: SB=30 PF 1,71/dd 13,0% > SB=60 PF 1,63 > SB=100 PF 1,58. (A "recalibracao de escala" para 100 piorou o RT — o valor original 30 ja era o certo.)

//=============================================================================
input group "--- TRAVA DE LUCRO FRACIONARIO (v22, 03/10/2026) ---"
//=============================================================================
input double InpTrailLockPct      = 0;     // % do lucro maximo travado como piso do SL (0=off; 0.5 = segue 50% do lucro)
input double InpTrailLockMinPts   = 50;    // Lucro minimo (pts) para a trava comecar a agir

//=============================================================================
input group "--- Controle de Risco Diario ---"
//=============================================================================
input double                     perda_maxima_diaria                    = 300;
input double                     ganho_maximo_diario                    = -1;

//=============================================================================
input group "--- Horários ---"
//=============================================================================
input bool        somente_entrada1      = false;
input ENUM_TIMES  entrada1_inicio       = TIME_1000;
input ENUM_TIMES  entrada1_termino      = TIME_1200;
input ENUM_TIMES  entrada2_inicio       = TIME_1400;
input ENUM_TIMES  entrada2_termino      = TIME_1630;
input ENUM_TIMES  termino               = TIME_1700;

//=============================================================================
input group "--- Slippage / Execução ---"
//=============================================================================
input int     InpSlippage             = 10;
input double  InpSlippageMin          = 0;
input bool    slippage_rand           = false;
input bool    a_cada                  = false;
input int     a_cada_ordens           = 3;
input int     perde_tantas_ordens     = 1;
input bool    isbacktest              = false;

//=============================================================================
input group "--- AUTO Contratos ---"
//=============================================================================
input ENUM_CALCULA_CONTRATOS   calculaContratos     = NAO_CALCULA;
input int    fake_order           = -1;
input double maximoContratos      = 16;
input double saldo_inicial        = 1000;
input double perda_maxima         = -2000;
input double perda_maxima_perc    = .5;
input int    perdas_consecutivas  = 2;
input double contratos_fator      = 0.02;
input double to_currency          = 0.2;
input bool   salva_contratos      = false;

input string nmAtivo              = "";
input bool   salva_dados_backtest = false;

input double perc_perda_maxima          = 0.2;
input double perc_perda_maxima_retomada = 0.03;
input bool   backtest                   = true;

//=============================================================================
input group "--- PARÂMETROS DE TRAILING STOP ---"
//=============================================================================
input bool   InpTrailingStop              = true;
input double InpTrailingActivationMax     = 50;

//=============================================================================
// Variáveis Globais
//=============================================================================
MqlRates       g_micro[];          // Candles do TF de execução
MqlRates       g_macro[];          // Candles do TF macro

CData         *dataSave            = NULL;
BaseBot       *m_bot               = NULL;

// Estado MTF
enum ENUM_MACRO_BIAS { MACRO_BIAS_NONE, MACRO_BIAS_BULL, MACRO_BIAS_BEAR };

struct SwingPoint {
   int      idx;       // índice no array (0 = mais recente)
   datetime time;
   double   price;
   bool     isHigh;    // true=topo, false=fundo
   bool     valid;     // se respeita a regra de Dow
};

struct POI {
   int      idxStart;  // índice do candle de origem
   int      idxEnd;
   double   priceHi;
   double   priceLo;
   datetime timeStart;
   bool     bullish;   // true=demanda (OB de alta) / false=oferta (OB de baixa)
   bool     isFVG;     // true=FVG, false=Order Block
   bool     mitigated; // já foi tocado/mitigado
};

struct ChoChSignal {
   bool     valid;
   bool     bullish;       // true=ChoCh de alta (entrada COMPRA)
   double   impulseA;      // origem da perna impulsiva (fundo p/ buy / topo p/ sell)
   double   impulseB;      // fim da perna impulsiva (topo p/ buy / fundo p/ sell)
   double   structSL;      // nível estrutural p/ Stop Loss
   datetime timeSignal;
};

ENUM_MACRO_BIAS g_macroBias = MACRO_BIAS_NONE;

// State machine de setup ----------------------------------------------------
enum ENUM_SETUP_STATE {
   SETUP_IDLE,           // Aguardando POI ser tocado (ou tendência confirmada)
   SETUP_POI_ARMED,      // POI tocado recentemente, aguardando ChoCh válido
   SETUP_TREND_ARMED     // Trend continuation: aguardando ChoCh em retração
};

ENUM_SETUP_STATE g_setupState   = SETUP_IDLE;
bool             g_setupBullish = false;
datetime         g_setupArmedAt = 0;       // hora em que o setup foi armado
double           g_setupPOIHi   = 0;
double           g_setupPOILo   = 0;

// Diagnóstico (contadores) --------------------------------------------------
long g_diag_ticks         = 0;
long g_diag_noBias        = 0;
long g_diag_noPOI         = 0;
long g_diag_poiArmed      = 0;
long g_diag_noSweep       = 0;
long g_diag_noChoCh       = 0;
long g_diag_noLiquidity   = 0;
long g_diag_orderSent     = 0;
datetime g_diag_lastLog   = 0;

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
  };
 
//--- Array global que guarda as posições monitoradas
PosicaoInfo g_posicoes[];

bool breakMaxLoss;
datetime breakMaxLossDay;

//+------------------------------------------------------------------+
//| OnInit                                                           |
//+------------------------------------------------------------------+
int OnInit() {
   ArrayResize(g_posicoes, 0);
   
   AtualizarArrayPosicoes();

   dataSave = new CData("", "", "backtest.csv");

   if(salva_dados_backtest) {
      dataSave.ClearFile();
   }

   // SL/TP fictícios apenas p/ inicializar BaseBot (recalculados dinamicamente)
   double sl_init = 500;
   double tp_init = 500;

   m_bot = new BaseBot(
      nmAtivo,
      (ENUM_TIMEFRAMES)intervalo_tempo_grafico,
      magic_number,
      to_currency,
      sl_init,
      tp_init,
      perdas_consecutivas,
      contratos_fator,
      fake_order,
      salva_contratos,
      perc_perda_maxima,
      perc_perda_maxima_retomada,
      backtest
   );

   m_bot.setBacktest(isbacktest, InpSlippage, InpSlippageMin, slippage_rand,
                     a_cada, a_cada_ordens, perde_tantas_ordens);

   // [FIX 3.7] Generalizado: aceita WIN, WINQ25, WINV25, WIN$, etc.
   if(StringFind(m_bot.m_nomeAtivo_original, "WIN") >= 0) {
      if(!m_bot.AtualizaAtivoWINGrafico(true)) {
         return(INIT_FAILED);
      }
   }

   m_bot.configuraContratos(qtd);
   m_bot.m_trade.SetTypeFilling(ORDER_FILLING_RETURN);
   m_bot.m_trade.SetMarginMode();
   m_bot.m_trade.SetAsyncMode(false);
   m_bot.m_trade.SetDeviationInPoints(InpSlippage);

   m_bot.configuraContratos(qtd);

   return(INIT_SUCCEEDED);
}

//+------------------------------------------------------------------+
//| OnDeinit                                                         |
//+------------------------------------------------------------------+
void OnDeinit(const int reason) {
   ArrayFree(g_posicoes);
   if(CheckPointer(m_bot)    == POINTER_DYNAMIC) delete m_bot;
   if(CheckPointer(dataSave) == POINTER_DYNAMIC) delete dataSave;
}

//+------------------------------------------------------------------+
//| Helpers genéricos                                                |
//+------------------------------------------------------------------+
double PointSize() {
   return SymbolInfoDouble(m_bot.m_nomeAtivo, SYMBOL_POINT);
}

//+------------------------------------------------------------------+
//| FIB LOGARÍTMICO                                                  |
//| Calcula nível Fibonacci em escala logarítmica entre A e B.       |
//| ratio: 0 = A, 1 = B. Para retração: ratio entre 0..1.            |
//| Para extensão: ratio > 1 (ex: 1.27, 1.61).                       |
//+------------------------------------------------------------------+
double FibLog(double A, double B, double ratio) {
   if(A <= 0 || B <= 0) {
      // fallback linear se algum preço inválido
      return A + (B - A) * ratio;
   }
   double lA = MathLog(A);
   double lB = MathLog(B);
   double lP = lA + (lB - lA) * ratio;
   return MathExp(lP);
}

// Retração: A=início impulso, B=fim impulso, ratio=fração de retorno.
// Para COMPRA: A=fundo, B=topo, level=0.62 -> preço a 62% do caminho de B->A.
double FibRetraceLog(double A, double B, double level) {
   // retração: A + (B-A)*(1-level) em log
   return FibLog(A, B, 1.0 - level);
}

// Extensão: continua o movimento de A->B além de B.
// Para COMPRA pós-retração: alvo = entrada_OTE + (B-A)*ext... porém usaremos
// uma versão simples projetando a partir do swing impulsivo original.
double FibExtensionLog(double A, double B, double ratio) {
   // ratio=1 retorna B; ratio=1.27 estende 27% além.
   return FibLog(A, B, ratio);
}

//+------------------------------------------------------------------+
//| SWING DETECTION (Fractal)                                        |
//| Detecta topos/fundos como pivôs de N candles para cada lado.     |
//+------------------------------------------------------------------+
int DetectSwings(MqlRates &rates[], int count, int strength, SwingPoint &swings[]) {
   ArrayResize(swings, 0);
   int total = 0;
   for(int i = strength; i < count - strength; i++) {
      bool isHigh = true;
      bool isLow  = true;
      for(int j = 1; j <= strength; j++) {
         if(rates[i].high <= rates[i-j].high || rates[i].high <= rates[i+j].high) isHigh = false;
         if(rates[i].low  >= rates[i-j].low  || rates[i].low  >= rates[i+j].low)  isLow  = false;
      }
      if(isHigh || isLow) {
         SwingPoint sp;
         sp.idx    = i;
         sp.time   = rates[i].time;
         sp.price  = isHigh ? rates[i].high : rates[i].low;
         sp.isHigh = isHigh;
         sp.valid  = false;
         ArrayResize(swings, total + 1);
         swings[total] = sp;
         total++;
      }
   }
   return total;
}

//+------------------------------------------------------------------+
//| VALIDAÇÃO DE SWINGS (Teoria de Dow)                              |
//| Fundo válido: sua perna de alta gera topo que rompe topo anterior.|
//| Topo válido: sua perna de baixa gera fundo que rompe fundo ant. |
//+------------------------------------------------------------------+
void ValidateSwings(SwingPoint &swings[]) {
   int n = ArraySize(swings);
   if(n < 3) return;

   // varre cronologicamente (do mais antigo p/ mais novo).
   // No array atual o índice maior = mais antigo (idx no rates é tempo crescente).
   for(int i = 0; i < n - 2; i++) {
      SwingPoint cur = swings[i];
      if(cur.isHigh) {
         // procurar próximo fundo seguido por outro fundo p/ ver se quebrou
         double lastLow = 1e18;
         double prevLow = 1e18;
         for(int j = i + 1; j < n; j++) {
            if(!swings[j].isHigh) {
               if(prevLow == 1e18) {
                  prevLow = swings[j].price;
               } else {
                  lastLow = swings[j].price;
                  if(lastLow < prevLow) {
                     swings[i].valid = true;
                  }
                  break;
               }
            }
         }
      } else {
         double lastHigh = -1e18;
         double prevHigh = -1e18;
         for(int j = i + 1; j < n; j++) {
            if(swings[j].isHigh) {
               if(prevHigh == -1e18) {
                  prevHigh = swings[j].price;
               } else {
                  lastHigh = swings[j].price;
                  if(lastHigh > prevHigh) {
                     swings[i].valid = true;
                  }
                  break;
               }
            }
         }
      }
   }
}

//+------------------------------------------------------------------+
//| Procura o swing válido mais recente (em direção)                 |
//+------------------------------------------------------------------+
bool LastValidSwing(SwingPoint &swings[], bool isHigh, SwingPoint &out) {
   int n = ArraySize(swings);
   // o array está em ordem crescente de "i" no rates (i=0 mais antigo... mas
   // detectamos com rates não-as-series. Vamos buscar o de maior idx, mais novo).
   int bestIdx = -1;
   for(int i = 0; i < n; i++) {
      if(swings[i].isHigh == isHigh && swings[i].valid) {
         if(bestIdx == -1 || swings[i].idx > swings[bestIdx].idx) bestIdx = i;
      }
   }
   if(bestIdx == -1) return false;
   out = swings[bestIdx];
   return true;
}

//+------------------------------------------------------------------+
//| [FIX 3.6] QuickSort indireto — ordena idxOrder por swings[].idx  |
//| em ordem DECRESCENTE (mais novo primeiro). Complexidade O(n log n)|
//+------------------------------------------------------------------+
void QuickSortSwingIdxDesc(int &order[], SwingPoint &swings[], int lo, int hi) {
   if(lo >= hi) return;
   int pivotVal = swings[order[(lo + hi) / 2]].idx;
   int i = lo, j = hi;
   while(i <= j) {
      while(swings[order[i]].idx > pivotVal) i++;
      while(swings[order[j]].idx < pivotVal) j--;
      if(i <= j) {
         int tmp = order[i]; order[i] = order[j]; order[j] = tmp;
         i++; j--;
      }
   }
   if(lo < j) QuickSortSwingIdxDesc(order, swings, lo, j);
   if(i < hi) QuickSortSwingIdxDesc(order, swings, i, hi);
}

//+------------------------------------------------------------------+
//| MACRO BIAS — define tendência macro pela última estrutura válida |
//| Modo permissivo (InpMinValidSwingsBias=1):                        |
//|   bull se último topo válido > topo anterior (qualquer) OU        |
//|         último fundo válido > fundo anterior (qualquer).          |
//| Modo estrito (InpMinValidSwingsBias=2):                           |
//|   exige 2 topos válidos E 2 fundos válidos confirmando.           |
//+------------------------------------------------------------------+
ENUM_MACRO_BIAS ComputeMacroBias(SwingPoint &swings[]) {
   SwingPoint h1, h2, l1, l2;
   bool h1ok = false, h2ok = false, l1ok = false, l2ok = false;
   // últimos pivôs (validados ou não) p/ modo permissivo
   SwingPoint hAny1, hAny2, lAny1, lAny2;
   bool hAny1ok = false, hAny2ok = false, lAny1ok = false, lAny2ok = false;

   int n = ArraySize(swings);
   if(n < 3) return MACRO_BIAS_NONE;

   // [FIX 3.6] ordena por idx (mais novo primeiro) — QuickSort indireto, O(n log n)
   int idxOrder[];
   ArrayResize(idxOrder, n);
   for(int i = 0; i < n; i++) idxOrder[i] = i;
   QuickSortSwingIdxDesc(idxOrder, swings, 0, n - 1);

   for(int k = 0; k < n; k++) {
      SwingPoint s = swings[idxOrder[k]];
      if(s.isHigh) {
         if(!hAny1ok)      { hAny1 = s; hAny1ok = true; }
         else if(!hAny2ok) { hAny2 = s; hAny2ok = true; }
         if(s.valid) {
            if(!h1ok)      { h1 = s; h1ok = true; }
            else if(!h2ok) { h2 = s; h2ok = true; }
         }
      } else {
         if(!lAny1ok)      { lAny1 = s; lAny1ok = true; }
         else if(!lAny2ok) { lAny2 = s; lAny2ok = true; }
         if(s.valid) {
            if(!l1ok)      { l1 = s; l1ok = true; }
            else if(!l2ok) { l2 = s; l2ok = true; }
         }
      }
   }

   if(InpMinValidSwingsBias >= 2) {
      if(!(h1ok && h2ok && l1ok && l2ok)) return MACRO_BIAS_NONE;
      if(h1.price > h2.price && l1.price > l2.price) return MACRO_BIAS_BULL;
      if(h1.price < h2.price && l1.price < l2.price) return MACRO_BIAS_BEAR;
      return MACRO_BIAS_NONE;
   }

   // PERMISSIVO: exige só 1 lado validado + confirmação do outro lado por pivôs quaisquer
   bool bullHi = h1ok && hAny2ok && (h1.price > hAny2.price);
   bool bullLo = l1ok && lAny2ok && (l1.price > lAny2.price);
   bool bearHi = h1ok && hAny2ok && (h1.price < hAny2.price);
   bool bearLo = l1ok && lAny2ok && (l1.price < lAny2.price);

   if(bullHi || bullLo) {
      // exige ao menos um confirmador no lado oposto não-contraditório
      if(!bearHi && !bearLo) return MACRO_BIAS_BULL;
   }
   if(bearHi || bearLo) {
      if(!bullHi && !bullLo) return MACRO_BIAS_BEAR;
   }

   // fallback: usa último swing válido vs anterior do mesmo tipo
   if(h1ok && hAny2ok) {
      if(h1.price > hAny2.price) return MACRO_BIAS_BULL;
      if(h1.price < hAny2.price) return MACRO_BIAS_BEAR;
   }
   if(l1ok && lAny2ok) {
      if(l1.price > lAny2.price) return MACRO_BIAS_BULL;
      if(l1.price < lAny2.price) return MACRO_BIAS_BEAR;
   }
   return MACRO_BIAS_NONE;
}

//+------------------------------------------------------------------+
//| DETECÇÃO DE FVG (Fair Value Gap / Imbalance)                     |
//| FVG de alta: low[i] > high[i-2] (3 candles consecutivos)         |
//| FVG de baixa: high[i] < low[i-2]                                 |
//+------------------------------------------------------------------+
int DetectFVGs(MqlRates &rates[], int count, bool bullish, POI &out[]) {
   ArrayResize(out, 0);
   int total = 0;
   for(int i = 2; i < count; i++) {
      POI p;
      p.idxStart  = i - 2;
      p.idxEnd    = i;
      p.timeStart = rates[i-2].time;
      p.mitigated = false;
      p.isFVG     = true;
      if(bullish && rates[i].low > rates[i-2].high) {
         p.priceLo = rates[i-2].high;
         p.priceHi = rates[i].low;
         p.bullish = true;
         ArrayResize(out, total + 1);
         out[total++] = p;
      } else if(!bullish && rates[i].high < rates[i-2].low) {
         p.priceLo = rates[i].high;
         p.priceHi = rates[i-2].low;
         p.bullish = false;
         ArrayResize(out, total + 1);
         out[total++] = p;
      }
   }
   return total;
}

//+------------------------------------------------------------------+
//| DETECÇÃO DE ORDER BLOCKS                                         |
//| Bullish OB: última vela vermelha antes de movimento impulsivo +. |
//| Bearish OB: última vela verde antes de movimento impulsivo -.    |
//+------------------------------------------------------------------+
int DetectOBs(MqlRates &rates[], int count, bool bullish, POI &out[]) {
   ArrayResize(out, 0);
   int total = 0;
   for(int i = 1; i < count - 3; i++) {
      bool isRed   = rates[i].close < rates[i].open;
      bool isGreen = rates[i].close > rates[i].open;
      // exige próximo movimento impulsivo
      double impulse = 0;
      if(bullish && isRed) {
         impulse = rates[i+2].high - rates[i].low;
         if(impulse > (rates[i].high - rates[i].low) * 1.5) {
            POI p;
            p.idxStart  = i;
            p.idxEnd    = i;
            p.timeStart = rates[i].time;
            p.priceLo   = rates[i].low;
            p.priceHi   = rates[i].high;
            p.bullish   = true;
            p.isFVG     = false;
            p.mitigated = false;
            ArrayResize(out, total + 1);
            out[total++] = p;
         }
      } else if(!bullish && isGreen) {
         impulse = rates[i].high - rates[i+2].low;
         if(impulse > (rates[i].high - rates[i].low) * 1.5) {
            POI p;
            p.idxStart  = i;
            p.idxEnd    = i;
            p.timeStart = rates[i].time;
            p.priceLo   = rates[i].low;
            p.priceHi   = rates[i].high;
            p.bullish   = false;
            p.isFVG     = false;
            p.mitigated = false;
            ArrayResize(out, total + 1);
            out[total++] = p;
         }
      }
   }
   return total;
}

//+------------------------------------------------------------------+
//| [FIX 3.1] Encontra o POI MAIS RECENTE não mitigado.              |
//| Critério SMC clássico: priorizar idxEnd máximo (mais recente),   |
//| com desempate por tipo (OB > FVG) e filtro de distância máxima   |
//| (3x range médio) para não engatar POI distante demais do preço.  |
//+------------------------------------------------------------------+
bool FindActivePOI(MqlRates &rates[], int count, bool bullish, double currentPrice, POI &result) {
   POI fvgs[];
   POI obs[];
   DetectFVGs(rates, count, bullish, fvgs);
   DetectOBs(rates, count, bullish, obs);

   // Distância máxima admitida = 3x o range médio dos últimos 20 candles
   double avgRange = 0;
   int rngCount = MathMin(count, 20);
   for(int i = count - rngCount; i < count; i++) {
      if(i >= 0) avgRange += (rates[i].high - rates[i].low);
   }
   if(rngCount > 0) avgRange /= rngCount;
   double maxDist = (avgRange > 0) ? avgRange * 3.0 : 1e18;

   int bestIdx = -1;
   int bestType = 0;            // 0=none, 1=FVG, 2=OB
   int bestRecency = -1;        // maior idxEnd vence

   // FVGs
   for(int i = 0; i < ArraySize(fvgs); i++) {
      bool mit = false;
      for(int k = fvgs[i].idxEnd + 1; k < count; k++) {
         if(bullish && rates[k].low <= fvgs[i].priceHi) { mit = true; break; }
         if(!bullish && rates[k].high >= fvgs[i].priceLo) { mit = true; break; }
      }
      if(mit) continue;
      double dist = MathAbs(currentPrice - (fvgs[i].priceHi + fvgs[i].priceLo) / 2);
      if(dist > maxDist) continue;
      if(fvgs[i].idxEnd > bestRecency) {
         bestRecency = fvgs[i].idxEnd; bestIdx = i; bestType = 1;
      }
   }
   // OBs — priorizado: empate em recência favorece OB sobre FVG
   for(int i = 0; i < ArraySize(obs); i++) {
      bool mit = false;
      for(int k = obs[i].idxEnd + 1; k < count; k++) {
         if(bullish && rates[k].low <= obs[i].priceHi) { mit = true; break; }
         if(!bullish && rates[k].high >= obs[i].priceLo) { mit = true; break; }
      }
      if(mit) continue;
      double dist = MathAbs(currentPrice - (obs[i].priceHi + obs[i].priceLo) / 2);
      if(dist > maxDist) continue;
      if(obs[i].idxEnd >= bestRecency) {
         bestRecency = obs[i].idxEnd; bestIdx = i; bestType = 2;
      }
   }
   if(bestType == 1) { result = fvgs[bestIdx]; return true; }
   if(bestType == 2) { result = obs[bestIdx];  return true; }
   return false;
}

//+------------------------------------------------------------------+
//| LIQUIDITY SWEEP — checa varredura de PDH/PDL ou topos/fundos     |
//| iguais nos últimos N candles do micro.                           |
//+------------------------------------------------------------------+
bool IsLiquiditySwept(MqlRates &rates[], int count, bool bullish, double tolPts) {
   // tipo 1: PDH/PDL (Previous Day High/Low)
   double pdh = 0, pdl = 0;
   if(GetPrevDayHL(pdh, pdl)) {
      // bullish setup: precisamos que PDL tenha sido varrido (sweep de baixa)
      // antes do ChoCh de alta. Olha últimos N candles.
      int lookback = MathMin(count - 1, 50);
      for(int i = 1; i <= lookback; i++) {
         if(bullish && rates[i].low < pdl && rates[i].close > pdl) {
            return true;
         }
         if(!bullish && rates[i].high > pdh && rates[i].close < pdh) {
            return true;
         }
      }
   }

   // tipo 2: topos/fundos duplos (equal highs/lows) varridos
   double tol = tolPts * PointSize();
   int lookback2 = MathMin(count - 1, 80);
   for(int i = 3; i <= lookback2; i++) {
      for(int j = i + 3; j <= lookback2; j++) {
         if(bullish) {
            // dois fundos iguais varridos: rates[i].low ≈ rates[j].low, e
            // algum candle entre 1..i-1 fez low menor que ambos.
            if(MathAbs(rates[i].low - rates[j].low) <= tol) {
               double eqLow = MathMin(rates[i].low, rates[j].low);
               for(int k = 1; k < i; k++) {
                  if(rates[k].low < eqLow && rates[k].close > eqLow) return true;
               }
            }
         } else {
            if(MathAbs(rates[i].high - rates[j].high) <= tol) {
               double eqHigh = MathMax(rates[i].high, rates[j].high);
               for(int k = 1; k < i; k++) {
                  if(rates[k].high > eqHigh && rates[k].close < eqHigh) return true;
               }
            }
         }
      }
   }
   return false;
}

//+------------------------------------------------------------------+
//| Calcula máxima/mínima do dia anterior (PDH/PDL)                  |
//+------------------------------------------------------------------+
bool GetPrevDayHL(double &pdh, double &pdl) {
   MqlRates daily[];
   if(CopyRates(m_bot.m_nomeAtivo, PERIOD_D1, 0, 3, daily) < 3) return false;
   ArraySetAsSeries(daily, true);
   pdh = daily[1].high;
   pdl = daily[1].low;
   return true;
}

//+------------------------------------------------------------------+
//| DETECÇÃO DE ChoCh VÁLIDO no micro                                |
//| Procura: tendência local (oposta ao macro) terminando com        |
//| rompimento de fundo/topo válido em direção do macro.             |
//| Exige: deslocamento mínimo e FVG no rompimento (configurável).   |
//+------------------------------------------------------------------+
bool DetectValidChoCh(MqlRates &rates[], int count, bool wantBullish, ChoChSignal &out) {
   out.valid = false;

   SwingPoint sw[];
   DetectSwings(rates, count, InpSwingStrength, sw);
   ValidateSwings(sw);

   if(ArraySize(sw) < 4) return false;

   if(wantBullish) {
      // Em micro de baixa, precisamos romper o ÚLTIMO TOPO VÁLIDO p/ cima.
      SwingPoint lastHigh;
      if(!LastValidSwing(sw, true, lastHigh)) return false;

      // Procura primeiro candle (do mais novo p/ trás) que tenha fechado acima do topo.
      int breakIdx = -1;
      for(int i = count - 1; i > lastHigh.idx; i--) {
         if(rates[i].close > lastHigh.price) { breakIdx = i; break; }
      }
      if(breakIdx == -1) return false;

      // Encontrar o fundo entre lastHigh.idx e breakIdx (origem do impulso)
      double impulseLow  = rates[lastHigh.idx].low;
      int    impulseLowIdx = lastHigh.idx;
      for(int i = lastHigh.idx; i <= breakIdx; i++) {
         if(rates[i].low < impulseLow) { impulseLow = rates[i].low; impulseLowIdx = i; }
      }

      // [FIX 3.2] Trava impulseHigh DENTRO da perna do impulso (impulseLowIdx..breakIdx).
      // NÃO estende para candles posteriores ao break — isso contaminava o cálculo
      // do range A-B (e portanto dos níveis OTE) com movimento pós-rompimento.
      double impulseHigh = rates[breakIdx].high;
      for(int i = impulseLowIdx; i <= breakIdx; i++) {
         if(rates[i].high > impulseHigh) impulseHigh = rates[i].high;
      }

      double displacePts = (impulseHigh - impulseLow) / PointSize();
      if(displacePts < InpChoChMinDisplacePts) return false;

      // Exige FVG no rompimento
      if(InpRequireFVGOnChoCh) {
         bool hasFVG = false;
         for(int i = impulseLowIdx + 2; i <= MathMin(breakIdx + 2, count - 1); i++) {
            if(rates[i].low > rates[i-2].high) { hasFVG = true; break; }
         }
         if(!hasFVG) return false;
      }

      out.valid      = true;
      out.bullish    = true;
      out.impulseA   = impulseLow;
      out.impulseB   = impulseHigh;
      out.structSL   = impulseLow - InpStopBufferPts * PointSize();
      out.timeSignal = rates[breakIdx].time;
      return true;
   } else {
      SwingPoint lastLow;
      if(!LastValidSwing(sw, false, lastLow)) return false;

      int breakIdx = -1;
      for(int i = count - 1; i > lastLow.idx; i--) {
         if(rates[i].close < lastLow.price) { breakIdx = i; break; }
      }
      if(breakIdx == -1) return false;

      double impulseHigh = rates[lastLow.idx].high;
      int    impulseHighIdx = lastLow.idx;
      for(int i = lastLow.idx; i <= breakIdx; i++) {
         if(rates[i].high > impulseHigh) { impulseHigh = rates[i].high; impulseHighIdx = i; }
      }

      // [FIX 3.2] Trava impulseLow DENTRO da perna do impulso (impulseHighIdx..breakIdx).
      // NÃO estende para candles posteriores ao break — isso contaminava o cálculo
      // do range A-B (e portanto dos níveis OTE) com movimento pós-rompimento.
      double impulseLow = rates[breakIdx].low;
      for(int i = impulseHighIdx; i <= breakIdx; i++) {
         if(rates[i].low < impulseLow) impulseLow = rates[i].low;
      }

      double displacePts = (impulseHigh - impulseLow) / PointSize();
      if(displacePts < InpChoChMinDisplacePts) return false;

      if(InpRequireFVGOnChoCh) {
         bool hasFVG = false;
         for(int i = impulseHighIdx + 2; i <= MathMin(breakIdx + 2, count - 1); i++) {
            if(rates[i].high < rates[i-2].low) { hasFVG = true; break; }
         }
         if(!hasFVG) return false;
      }

      out.valid      = true;
      out.bullish    = false;
      out.impulseA   = impulseHigh;
      out.impulseB   = impulseLow;
      out.structSL   = impulseHigh + InpStopBufferPts * PointSize();
      out.timeSignal = rates[breakIdx].time;
      return true;
   }
}

//+------------------------------------------------------------------+
//| PLAYBOOK 2: Detecta perna impulsiva no MICRO                     |
//| Procura nos últimos InpImpulseLookback candles a maior perna     |
//| direcional. Se a retração atual está em 50-85%, gera setup OTE. |
//+------------------------------------------------------------------+
bool DetectMicroImpulse(MqlRates &rates[], int count, bool bullish,
                        double currentPrice, ChoChSignal &out) {
   out.valid = false;
   if(count < InpImpulseLookback + 2) return false;

   int startIdx = count - InpImpulseLookback - 1;
   if(startIdx < 0) startIdx = 0;

   double bestImpulseSize = 0;
   int    bestA = -1, bestB = -1;

   // Para impulso de alta: procura maior (high - low) onde high vem APÓS low.
   // Para impulso de baixa: maior (high - low) onde low vem APÓS high.
   for(int a = startIdx; a < count - 1; a++) {
      for(int b = a + 1; b < count; b++) {
         double sz = 0;
         if(bullish) {
            sz = rates[b].high - rates[a].low;
         } else {
            sz = rates[a].high - rates[b].low;
         }
         if(sz > bestImpulseSize) {
            bestImpulseSize = sz;
            bestA = a;
            bestB = b;
         }
      }
   }

   if(bestA < 0 || bestB < 0) return false;

   double impulsePts = bestImpulseSize / PointSize();
   if(impulsePts < InpImpulseMinPts) return false;

   double A, B;
   if(bullish) {
      A = rates[bestA].low;   // origem
      B = rates[bestB].high;  // topo
   } else {
      A = rates[bestA].high;  // topo (origem)
      B = rates[bestB].low;   // fundo
   }

   // Verifica que a perna não foi violada (estrutura ainda intacta)
   // Para bull: depois de bestB, preço não pode ter fechado abaixo de A
   for(int i = bestB + 1; i < count; i++) {
      if(bullish  && rates[i].close < A) return false;
      if(!bullish && rates[i].close > A) return false;
   }

   // Calcula retração atual
   double range = MathAbs(B - A);
   if(range <= 0) return false;
   double retrace = 0;
   if(bullish) retrace = (B - currentPrice) / range;
   else        retrace = (currentPrice - B) / range;

   // Para gerar setup, basta que a estrutura seja válida — as ordens são LIMIT
   // colocadas nas zonas OTE. Não exigimos que o preço JÁ esteja na zona.
   // Mas se a retração já passou de InpImpulseRetraceMax, descartamos.
   if(retrace > InpImpulseRetraceMax) return false;

   out.valid      = true;
   out.bullish    = bullish;
   out.impulseA   = A;
   out.impulseB   = B;
   out.structSL   = bullish
                  ? A - InpStopBufferPts * PointSize()
                  : A + InpStopBufferPts * PointSize();
   out.timeSignal = rates[bestB].time;
   return true;
}

//+------------------------------------------------------------------+
//| ENVIA ORDENS LIMITADAS NOS NÍVEIS OTE (62/70.5/79)               |
//| Cada zona recebe parte dos contratos (se InpSplitOTE).           |
//| Alvo é dinâmico conforme profundidade média (média dos 3 OTEs).  |
//+------------------------------------------------------------------+
void PlaceOTEOrders(ChoChSignal &sig) {
   if(!sig.valid) return;
   if(m_bot.numPosicao() > 0 || m_bot.numOrdem() > 0) return;

   double A = sig.impulseA; // fundo p/ buy / topo p/ sell
   double B = sig.impulseB; // topo p/ buy / fundo p/ sell

   // níveis OTE em log
   double p62  = FibRetraceLog(A, B, FIB_OTE_62);
   double p705 = FibRetraceLog(A, B, FIB_OTE_705);
   double p79  = FibRetraceLog(A, B, FIB_OTE_79);

   // alvo dinâmico — usa o nível médio da retração proposta (70.5%) como
   // referência da profundidade para escolher 100/127/161.
   double depth = FIB_OTE_705; // estamos planejando entrada em zona 62-79
   double extLevel;
   if(depth <= DEPTH_SHALLOW)      extLevel = FIB_EXT_100;
   else if(depth <= DEPTH_MID)     extLevel = FIB_EXT_127;
   else                            extLevel = FIB_EXT_161;

   // alvo = extensão a partir de A->B em log (1.00 retorna B; 1.27 estende; etc.)
   // mas tradicionalmente queremos extensão do "swing impulsivo" projetada além
   // do topo/fundo de origem do ChoCh. FibExtensionLog faz isso.
   double tp_global = FibExtensionLog(A, B, extLevel);

   double totalQtd = m_bot.m_qtd_contratos;
   if(totalQtd < 1) totalQtd = 1;

   // distribuição
   double q62, q705, q79;
   if(InpSplitOTE && totalQtd >= 3) {
      q62  = MathFloor(totalQtd / 3);
      q705 = MathFloor(totalQtd / 3);
      q79  = totalQtd - q62 - q705;
   } else {
      // não escalonado — concentra no 70.5
      q62  = 0;
      q705 = totalQtd;
      q79  = 0;
   }

   double sl  = m_bot.normaliza(sig.structSL);
   double tpN = m_bot.normaliza(tp_global);

   if(sig.bullish) {
      // ordens limitadas de COMPRA nas 3 zonas (preço abaixo do mercado)
      if(q62  > 0) m_bot.novaCompra(m_bot.normaliza(p62),  q62,  sl, tpN);
      if(q705 > 0) m_bot.novaCompra(m_bot.normaliza(p705), q705, sl, tpN);
      if(q79  > 0) m_bot.novaCompra(m_bot.normaliza(p79),  q79,  sl, tpN);
      PrintFormat("[" + m_bot.m_magic_number + "] - [SMC BUY] OTE62=%.0f OTE70.5=%.0f OTE79=%.0f SL=%.0f TP=%.0f (A=%.0f B=%.0f)",
                  p62, p705, p79, sl, tpN, A, B);
   } else {
      // ordens limitadas de VENDA nas 3 zonas (preço acima do mercado)
      if(q62  > 0) m_bot.novaVenda(m_bot.normaliza(p62),  q62,  sl, tpN);
      if(q705 > 0) m_bot.novaVenda(m_bot.normaliza(p705), q705, sl, tpN);
      if(q79  > 0) m_bot.novaVenda(m_bot.normaliza(p79),  q79,  sl, tpN);
      PrintFormat("[" + m_bot.m_magic_number + "] - [SMC SELL] OTE62=%.0f OTE70.5=%.0f OTE79=%.0f SL=%.0f TP=%.0f (A=%.0f B=%.0f)",
                  p62, p705, p79, sl, tpN, A, B);
   }
}

//+------------------------------------------------------------------+
//| CHECA E APLICA BREAK-EVEN (alvo 1 atingido ou BOS no micro)      |
//+------------------------------------------------------------------+
void CheckBreakEven() {
   if(!InpBreakEvenOnT1 && !InpBreakEvenOnMicroBOS) return;

   double point = PointSize();

   for(int i = PositionsTotal() - 1; i >= 0; i--) {
      ulong ticket = PositionGetTicket(i);
      if(!PositionSelectByTicket(ticket)) continue;
      if(PositionGetInteger(POSITION_MAGIC) != m_bot.m_magic_number) continue;
      if(PositionGetString(POSITION_SYMBOL) != m_bot.m_nomeAtivo) continue;

      long   posType    = PositionGetInteger(POSITION_TYPE);
      double openPrice  = PositionGetDouble(POSITION_PRICE_OPEN);
      double currentSL  = PositionGetDouble(POSITION_SL);
      double currentTP  = PositionGetDouble(POSITION_TP);
      double bid        = SymbolInfoDouble(m_bot.m_nomeAtivo, SYMBOL_BID);
      double ask        = SymbolInfoDouble(m_bot.m_nomeAtivo, SYMBOL_ASK);

      double newSL = currentSL;
      bool   apply = false;

      if(posType == POSITION_TYPE_BUY) {
         // BE 1: bid >= alvo 100% (entrada + (TP - entrada)*100/extLevel… simplificado:
         // se já moveu >= metade do caminho ao TP, considera-se T1)
         if(InpBreakEvenOnT1 && currentTP > 0) {
            double tpDist = currentTP - openPrice;
            if(tpDist > 0 && (bid - openPrice) >= tpDist * 0.5) {
               if(openPrice > currentSL) { newSL = openPrice; apply = true; }
            }
         }
         // BE 2: novo BOS no micro
         if(InpBreakEvenOnMicroBOS && !apply) {
            if(CheckMicroBOS(true)) {
               if(openPrice > currentSL) { newSL = openPrice; apply = true; }
            }
         }
      } else if(posType == POSITION_TYPE_SELL) {
         if(InpBreakEvenOnT1 && currentTP > 0) {
            double tpDist = openPrice - currentTP;
            if(tpDist > 0 && (openPrice - ask) >= tpDist * 0.5) {
               if(currentSL == 0 || openPrice < currentSL) { newSL = openPrice; apply = true; }
            }
         }
         if(InpBreakEvenOnMicroBOS && !apply) {
            if(CheckMicroBOS(false)) {
               if(currentSL == 0 || openPrice < currentSL) { newSL = openPrice; apply = true; }
            }
         }
      }

      if(apply) {
         newSL = m_bot.normaliza(newSL);
         if(MathAbs(newSL - currentSL) < point) continue;
         if(!m_bot.m_trade.PositionModify(ticket, newSL, currentTP)) {
            PrintFormat("[" + m_bot.m_magic_number + "] - [BE] Erro mover SL: %d", m_bot.m_trade.ResultRetcode());
         } else {
            PrintFormat("[" + m_bot.m_magic_number + "] - [BE] #%I64u SL %.0f -> %.0f (break-even)", ticket, currentSL, newSL);
         }
      }
   }
}

//+------------------------------------------------------------------+
//| BOS no micro — rompimento por fechamento de candle               |
//+------------------------------------------------------------------+
bool CheckMicroBOS(bool bullish) {
   MqlRates m[];
   int n = CopyRates(m_bot.m_nomeAtivo, intervalo_tempo_grafico, 0, InpSwingLookback, m);
   if(n < 20) return false;

   SwingPoint sw[];
   DetectSwings(m, n, InpSwingStrength, sw);
   ValidateSwings(sw);

   if(bullish) {
      SwingPoint lh;
      if(!LastValidSwing(sw, true, lh)) return false;
      // candle mais recente fechou acima do topo
      if(m[n - 1].close > lh.price) return true;
   } else {
      SwingPoint ll;
      if(!LastValidSwing(sw, false, ll)) return false;
      if(m[n - 1].close < ll.price) return true;
   }
   return false;
}

void ApplyTrailingStop(string symbol)
{
   if(!InpTrailingStop) return;
   if(!m_bot.PrecoSano(symbol)) return; // feed corrompido -> nao move SL

   double point = SymbolInfoDouble(symbol, SYMBOL_POINT);

   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(!PositionSelectByTicket(ticket))              continue;
      if(PositionGetInteger(POSITION_MAGIC) != m_bot.m_magic_number) continue;
      if(PositionGetString(POSITION_SYMBOL) != symbol) continue;

      double openPrice = PositionGetDouble(POSITION_PRICE_OPEN);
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

         //--- Trava fracionaria: SL segue pct do lucro (protege os runners que carregam o resultado)
         if(InpTrailLockPct > 0 && profit >= InpTrailLockMinPts) {
            double lockSL = m_bot.normaliza(openPrice + InpTrailLockPct * (bid - openPrice));
            if(lockSL > currentSL + 10 && lockSL < bid - 10) {
               if(m_bot.m_trade.PositionModify(ticket, lockSL, currentTP)) {
                  PrintFormat("[%I64d] - [TrailLock] #%d SL -> %.0f (%.0f%% do lucro)", m_bot.m_magic_number, ticket, lockSL, InpTrailLockPct*100);
                  currentSL = lockSL;
               }
            }
         }

         double trailingActivationMax = InpTrailingActivationMax * m_bot.ticket();
         
         if(tpUltmDist < trailingActivationMax) continue;

         double a = currentSL + tpUltmDist;
         newSL = a;

         if(newSL >= bid) {
            double n = bid - (MathAbs(currentSL - bid)/2);
            newSL = MathMax(currentSL, n);
         }
         
         newSL = m_bot.normaliza(newSL);
            
         if(newSL == currentSL){
            continue;
         }
      }
      else if(posType == POSITION_TYPE_SELL)
      {
         tpDist = (openPrice - currentTP) / point;
         
         double tpUltmDist = g_posicoes[idx].ultmTP > 0 ? (g_posicoes[idx].ultmTP - ask) / point : (openPrice - ask) / point;
         ultmTp = ask;
         
         profit = (openPrice - ask) / point;

         //--- Trava fracionaria (simetrico do lado vendido)
         if(InpTrailLockPct > 0 && profit >= InpTrailLockMinPts) {
            double lockSL = m_bot.normaliza(openPrice - InpTrailLockPct * (openPrice - ask));
            if(lockSL < currentSL - 10 && lockSL > ask + 10) {
               if(m_bot.m_trade.PositionModify(ticket, lockSL, currentTP)) {
                  PrintFormat("[%I64d] - [TrailLock] #%d SL -> %.0f (%.0f%% do lucro)", m_bot.m_magic_number, ticket, lockSL, InpTrailLockPct*100);
                  currentSL = lockSL;
               }
            }
         }

         double trailingActivationMax = InpTrailingActivationMax * m_bot.ticket();

         if(tpUltmDist < trailingActivationMax) continue;

         double a = currentSL - tpUltmDist;
         newSL = a;
         
         if(newSL <= ask) {
            double n = ask + (MathAbs(currentSL - ask)/2);
            newSL = MathMin(currentSL, n);
         }
         
         newSL = m_bot.normaliza(newSL);
         
         if(newSL == currentSL){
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
                     ticket, currentSL, newSL, InpTrailingActivationMax, profit, profit / tpDist * 100.0);
         g_posicoes[idx].ultmTP = ultmTp;
      }
   }
}

//+------------------------------------------------------------------+
//| OnTick                                                           |
//+------------------------------------------------------------------+
void OnTick() {
   datetime time = TimeCurrent();

   if(calculaContratos) m_bot.onTick();

   ApplyTrailingStop(m_bot.m_nomeAtivo);
   CheckBreakEven();

   if(!m_bot.novoCandle()) return;

   // Carrega micro
   int nMicro = CopyRates(m_bot.m_nomeAtivo, intervalo_tempo_grafico, 0, InpSwingLookback, g_micro);
   if(nMicro < 30) return;

   if(m_bot.IsNewsTime()) {
      m_bot.cancelaTodasOrdens();
      m_bot.fechaTodasPosicoes(g_micro[nMicro - 1]);
      return;
   }

   m_bot.configuraInfoCalculoContratosPorPerdaMaxima(
      calculaContratos, maximoContratos, saldo_inicial,
      perda_maxima, perda_maxima_perc, g_micro[nMicro - 1]
   );

   if(time > retornaData(termino)) {
      m_bot.cancelaTodasOrdens();
      m_bot.fechaTodasPosicoes(g_micro[nMicro - 1]);
      return;
   }
   
   BreakMaxLoss(time);
   
   if(breakMaxLoss) {
      m_bot.cancelaTodasOrdens();
      return;   
   }   
   
   int numPos = 0;
   
   if(InpEnablePlaybook1) numPos++;
   if(InpEnablePlaybook2) numPos++;
   if(InpEnablePlaybook3) numPos++;

   if(m_bot.numPosicao() >= numPos) return;
   if(m_bot.hasOperationInCurrentCandle(g_micro[nMicro - 1])) return;

   // ============= JANELAS DE HORÁRIO =============
   bool emHorario =
        (retornaData(entrada1_inicio) >= time && time <= retornaData(entrada1_termino))
     || (!somente_entrada1 && retornaData(entrada2_inicio) >= time && time <= retornaData(entrada2_termino));

   if(!emHorario) {
      m_bot.cancelaTodasOrdens();
      if(salva_dados_backtest) dataSave.Atualizar();
      return;
   }

   g_diag_ticks++;

   // ============= 1) MACRO: TENDÊNCIA =============
   int nMacro = CopyRates(m_bot.m_nomeAtivo, InpMacroTimeframe, 0, InpPOILookback, g_macro);
   if(nMacro >= 20) {
      SwingPoint macroSwings[];
      DetectSwings(g_macro, nMacro, InpSwingStrength, macroSwings);
      ValidateSwings(macroSwings);
      g_macroBias = ComputeMacroBias(macroSwings);
   }

   if(g_macroBias == MACRO_BIAS_NONE) g_diag_noBias++;

   double curPrice = (SymbolInfoDouble(m_bot.m_nomeAtivo, SYMBOL_BID)
                    + SymbolInfoDouble(m_bot.m_nomeAtivo, SYMBOL_ASK)) / 2;

   // Filtro de liquidez global (volume mínimo no candle)
   bool volumeOk = m_bot.liquidez(1);
   if(!volumeOk) g_diag_noLiquidity++;

   // ============= PLAYBOOK 1: POI macro + ChoCh micro =============
   bool placedOrder = false;
   if(InpEnablePlaybook1 && g_macroBias != MACRO_BIAS_NONE && volumeOk
      && m_bot.numPosicao() < numPos) {
      m_bot.cancelaTodasOrdens();
      placedOrder = TryPlaybook1(curPrice, nMacro, nMicro, time);
   }

   // ============= PLAYBOOK 2: OTE Pullback no micro =============
   if(!placedOrder && InpEnablePlaybook2 && volumeOk
      && m_bot.numPosicao() < numPos) {
      m_bot.cancelaTodasOrdens();
      placedOrder = TryPlaybook2(curPrice, nMicro, time);
   }

   // ============= PLAYBOOK 3: Reversão PDH/PDL =============
   if(!placedOrder && InpEnablePlaybook3 && volumeOk
      && m_bot.numPosicao() < numPos) {
      m_bot.cancelaTodasOrdens();
      placedOrder = TryPlaybook3(curPrice, nMicro, time);
   }

   LogDiagnosticsMaybe(time);
   if(salva_dados_backtest) dataSave.Atualizar();
   
   BreakMaxLoss(time);
   
   if(breakMaxLoss) {
      m_bot.cancelaTodasOrdens();
      return;   
   }   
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
//| PLAYBOOK 1: POI macro + ChoCh micro (alta qualidade)             |
//+------------------------------------------------------------------+
bool TryPlaybook1(double curPrice, int nMacro, int nMicro, datetime time) {
   bool wantBullish = (g_macroBias == MACRO_BIAS_BULL);

   // Gerencia state machine
   if(g_setupState != SETUP_IDLE) {
      long lifeSec = (time - g_setupArmedAt);
      long maxSec  = (long)InpPOIArmedCandles * PeriodSeconds(intervalo_tempo_grafico);
      bool stale = lifeSec > maxSec;
      bool dirChange = (g_setupBullish != wantBullish);
      if(stale || dirChange) {
         // [FIX 3.5] Cancelar ordens órfãs do setup anterior antes do reset.
         // Sem isso, limit orders nos níveis OTE ficavam ativas mesmo após
         // o setup expirar ou inverter de direção — risco de execução não desejada.
         if(m_bot.numOrdem() > 0) m_bot.cancelaTodasOrdens();
         if(InpDiagnosticLog >= 2) {
            PrintFormat("[" + m_bot.m_magic_number + "] - [PB1] State reset: stale=%s dirChange=%s — ordens canceladas",
                        stale ? "true" : "false", dirChange ? "true" : "false");
         }
         g_setupState = SETUP_IDLE;
      }
   }

   if(g_setupState == SETUP_IDLE) {
      POI poi;
      bool poiFound = FindActivePOI(g_macro, nMacro, wantBullish, curPrice, poi);
      bool poiTouched = false;

      if(poiFound) {
         poiTouched = (curPrice >= poi.priceLo && curPrice <= poi.priceHi);
         if(!poiTouched) {
            int lookback = MathMin(nMicro - 1, InpPOIArmedCandles);
            for(int i = nMicro - 1; i >= nMicro - 1 - lookback && i >= 0; i--) {
               if(g_micro[i].low <= poi.priceHi && g_micro[i].high >= poi.priceLo) {
                  poiTouched = true;
                  break;
               }
            }
         }
      }

      if(poiFound && poiTouched) {
         g_setupState   = SETUP_POI_ARMED;
         g_setupBullish = wantBullish;
         g_setupArmedAt = time;
         g_setupPOIHi   = poi.priceHi;
         g_setupPOILo   = poi.priceLo;
         g_diag_poiArmed++;
      } else if(InpAllowTrendContinuation) {
         g_setupState   = SETUP_TREND_ARMED;
         g_setupBullish = wantBullish;
         g_setupArmedAt = time;
      } else {
         g_diag_noPOI++;
         return false;
      }
   }

   if(InpRequireLiquiditySweep
      && !IsLiquiditySwept(g_micro, nMicro, wantBullish, InpEqualLevelTolPts)) {
      g_diag_noSweep++;
      return false;
   }

   ChoChSignal sig;
   if(!DetectValidChoCh(g_micro, nMicro, wantBullish, sig)) {
      g_diag_noChoCh++;
      return false;
   }

   m_bot.cancelaTodasOrdens();
   PlaceOTEOrders(sig);
   g_diag_orderSent++;
   g_setupState = SETUP_IDLE;
   if(InpDiagnosticLog >= 2) Print("[" + m_bot.m_magic_number + "] - [PB1] ordens enviadas");
   return true;
}

//+------------------------------------------------------------------+
//| PLAYBOOK 2: OTE Pullback no micro (alta frequência)              |
//| Detecta perna impulsiva no próprio TF de execução. Não exige     |
//| POI macro. Opcionalmente exige alinhamento ao bias macro.        |
//+------------------------------------------------------------------+
bool TryPlaybook2(double curPrice, int nMicro, datetime time) {
   ChoChSignal sigBull, sigBear;
   bool bullOk = DetectMicroImpulse(g_micro, nMicro, true,  curPrice, sigBull);
   bool bearOk = DetectMicroImpulse(g_micro, nMicro, false, curPrice, sigBear);

   // Se alinhamento macro obrigatório, filtra
   if(InpPB2RequireMacroAlign) {
      if(g_macroBias == MACRO_BIAS_BULL) bearOk = false;
      if(g_macroBias == MACRO_BIAS_BEAR) bullOk = false;
   }

   ChoChSignal chosen;
   chosen.valid = false;

   if(bullOk && bearOk) {
      // dois impulsos detectados — escolhe o maior em pontos
      double bullSz = sigBull.impulseB - sigBull.impulseA;
      double bearSz = sigBear.impulseA - sigBear.impulseB;
      chosen = (bullSz >= bearSz) ? sigBull : sigBear;
   } else if(bullOk) {
      chosen = sigBull;
   } else if(bearOk) {
      chosen = sigBear;
   }

   if(!chosen.valid) return false;

   m_bot.cancelaTodasOrdens();
   PlaceOTEOrders(chosen);
   g_diag_orderSent++;
   if(InpDiagnosticLog >= 2)
      PrintFormat("[" + m_bot.m_magic_number + "] - [PB2] %s impulse=%.0f->%.0f", chosen.bullish ? "BUY" : "SELL",
                  chosen.impulseA, chosen.impulseB);
   return true;
}

//+------------------------------------------------------------------+
//| PLAYBOOK 3: Reversão em PDH/PDL com sweep + retest               |
//+------------------------------------------------------------------+
bool TryPlaybook3(double curPrice, int nMicro, datetime time) {
   double pdh = 0, pdl = 0;
   if(!GetPrevDayHL(pdh, pdl)) return false;

   // Sweep recente
   bool sweptHigh = false, sweptLow = false;
   int lookback = MathMin(nMicro - 1, 60);
   for(int i = nMicro - 1; i >= nMicro - 1 - lookback && i >= 0; i--) {
      if(g_micro[i].high > pdh && g_micro[i].close < pdh) sweptHigh = true;
      if(g_micro[i].low  < pdl && g_micro[i].close > pdl) sweptLow  = true;
   }

   bool wantBullish = false;
   if(sweptLow)       wantBullish = true;   // sweep do PDL → reversão de alta
   else if(sweptHigh) wantBullish = false;  // sweep do PDH → reversão de baixa
   else return false;

   // Requer ChoCh confirmando reversão
   ChoChSignal sig;
   if(!DetectValidChoCh(g_micro, nMicro, wantBullish, sig)) return false;

   m_bot.cancelaTodasOrdens();
   PlaceOTEOrders(sig);
   g_diag_orderSent++;
   if(InpDiagnosticLog >= 2)
      PrintFormat("[" + m_bot.m_magic_number + "] - [PB3] reversão %s sweep PDH=%.0f PDL=%.0f", wantBullish ? "BULL" : "BEAR", pdh, pdl);
   return true;
}

//+------------------------------------------------------------------+
//| Reseta setup se ficou obsoleto                                   |
//| [FIX 3.5] Cancela ordens órfãs também aqui (consistência).       |
//+------------------------------------------------------------------+
void ResetSetupIfStale(datetime time) {
   if(g_setupState == SETUP_IDLE) return;
   long lifeSec = (time - g_setupArmedAt);
   long maxSec  = (long)InpPOIArmedCandles * PeriodSeconds(intervalo_tempo_grafico);
   if(lifeSec > maxSec) {
      if(m_bot.numOrdem() > 0) m_bot.cancelaTodasOrdens();
      g_setupState = SETUP_IDLE;
   }
}

//+------------------------------------------------------------------+
//| Log periódico de diagnóstico                                     |
//+------------------------------------------------------------------+
void LogDiagnosticsMaybe(datetime time) {
   if(InpDiagnosticLog < 1) return;
   // Log a cada 500 candles
   if(g_diag_ticks % 500 != 0) return;
   if(g_diag_lastLog == time) return;
   g_diag_lastLog = time;
   PrintFormat("[" + m_bot.m_magic_number + "] - [DIAG] ticks=%I64d noBias=%I64d noPOI=%I64d poiArmed=%I64d noSweep=%I64d noChoCh=%I64d noLiq=%I64d ENVIADAS=%I64d",
               g_diag_ticks, g_diag_noBias, g_diag_noPOI, g_diag_poiArmed,
               g_diag_noSweep, g_diag_noChoCh, g_diag_noLiquidity, g_diag_orderSent);
}

bool VerificarSePosicaoEhMinha(long positionID)
{
   if(HistorySelectByPosition(positionID)) {
      ulong firstDealTicket = HistoryDealGetTicket(0); 
      if(firstDealTicket > 0) {
         return (HistoryDealGetInteger(firstDealTicket, DEAL_MAGIC) == m_bot.m_magic_number);
      }
   }
   return false;
}

void calc(int handle, int index, double &values[], int num = 4){
   CopyBuffer(handle, index, 1, num, values);
   ArraySetAsSeries(values, true);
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
void RemoverPosicoesFechadas()
  {
   for(int idx = ArraySize(g_posicoes) - 1; idx >= 0; idx--)
     {
      if(!PositionSelectByTicket(g_posicoes[idx].ticket))
        {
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

bool BreakMaxLoss(datetime time) {
   int total_deals = HistoryDealsTotal();

   MqlRates rates[];
   
   if(CopyRates(m_bot.m_nomeAtivo, intervalo_tempo_grafico, 0, 2, rates) < 2) {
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

      double deal = HistoryDealGetDouble(ticket, DEAL_PROFIT) + 
                      HistoryDealGetDouble(ticket, DEAL_COMMISSION) + 
                      HistoryDealGetDouble(ticket, DEAL_SWAP);
                      
      p += deal;

      if(HistoryDealGetInteger(ticket, DEAL_MAGIC) != m_bot.m_magic_number) continue;
      if(HistoryDealGetString(ticket, DEAL_SYMBOL) != m_bot.m_nomeAtivo) continue;
                      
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
      
      double deal = 0;
      
      if(PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY) deal = (PositionGetDouble(POSITION_PRICE_CURRENT) - PositionGetDouble(POSITION_PRICE_OPEN)) * m_bot.m_to_currency;
      else if(PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_SELL) deal = (PositionGetDouble(POSITION_PRICE_OPEN) - PositionGetDouble(POSITION_PRICE_CURRENT)) * m_bot.m_to_currency;
      
      p += deal;
   }   
   
   bool maximoGanho = p >= MathAbs(ganho_maximo_diario)*(m_bot.m_qtd_contratos>1?m_bot.m_qtd_contratos/2:1);
   bool maximoPerda = profit <= -1*MathAbs(perda_maxima_diaria)*(m_bot.m_qtd_contratos>1?m_bot.m_qtd_contratos/2:1);

   bool result = false;

   if(ganho_maximo_diario >= 0 && maximoGanho){
      result = result || maximoGanho;
   }
   
   if(perda_maxima_diaria >= 0 && maximoPerda){
      result = result || maximoPerda;
   }

   if(breakMaxLossDay != today){
      breakMaxLoss = false;
      breakMaxLossDay = today;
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