//+------------------------------------------------------------------+
//| gerenciavel.mqh - trava de entrada e stop diario do gerenciador  |
//| Troca com o Python so por arquivo (Common\Files\GERENCIADOR\<login>\):
//|   Python -> robo: ctl_<magic>.txt, STOP, heartbeat.txt            |
//|   robo -> Python: status_<magic>.json                             |
//| Ao vivo a trava falha fechada; no Strategy Tester ela e ignorada |
//| e so o stop diario vale.                                          |
//+------------------------------------------------------------------+
#ifndef GERENCIAVEL_MQH
#define GERENCIAVEL_MQH

#define GER_HEARTBEAT_MAX_S 600

struct GerCtl {
   string data;
   bool   ligado;
   string motivo;
   long   seq;
   long   ts;
};

//--- data no formato AAAA-MM-DD
bool GerDataValida(const string d) {
   if(StringLen(d) != 10) return false;
   if(StringGetCharacter(d, 4) != '-' || StringGetCharacter(d, 7) != '-') return false;
   for(int i = 0; i < 10; i++) {
      if(i == 4 || i == 7) continue;
      ushort ch = StringGetCharacter(d, i);
      if(ch < '0' || ch > '9') return false;
   }
   return true;
}

bool GerParseCtl(const string conteudo, GerCtl &ctl) {
   ctl.data = "";
   ctl.ligado = false;
   ctl.motivo = "";
   ctl.seq = 0;
   ctl.ts = 0;
   bool temEstado = false;

   string linhas[];
   int n = StringSplit(conteudo, '\n', linhas);
   for(int i = 0; i < n; i++) {
      string l = linhas[i];
      StringReplace(l, "\r", "");
      int p = StringFind(l, "=");
      if(p <= 0) continue;
      string k = StringSubstr(l, 0, p);
      string v = StringSubstr(l, p + 1);
      if(k == "data") ctl.data = v;
      else if(k == "estado") {
         if(v == "LIGADO") { ctl.ligado = true; temEstado = true; }
         else if(v == "DESLIGADO") { ctl.ligado = false; temEstado = true; }
      }
      else if(k == "motivo") ctl.motivo = v;
      else if(k == "seq") ctl.seq = StringToInteger(v);
      else if(k == "ts") ctl.ts = StringToInteger(v);
   }
   return temEstado && GerDataValida(ctl.data);
}

bool GerDecidePodeEntrar(const bool ctlOk, const GerCtl &ctl, const string hoje, const long agoraUtc,
                         const long heartbeatUtc, const bool stopGlobal, const bool stopDiario,
                         const bool emTester, string &motivo) {
   motivo = "";
   if(stopDiario)                                   { motivo = "stop_diario"; return false; }
   if(emTester)                                     return true;
   if(stopGlobal)                                   { motivo = "parar_tudo"; return false; }
   if(!ctlOk)                                       { motivo = "sem_controle"; return false; }
   if(ctl.data != hoje)                             { motivo = "controle_de_outro_dia"; return false; }
   if(agoraUtc - heartbeatUtc > GER_HEARTBEAT_MAX_S) { motivo = "gerente_parado"; return false; }
   if(!ctl.ligado)                                  { motivo = "desligado"; return false; }
   return true;
}

bool GerStopAtingido(const double plRealizado, const double plAberto, const double limite) {
   if(limite <= 0) return false;
   return plRealizado + plAberto <= -limite;
}

//--- AAAA-MM-DD
string GerDiaIso(const datetime t) {
   string d = TimeToString(t, TIME_DATE);
   StringReplace(d, ".", "-");
   return d;
}

//--- pasta de troca da conta; vazia enquanto o terminal nao conectou (login 0)
string GerPasta(const long login) {
   if(login <= 0) return "";
   return "GERENCIADOR\\" + IntegerToString(login) + "\\";
}

//+------------------------------------------------------------------+
//| Parte de tempo de execucao (arquivos, conta, ordens)             |
//+------------------------------------------------------------------+
#include <Trade/Trade.mqh>

#define GER_STATUS_INTERVALO_S 10

class CGerente {
private:
   bool     m_init;
   bool     m_tester;
   ulong    m_magic;
   double   m_stop;
   string   m_nome;
   string   m_pasta;
   bool     m_pode;
   string   m_motivo;
   datetime m_ultimaAval;
   datetime m_ultimoStatus;
   string   m_diaStop;        // data (servidor) em que o stop diario foi atingido
   double   m_plRealizado;
   double   m_plAberto;
   int      m_posicoes;
   int      m_pendentes;
   bool     m_avisouSemInit;
   CTrade   m_trade;

   string Hoje() {
      return GerDiaIso(TimeLocal());
   }

