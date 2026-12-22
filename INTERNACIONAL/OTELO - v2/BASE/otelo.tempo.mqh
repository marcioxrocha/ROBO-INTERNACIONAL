//+------------------------------------------------------------------+
//| OTELO v2 - relogio: servidor <-> UTC <-> BRT                     |
//|                                                                  |
//| O corte da ancora e dado em hora UTC e as janelas de liquidez em |
//| BRT (UTC-3 fixo, sem horario de verao desde 2019). Tudo e        |
//| convertido para o horario do servidor pela regra informada       |
//| (XM: GMT+2 com horario de verao EUROPEU). No Testador TimeGMT()  |
//| nao serve: o fuso tem de vir dos inputs.                         |
//+------------------------------------------------------------------+
#ifndef OTELO2_TEMPO_MQH
#define OTELO2_TEMPO_MQH

enum ENUM_JUST_DST
{
   JDST_NENHUM = 0,   // Sem horario de verao
   JDST_EUA    = 1,   // Regra dos EUA
   JDST_EUROPA = 2    // Regra da Europa (XM)
};

enum ENUM_JUST_FUSO
{
   FUSO_BRT      = 0,   // Horario de Brasilia (UTC-3)
   FUSO_SERVIDOR = 1    // Horario do servidor
};

//--- n-esimo domingo do mes (n=1..4) ou o ultimo (n=0), as 00:00
datetime JustDomingo(const int ano, const int mes, const int n)
{
   MqlDateTime q;
   if(n > 0)
   {
      datetime d = StringToTime(StringFormat("%04d.%02d.01", ano, mes));
      TimeToStruct(d, q);
      return d + (((7 - q.day_of_week) % 7) + 7 * (n - 1)) * 86400;
   }
   int a = (mes == 12) ? ano + 1 : ano, m = (mes == 12) ? 1 : mes + 1;
   datetime u = StringToTime(StringFormat("%04d.%02d.01", a, m)) - 86400;
   TimeToStruct(u, q);
   return u - q.day_of_week * 86400;
}

//--- limites do horario de verao guardados por ano: JustDomingo usa StringToTime/StringFormat, caros
//--- demais para rodar a cada tick (no Testador, milhoes de vezes)
bool JustDstAtivo(const ENUM_JUST_DST regra, const datetime gmt)
{
   if(regra == JDST_NENHUM) return false;
   static datetime s_anoIni[3], s_anoFim[3], s_ini[3], s_fim[3];   // estaticas comecam em zero
   int r = (int)regra;
   if(gmt < s_anoIni[r] || gmt >= s_anoFim[r])
   {
      MqlDateTime q;
      TimeToStruct(gmt, q);
      s_anoIni[r] = StringToTime(StringFormat("%04d.01.01", q.year));
      s_anoFim[r] = StringToTime(StringFormat("%04d.01.01", q.year + 1));
      if(regra == JDST_EUA)
      {
         s_ini[r] = JustDomingo(q.year, 3, 2) + 7 * 3600;
         s_fim[r] = JustDomingo(q.year, 11, 1) + 6 * 3600;
      }
      else
      {
         s_ini[r] = JustDomingo(q.year, 3, 0) + 3600;
         s_fim[r] = JustDomingo(q.year, 10, 0) + 3600;
      }
   }
   return gmt >= s_ini[r] && gmt < s_fim[r];
}

class CJustRelogio
{
private:
   int           m_base;
   ENUM_JUST_DST m_dst;

public:
   CJustRelogio() : m_base(2), m_dst(JDST_EUROPA) {}
   void Init(const int gmtBase, const ENUM_JUST_DST dst) { m_base = gmtBase; m_dst = dst; }

   int OffsetServidor(const datetime gmt) const { return (m_base + (JustDstAtivo(m_dst, gmt) ? 1 : 0)) * 3600; }
   datetime ParaServidor(const datetime gmt) const { return gmt + OffsetServidor(gmt); }
   datetime ParaGMT(const datetime srv) const
   {
      datetime g = srv - m_base * 3600;
      return JustDstAtivo(m_dst, g - 3600) ? g - 3600 : g;
   }

   //--- ultimo corte (hora UTC) <= srv, devolvido em horario do servidor
   datetime CorteAnterior(const datetime srv, const int horaUTC) const
   {
      datetime g = ParaGMT(srv);
      datetime c = g - g % 86400 + horaUTC * 3600;
      if(c > g) c -= 86400;
      return ParaServidor(c);
   }

   //--- corte seguinte (24h depois em UTC; no servidor pode ser 23h ou 25h na virada do horario de verao)
   datetime ProximoCorte(const datetime corteSrv) const { return ParaServidor(ParaGMT(corteSrv) + 86400); }

   //--- minuto do dia (0..1439) no fuso pedido
   int Minuto(const datetime srv, const ENUM_JUST_FUSO fuso) const
   {
      datetime t = fuso == FUSO_SERVIDOR ? srv : ParaGMT(srv) - 3 * 3600;
      return (int)((t % 86400) / 60);
   }
};

//--- "09:30" -> 570; -1 se invalido
int JustMinutos(const string hhmm)
{
   string p[];
   string s = hhmm;
   StringTrimLeft(s);
   StringTrimRight(s);
   if(StringSplit(s, ':', p) != 2) return -1;
   int h = (int)StringToInteger(p[0]), m = (int)StringToInteger(p[1]);
   return (h < 0 || h > 24 || m < 0 || m > 59 || h * 60 + m > 1440) ? -1 : h * 60 + m;
}

//--- dentro de [ini, fim), aceitando janela que cruza a meia-noite
bool JustDentro(const int m, const int ini, const int fim)
{
   if(ini == fim) return false;
   return ini < fim ? (m >= ini && m < fim) : (m >= ini || m < fim);
}

//--- "21:30-00:30,04:00-06:00" -> pares inicio/fim; false se algum item for invalido
bool JustLeJanelas(const string lista, int &ini[], int &fim[])
{
   ArrayResize(ini, 0);
   ArrayResize(fim, 0);
   string itens[];
   int n = StringSplit(lista, ',', itens);
   for(int i = 0; i < n; i++)
   {
      string s = itens[i];
      StringTrimLeft(s);
      StringTrimRight(s);
      if(s == "") continue;
      string p[];
      if(StringSplit(s, '-', p) != 2) return false;
      int a = JustMinutos(p[0]), b = JustMinutos(p[1]);
      if(a < 0 || b < 0 || a == b) return false;
      int k = ArraySize(ini);
      ArrayResize(ini, k + 1);
      ArrayResize(fim, k + 1);
      ini[k] = a % 1440;
      fim[k] = b % 1440;
      if(ini[k] == fim[k]) { ini[k] = 0; fim[k] = 1440; }   // 00:00-24:00 = dia inteiro
   }
   return true;
}
#endif
