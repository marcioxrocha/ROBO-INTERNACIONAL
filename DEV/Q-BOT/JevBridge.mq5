//+------------------------------------------------------------------+
//|                                                    JevBridge.mq5 |
//|  Ponte por arquivos entre o MetaTrader 5 e o motor jev-trader    |
//|  (Rust). O EA NÃO decide: só publica o mercado, executa a        |
//|  posição-alvo pedida e aplica vetos de segurança de backup.      |
//|                                                                  |
//|  Pasta: <Common>\Files\jevbridge\                                |
//|    market.json   EA -> Rust  (a cada candle fechado)             |
//|    signal.csv    Rust -> EA  id;bar_time;contratos;sl;tp[;be;trail]|
//|    ack.csv       EA -> Rust  id;OK|FAIL|REJECT;detalhe           |
//|    heartbeat.txt Rust -> EA  unix time (UTC)                     |
//|    STOP          você        kill switch                        |
//|    calendario.json EA -> Rust  eventos econômicos (hoje + 3 dias) |
//|                                                                  |
//|  USE EM CONTA DEMO ATÉ TER RESULTADO CONSISTENTE.                |
//+------------------------------------------------------------------+
#property copyright "jev-trader"
#property version   "1.00"

#include <Trade/Trade.mqh>

enum ENUM_MODO
  {
   MODO_OPERAR   = 0, // Operar (ponte com o jev-trader)
   MODO_EXPORTAR = 1  // Exportar histórico de candles e sair
  };

input ENUM_MODO       InpModo              = MODO_OPERAR;   // Modo
input string          InpPasta             = "jevbridge";   // Subpasta em Common\Files
input int             InpCandlesSnapshot   = 600;           // Candles enviados ao motor
input int             InpMaxContratos      = 10;            // Teto de contratos (backup)
input double          InpPerdaDiariaMaxBRL = 0;             // Perda diária máx. em R$ (0 = desliga; backup)
input string          InpHoraZerar         = "17:55";       // Zerar tudo a partir de (backup)
input int             InpHeartbeatMaxSeg   = 300;           // Motor parado há mais que isso: não abre posição
input string          InpSimboloOperar     = "";            // Contrato a operar ("" = WIN vigente automático)
input int             InpDiasRolagem       = 2;             // Rolar p/ o próximo WIN N dias antes do vencimento
input ulong           InpMagic             = 20260924;      // Número mágico
input int             InpDesvioPts         = 20;            // Desvio máximo (pontos)
input int             InpExportarDias      = 1900;          // [Exportar] dias corridos para trás
input ENUM_TIMEFRAMES InpExportarTF        = PERIOD_M1;     // [Exportar] tempo gráfico
input bool            InpCalendario        = true;          // Exportar calendário econômico
input string          InpCalendarioPaises  = "BR,US";       // Países do calendário (códigos ISO)

CTrade   trade;
string   D;                 // "jevbridge\\"
datetime g_ultimoBar   = 0; // abertura do último candle fechado já publicado
datetime g_ultimaPub   = 0;
long     g_ultimoId    = 0;
bool     g_bloqueado   = false;
string   g_motivoBloq  = "";
datetime g_diaBloq     = 0;
double   g_plDia       = 0;
string   g_ultimoAck   = "";
int      g_minZerar    = 17 * 60 + 55;
datetime g_ultimoCal   = 0;
double   g_riscoPts    = 0;   // stop inicial da posição (pontos)
double   g_beR         = 0;   // breakeven em múltiplos do risco (0 = desliga)
double   g_trailR      = 0;   // stop móvel em múltiplos do risco (0 = desliga)
string   g_sim         = "";  // contrato em que as ordens são enviadas (WIN vigente)
datetime g_diaSim      = 0;