   //--- dia de negociacao: TimeTradeServer anda mesmo sem tick (TimeCurrent fica no ultimo tick de ontem)
   string DiaServidor() {
      return GerDiaIso(m_tester ? TimeCurrent() : TimeTradeServer());
   }

   bool LerArquivo(const string nome, string &conteudo) {
      conteudo = "";
      int h = FileOpen(m_pasta + nome, FILE_READ | FILE_TXT | FILE_ANSI | FILE_COMMON | FILE_SHARE_READ | FILE_SHARE_WRITE);
      if(h == INVALID_HANDLE) return false;
      while(!FileIsEnding(h)) conteudo += FileReadString(h) + "\n";
      FileClose(h);
      return true;
   }

   void EscreverAtomico(const string nome, const string texto) {
      string tmp = m_pasta + nome + ".tmp";
      int h = FileOpen(tmp, FILE_WRITE | FILE_TXT | FILE_ANSI | FILE_COMMON);
      if(h == INVALID_HANDLE) return;
      FileWriteString(h, texto);
      FileClose(h);
      FileMove(tmp, FILE_COMMON, m_pasta + nome, FILE_COMMON | FILE_REWRITE);
   }

   string Json(const string s) {
      string r = s;
      StringReplace(r, "\\", "\\\\");
      StringReplace(r, "\"", "\\\"");
      return "\"" + r + "\"";
   }

   void AtualizaConta() {
      datetime agora = m_tester ? TimeCurrent() : TimeTradeServer();
      MqlDateTime d;
      TimeToStruct(agora, d);
      d.hour = 0; d.min = 0; d.sec = 0;
      datetime inicio = StructToTime(d);

      m_plRealizado = 0;
      if(HistorySelect(inicio, agora + 60)) {
         int n = HistoryDealsTotal();
         for(int i = 0; i < n; i++) {
            ulong t = HistoryDealGetTicket(i);
            if(t == 0 || (ulong)HistoryDealGetInteger(t, DEAL_MAGIC) != m_magic) continue;
            m_plRealizado += HistoryDealGetDouble(t, DEAL_PROFIT) + HistoryDealGetDouble(t, DEAL_SWAP)
                           + HistoryDealGetDouble(t, DEAL_COMMISSION);
         }
      }

      m_plAberto = 0;
      m_posicoes = 0;
      for(int i = PositionsTotal() - 1; i >= 0; i--) {
         ulong t = PositionGetTicket(i);
         if(t == 0 || (ulong)PositionGetInteger(POSITION_MAGIC) != m_magic) continue;
         m_plAberto += PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);
         m_posicoes++;
      }

      m_pendentes = 0;
      for(int i = OrdersTotal() - 1; i >= 0; i--) {
         ulong t = OrderGetTicket(i);
         if(t != 0 && (ulong)OrderGetInteger(ORDER_MAGIC) == m_magic) m_pendentes++;
      }
   }

   void CancelarPendentes() {
      for(int i = OrdersTotal() - 1; i >= 0; i--) {
         ulong t = OrderGetTicket(i);
         if(t != 0 && (ulong)OrderGetInteger(ORDER_MAGIC) == m_magic && !m_trade.OrderDelete(t))
            PrintFormat("[%I64u] - [GERENTE] falha ao cancelar ordem %I64u: retcode %u", m_magic, t, m_trade.ResultRetcode());
      }
   }

   void FecharPosicoes() {
      for(int i = PositionsTotal() - 1; i >= 0; i--) {
         ulong t = PositionGetTicket(i);
         if(t != 0 && (ulong)PositionGetInteger(POSITION_MAGIC) == m_magic && !m_trade.PositionClose(t))
            PrintFormat("[%I64u] - [GERENTE] falha ao fechar posicao %I64u: retcode %u", m_magic, t, m_trade.ResultRetcode());
      }
   }

   void EscreverStatus() {
      string s = "{";
      s += "\"magic\":" + IntegerToString((long)m_magic);
      s += ",\"programa\":" + Json(m_nome);
      s += ",\"caminho\":" + Json(MQLInfoString(MQL_PROGRAM_PATH));
      s += ",\"stop_diario\":" + DoubleToString(m_stop, 2);
      s += ",\"pl_realizado\":" + DoubleToString(m_plRealizado, 2);
      s += ",\"pl_aberto\":" + DoubleToString(m_plAberto, 2);
      s += ",\"posicoes\":" + IntegerToString(m_posicoes);
      s += ",\"pendentes\":" + IntegerToString(m_pendentes);
      s += ",\"pode_entrar\":" + (m_pode ? "true" : "false");
      s += ",\"motivo_bloqueio\":" + Json(m_motivo);
      s += ",\"stop_atingido\":" + (m_diaStop == DiaServidor() ? "true" : "false");
      s += ",\"ts\":" + IntegerToString((long)TimeGMT());
      s += ",\"dia\":" + Json(DiaServidor());
      s += ",\"instancia\":" + Json(IntegerToString(ChartID()));
      s += "}";
      EscreverAtomico("status_" + IntegerToString((long)m_magic) + ".json", s);
   }

