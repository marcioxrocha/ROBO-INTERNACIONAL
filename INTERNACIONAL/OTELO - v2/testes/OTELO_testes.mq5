//+------------------------------------------------------------------+
//| OTELO v2 - testes das funcoes puras (script, nao envia ordens)   |
//| Resultado em MQL5\Files\otelo2_testes.txt e na aba Experts.      |
//+------------------------------------------------------------------+
#property strict
#property script_show_inputs
#include "otelo.testes.mqh"

input bool InpFecharTerminal = false;   // Fecha o terminal ao terminar (uso automatizado)

void OnStart()
{
   RodaTestes();
   if(InpFecharTerminal) TerminalClose(0);
}