//+------------------------------------------------------------------+
int OnInit()
  {
   D = InpPasta + "\\";
   FolderCreate(InpPasta, FILE_COMMON);

   if(InpModo == MODO_EXPORTAR)
     {
      Exportar();
      if(InpCalendario)
         ExportarCalendarioHistorico();
      ExpertRemove();
      return INIT_SUCCEEDED;
     }

   string hm[];
   if(StringSplit(InpHoraZerar, ':', hm) == 2)
      g_minZerar = (int)StringToInteger(hm[0]) * 60 + (int)StringToInteger(hm[1]);

   trade.SetExpertMagicNumber(InpMagic);
   trade.SetDeviationInPoints(InpDesvioPts);
   AtualizarSimbolo();
   trade.SetAsyncMode(false);

   if(!TerminalInfoInteger(TERMINAL_TRADE_ALLOWED))
      Print("AVISO: 'Algo Trading' está desligado no terminal.");
   if(AccountInfoInteger(ACCOUNT_MARGIN_MODE) != ACCOUNT_MARGIN_MODE_RETAIL_NETTING &&
      AccountInfoInteger(ACCOUNT_MARGIN_MODE) != ACCOUNT_MARGIN_MODE_EXCHANGE)
      Print("AVISO: conta em modo hedge. O EA foi feito para contas netting (B3).");
   if(AccountInfoInteger(ACCOUNT_TRADE_MODE) != ACCOUNT_TRADE_MODE_DEMO)
      Print("ATENÇÃO: esta NÃO é uma conta demo.");

   EventSetMillisecondTimer(250);
   PrintFormat("JevBridge iniciado no gráfico %s %s, operando %s. Pasta: Common\\Files\\%s",
               _Symbol, EnumToString((ENUM_TIMEFRAMES)Period()), g_sim, InpPasta);
   return INIT_SUCCEEDED;
  }

void OnDeinit(const int reason)
  {
   EventKillTimer();
   Comment("");
  }

//+------------------------------------------------------------------+
void OnTimer()
  {
   // novo dia: libera o bloqueio
   datetime hoje = InicioDoDia(TimeCurrent());
   if(g_diaSim != hoje && Pos() == 0)   // troca de contrato (rolagem) só sem posição aberta
     {
      AtualizarSimbolo();
      g_diaSim = hoje;
     }
   if(g_bloqueado && g_diaBloq != hoje)
     {
      g_bloqueado = false;
      g_motivoBloq = "";
     }

   g_plDia = PlDoDia();
   int minAgora = MinutoDoDia(TimeCurrent());

   // ---- vetos de backup (valem mesmo se o motor Rust falhar)
   if(FileIsExist(D + "STOP", FILE_COMMON))
      Bloquear("arquivo STOP presente");
   if(InpPerdaDiariaMaxBRL > 0 && g_plDia <= -InpPerdaDiariaMaxBRL)
      Bloquear(StringFormat("perda diária R$ %.2f >= limite R$ %.2f", -g_plDia, InpPerdaDiariaMaxBRL));
   if((g_bloqueado || minAgora >= g_minZerar) && Pos() != 0)
     {
      if(trade.PositionClose(g_sim))
         Print("Posição zerada pelo EA (", g_bloqueado ? g_motivoBloq : "horário", ")");
     }

   // ---- publica o candle fechado
   datetime fechado = iTime(_Symbol, PERIOD_CURRENT, 1);
   if(fechado != g_ultimoBar || TimeCurrent() - g_ultimaPub >= 10)
     {
      datetime pub = EscreverSnapshot();
      if(pub > 0 && pub != g_ultimoBar)
         AjustarStop();              // breakeven / stop móvel no fechamento do candle
      if(pub > 0)
        {
         g_ultimoBar = pub;
         g_ultimaPub = TimeCurrent();
        }
     }

   if(InpCalendario && TimeCurrent() - g_ultimoCal >= 1800)
     {
      ExportarCalendario();
      g_ultimoCal = TimeCurrent();
     }

   LerSinal();
   Painel(minAgora);
  }

//+------------------------------------------------------------------+
void Bloquear(string motivo)
  {
   if(!g_bloqueado)
      Print("Dia bloqueado: ", motivo);
   g_bloqueado = true;
   g_motivoBloq = motivo;
   g_diaBloq = InicioDoDia(TimeCurrent());
  }

