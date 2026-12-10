//+------------------------------------------------------------------+
//|                                             DailyRiskManager.mqh |
//|         Gestao de risco diaria compartilhada por varios robos    |
//|                                                                  |
//|  Porte da simulacao JS (start / high / low) para MQL5.           |
//|                                                                  |
//|  REGRA:                                                          |
//|   Fase 1 (NORMAL)                                                |
//|     - acumula o P/L realizado do dia (conta inteira);            |
//|     - se P/L <= Low            -> BLOQUEIA o dia (perda maxima); |
//|     - se P/L >= Start          -> entra em trailing, ref = P/L.  |
//|   Fase 2 (TRAILING)                                              |
//|     - se (P/L - ref) <= -High/2 e P/L > 0 -> BLOQUEIA (devolveu);|
//|     - senao se (P/L - ref) >= High        -> ref = P/L (sobe);   |
//|     - senao se P/L <= Low                 -> BLOQUEIA.           |
//|                                                                  |
//|  BLOQUEAR = nenhum robo abre posicao nova ate o fim do dia.      |
//|  Posicoes ja abertas seguem sendo geridas pelos proprios EAs     |
//|  (equivalente ao filtro "x.data <= limit" do JS).                |
//|                                                                  |
//|  O estado NAO e compartilhado por variaveis: cada EA recalcula   |
//|  do historico de deals da conta, que e a mesma fonte para todos, |
//|  logo todos chegam ao mesmo resultado sem sincronizacao.         |
//+------------------------------------------------------------------+
#property copyright "Marcio Xavier"
#property version   "1.00"

#ifndef __DAILY_RISK_MANAGER_MQH__
#define __DAILY_RISK_MANAGER_MQH__

//+------------------------------------------------------------------+
//| Tipos                                                            |
//+------------------------------------------------------------------+
enum ENUM_DR_PHASE
  {
   DR_PHASE_NORMAL   = 1,   // acumulando ate atingir Start
   DR_PHASE_TRAILING = 2    // trailing ativo (ref definida)
  };

enum ENUM_DR_REASON
  {
   DR_REASON_NONE     = 0,  // dia liberado
   DR_REASON_GIVEBACK = 1,  // devolveu High/2 da referencia (ainda no lucro)
   DR_REASON_LOSS     = 2   // atingiu a perda maxima (Low)
  };

//--- um fechamento (deal de saida) ja normalizado
struct SDRDeal
  {
   ulong             ticket;
   ulong             posId;
   long              closeMsc;   // fechamento em milissegundos
   long              openMsc;    // abertura da posicao em milissegundos
   double            profit;     // profit + swap + comissao + taxas
  };

//--- estado do dia
struct SDRState
  {
   datetime          day;        // inicio do dia considerado
   double            pl;         // P/L que a regra enxerga (pos filtro de bloqueio)
   double            plAll;      // P/L bruto do dia (todos os fechamentos)
   double            gain;       // soma dos trades positivos
   double            loss;       // soma dos trades negativos (valor negativo)
   double            ref;        // referencia do trailing
   ENUM_DR_PHASE     phase;
   bool              blocked;
   ENUM_DR_REASON    reason;
   long              limitMsc;   // momento em que o bloqueio disparou
   int               deals;      // trades considerados
  };

//+------------------------------------------------------------------+
//| Helpers                                                          |
//+------------------------------------------------------------------+
void DR_ResetState(SDRState &st,const datetime day)
  {
   st.day      = day;
   st.pl       = 0.0;
   st.plAll    = 0.0;
   st.gain     = 0.0;
   st.loss     = 0.0;
   st.ref      = 0.0;
   st.phase    = DR_PHASE_NORMAL;
   st.blocked  = false;
   st.reason   = DR_REASON_NONE;
   st.limitMsc = 0;
   st.deals    = 0;
  }

//--- inicio do dia (com deslocamento opcional de horas, p/ sessao noturna)
datetime DR_DayStart(const datetime t,const int shiftHour=0)
  {
   MqlDateTime dt;
   TimeToStruct(t,dt);
   dt.hour = 0;
   dt.min  = 0;
   dt.sec  = 0;
   datetime d = StructToTime(dt);
   if(shiftHour>0)
     {
      d += (datetime)(shiftHour*3600);
      if(t < d)
         d -= 86400;
     }
   return(d);
  }

