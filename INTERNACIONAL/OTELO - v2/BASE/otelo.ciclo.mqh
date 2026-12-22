//+------------------------------------------------------------------+
//| OTELO v2 - ciclo JUST: funcoes puras (testaveis sem mercado)     |
//|                                                                  |
//| Ciclo = todas as posicoes do robo no ativo, da 1a entrada ate a  |
//| ultima sair: entrada + escalonamento, parciais P1/P2, reentradas |
//| ("gira-gira") e o lote residual (runner).                        |
//|                                                                  |
//| Preco medio efetivo (roteiro, secao 1): o MT5 nao desloca o      |
//| POSITION_PRICE_OPEN depois de uma parcial, entao o "zero a zero" |
//| do ciclo e calculado aqui:                                       |
//|   BE = medio -/+ realizado / (vol. restante x valor/unidade)     |
//| (- na compra, + na venda). Valor por unidade de preco por lote   |
//| vem de OrderCalcProfit, nao do tick value.                       |
//+------------------------------------------------------------------+
#ifndef OTELO2_CICLO_MQH
#define OTELO2_CICLO_MQH

#include "otelo.risco.mqh"

//--- preco em que o ciclo zera: resultado realizado + aberto = 0
double JustBEEfetivo(const double medio, const double realizado, const double vol, const double valorUnidade, const int dir)
{
   if(vol <= 0 || valorUnidade <= 0) return medio;
   return medio - dir * realizado / (vol * valorUnidade);
}

//--- stop mais apertado dos dois (0 = sem stop)
double JustMaisApertado(const double a, const double b, const int dir)
{
   if(a <= 0) return b;
   if(b <= 0) return a;
   return dir > 0 ? MathMax(a, b) : MathMin(a, b);
}

//--- preco medio ponderado pelo volume
double JustMedio(const double &abert[], const double &vol[])
{
   double pv = 0, v = 0;
   for(int i = 0; i < ArraySize(vol); i++) { pv += abert[i] * vol[i]; v += vol[i]; }
   return v > 0 ? pv / v : 0;
}

//--- quanto fechar de cada ticket para somar `alvo`, do PIOR preco de entrada para o melhor
//--- (compra: o mais alto primeiro), o que puxa o medio das posicoes que ficam a favor.
//--- Cada pedaco >= vmin, multiplo de passo, e o que sobra no ticket >= vmin (ou zero).
//--- Devolve o volume total planejado (pode ser menor que `alvo` se os tickets nao permitirem).
double JustPlanoFechamento(const double &vol[], const double &abert[], const int dir, const double alvo,
                           const double vmin, const double passo, double &fechar[])
{
   int n = ArraySize(vol);
   ArrayResize(fechar, n);
   ArrayInitialize(fechar, 0);
   if(n == 0 || alvo <= 0 || passo <= 0) return 0;
   int usado[];
   ArrayResize(usado, n);
   ArrayInitialize(usado, 0);
   int casas = CJustRisco::CasasLote(passo);
   double tol = passo * 1e-3, resto = alvo, total = 0;
   for(int k = 0; k < n && resto > tol; k++)
   {
      int pior = -1;
      for(int i = 0; i < n; i++)
         if(usado[i] == 0 && (pior < 0 || dir * (abert[i] - abert[pior]) > 0)) pior = i;
      usado[pior] = 1;
      double v = vol[pior], parte;
      if(resto >= v - tol) parte = v;                                   // fecha o ticket inteiro
      else
      {
         parte = MathFloor(resto / passo + 1e-7) * passo;
         if(v - parte < vmin - tol) parte = MathFloor((v - vmin) / passo + 1e-7) * passo;   // deixa o minimo
         if(parte < vmin - tol) continue;                               // pedaco pequeno demais aqui
      }
      parte = NormalizeDouble(parte, casas);
      fechar[pior] = parte;
      resto -= parte;
      total += parte;
   }
   return NormalizeDouble(total, casas);
}
#endif