datetime InicioDoDia(datetime t)
  {
   MqlDateTime s;
   TimeToStruct(t, s);
   s.hour = 0; s.min = 0; s.sec = 0;
   return StructToTime(s);
  }

int MinutoDoDia(datetime t)
  {
   MqlDateTime s;
   TimeToStruct(t, s);
   return s.hour * 60 + s.min;
  }

//+------------------------------------------------------------------+
//| Posição atual: +n comprado, -n vendido                            |
//+------------------------------------------------------------------+
double Pos()
  {
   if(!PositionSelect(g_sim))
      return 0;
   double v = PositionGetDouble(POSITION_VOLUME);
   return (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY) ? v : -v;
  }

//+------------------------------------------------------------------+
//| Resultado do dia no símbolo: realizado (deals de hoje) + aberto    |
//+------------------------------------------------------------------+
double PlDoDia()
  {
   static datetime ultimo = 0;
   static double   cache  = 0;
   double aberto = 0;
   if(PositionSelect(g_sim))
      aberto = PositionGetDouble(POSITION_PROFIT);
   if(TimeCurrent() - ultimo >= 1)
     {
      ultimo = TimeCurrent();
      double r = 0;
      if(HistorySelect(InicioDoDia(TimeCurrent()), TimeCurrent() + 60))
        {
         int n = HistoryDealsTotal();
         for(int i = 0; i < n; i++)
           {
            ulong tk = HistoryDealGetTicket(i);
            if(tk == 0 || HistoryDealGetString(tk, DEAL_SYMBOL) != g_sim)
               continue;
            r += HistoryDealGetDouble(tk, DEAL_PROFIT) + HistoryDealGetDouble(tk, DEAL_COMMISSION)
                 + HistoryDealGetDouble(tk, DEAL_SWAP) + HistoryDealGetDouble(tk, DEAL_FEE);
           }
        }
      cache = r;
     }
   return cache + aberto;
  }

//+------------------------------------------------------------------+
string Num(double v) { return DoubleToString(v, _Digits); }

datetime EscreverSnapshot()
  {
   MqlRates r[];
   ArraySetAsSeries(r, false);
   int n = CopyRates(_Symbol, PERIOD_CURRENT, 1, InpCandlesSnapshot, r); // só candles fechados
   if(n <= 0)
      return 0;
   int h = FileOpen(D + "market.tmp", FILE_WRITE | FILE_TXT | FILE_ANSI | FILE_COMMON);
   if(h == INVALID_HANDLE)
      return 0;

   double pos = Pos();
   double pp  = 0;
   if(pos != 0 && PositionSelect(g_sim))
      pp = PositionGetDouble(POSITION_PRICE_OPEN);

   string s = StringFormat("{\"symbol\":\"%s\",\"bar_time\":%I64d,\"server_time\":%I64d,\"bid\":%s,\"ask\":%s,"
                           "\"position\":%d,\"position_price\":%s,\"equity\":%.2f,\"balance\":%.2f,"
                           "\"pl_dia\":%.2f,\"ea_bloqueado\":%s,\"candles\":[",
                           g_sim, (long)r[n - 1].time, (long)TimeCurrent(),
                           Num(SymbolInfoDouble(g_sim, SYMBOL_BID)), Num(SymbolInfoDouble(g_sim, SYMBOL_ASK)),
                           (int)MathRound(pos), Num(pp),
                           AccountInfoDouble(ACCOUNT_EQUITY), AccountInfoDouble(ACCOUNT_BALANCE),
                           g_plDia, g_bloqueado ? "true" : "false");
   FileWriteString(h, s);
   for(int i = 0; i < n; i++)
     {
      long vol = (r[i].real_volume > 0) ? r[i].real_volume : r[i].tick_volume;
      FileWriteString(h, StringFormat("%s{\"t\":%I64d,\"o\":%s,\"h\":%s,\"l\":%s,\"c\":%s,\"v\":%I64d}",
                                      i > 0 ? "," : "", (long)r[i].time,
                                      Num(r[i].open), Num(r[i].high), Num(r[i].low), Num(r[i].close), vol));
     }
   FileWriteString(h, "]}");
   FileClose(h);
   if(!FileMove(D + "market.tmp", FILE_COMMON, D + "market.json", FILE_COMMON | FILE_REWRITE))
      return 0;
   return r[n - 1].time;
  }

