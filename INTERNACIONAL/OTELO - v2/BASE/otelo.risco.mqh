//+------------------------------------------------------------------+
//| OTELO v2 - resultado do dia e dimensionamento do lote            |
//|                                                                  |
//| Adaptado do OTELO v1 (copia, nao include: mudar o v1 nao pode    |
//| quebrar o v2). O "dia" comeca no corte da ancora, nao na         |
//| meia-noite do servidor. Tudo sai do historico da conta, entao    |
//| sobrevive a reinicio do terminal.                                |
//+------------------------------------------------------------------+
#ifndef OTELO2_RISCO_MQH
#define OTELO2_RISCO_MQH

class CJustRisco
{
private:
   ulong    m_magic;
   string   m_ativo;
   bool     m_todos;        // true: soma todos os ativos com este magic (trava da conta)
   bool     m_tester;
   double   m_realizado;
   bool     m_sujo;
   datetime m_calculado;
   datetime m_inicio;

   bool Conta(const string ativo) const { return m_todos || ativo == m_ativo; }

public:
   CJustRisco() : m_magic(0), m_todos(true), m_tester(false), m_realizado(0), m_sujo(true), m_calculado(0), m_inicio(0) {}

   void Init(const ulong magic, const string ativo, const bool todos)
   {
      m_magic  = magic;
      m_ativo  = ativo;
      m_todos  = todos;
      m_tester = MQLInfoInteger(MQL_TESTER) != 0;
      m_sujo   = true;
   }
   void Suja() { m_sujo = true; }

   static int CasasLote(const double passo)
   {
      for(int d = 0; d < 8; d++)
         if(MathAbs(passo * MathPow(10, d) - MathRound(passo * MathPow(10, d))) < 1e-7) return d;
      return 8;
   }

   static double LiquidoDeal(const ulong d)
   {
      return HistoryDealGetDouble(d, DEAL_PROFIT) + HistoryDealGetDouble(d, DEAL_SWAP)
           + HistoryDealGetDouble(d, DEAL_COMMISSION) + HistoryDealGetDouble(d, DEAL_FEE);
   }

   //--- resultado liquido realizado desde `inicio` com este magic (parciais, stops, swaps, comissoes),
   //--- neste ativo ou em todos (m_todos)
   double Realizado(const datetime inicio)
   {
      //--- so muda com deal novo (OnTradeTransaction suja). Ao vivo, refaz a cada 60 s por seguranca.
      datetime agora = TimeCurrent();
      if(!m_sujo && inicio == m_inicio && (m_tester || agora - m_calculado < 60)) return m_realizado;
      if(!HistorySelect(inicio, agora + 86400)) return m_realizado;
      double total = 0;
      ulong  duvida[];                       // saida manual chega com magic 0
      for(int i = HistoryDealsTotal() - 1; i >= 0; i--)
      {
         ulong d = HistoryDealGetTicket(i);
         if(d == 0 || !Conta(HistoryDealGetString(d, DEAL_SYMBOL))) continue;
         long tipo = HistoryDealGetInteger(d, DEAL_TYPE);
         if(tipo != DEAL_TYPE_BUY && tipo != DEAL_TYPE_SELL) continue;
         ulong mg = (ulong)HistoryDealGetInteger(d, DEAL_MAGIC);
         if(mg == m_magic) total += LiquidoDeal(d);
         else if(mg == 0 && HistoryDealGetInteger(d, DEAL_ENTRY) != DEAL_ENTRY_IN)
         {
            int n = ArraySize(duvida);
            ArrayResize(duvida, n + 1);
            duvida[n] = d;
         }
      }
      for(int i = 0; i < ArraySize(duvida); i++)
      {
         if(!HistoryDealSelect(duvida[i])) continue;
         double v  = LiquidoDeal(duvida[i]);
         long   id = HistoryDealGetInteger(duvida[i], DEAL_POSITION_ID);
         if(!HistorySelectByPosition(id)) continue;
         for(int j = 0; j < HistoryDealsTotal(); j++)
         {
            ulong d = HistoryDealGetTicket(j);
            if(HistoryDealGetInteger(d, DEAL_ENTRY) == DEAL_ENTRY_IN && (ulong)HistoryDealGetInteger(d, DEAL_MAGIC) == m_magic)
            {
               total += v;
               break;
            }
         }
      }
      m_realizado = total;
      m_calculado = agora;
      m_inicio    = inicio;
      m_sujo      = false;
      return total;
   }