bool DR_MagicAllowed(const long magic,const long &magics[])
  {
   int n = ArraySize(magics);
   if(n<=0)
      return(true);                 // vazio = conta inteira
   for(int i=0;i<n;i++)
      if(magics[i]==magic)
         return(true);
   return(false);
  }

//--- ordena por fechamento (e ticket como desempate)
void DR_SortDeals(SDRDeal &d[])
  {
   int n = ArraySize(d);
   for(int i=1;i<n;i++)
     {
      SDRDeal key = d[i];
      int j = i-1;
      while(j>=0 && (d[j].closeMsc>key.closeMsc ||
                     (d[j].closeMsc==key.closeMsc && d[j].ticket>key.ticket)))
        {
         d[j+1] = d[j];
         j--;
        }
      d[j+1] = key;
     }
  }

//+------------------------------------------------------------------+
//| Le os fechamentos do intervalo e resolve a hora de abertura      |
//+------------------------------------------------------------------+
bool DR_LoadDeals(const datetime from,const datetime to,SDRDeal &out[],const long &magics[])
  {
   ArrayResize(out,0);
   if(!HistorySelect(from,to))
      return(false);

   int total = HistoryDealsTotal();
   if(total<=0)
      return(true);

   ArrayResize(out,total);
   int n = 0;

   //--- aberturas encontradas dentro do intervalo (posId -> hora)
   ulong openIds[];
   long  openTimes[];
   ArrayResize(openIds,total);
   ArrayResize(openTimes,total);
   int on = 0;

   for(int i=0;i<total;i++)
     {
      ulong tk = HistoryDealGetTicket(i);
      if(tk==0)
         continue;

      long dtype = HistoryDealGetInteger(tk,DEAL_TYPE);
      if(dtype!=DEAL_TYPE_BUY && dtype!=DEAL_TYPE_SELL)
         continue;                              // ignora deposito/saque/credito

      if(!DR_MagicAllowed(HistoryDealGetInteger(tk,DEAL_MAGIC),magics))
         continue;

      long  entry = HistoryDealGetInteger(tk,DEAL_ENTRY);
      ulong pos   = (ulong)HistoryDealGetInteger(tk,DEAL_POSITION_ID);
      long  tmsc  = HistoryDealGetInteger(tk,DEAL_TIME_MSC);

      if(entry==DEAL_ENTRY_IN || entry==DEAL_ENTRY_INOUT)
        {
         openIds[on]   = pos;
         openTimes[on] = tmsc;
         on++;
        }

      if(entry==DEAL_ENTRY_OUT || entry==DEAL_ENTRY_INOUT || entry==DEAL_ENTRY_OUT_BY)
        {
         out[n].ticket   = tk;
         out[n].posId    = pos;
         out[n].closeMsc = tmsc;
         out[n].openMsc  = -1;
         out[n].profit   = HistoryDealGetDouble(tk,DEAL_PROFIT)
                         + HistoryDealGetDouble(tk,DEAL_SWAP)
                         + HistoryDealGetDouble(tk,DEAL_COMMISSION)
                         + HistoryDealGetDouble(tk,DEAL_FEE);
         n++;
        }
     }
   ArrayResize(out,n);

   //--- casa cada fechamento com a sua abertura
   long floorMsc = ((long)from)*1000;
   for(int i=0;i<n;i++)
     {
      long t = -1;
      for(int j=0;j<on;j++)
         if(openIds[j]==out[i].posId)
           {
            t = openTimes[j];
            break;
           }
      //--- abertura fora do intervalo => posicao ja estava aberta antes
      out[i].openMsc = (t<0 ? floorMsc : t);
     }

   return(true);
  }