//+------------------------------------------------------------------+
void Ack(string id, string status, string detalhe)
  {
   int h = FileOpen(D + "ack.csv", FILE_READ | FILE_WRITE | FILE_TXT | FILE_ANSI | FILE_COMMON);
   if(h == INVALID_HANDLE)
      return;
   FileSeek(h, 0, SEEK_END);
   g_ultimoAck = id + ";" + status + ";" + detalhe;
   FileWriteString(h, g_ultimoAck + "\r\n");
   FileClose(h);
   Print("Sinal ", g_ultimoAck);
  }

long HeartbeatIdade()
  {
   if(!FileIsExist(D + "heartbeat.txt", FILE_COMMON))
      return 999999;
   int h = FileOpen(D + "heartbeat.txt", FILE_READ | FILE_TXT | FILE_ANSI | FILE_COMMON | FILE_SHARE_READ | FILE_SHARE_WRITE);
   if(h == INVALID_HANDLE)
      return 0; // sendo gravado agora
   long t = StringToInteger(FileReadString(h));
   FileClose(h);
   return (long)TimeGMT() - t;
  }

//+------------------------------------------------------------------+
void LerSinal()
  {
   if(!FileIsExist(D + "signal.csv", FILE_COMMON))
      return;
   int h = FileOpen(D + "signal.csv", FILE_READ | FILE_TXT | FILE_ANSI | FILE_COMMON);
   if(h == INVALID_HANDLE)
      return; // o motor pode estar renomeando; tenta no próximo timer
   string linha = FileReadString(h);
   FileClose(h);
   FileDelete(D + "signal.csv", FILE_COMMON);

   string f[];
   StringTrimLeft(linha);
   StringTrimRight(linha);
   int nf = StringSplit(linha, ';', f);
   if(nf != 5 && nf != 7)
     {
      Ack("0", "REJECT", "formato: " + linha);
      return;
     }
   long id = StringToInteger(f[0]);
   if(id <= g_ultimoId)
      return;                                   // duplicado
   g_ultimoId = id;

   datetime bt   = (datetime)StringToInteger(f[1]);
   int      alvo = (int)StringToInteger(f[2]);
   double   sl   = StringToDouble(f[3]);
   double   tp   = StringToDouble(f[4]);
   double   be   = (nf == 7) ? StringToDouble(f[5]) : 0;
   double   tr   = (nf == 7) ? StringToDouble(f[6]) : 0;

   if(bt != g_ultimoBar)
     { Ack(f[0], "REJECT", "candle vencido"); return; }

   // zerar é sempre permitido
   if(alvo == 0)
     {
      bool ok = (Pos() == 0) || trade.PositionClose(g_sim);
      Ack(f[0], ok ? "OK" : "FAIL", ok ? "zerado" : IntegerToString(trade.ResultRetcode()) + " " + trade.ResultRetcodeDescription());
      return;
     }
   // vetos para abrir posição
   if(g_bloqueado)
     { Ack(f[0], "REJECT", "dia bloqueado: " + g_motivoBloq); return; }
   if(MinutoDoDia(TimeCurrent()) >= g_minZerar)
     { Ack(f[0], "REJECT", "após horário de zerar"); return; }
   if(sl <= 0)
     { Ack(f[0], "REJECT", "sem stop"); return; }
   if(HeartbeatIdade() > InpHeartbeatMaxSeg)
     { Ack(f[0], "REJECT", "heartbeat do motor antigo"); return; }
   if(!TerminalInfoInteger(TERMINAL_TRADE_ALLOWED) || !MQLInfoInteger(MQL_TRADE_ALLOWED))
     { Ack(f[0], "REJECT", "Algo Trading desligado"); return; }

   if(alvo >  InpMaxContratos) alvo =  InpMaxContratos;
   if(alvo < -InpMaxContratos) alvo = -InpMaxContratos;

   bool ok = IrParaAlvo(alvo, sl, tp);
   if(ok)
     {
      g_riscoPts = sl;
      g_beR      = be;
      g_trailR   = tr;
     }
   Ack(f[0], ok ? "OK" : "FAIL",
       StringFormat("alvo %d | %d %s", alvo, trade.ResultRetcode(), trade.ResultRetcodeDescription()));
  }

