//+------------------------------------------------------------------+
//|                                          qlearn.cerebro.mqh      |
//|  Fronteira com a DLL Rust qlearn_cerebro.dll (cerebro/src/ffi.rs)|
//+------------------------------------------------------------------+
//| Structs, codigos e nomes ficam em qlearn.tipos.mqh; aqui so o    |
//| #import (so o EA inclui este arquivo; exportador e EA vazio nao  |
//| dependem da DLL).                                                |
//+------------------------------------------------------------------+
#ifndef QLEARN_CEREBRO_MQH
#define QLEARN_CEREBRO_MQH

#include "qlearn.tipos.mqh"

#import "qlearn_cerebro.dll"
int ql_abrir(string pasta_dados, string pasta_pacote, string chave, int ambiente, QlConfig &cfg);
int ql_decidir(int h, QlObs &obs, int lado, QlDecisao &saida);
int ql_trade_fechado(int h, double resultado_pts, double risco_pts, double dinheiro, double saldo, long tempo);
int ql_acao_nao_executada(int h);
int ql_definir_trades_hoje(int h, long dia, int n);
int ql_status(int h, QlStatus &saida);
int ql_fechar(int h);
int ql_ultimo_erro(ushort &buf[], int cap);
#import

//+------------------------------------------------------------------+
//| Ultima mensagem de erro da DLL                                   |
//+------------------------------------------------------------------+
string QlUltimoErro()
  {
   ushort buf[1024];
   int n = ql_ultimo_erro(buf, 1024);
   if(n <= 0)
      return "(sem mensagem)";
   return ShortArrayToString(buf, 0, n);
  }

#endif
//+------------------------------------------------------------------+
