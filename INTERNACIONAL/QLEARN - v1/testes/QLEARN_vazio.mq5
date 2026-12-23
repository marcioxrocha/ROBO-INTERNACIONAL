//+------------------------------------------------------------------+
//|                                              QLEARN_vazio        |
//|  Referencia de velocidade (§7.2): o QLEARN sem a DLL e sem ordens|
//+------------------------------------------------------------------+
//| Mesmos inputs, mesmos indicadores e a mesma leitura (QlIndLer)   |
//| por barra nova que o QLEARN. A diferenca de tempo entre os dois  |
//| no mesmo periodo e o custo da DLL e das ordens.                  |
//+------------------------------------------------------------------+
#property copyright "ROBOS"
#property version   "1.00"
#property description "QLEARN v1 vazio: indicadores e leitura por barra, sem DLL e sem ordens (comparar velocidade)."

#include "..\BASE\qlearn.inputs.mqh"
#include "..\BASE\qlearn.indicadores.mqh"

QlConfig g_cfg;
datetime g_barra = 0;
int      g_tentativas = 0;
long     g_lidas = 0;
double   g_soma = 0.0;     // usa a leitura (o compilador nao descarta)

#define QL_MAX_TENTATIVAS 10

int OnInit()
  {
   if(InpDoisTempos && _Period != PERIOD_M1)
     {
      Print("QLEARN_vazio: Dois tempos exige o grafico M1 (regime vem do H1, entrada no M1)");
      return INIT_PARAMETERS_INCORRECT;
     }
   QlPreencherConfig(g_cfg);
   if(!QlIndCriar(g_cfg))
     {
      PrintFormat("QLEARN_vazio: falha ao criar indicadores (erro %d)", GetLastError());
      QlIndSoltar();
      return INIT_FAILED;
     }
   g_barra = iTime(_Symbol, _Period, 0);
   PrintFormat("QLEARN_vazio init: chave=%s", QlChave());
   return INIT_SUCCEEDED;
  }

void OnDeinit(const int reason)
  {
   PrintFormat("QLEARN_vazio fim: %I64d barras lidas (soma de controle %.3f)", g_lidas, g_soma);
   QlIndSoltar();
  }

void OnTick()
  {
   datetime t0 = iTime(_Symbol, _Period, 0);
   if(t0 == g_barra || t0 == 0)
      return;
   QlObs o;
   if(!QlIndLer(g_cfg, o))
     {
      g_tentativas++;
      if(g_tentativas >= QL_MAX_TENTATIVAS)
        {
         g_barra = t0;
         g_tentativas = 0;
        }
      return;
     }
   g_barra = t0;
   g_tentativas = 0;
   g_lidas++;
   g_soma += o.rsi;
  }
//+------------------------------------------------------------------+