//+------------------------------------------------------------------+
double NormPreco(double p)
  {
   double tick = SymbolInfoDouble(g_sim, SYMBOL_TRADE_TICK_SIZE);
   if(tick <= 0)
      tick = _Point;
   return NormalizeDouble(MathRound(p / tick) * tick, _Digits);
  }

double NormVolume(double v)
  {
   double mn = SymbolInfoDouble(g_sim, SYMBOL_VOLUME_MIN);
   double st = SymbolInfoDouble(g_sim, SYMBOL_VOLUME_STEP);
   if(st <= 0) st = 1;
   v = MathFloor(v / st) * st;
   return (v < mn) ? 0 : v;
  }

//+------------------------------------------------------------------+
//| Leva a posição até o alvo (conta netting).                        |
//| sl/tp em PONTOS de preço a partir do preço de execução.            |
//+------------------------------------------------------------------+
bool IrParaAlvo(int alvo, double slPts, double tpPts)
  {
   double atual = Pos();
   if((int)MathRound(atual) == alvo)
      return true;

   // inverte ou reduz: zera primeiro, reabre depois (mais simples e auditável)
   if(atual != 0 && (MathAbs(alvo) < MathAbs(atual) || (atual > 0) != (alvo > 0)))
     {
      if(!trade.PositionClose(g_sim))
         return false;
      atual = 0;
     }

   double delta = NormVolume(MathAbs(alvo) - MathAbs(atual));
   if(delta <= 0)
      return true;

   bool   compra = (alvo > 0);
   double px     = compra ? SymbolInfoDouble(g_sim, SYMBOL_ASK) : SymbolInfoDouble(g_sim, SYMBOL_BID);
   double sl     = NormPreco(compra ? px - slPts : px + slPts);
   double tp     = (tpPts > 0) ? NormPreco(compra ? px + tpPts : px - tpPts) : 0;

   bool ok = compra ? trade.Buy(delta, g_sim, 0, sl, tp, "jev")
                    : trade.Sell(delta, g_sim, 0, sl, tp, "jev");
   if(!ok)
      return false;

   // garante stop/alvo a partir do preço médio real (algumas corretoras ignoram SL/TP na ordem)
   if(PositionSelect(g_sim))
     {
      double pm  = PositionGetDouble(POSITION_PRICE_OPEN);
      double nsl = NormPreco(compra ? pm - slPts : pm + slPts);
      double ntp = (tpPts > 0) ? NormPreco(compra ? pm + tpPts : pm - tpPts) : 0;
      if(PositionGetDouble(POSITION_SL) != nsl || PositionGetDouble(POSITION_TP) != ntp)
         if(!trade.PositionModify(g_sim, nsl, ntp))
            Print("AVISO: não consegui ajustar SL/TP: ", trade.ResultRetcodeDescription());
     }
   return true;
  }

//+------------------------------------------------------------------+
void Painel(int minAgora)
  {
   long hb = HeartbeatIdade();
   Comment(StringFormat(
      "JevBridge  %s  %s\n"
      "Posição: %+.0f   Resultado do dia: R$ %.2f\n"
      "Motor Rust: %s\n"
      "Status: %s\n"
      "Último sinal: %s\n"
      "Zerar às %02d:%02d  |  Perda diária backup: %s",
      g_sim, EnumToString((ENUM_TIMEFRAMES)Period()),
      Pos(), g_plDia,
      hb > InpHeartbeatMaxSeg ? StringFormat("PARADO (%I64d s)", hb) : StringFormat("ativo (%I64d s)", hb),
      g_bloqueado ? "BLOQUEADO — " + g_motivoBloq : "operando",
      g_ultimoAck == "" ? "—" : g_ultimoAck,
      g_minZerar / 60, g_minZerar % 60,
      InpPerdaDiariaMaxBRL > 0 ? StringFormat("R$ %.2f", InpPerdaDiariaMaxBRL) : "desligada"));
  }