//+------------------------------------------------------------------+
//| Replay da regra sobre os fechamentos do dia                      |
//|   (mesma sequencia do codigo JS, em um unico passe)              |
//+------------------------------------------------------------------+
void DR_ReplayDay(SDRDeal &d[],const double startV,const double highV,const double lowV,
                  const bool ignoreOpenedAfterBlock,SDRState &st)
  {
   datetime day = st.day;
   DR_ResetState(st,day);

   int  n       = ArraySize(d);
   bool stopped = false;              // perda maxima na fase 1 encerra o dia

   for(int i=0;i<n;i++)
     {
      st.plAll += d[i].profit;

      if(stopped)
         continue;

      //--- depois do bloqueio, so contam posicoes ja abertas naquele momento
      if(st.blocked && ignoreOpenedAfterBlock && d[i].openMsc>st.limitMsc)
         continue;

      st.pl += d[i].profit;
      if(d[i].profit>0.0)
         st.gain += d[i].profit;
      else
         if(d[i].profit<0.0)
            st.loss += d[i].profit;
      st.deals++;

      if(st.phase==DR_PHASE_NORMAL)
        {
         if(st.pl<=lowV)
           {
            st.blocked  = true;
            st.reason   = DR_REASON_LOSS;
            st.limitMsc = d[i].closeMsc;
            stopped     = true;                 // equivale ao break do JS
           }
         else
            if(st.pl>=startV)
              {
               st.phase = DR_PHASE_TRAILING;
               st.ref   = st.pl;
              }
        }
      else
         if(!st.blocked)
           {
            if(st.pl-st.ref<=-highV/2.0 && st.pl>0.0)
              {
               st.blocked  = true;
               st.reason   = DR_REASON_GIVEBACK;
               st.limitMsc = d[i].closeMsc;
              }
            else
               if(st.pl-st.ref>=highV)
                  st.ref = st.pl;
               else
                  if(st.pl<=lowV)
                    {
                     st.blocked  = true;
                     st.reason   = DR_REASON_LOSS;
                     st.limitMsc = d[i].closeMsc;
                    }
           }
     }
  }

//+------------------------------------------------------------------+
//| CDailyRiskManager                                                |
//+------------------------------------------------------------------+
class CDailyRiskManager
  {
private:
   double            m_start;
   double            m_high;
   double            m_low;
   bool              m_ignoreAfterBlock;
   int               m_dayShiftHour;
   bool              m_publish;
   string            m_prefix;
   long              m_magics[];

   SDRState          m_st;
   SDRDeal           m_deals[];
   datetime          m_lastCalc;

   void              Publish(void);

public:
                     CDailyRiskManager(void);

   void              Init(const double startV,const double highV,const double lowV);
   void              SetIgnoreTradesOpenedAfterBlock(const bool v) { m_ignoreAfterBlock=v;   }
   void              SetDayShiftHour(const int h)                  { m_dayShiftHour=h;       }
   void              SetPublishGlobals(const bool v,const string prefix="DRM_")
                       { m_publish=v; m_prefix=prefix; }
   void              SetMagicFilter(const long &magics[]);

   bool              Update(const bool force=false);

   //--- decisao
   bool              IsTradingAllowed(void)  { return(!m_st.blocked); }

   //--- leitura de estado
   double            DayPL(void)      const { return(m_st.pl);       }
   double            DayPLAll(void)   const { return(m_st.plAll);    }
   double            DayGain(void)    const { return(m_st.gain);     }
   double            DayLoss(void)    const { return(m_st.loss);     }
   double            Reference(void)  const { return(m_st.ref);      }
   ENUM_DR_PHASE     Phase(void)      const { return(m_st.phase);    }
   ENUM_DR_REASON    Reason(void)     const { return(m_st.reason);   }
   bool              Blocked(void)    const { return(m_st.blocked);  }
   datetime          LimitTime(void)  const { return((datetime)(m_st.limitMsc/1000)); }
   int               DealsCount(void) const { return(m_st.deals);    }
   datetime          Day(void)        const { return(m_st.day);      }

   //--- quanto falta devolver para bloquear (0 se ainda nao ha trailing)
   double            GivebackRoom(void) const
     {
      if(m_st.phase!=DR_PHASE_TRAILING || m_st.blocked)
         return(0.0);
      return((m_st.pl-m_st.ref)+m_high/2.0);
     }

   string            ToString(void);
  };

//+------------------------------------------------------------------+
CDailyRiskManager::CDailyRiskManager(void)
  {
   m_start            = 50.0;
   m_high             = 50.0;
   m_low              = -200.0;
   m_ignoreAfterBlock = true;
   m_dayShiftHour     = 0;
   m_publish          = false;
   m_prefix           = "DRM_";
   m_lastCalc         = 0;
   ArrayResize(m_magics,0);
   DR_ResetState(m_st,0);
  }