   //--- resultado aberto (lucro + swap) das posicoes deste magic, neste ativo ou em todos (m_todos)
   double Flutuante() const
   {
      double f = 0;
      for(int i = PositionsTotal() - 1; i >= 0; i--)
      {
         if(PositionGetTicket(i) == 0 || (ulong)PositionGetInteger(POSITION_MAGIC) != m_magic || !Conta(PositionGetString(POSITION_SYMBOL))) continue;
         f += PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);
      }
      return f;
   }

   //--- perda de 1 lote ate o stop, na moeda da conta. OrderCalcProfit converte a moeda de lucro;
   //--- o tick value do XM nao converte JP225Cash (JPY) e erraria o lote em ~160x.
   static double PerdaPorLote(const string ativo, const int dir, const double entrada, const double sl, const double comissaoLote)
   {
      double v = 0;
      if(!OrderCalcProfit(dir > 0 ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, ativo, 1.0, entrada, sl, v) || v >= 0) return 0;
      return -v + comissaoLote;
   }

   //--- lote bruto -> multiplo de passo, arredondado para BAIXO; 0 se ficar abaixo do minimo
   static double Arredonda(const double bruto, const double vmin, const double vmax, const double passo)
   {
      if(passo <= 0 || bruto < vmin - passo * 1e-4) return 0;
      double l = MathFloor(MathMin(bruto, vmax) / passo + 1e-7) * passo;
      l = NormalizeDouble(l, CasasLote(passo));
      return l >= vmin - passo * 1e-4 ? l : 0;
   }

   //--- teto "logaritmico" do roteiro: sqrt(patrimonio / 10000) x fator (fator <= 0 desliga)
   static double TetoPatrimonio(const double patrimonio, const double fator)
   {
      if(fator <= 0) return DBL_MAX;
      return MathSqrt(MathMax(patrimonio, 0) / 10000.0) * fator;
   }

   //--- lote pelo risco em dinheiro, limitado por um teto em lotes e por 80% da margem livre
   static bool Lote(const string ativo, const int dir, const double entrada, const double sl, const double riscoDinheiro,
                    const double tetoLotes, const double comissaoLote, double &lote, string &motivo)
   {
      lote = 0;
      double vmin = SymbolInfoDouble(ativo, SYMBOL_VOLUME_MIN), passo = SymbolInfoDouble(ativo, SYMBOL_VOLUME_STEP);
      double vmax = SymbolInfoDouble(ativo, SYMBOL_VOLUME_MAX), limite = SymbolInfoDouble(ativo, SYMBOL_VOLUME_LIMIT);
      if(vmin <= 0 || passo <= 0) { motivo = "especificacao de lote indisponivel"; return false; }
      if(limite > 0) vmax = MathMin(vmax, limite);

      double perda = PerdaPorLote(ativo, dir, entrada, sl, comissaoLote);
      if(perda <= 0) { motivo = "perda por lote indisponivel"; return false; }
      double bruto = riscoDinheiro / perda;
      if(tetoLotes > 0) bruto = MathMin(bruto, tetoLotes);

      double margem = 0;
      if(!OrderCalcMargin(dir > 0 ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, ativo, 1.0, entrada, margem)) { motivo = "margem indisponivel"; return false; }
      if(margem > 0) bruto = MathMin(bruto, AccountInfoDouble(ACCOUNT_MARGIN_FREE) * 0.8 / margem);

      lote = Arredonda(bruto, vmin, vmax, passo);
      if(lote <= 0)
      {
         motivo = StringFormat("lote %.4f abaixo do minimo %.3f (risco %.2f, perda por lote %.2f, margem por lote %.2f)", bruto, vmin, riscoDinheiro, perda, margem);
         return false;
      }
      return true;
   }

   //--- parte a fechar na parcial; false se o lote nao der duas partes validas
   static bool DivideLote(const double lote, const double pct, const double vmin, const double passo, double &parcial)
   {
      parcial = 0;
      if(passo <= 0 || lote < 2 * vmin - passo * 1e-4) return false;
      double p = MathFloor(lote * pct / 100.0 / passo + 1e-7) * passo;
      p = MathMin(MathMax(p, vmin), lote - vmin);
      parcial = NormalizeDouble(p, CasasLote(passo));
      return parcial >= vmin - passo * 1e-4 && lote - parcial >= vmin - passo * 1e-4;
   }
};
#endif