//+------------------------------------------------------------------+
//| Exporta candles para <Common>\Files\jevbridge\historico_<SIM>.csv |
//| Dica: Ferramentas > Opções > Gráficos > Máx. barras = Ilimitado.  |
//+------------------------------------------------------------------+
void Exportar()
  {
   string simb = _Symbol;
   StringReplace(simb, "$", "");
   string nome = D + "historico_" + simb + "_" + StringSubstr(EnumToString(InpExportarTF), 7) + ".csv";
   int h = FileOpen(nome, FILE_WRITE | FILE_TXT | FILE_ANSI | FILE_COMMON);
   if(h == INVALID_HANDLE)
     {
      Print("Erro ao criar ", nome, ": ", GetLastError());
      return;
     }
   FileWriteString(h, "time,open,high,low,close,volume\r\n");
   datetime fim = TimeCurrent();
   datetime ini = fim - (datetime)((long)InpExportarDias * 86400);
   long total = 0;
   // em blocos de 30 dias, para não estourar limites de cópia
   for(datetime a = ini; a < fim; a += 30 * 86400)
     {
      datetime b = a + 30 * 86400 - 1;
      if(b > fim) b = fim;
      MqlRates r[];
      int n = -1;
      for(int tent = 0; tent < 10 && n < 0; tent++)
        {
         n = CopyRates(_Symbol, InpExportarTF, a, b, r);
         if(n < 0) Sleep(300); // histórico sendo baixado do servidor
        }
      for(int i = 0; i < n; i++)
        {
         long vol = (r[i].real_volume > 0) ? r[i].real_volume : r[i].tick_volume;
         FileWriteString(h, StringFormat("%I64d,%s,%s,%s,%s,%I64d\r\n", (long)r[i].time,
                                         Num(r[i].open), Num(r[i].high), Num(r[i].low), Num(r[i].close), vol));
        }
      if(n > 0) total += n;
     }
   FileClose(h);
   PrintFormat("Exportados %I64d candles para Common\\Files\\%s", total, nome);
   Alert(StringFormat("JevBridge: %I64d candles exportados para Common\\Files\\%s", total, nome));
  }
//+------------------------------------------------------------------+

//+------------------------------------------------------------------+
//| Calendário econômico (funções Calendar* do MQL5).                  |
//| Horários no fuso do servidor, o mesmo dos candles.                 |
//+------------------------------------------------------------------+
string LimparTexto(string t)
  {
   StringReplace(t, "\"", "'");
   StringReplace(t, "\\", "/");
   StringReplace(t, ";", ",");
   StringReplace(t, "\r", " ");
   StringReplace(t, "\n", " ");
   return t;
  }

string ValorJson(bool tem, double v) { return tem ? DoubleToString(v, 4) : "null"; }
string ValorCsv(bool tem, double v)  { return tem ? DoubleToString(v, 4) : ""; }

