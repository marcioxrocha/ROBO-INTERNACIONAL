//+------------------------------------------------------------------+
//| OTELO v1 - teto global de perda e dimensionamento do lote        |
//|                                                                  |
//| Tudo sai do historico da conta e das posicoes abertas, entao o   |
//| limite sobrevive a reinicio do terminal. O dia e o do servidor   |
//| (XM: vira as 00:00, antes da Asia) e cobre as duas sessoes.      |
//+------------------------------------------------------------------+
#ifndef OTELO_RISCO_MQH
#define OTELO_RISCO_MQH

class COteloRisco
{
private:
   ulong    m_magic;
   double   m_limite;
   double   m_reserva;      // fracao do limite guardada para derrapagem
   double   m_comissao;     // por lote, ida e volta
   double   m_realizado;
   bool     m_sujo;
   datetime m_calculado;
   datetime m_dia;
   string   m_gvTrava;

   static int CasasLote(const double passo)
   {
      for(int d = 0; d < 8; d++)
         if(MathAbs(passo * MathPow(10, d) - MathRound(passo * MathPow(10, d))) < 1e-7) return d;
      return 8;
   }

public:
   COteloRisco() : m_magic(0), m_limite(0), m_reserva(0), m_comissao(0), m_realizado(0), m_sujo(true), m_calculado(0), m_dia(0) {}

   void Init(const ulong magic, const double limite, const double reservaPct, const double comissao)
   {
      m_magic    = magic;
      m_limite   = limite;
      m_reserva  = reservaPct / 100.0;
      m_comissao = comissao;
      m_gvTrava  = StringFormat("OTELO_%I64u_%I64d_TRAVA", magic, AccountInfoInteger(ACCOUNT_LOGIN));
      m_sujo     = true;
   }
   void     Suja()         { m_sujo = true; }
   double   Limite() const { return m_limite; }
   static datetime Hoje()  { datetime t = TimeCurrent(); return t - t % 86400; }

