//+------------------------------------------------------------------+
//| OTELO v1 - relogio das sessoes (Asia e Nova York)                |
//|                                                                  |
//| As sessoes sao definidas no horario LOCAL de cada bolsa e        |
//| convertidas para o horario do servidor. Toquio nao tem horario   |
//| de verao; Nova York segue a regra dos EUA; o servidor segue a    |
//| regra informada (XM: GMT+2 com horario de verao EUROPEU, medido  |
//| em 28/10/2026: mercado abriu 00:00 do servidor).                 |
//+------------------------------------------------------------------+
#ifndef OTELO_TEMPO_MQH
#define OTELO_TEMPO_MQH

enum ENUM_OTELO_DST
{
   DST_NENHUM = 0,   // Sem horario de verao
   DST_EUA    = 1,   // Regra dos EUA
   DST_EUROPA = 2    // Regra da Europa (XM)
};

#define OTELO_ASIA   0
#define OTELO_NY     1
#define OTELO_NSESS  2

struct OteloSessao
{
   bool   ativa;
   string nome;
   int    abertura;     // minutos desde 00:00 local
   int    espera;       // minutos de ruido ignorados apos a abertura
   int    duracao;      // fim da janela de entradas, minutos apos a abertura
   int    fechamento;   // minutos desde 00:00 local (fechamento da bolsa)
};

//--- n-esimo domingo do mes (n=1..4) ou o ultimo (n=0), as 00:00
datetime OteloDomingo(const int ano, const int mes, const int n)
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

bool OteloDstAtivo(const ENUM_OTELO_DST regra, const datetime gmt)
{
   if(regra == DST_NENHUM) return false;
   MqlDateTime q;
   TimeToStruct(gmt, q);
   if(regra == DST_EUA)
      return gmt >= OteloDomingo(q.year, 3, 2) + 7 * 3600 && gmt < OteloDomingo(q.year, 11, 1) + 6 * 3600;
   return gmt >= OteloDomingo(q.year, 3, 0) + 3600 && gmt < OteloDomingo(q.year, 10, 0) + 3600;
}

class COteloRelogio
{
private:
   int            m_base;
   ENUM_OTELO_DST m_dst;

public:
   OteloSessao    sessao[OTELO_NSESS];

   COteloRelogio() : m_base(2), m_dst(DST_EUROPA) {}

   void Init(const int gmtBase, const ENUM_OTELO_DST dst) { m_base = gmtBase; m_dst = dst; }

   int OffsetServidor(const datetime gmt) const
   {
      return (m_base + (OteloDstAtivo(m_dst, gmt) ? 1 : 0)) * 3600;
   }
   datetime ParaServidor(const datetime gmt) const { return gmt + OffsetServidor(gmt); }
   datetime ParaGMT(const datetime srv) const
   {
      datetime g = srv - m_base * 3600;
      return OteloDstAtivo(m_dst, g - 3600) ? g - 3600 : g;
   }

   static int OffsetLocal(const int s, const datetime gmt)
   {
      if(s == OTELO_ASIA) return 9 * 3600;
      return (OteloDstAtivo(DST_EUA, gmt) ? -4 : -5) * 3600;
   }
   datetime ServidorParaLocal(const int s, const datetime srv) const
   {
      datetime g = ParaGMT(srv);
      return g + OffsetLocal(s, g);
   }
   datetime LocalParaServidor(const int s, const datetime local) const
   {
      datetime g = local - 9 * 3600;
      if(s == OTELO_NY)
      {
         g = local + 5 * 3600;
         if(OteloDstAtivo(DST_EUA, g - 3600)) g -= 3600;
      }
      return ParaServidor(g);
   }

   static datetime Meia(const datetime t) { return t - t % 86400; }
   static bool DiaUtil(const datetime t)
   {
      MqlDateTime q;
      TimeToStruct(t, q);
      return q.day_of_week >= 1 && q.day_of_week <= 5;
   }

   //--- dentro da janela de ENTRADAS da sessao
   bool JanelaAberta(const int s, const datetime srv) const
   {
      if(!sessao[s].ativa) return false;
      datetime local = ServidorParaLocal(s, srv);
      if(!DiaUtil(local)) return false;
      int m = (int)((local - Meia(local)) / 60);
      return m >= sessao[s].abertura + sessao[s].espera && m < sessao[s].abertura + sessao[s].duracao;
   }

   datetime Abertura(const int s, const datetime srv) const
   {
      return LocalParaServidor(s, Meia(ServidorParaLocal(s, srv)) + sessao[s].abertura * 60);
   }
   datetime Fechamento(const int s, const datetime srv) const
   {
      return LocalParaServidor(s, Meia(ServidorParaLocal(s, srv)) + sessao[s].fechamento * 60);
   }
   //--- fechamento da mesma bolsa no dia util anterior (base da variacao %)
   datetime FechamentoAnterior(const int s, const datetime srv) const
   {
      datetime dia = Meia(ServidorParaLocal(s, srv)) - 86400;
      while(!DiaUtil(dia)) dia -= 86400;
      return LocalParaServidor(s, dia + sessao[s].fechamento * 60);
   }
   //--- fechamento da sessao em que a posicao foi aberta (prazo da posicao sem parcial)
   datetime PrazoDaEntrada(const datetime tEntrada) const
   {
      for(int s = 0; s < OTELO_NSESS; s++)
      {
         datetime a = Abertura(s, tEntrada);
         if(sessao[s].ativa && tEntrada >= a && tEntrada <= a + sessao[s].duracao * 60 + 300)
            return Fechamento(s, tEntrada);
      }
      return tEntrada + 6 * 3600;
   }
   //--- sexta-feira, a partir de 10 min antes do fechamento de Nova York, ate domingo
   bool FimDeSemana(const datetime srv) const
   {
      datetime local = ServidorParaLocal(OTELO_NY, srv);
      MqlDateTime q;
      TimeToStruct(local, q);
      if(q.day_of_week == 6 || q.day_of_week == 0) return true;
      return q.day_of_week == 5 && q.hour * 60 + q.min >= sessao[OTELO_NY].fechamento - 10;
   }
};

//--- "09:30" -> 570; -1 se invalido
int OteloMinutos(const string hhmm)
{
   string p[];
   if(StringSplit(hhmm, ':', p) != 2) return -1;
   int h = (int)StringToInteger(p[0]), m = (int)StringToInteger(p[1]);
   return (h < 0 || h > 23 || m < 0 || m > 59) ? -1 : h * 60 + m;
}
#endif