// Coleta eventos de [de, ate] dos países configurados. Devolve quantos gravou.
int ColetarEventos(datetime de, datetime ate, int h, bool json)
  {
   string paises[];
   int np = StringSplit(InpCalendarioPaises, ',', paises);
   int total = 0;
   for(int p = 0; p < np; p++)
     {
      string pais = paises[p];
      StringTrimLeft(pais);
      StringTrimRight(pais);
      MqlCalendarValue vals[];
      if(!CalendarValueHistory(vals, de, ate, pais))
         continue;
      int n = ArraySize(vals);
      for(int i = 0; i < n; i++)
        {
         MqlCalendarEvent ev;
         if(!CalendarEventById(vals[i].event_id, ev))
            continue;
         int imp = (int)ev.importance;
         if(imp <= 0)
            continue;
         string nome = LimparTexto(ev.name);
         if(json)
            FileWriteString(h, StringFormat("%s{\"t\":%I64d,\"pais\":\"%s\",\"evento\":\"%s\",\"importancia\":%d,\"atual\":%s,\"previsto\":%s,\"anterior\":%s}",
                                            total > 0 ? "," : "", (long)vals[i].time, pais, nome, imp,
                                            ValorJson(vals[i].HasActualValue(), vals[i].GetActualValue()),
                                            ValorJson(vals[i].HasForecastValue(), vals[i].GetForecastValue()),
                                            ValorJson(vals[i].HasPreviousValue(), vals[i].GetPreviousValue())));
         else
            FileWriteString(h, StringFormat("%I64d;%s;%d;%s;%s;%s;%s\r\n", (long)vals[i].time, pais, imp, nome,
                                            ValorCsv(vals[i].HasActualValue(), vals[i].GetActualValue()),
                                            ValorCsv(vals[i].HasForecastValue(), vals[i].GetForecastValue()),
                                            ValorCsv(vals[i].HasPreviousValue(), vals[i].GetPreviousValue())));
         total++;
        }
     }
   return total;
  }

// Hoje + 3 dias -> calendario.json (lido pelo motor e pela camada lenta)
void ExportarCalendario()
  {
   int h = FileOpen(D + "calendario.tmp", FILE_WRITE | FILE_TXT | FILE_ANSI | FILE_COMMON);
   if(h == INVALID_HANDLE)
      return;
   datetime de = InicioDoDia(TimeTradeServer());
   FileWriteString(h, "[");
   int n = ColetarEventos(de, de + 4 * 86400, h, true);
   FileWriteString(h, "]");
   FileClose(h);
   FileMove(D + "calendario.tmp", FILE_COMMON, D + "calendario.json", FILE_COMMON | FILE_REWRITE);
   PrintFormat("Calendário: %d eventos exportados (%s)", n, InpCalendarioPaises);
  }

// Histórico para o backtest -> calendario_historico.csv
void ExportarCalendarioHistorico()
  {
   string nome = D + "calendario_historico.csv";
   int h = FileOpen(nome, FILE_WRITE | FILE_TXT | FILE_ANSI | FILE_COMMON);
   if(h == INVALID_HANDLE)
     {
      Print("Erro ao criar ", nome, ": ", GetLastError());
      return;
     }
   FileWriteString(h, "t;pais;importancia;evento;atual;previsto;anterior\r\n");
   datetime fim = TimeTradeServer();
   datetime ini = fim - (datetime)((long)InpExportarDias * 86400);
   int total = 0;
   for(datetime a = ini; a < fim; a += 90 * 86400)
     {
      datetime b = a + 90 * 86400 - 1;
      if(b > fim) b = fim;
      total += ColetarEventos(a, b, h, false);
     }
   FileClose(h);
   PrintFormat("Calendário histórico: %d eventos em Common\\Files\\%s", total, nome);
  }
//+------------------------------------------------------------------+

