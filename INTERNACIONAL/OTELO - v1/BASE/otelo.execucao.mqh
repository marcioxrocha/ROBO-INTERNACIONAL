//+------------------------------------------------------------------+
//| OTELO v1 - envio de ordens com verificacao e nova tentativa      |
//+------------------------------------------------------------------+
#ifndef OTELO_EXECUCAO_MQH
#define OTELO_EXECUCAO_MQH

#include <Trade\Trade.mqh>
#include "otelo.risco.mqh"

class COteloExecucao
{
private:
   CTrade       m_trade;
   ulong        m_magic;
   int          m_tentativas;
   COteloRisco *m_risco;

   static bool Temporario(const uint rc)
   {
      return rc == TRADE_RETCODE_REQUOTE || rc == TRADE_RETCODE_PRICE_CHANGED || rc == TRADE_RETCODE_PRICE_OFF ||
             rc == TRADE_RETCODE_TOO_MANY_REQUESTS || rc == TRADE_RETCODE_LOCKED;
   }
   bool Feito() const
   {
      uint rc = m_trade.ResultRetcode();
      return rc == TRADE_RETCODE_DONE || rc == TRADE_RETCODE_DONE_PARTIAL || rc == TRADE_RETCODE_PLACED;
   }
   void Prepara(const string ativo, const double desvioPreco)
   {
      double pt = SymbolInfoDouble(ativo, SYMBOL_POINT);
      m_trade.SetTypeFillingBySymbol(ativo);
      m_trade.SetDeviationInPoints(pt > 0 ? (ulong)MathMax(1.0, MathRound(desvioPreco / pt)) : 10);
   }
   static double Spread(const string ativo)
   {
      MqlTick t;
      return SymbolInfoTick(ativo, t) ? t.ask - t.bid : 0;
   }
   bool FechaParte(const ulong ticket, const double volume)
   {
      if(AccountInfoInteger(ACCOUNT_MARGIN_MODE) == ACCOUNT_MARGIN_MODE_RETAIL_HEDGING) return m_trade.PositionClosePartial(ticket, volume);
      //--- conta netting: reduz com ordem contraria
      string ativo = PositionGetString(POSITION_SYMBOL);
      return PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY ? m_trade.Sell(volume, ativo, 0, 0, 0, "OTELO parcial")
                                                                    : m_trade.Buy(volume, ativo, 0, 0, 0, "OTELO parcial");
   }

public:
   COteloExecucao() : m_magic(0), m_tentativas(3), m_risco(NULL) {}

   void Init(const ulong magic, COteloRisco *risco)
   {
      m_magic = magic;
      m_risco = risco;
      m_trade.SetExpertMagicNumber(magic);
      m_trade.SetMarginMode();
      m_trade.SetAsyncMode(false);
      m_trade.LogLevel(LOG_LEVEL_ERRORS);
   }

   static double Ajusta(const string ativo, const double preco)
   {
      double ts = SymbolInfoDouble(ativo, SYMBOL_TRADE_TICK_SIZE);
      return NormalizeDouble(ts > 0 ? MathRound(preco / ts) * ts : preco, (int)SymbolInfoInteger(ativo, SYMBOL_DIGITS));
   }

   int Quantidade() const
   {
      int n = 0;
      for(int i = PositionsTotal() - 1; i >= 0; i--)
         if(PositionGetTicket(i) > 0 && (ulong)PositionGetInteger(POSITION_MAGIC) == m_magic) n++;
      return n;
   }

   static bool NegociacaoLiberada(const string ativo, const int dir, string &motivo)
   {
      if(!TerminalInfoInteger(TERMINAL_CONNECTED) && !MQLInfoInteger(MQL_TESTER)) { motivo = "terminal sem conexao"; return false; }
      if(!TerminalInfoInteger(TERMINAL_TRADE_ALLOWED) || !MQLInfoInteger(MQL_TRADE_ALLOWED)) { motivo = "Algo Trading desligado"; return false; }
      if(!AccountInfoInteger(ACCOUNT_TRADE_ALLOWED) || !AccountInfoInteger(ACCOUNT_TRADE_EXPERT)) { motivo = "conta sem permissao para robos"; return false; }
      long m = SymbolInfoInteger(ativo, SYMBOL_TRADE_MODE);
      if(!(m == SYMBOL_TRADE_MODE_FULL || (m == SYMBOL_TRADE_MODE_LONGONLY && dir > 0) || (m == SYMBOL_TRADE_MODE_SHORTONLY && dir < 0)))
      {
         motivo = "ativo bloqueado para esta direcao";
         return false;
      }
      return true;
   }