public:
   CGerente() : m_init(false), m_pode(false), m_motivo("nao_inicializado"), m_ultimaAval(0), m_ultimoStatus(0),
                m_diaStop(""), m_plRealizado(0), m_plAberto(0), m_posicoes(0), m_pendentes(0),
                m_avisouSemInit(false) {}

   void Init(const ulong magic, const double stopDiario, const string nome) {
      m_init = true;
      m_tester = (bool)MQLInfoInteger(MQL_TESTER);
      m_magic = magic;
      m_stop = stopDiario;
      m_nome = nome;
      m_pasta = GerPasta(AccountInfoInteger(ACCOUNT_LOGIN));
      m_trade.SetExpertMagicNumber(magic);
      m_trade.SetTypeFilling(ORDER_FILLING_RETURN);   // igual a BASE: a B3 recusa FOK
      m_trade.SetAsyncMode(false);
      m_ultimaAval = 0;
      PrintFormat("[%I64u] - [GERENTE] %s stop diario %.2f pasta %s%s", magic, nome, stopDiario,
                  m_tester ? "(tester) " : "", m_pasta);
      Avaliar();
   }

   void Avaliar() {
      if(!m_init) return;
      if(m_tester && m_stop <= 0) { m_pode = true; m_motivo = ""; return; }   // regressao: nada muda

      datetime agora = m_tester ? TimeCurrent() : TimeLocal();
      if(agora - m_ultimaAval < 1) return;
      m_ultimaAval = agora;

      AtualizaConta();

      string diaSrv = DiaServidor();
      bool stopHoje = (m_diaStop == diaSrv);
      if(!stopHoje && GerStopAtingido(m_plRealizado, m_plAberto, m_stop)) {
         m_diaStop = diaSrv;
         stopHoje = true;
         PrintFormat("[%I64u] - [GERENTE] stop diario atingido: realizado %.2f aberto %.2f limite %.2f -> cancela pendentes e zera posicoes",
                     m_magic, m_plRealizado, m_plAberto, m_stop);
      }
      if(stopHoje && (m_posicoes > 0 || m_pendentes > 0)) {
         CancelarPendentes();
         FecharPosicoes();
      }

      GerCtl ctl;
      bool ctlOk = false, stopGlobal = false;
      long hb = 0;
      if(!m_tester && m_pasta == "") m_pasta = GerPasta(AccountInfoInteger(ACCOUNT_LOGIN));   // terminal conectou depois do Init
      if(!m_tester && m_pasta != "") {
         string txt;
         if(LerArquivo("ctl_" + IntegerToString((long)m_magic) + ".txt", txt)) ctlOk = GerParseCtl(txt, ctl);
         stopGlobal = FileIsExist(m_pasta + "STOP", FILE_COMMON);
         if(LerArquivo("heartbeat.txt", txt)) { StringTrimRight(txt); hb = StringToInteger(txt); }
      }

      bool antes = m_pode;
      string motivo;
      m_pode = GerDecidePodeEntrar(ctlOk, ctl, Hoje(), (long)TimeGMT(), hb, stopGlobal, stopHoje, m_tester, motivo);
      if(antes != m_pode || motivo != m_motivo)
         PrintFormat("[%I64u] - [GERENTE] %s%s", m_magic, m_pode ? "liberado" : "bloqueado: ", motivo);
      m_motivo = motivo;

      if(!m_pode && m_pendentes > 0) CancelarPendentes();

      if(!m_tester && m_pasta != "" && agora - m_ultimoStatus >= GER_STATUS_INTERVALO_S) {
         m_ultimoStatus = agora;
         EscreverStatus();
      }
   }

   bool PodeEntrar() {
      if(!m_init) {
         if(MQLInfoInteger(MQL_TESTER)) return true;
         if(!m_avisouSemInit) { Print("[GERENTE] nao inicializado: entradas bloqueadas"); m_avisouSemInit = true; }
         return false;
      }
      Avaliar();
      return m_pode;
   }
};

CGerente g_gerente;

void GerenteInit(const ulong magic, const double stopDiario, const string nome) { g_gerente.Init(magic, stopDiario, nome); }
void GerenteOnTick()                                                            { g_gerente.Avaliar(); }
bool GerentePodeEntrar()                                                        { return g_gerente.PodeEntrar(); }

#endif