//+------------------------------------------------------------------+
//| Breakeven e stop móvel, avaliados no FECHAMENTO de cada candle     |
//| (mesma regra do backtest do jev-trader). Nunca afasta o stop.      |
//+------------------------------------------------------------------+
void AjustarStop()
  {
   if(g_riscoPts <= 0 || (g_beR <= 0 && g_trailR <= 0) || !PositionSelect(g_sim))
      return;
   bool   compra = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY);
   double d      = compra ? 1.0 : -1.0;
   double pm     = PositionGetDouble(POSITION_PRICE_OPEN);
   double sl     = PositionGetDouble(POSITION_SL);
   double tp     = PositionGetDouble(POSITION_TP);
   double c      = iClose(g_sim, PERIOD_CURRENT, 1);
   double tick   = SymbolInfoDouble(g_sim, SYMBOL_TRADE_TICK_SIZE);
   if(tick <= 0) tick = _Point;
   double fav    = (c - pm) * d;
   double novo   = sl;
   if(g_beR > 0 && fav >= g_beR * g_riscoPts)
      novo = compra ? MathMax(novo, pm) : (novo == 0 ? pm : MathMin(novo, pm));
   if(g_trailR > 0)
     {
      double cand = c - d * g_trailR * g_riscoPts;
      cand = compra ? MathFloor(cand / tick) * tick : MathCeil(cand / tick) * tick;
      if((cand - pm) * d > -g_riscoPts)
         novo = compra ? MathMax(novo, cand) : (novo == 0 ? cand : MathMin(novo, cand));
     }
   novo = NormalizeDouble(novo, _Digits);
   bool melhora = compra ? (novo > sl + tick / 2) : (sl == 0 || novo < sl - tick / 2);
   if(melhora)
     {
      if(trade.PositionModify(g_sim, novo, tp))
         PrintFormat("Stop ajustado para %s (fechamento %s)", DoubleToString(novo, _Digits), DoubleToString(c, _Digits));
      else
         Print("AVISO: não consegui mover o stop: ", trade.ResultRetcodeDescription());
     }
  }
//+------------------------------------------------------------------+

//+------------------------------------------------------------------+
//| Contrato WIN vigente: WIN + letra do mês + ano. Vence nos meses  |
//| pares (G fev, J abr, M jun, Q ago, V out, Z dez) na quarta-feira |
//| mais próxima do dia 15 (feriado: próximo dia útil).              |
//+------------------------------------------------------------------+
bool DiaUtilB3(datetime t)
  {
   MqlDateTime m;
   TimeToStruct(t, m);
   if(m.day_of_week == 0 || m.day_of_week == 6)
      return false;
   int md = m.mon * 100 + m.day;
   int fer[] = {101, 421, 501, 907, 1012, 1102, 1115, 1120, 1225};
   for(int i = 0; i < ArraySize(fer); i++)
      if(md == fer[i])
         return false;
   return true;
  }

datetime VencimentoWIN(int ano, int mes)
  {
   MqlDateTime m;
   ZeroMemory(m);
   m.year = ano;
   m.mon  = mes;
   m.day  = 15;
   datetime d15 = StructToTime(m);
   TimeToStruct(d15, m);
   int delta = 3 - m.day_of_week;       // 3 = quarta-feira
   if(delta > 3)
      delta -= 7;
   if(delta < -3)
      delta += 7;
   datetime v = d15 + delta * 86400;
   while(!DiaUtilB3(v))
      v += 86400;
   return v;
  }

string ContratoWIN(datetime agora, int diasRolagem)
  {
   string letras[] = {"G", "J", "M", "Q", "V", "Z"};
   MqlDateTime m;
   TimeToStruct(agora, m);
   datetime hoje = InicioDoDia(agora);
   int ano = m.year, mes = m.mon;
   for(int i = 0; i < 8; i++)
     {
      if(mes % 2 == 0 && hoje < VencimentoWIN(ano, mes) - diasRolagem * 86400)
         return StringFormat("WIN%s%02d", letras[mes / 2 - 1], ano % 100);
      mes++;
      if(mes > 12)
        {
         mes = 1;
         ano++;
        }
     }
   return "";
  }

void AtualizarSimbolo()
  {
   string alvo = InpSimboloOperar;
   if(alvo == "")
      alvo = (StringFind(_Symbol, "WIN") == 0) ? ContratoWIN(TimeCurrent(), InpDiasRolagem) : _Symbol;
   if(alvo == "" || (alvo != _Symbol && !SymbolSelect(alvo, true)))
     {
      PrintFormat("AVISO: contrato '%s' não encontrado na corretora; operando o símbolo do gráfico %s", alvo, _Symbol);
      alvo = _Symbol;
     }
   if(alvo != g_sim)
     {
      PrintFormat("Contrato a operar: %s (gráfico: %s)", alvo, _Symbol);
      g_sim = alvo;
      trade.SetTypeFillingBySymbol(g_sim);
     }
  }