   //--- mercado com SL e TP no servidor. Falha sem resposta clara (timeout/conexao) nunca e reenviada.
   bool Abrir(const string ativo, const int dir, const double sl, const double tp, const double lote, const double desvio, const string coment)
   {
      for(int k = 1; k <= m_tentativas; k++)
      {
         if(Quantidade() > 0) return false;
         Prepara(ativo, desvio);
         bool ok = dir > 0 ? m_trade.Buy(lote, ativo, 0, sl, tp, coment) : m_trade.Sell(lote, ativo, 0, sl, tp, coment);
         m_risco.Suja();
         if(ok && Feito()) return true;
         uint rc = m_trade.ResultRetcode();
         PrintFormat("OTELO ERRO ao abrir %s %s %.3f (tentativa %d): retcode %u %s", dir > 0 ? "COMPRA" : "VENDA", ativo, lote, k,
                     rc, m_trade.ResultRetcodeDescription());
         if(!Temporario(rc)) return false;
         Sleep(250);
      }
      return false;
   }

   //--- volume <= 0 fecha tudo
   bool Fechar(const ulong ticket, const double volume, const string motivo)
   {
      for(int k = 1; k <= m_tentativas; k++)
      {
         if(!PositionSelectByTicket(ticket)) return true;
         string ativo = PositionGetString(POSITION_SYMBOL);
         double vol = PositionGetDouble(POSITION_VOLUME), pl = PositionGetDouble(POSITION_PROFIT);
         bool total = volume <= 0 || volume >= vol;
         Prepara(ativo, MathMax(Spread(ativo) * 5, 20 * SymbolInfoDouble(ativo, SYMBOL_POINT)));
         bool ok = total ? m_trade.PositionClose(ticket) : FechaParte(ticket, volume);
         m_risco.Suja();
         if(ok && Feito())
         {
            PrintFormat("OTELO %s %s %.3f de %.3f | aberto antes %.2f | %s", total ? "FECHOU" : "PARCIAL", ativo, total ? vol : volume, vol, pl, motivo);
            return true;
         }
         uint rc = m_trade.ResultRetcode();
         PrintFormat("OTELO ERRO ao fechar %I64u (%s, tentativa %d): retcode %u %s", ticket, motivo, k, rc, m_trade.ResultRetcodeDescription());
         if(!Temporario(rc)) return false;
         Sleep(250);
      }
      return false;
   }

   //--- so aperta o stop, nunca afrouxa
   bool MoveSL(const ulong ticket, const double sl)
   {
      if(!PositionSelectByTicket(ticket)) return false;
      string ativo = PositionGetString(POSITION_SYMBOL);
      int dir = PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY ? 1 : -1;
      double novo = Ajusta(ativo, sl), atual = PositionGetDouble(POSITION_SL), pt = SymbolInfoDouble(ativo, SYMBOL_POINT);
      if(atual > 0 && dir * (novo - atual) < pt * 0.5) return true;
      double dist = pt * (double)MathMax(SymbolInfoInteger(ativo, SYMBOL_TRADE_STOPS_LEVEL), SymbolInfoInteger(ativo, SYMBOL_TRADE_FREEZE_LEVEL));
      MqlTick t;
      if(!SymbolInfoTick(ativo, t)) return false;
      if(dir * ((dir > 0 ? t.bid : t.ask) - novo) <= dist) return false;
      if(m_trade.PositionModify(ticket, novo, PositionGetDouble(POSITION_TP)) && Feito()) return true;
      PrintFormat("OTELO ERRO ao mover SL de %I64u para %s: retcode %u %s", ticket, DoubleToString(novo, (int)SymbolInfoInteger(ativo, SYMBOL_DIGITS)),
                  m_trade.ResultRetcode(), m_trade.ResultRetcodeDescription());
      return false;
   }

   void FecharTudo(const string motivo)
   {
      for(int i = PositionsTotal() - 1; i >= 0; i--)
      {
         ulong tk = PositionGetTicket(i);
         if(tk > 0 && (ulong)PositionGetInteger(POSITION_MAGIC) == m_magic) Fechar(tk, 0, motivo);
      }
   }
};
#endif
