//+------------------------------------------------------------------+
//| OTELO v2 - os mesmos testes como EA, para rodar no Testador      |
//| (o terminal so indexa .ex5 novos ao iniciar; o Testador aceita). |
//| Roda tudo no OnInit e encerra: procure RESULTADO no log do agente|
//+------------------------------------------------------------------+
#property strict
#include "otelo.testes.mqh"

int OnInit()
{
   RodaTestes();
   return INIT_FAILED;   // nada a negociar
}
void OnTick() {}