//+------------------------------------------------------------------+
void CDailyRiskManager::Init(const double startV,const double highV,const double lowV)
  {
   m_start    = startV;
   m_high     = highV;
   m_low      = lowV;
   m_lastCalc = 0;
   DR_ResetState(m_st,0);
  }

//+------------------------------------------------------------------+
void CDailyRiskManager::SetMagicFilter(const long &magics[])
  {
   int n = ArraySize(magics);
   ArrayResize(m_magics,n);
   for(int i=0;i<n;i++)
      m_magics[i] = magics[i];
   m_lastCalc = 0;
  }

//+------------------------------------------------------------------+
//| Recalcula o estado do dia a partir do historico                  |
//|   force = true  -> recalcula agora (use no OnTrade)              |
//|   force = false -> no maximo 1x por segundo                      |
//+------------------------------------------------------------------+
bool CDailyRiskManager::Update(const bool force)
  {
   datetime now = TimeCurrent();
   datetime ds  = DR_DayStart(now,m_dayShiftHour);

   if(ds!=m_st.day)
     {
      DR_ResetState(m_st,ds);
      m_lastCalc = 0;
     }

   if(!force && m_lastCalc==now)
      return(true);
   m_lastCalc = now;

   if(!DR_LoadDeals(ds,now+1,m_deals,m_magics))
      return(false);

   DR_SortDeals(m_deals);
   m_st.day = ds;
   DR_ReplayDay(m_deals,m_start,m_high,m_low,m_ignoreAfterBlock,m_st);

   if(m_publish)
      Publish();

   return(true);
  }

//+------------------------------------------------------------------+
//| Espelha o estado em variaveis globais do terminal (diagnostico)  |
//+------------------------------------------------------------------+
void CDailyRiskManager::Publish(void)
  {
   GlobalVariableSet(m_prefix+"PL",      m_st.pl);
   GlobalVariableSet(m_prefix+"PL_ALL",  m_st.plAll);
   GlobalVariableSet(m_prefix+"GAIN",    m_st.gain);
   GlobalVariableSet(m_prefix+"LOSS",    m_st.loss);
   GlobalVariableSet(m_prefix+"REF",     m_st.ref);
   GlobalVariableSet(m_prefix+"PHASE",   (double)m_st.phase);
   GlobalVariableSet(m_prefix+"BLOCKED", m_st.blocked ? 1.0 : 0.0);
   GlobalVariableSet(m_prefix+"REASON",  (double)m_st.reason);
   GlobalVariableSet(m_prefix+"LIMIT",   (double)(m_st.limitMsc/1000));
  }

//+------------------------------------------------------------------+
string CDailyRiskManager::ToString(void)
  {
   string reason = "-";
   if(m_st.reason==DR_REASON_GIVEBACK)
      reason = "devolveu "+DoubleToString(m_high/2.0,2)+" da referencia";
   if(m_st.reason==DR_REASON_LOSS)
      reason = "perda maxima ("+DoubleToString(m_low,2)+")";

   string s = "DIA " + TimeToString(m_st.day,TIME_DATE) +
              "  P/L: "   + DoubleToString(m_st.pl,2) +
              "  gain: "  + DoubleToString(m_st.gain,2) +
              "  loss: "  + DoubleToString(m_st.loss,2) +
              "  trades: "+ IntegerToString(m_st.deals) + "\n" +
              "FASE: "    + (m_st.phase==DR_PHASE_TRAILING ?
                             "TRAILING (ref "+DoubleToString(m_st.ref,2)+")" : "NORMAL") + "\n";

   if(m_st.blocked)
      s += "STATUS: BLOQUEADO desde " + TimeToString(LimitTime(),TIME_DATE|TIME_SECONDS) +
           " - " + reason;
   else
     {
      s += "STATUS: LIBERADO";
      if(m_st.phase==DR_PHASE_TRAILING)
         s += "  (margem ate bloquear: " + DoubleToString(GivebackRoom(),2) + ")";
     }
   return(s);
  }

#endif // __DAILY_RISK_MANAGER_MQH__
//+------------------------------------------------------------------+