   //--- resultado liquido realizado hoje (parciais, stops, swaps e comissoes) em todos os ativos
   double Realizado()
   {
      datetime agora = TimeCurrent(), hoje = Hoje();
      if(!m_sujo && hoje == m_dia && agora - m_calculado < 15) return m_realizado;
      if(!HistorySelect(hoje, agora + 86400)) return m_realizado;

      double total = 0;
      ulong  duvida[];                       // saidas manuais chegam com magic 0
      for(int i = HistoryDealsTotal() - 1; i >= 0; i--)
      {
         ulong d = HistoryDealGetTicket(i);
         long tipo = HistoryDealGetInteger(d, DEAL_TYPE);
         if(d == 0 || (tipo != DEAL_TYPE_BUY && tipo != DEAL_TYPE_SELL)) continue;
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
      m_dia       = hoje;
      m_sujo      = false;
      return total;
   }

   static double LiquidoDeal(const ulong d)
   {
      return HistoryDealGetDouble(d, DEAL_PROFIT) + HistoryDealGetDouble(d, DEAL_SWAP)
           + HistoryDealGetDouble(d, DEAL_COMMISSION) + HistoryDealGetDouble(d, DEAL_FEE);
   }

   //--- resultado aberto e perda adicional se todos os stops forem atingidos
   void Aberto(double &flutuante, double &riscoStop, int &qtd)
   {
      flutuante = 0;
      riscoStop = 0;
      qtd       = 0;
      for(int i = PositionsTotal() - 1; i >= 0; i--)
      {
         ulong tk = PositionGetTicket(i);
         if(tk == 0 || (ulong)PositionGetInteger(POSITION_MAGIC) != m_magic) continue;
         qtd++;
         double swap = PositionGetDouble(POSITION_SWAP), sl = PositionGetDouble(POSITION_SL), v = 0;
         flutuante += PositionGetDouble(POSITION_PROFIT) + swap;
         ENUM_ORDER_TYPE t = PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY ? ORDER_TYPE_BUY : ORDER_TYPE_SELL;
         if(sl <= 0 || !OrderCalcProfit(t, PositionGetString(POSITION_SYMBOL), PositionGetDouble(POSITION_VOLUME),
                                        PositionGetDouble(POSITION_PRICE_OPEN), sl, v))
            riscoStop += m_limite;           // sem stop ou sem calculo: consome o limite inteiro
         else
            riscoStop += MathMax(0.0, -(v + swap));
      }
   }

   //--- quanto ainda pode ser perdido hoje; lucro do dia NAO aumenta o limite
   double Orcamento()
   {
      double f, r;
      int q;
      Aberto(f, r, q);
      return MathMax(0.0, MathMin(m_limite, m_limite + Realizado()) - r);
   }

   bool Travado()
   {
      if(GlobalVariableCheck(m_gvTrava) && (datetime)GlobalVariableGet(m_gvTrava) == Hoje()) return true;
      return Realizado() <= -m_limite;
   }
   //--- true no momento em que realizado + aberto atinge o limite
   bool DisparaBreaker()
   {
      double f, r;
      int q;
      Aberto(f, r, q);
      if(Realizado() + f > -m_limite) return false;
      if(!GlobalVariableCheck(m_gvTrava) || (datetime)GlobalVariableGet(m_gvTrava) != Hoje())
      {
         GlobalVariableSet(m_gvTrava, (double)Hoje());
         GlobalVariablesFlush();
         PrintFormat("OTELO CIRCUIT BREAKER: realizado %.2f + aberto %.2f <= -%.2f. Robo travado ate a virada do dia.",
                     Realizado(), f, m_limite);
      }
      return true;
   }

   //--- perda de 1 lote ate o stop, na moeda da conta. OrderCalcProfit converte a moeda de lucro;
   //--- o tick value do XM nao converte JP225Cash (JPY) e erraria o lote em ~160x.
   double PerdaPorLote(const string ativo, const int dir, const double entrada, const double sl)
   {
      double v = 0;
      if(!OrderCalcProfit(dir > 0 ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, ativo, 1.0, entrada, sl, v) || v >= 0) return 0;
      return -v + m_comissao;
   }

   //--- lote pelo risco, arredondado para BAIXO, e sempre divisivel em 2 partes validas
   bool Lote(const string ativo, const int dir, const double entrada, const double sl, const double riscoDesejado,
             const double pctParcial, double &lote, double &parcial, string &motivo)
   {
      lote    = 0;
      parcial = 0;
      double vmin = SymbolInfoDouble(ativo, SYMBOL_VOLUME_MIN), passo = SymbolInfoDouble(ativo, SYMBOL_VOLUME_STEP);
      double vmax = SymbolInfoDouble(ativo, SYMBOL_VOLUME_MAX), teto = SymbolInfoDouble(ativo, SYMBOL_VOLUME_LIMIT);
      if(vmin <= 0 || passo <= 0) { motivo = "especificacao de lote indisponivel"; return false; }
      if(teto > 0) vmax = MathMin(vmax, teto);

      double perda = PerdaPorLote(ativo, dir, entrada, sl);
      if(perda <= 0) { motivo = "perda por lote indisponivel"; return false; }

      double risco = MathMin(riscoDesejado, Orcamento()) * (1.0 - m_reserva);
      double bruto = MathMin(risco / perda, vmax);

      double margem = 0;
      if(!OrderCalcMargin(dir > 0 ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, ativo, 1.0, entrada, margem)) { motivo = "margem indisponivel"; return false; }
      if(margem > 0) bruto = MathMin(bruto, AccountInfoDouble(ACCOUNT_MARGIN_FREE) * 0.8 / margem);

      int casas = CasasLote(passo);
      lote = NormalizeDouble(MathFloor(bruto / passo + 1e-7) * passo, casas);
      if(!Divide(ativo, lote, pctParcial, parcial))
      {
         motivo = StringFormat("lote %.3f nao divisivel (minimo 2 x %.3f): risco %.2f, perda por lote %.2f, margem por lote %.2f",
                               lote, vmin, risco, perda, margem);
         lote = 0;
         return false;
      }
      return true;
   }

   static bool Divide(const string ativo, const double lote, const double pct, double &parcial)
   {
      return DivideLote(lote, pct, SymbolInfoDouble(ativo, SYMBOL_VOLUME_MIN), SymbolInfoDouble(ativo, SYMBOL_VOLUME_STEP), parcial);
   }
   static bool DivideLote(const double lote, const double pct, const double vmin, const double passo, double &parcial)
   {
      parcial = 0;
      if(passo <= 0 || lote < 2 * vmin - passo * 1e-4) return false;
      int casas = CasasLote(passo);
      double p = MathCeil(lote * pct / 100.0 / passo - 1e-7) * passo;
      p = MathMin(MathMax(p, vmin), lote - vmin);
      parcial = NormalizeDouble(p, casas);
      return parcial >= vmin - passo * 1e-4 && lote - parcial >= vmin - passo * 1e-4;
   }
};
#endif
