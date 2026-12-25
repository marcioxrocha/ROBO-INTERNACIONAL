//+------------------------------------------------------------------+
//| ALLIGATOR v1 - tamanho do lote (copia reduzida do OTELO v2)      |
//+------------------------------------------------------------------+
#ifndef ALLIGATOR_RISCO_MQH
#define ALLIGATOR_RISCO_MQH

class CAlligatorRisco
{
private:
   static int Casas(const double passo)
   {
      for(int d = 0; d < 8; d++)
         if(MathAbs(passo * MathPow(10, d) - MathRound(passo * MathPow(10, d))) < 1e-7) return d;
      return 8;
   }

public:
   //--- loteFixo > 0 usa esse lote; senao calcula pelo risco em dinheiro ate o stop. Sempre arredonda para
   //--- BAIXO e nunca sobe para o lote minimo: sem saldo para o risco pedido, nao opera.
   static bool Lote(const string ativo, const int dir, const double entrada, const double sl, const double loteFixo,
                    const double riscoDinheiro, double &lote, string &motivo)
   {
      lote = 0;
      ENUM_ORDER_TYPE tipo = dir > 0 ? ORDER_TYPE_BUY : ORDER_TYPE_SELL;
      double vmin = SymbolInfoDouble(ativo, SYMBOL_VOLUME_MIN), vmax = SymbolInfoDouble(ativo, SYMBOL_VOLUME_MAX);
      double passo = SymbolInfoDouble(ativo, SYMBOL_VOLUME_STEP);
      if(vmin <= 0 || passo <= 0) { motivo = "especificacao de lote indisponivel"; return false; }

      double bruto = loteFixo;
      if(loteFixo <= 0)
      {
         //--- OrderCalcProfit converte a moeda; o tick value do XM erra em alguns ativos
         double perda = 0;
         if(!OrderCalcProfit(tipo, ativo, 1.0, entrada, sl, perda) || perda >= 0) { motivo = "perda por lote indisponivel"; return false; }
         bruto = riscoDinheiro / -perda;
      }
      double margem = 0;
      if(!OrderCalcMargin(tipo, ativo, 1.0, entrada, margem)) { motivo = "margem indisponivel"; return false; }
      if(margem > 0) bruto = MathMin(bruto, AccountInfoDouble(ACCOUNT_MARGIN_FREE) * 0.8 / margem);

      lote = NormalizeDouble(MathFloor(MathMin(bruto, vmax) / passo + 1e-7) * passo, Casas(passo));
      if(lote >= vmin - passo * 1e-4) return true;
      motivo = StringFormat("lote %.4f abaixo do minimo %.3f", bruto, vmin);
      lote = 0;
      return false;
   }
};
#endif
