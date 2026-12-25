//+------------------------------------------------------------------+
//| ALLIGATOR v1 - envio de ordens com verificacao e nova tentativa      |
//|                                                                  |
//| Copia do OTELO v2: filtra por magic E ativo (um robo por grafico) e |
//| permite mais de uma posicao (escalonamento limitado). Conta      |
//| sempre hedging (o OnInit do robo recusa netting).                |
//+------------------------------------------------------------------+
#ifndef ALLIGATOR_EXECUCAO_MQH
#define ALLIGATOR_EXECUCAO_MQH

#include <Trade\Trade.mqh>

class CAlligatorExecucao
{
private:
   CTrade m_trade;
   ulong  m_magic;
   string m_ativo;
   int    m_tentativas;
   bool   m_log;          // falso na otimizacao: so erros vao para o log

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
   void Prepara(const double desvioPreco)
   {
      double pt = SymbolInfoDouble(m_ativo, SYMBOL_POINT);
      m_trade.SetTypeFillingBySymbol(m_ativo);
      m_trade.SetDeviationInPoints(pt > 0 ? (ulong)MathMax(1.0, MathRound(desvioPreco / pt)) : 10);
   }
   double Spread() const
   {
      MqlTick t;
      return SymbolInfoTick(m_ativo, t) ? t.ask - t.bid : 0;
   }

public:
   CAlligatorExecucao() : m_magic(0), m_tentativas(3), m_log(true) {}

   void SetLog(const bool ligado) { m_log = ligado; }

   void Init(const ulong magic, const string ativo)
   {
      m_magic = magic;
      m_ativo = ativo;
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

   bool Minha() const
   {
      return (ulong)PositionGetInteger(POSITION_MAGIC) == m_magic && PositionGetString(POSITION_SYMBOL) == m_ativo;
   }

   //--- posicoes deste robo neste ativo; dir = 0 conta as duas pontas
   int Quantidade(const int dir = 0) const
   {
      int n = 0;
      for(int i = PositionsTotal() - 1; i >= 0; i--)
      {
         if(PositionGetTicket(i) == 0 || !Minha()) continue;
         int d = PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY ? 1 : -1;
         if(dir == 0 || d == dir) n++;
      }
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
   bool Abrir(const int dir, const double sl, const double tp, const double lote, const double desvio, const string coment)
   {
      for(int k = 1; k <= m_tentativas; k++)
      {
         Prepara(desvio);
         bool ok = dir > 0 ? m_trade.Buy(lote, m_ativo, 0, sl, tp, coment) : m_trade.Sell(lote, m_ativo, 0, sl, tp, coment);
         if(ok && Feito()) return true;
         uint rc = m_trade.ResultRetcode();
         PrintFormat("ALLIGATOR ERRO ao abrir %s %s %.3f (tentativa %d): retcode %u %s", dir > 0 ? "COMPRA" : "VENDA", m_ativo, lote, k,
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
         double vol = PositionGetDouble(POSITION_VOLUME), pl = PositionGetDouble(POSITION_PROFIT);
         bool total = volume <= 0 || volume >= vol;
         Prepara(MathMax(Spread() * 5, 20 * SymbolInfoDouble(m_ativo, SYMBOL_POINT)));
         bool ok = total ? m_trade.PositionClose(ticket) : m_trade.PositionClosePartial(ticket, volume);
         if(ok && Feito())
         {
            if(m_log) PrintFormat("ALLIGATOR %s %s %.3f de %.3f | aberto antes %.2f | %s", total ? "FECHOU" : "PARCIAL", m_ativo, total ? vol : volume, vol, pl, motivo);
            return true;
         }
         uint rc = m_trade.ResultRetcode();
         PrintFormat("ALLIGATOR ERRO ao fechar %I64u (%s, tentativa %d): retcode %u %s", ticket, motivo, k, rc, m_trade.ResultRetcodeDescription());
         if(!Temporario(rc)) return false;
         Sleep(250);
      }
      return false;
   }

   //--- so aperta o stop, nunca afrouxa
   bool MoveSL(const ulong ticket, const double sl)
   {
      if(!PositionSelectByTicket(ticket)) return false;
      int dir = PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY ? 1 : -1;
      double novo = Ajusta(m_ativo, sl), atual = PositionGetDouble(POSITION_SL), pt = SymbolInfoDouble(m_ativo, SYMBOL_POINT);
      if(atual > 0 && dir * (novo - atual) < pt * 0.5) return true;
      double dist = pt * (double)MathMax(SymbolInfoInteger(m_ativo, SYMBOL_TRADE_STOPS_LEVEL), SymbolInfoInteger(m_ativo, SYMBOL_TRADE_FREEZE_LEVEL));
      MqlTick t;
      if(!SymbolInfoTick(m_ativo, t)) return false;
      if(dir * ((dir > 0 ? t.bid : t.ask) - novo) <= dist) return false;
      if(m_trade.PositionModify(ticket, novo, PositionGetDouble(POSITION_TP)) && Feito()) return true;
      PrintFormat("ALLIGATOR ERRO ao mover SL de %I64u para %s: retcode %u %s", ticket, DoubleToString(novo, (int)SymbolInfoInteger(m_ativo, SYMBOL_DIGITS)),
                  m_trade.ResultRetcode(), m_trade.ResultRetcodeDescription());
      return false;
   }

   void FecharTudo(const string motivo)
   {
      for(int i = PositionsTotal() - 1; i >= 0; i--)
      {
         ulong tk = PositionGetTicket(i);
         if(tk > 0 && Minha()) Fechar(tk, 0, motivo);
      }
   }
};
#endif
