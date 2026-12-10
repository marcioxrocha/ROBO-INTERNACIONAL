//+------------------------------------------------------------------+
//|                                                        fluxo.mqh |
//|  Leitura de fluxo em tres niveis de fidelidade de dado.          |
//|                                                                  |
//|  NIVEL_A - flag nativa BUY/SELL do contrato vivo (ex. WINZ26)    |
//|  NIVEL_B - Lee-Ready sobre bid/ask/last (WIN$R, tick real B3)    |
//|  NIVEL_C - tick_volume x CLV (WIN$ M1 OHLC, historico longo)     |
//|                                                                  |
//|  O motor de decisao e o mesmo; muda so a fonte.                  |
//+------------------------------------------------------------------+
#define BRAVO_FLUXO_MQH

enum ENUM_NIVEL_FLUXO {
   NIVEL_NAO_DETECTADO = 0,
   NIVEL_A             = 1,
   NIVEL_B             = 2,
   NIVEL_C             = 3
};

//--- quantos ticks distintos de volume_real consideram o feed "vivo"
#define BRAVO_VOL_DISTINTOS_MIN 20
//--- quantos ticks amostrar na classificacao
#define BRAVO_AMOSTRA_TICKS     2000
//--- cache de volumes distintos (compara com tolerancia, sem array dinamico)
#define BRAVO_VOL_CACHE         64
//--- fracao minima de ticks de CADA lado para aceitar a flag como real
#define BRAVO_FLAG_LADO_MIN     0.05

//+------------------------------------------------------------------+
//| Classifica a fonte de dados em nivel A, B ou C.                  |
//|                                                                  |
//| O discriminador NAO e a presenca de flag: e o comportamento do    |
//| dado. WIN$R (tick real) tambem nao tem flag BUY/SELL, e mesmo     |
//| assim serve para Lee-Ready. O que denuncia feed sintetico e flag  |
//| degenerada + volume sem variacao.                                 |
//+------------------------------------------------------------------+
ENUM_NIVEL_FLUXO classificaNivel(string simbolo) {
   if(!SymbolSelect(simbolo, true))
      return(NIVEL_NAO_DETECTADO);

   MqlTick ticks[];
   int n = CopyTicks(simbolo, ticks, COPY_TICKS_ALL, 0, BRAVO_AMOSTRA_TICKS);
   if(n <= 0)
      return(NIVEL_NAO_DETECTADO);

   int    compra          = 0;
   int    venda           = 0;
   int    coerentes       = 0;
   int    distintos       = 0;
   double vistos[BRAVO_VOL_CACHE];

   for(int i = 0; i < n; i++) {
      if((ticks[i].flags & TICK_FLAG_BUY)  != 0) compra++;
      if((ticks[i].flags & TICK_FLAG_SELL) != 0) venda++;

      if(ticks[i].bid > 0 && ticks[i].ask > 0 && ticks[i].last > 0)
         coerentes++;

      bool novo = true;
      for(int k = 0; k < distintos; k++)
         if(MathAbs(vistos[k] - ticks[i].volume_real) < 1e-9) {
            novo = false;
            break;
         }
      if(novo && distintos < BRAVO_VOL_CACHE)
         vistos[distintos++] = ticks[i].volume_real;
   }

   double minLado = n * BRAVO_FLAG_LADO_MIN;

   //--- nivel A exige os DOIS lados. Flag constante de um lado so e
   //--- assinatura de feed sintetico (WIN$ vem todo com BUY ligado),
   //--- nao de agressao real. Foi esse o defeito que deixou o WIN$
   //--- passar como nivel A na primeira rodada.
   if(compra >= minLado && venda >= minLado)
      return(NIVEL_A);

   //--- flag presente mas so de um lado => feed sintetico
   if(compra > 0 || venda > 0)
      return(NIVEL_C);

   //--- sem flag, mas book coerente e volume com variacao => tick real
   if(coerentes * 2 > n && distintos >= BRAVO_VOL_DISTINTOS_MIN)
      return(NIVEL_B);

   return(NIVEL_C);
}

//+------------------------------------------------------------------+
//| Metricas de fluxo - TODAS adimensionais.                         |
//|                                                                  |
//| Adimensionais de proposito: o mesmo limiar tem que valer no tick |
//| (nivel A/B) e na barra (nivel C). Se a cadencia fosse "lotes por |
//| minuto", numero de ticks x contratos nao seria comparavel e o    |
//| criterio "o edge aparece nos tres niveis" viraria ficcao.        |
//+------------------------------------------------------------------+
#define BRAVO_MAX_JANELA 240

struct MetricasFluxo {
   double cadencia;      // [-1,1] media da participacao assinada por minuto
   double persistencia;  // [0,1]  fracao de minutos no lado dominante
   double aceleracao;    // [-1,1] variacao da cadencia recente vs anterior
   double exaustao;      // [0,1]  |liquido| / bruto da janela
   int    minutos;       // minutos validos
   int    lado;          // +1 comprador, -1 vendedor, 0 indefinido
};

class CFluxo {
protected:
   string           m_simbolo;
   ENUM_NIVEL_FLUXO m_nivel;
   int              m_janela;

   long             m_minuto;
   double           m_liqMin;
   double           m_brutoMin;
   double           m_lastAnt;

   double           m_liq[];
   double           m_bruto[];
   int              m_pos;
   int              m_usados;

   void iniciaBuffers() {
      ArrayResize(m_liq,   m_janela);
      ArrayResize(m_bruto, m_janela);
      ArrayInitialize(m_liq,   0.0);
      ArrayInitialize(m_bruto, 0.0);
      m_pos    = 0;
      m_usados = 0;
      m_minuto = -1;
      m_liqMin = 0.0;
      m_brutoMin = 0.0;
      m_lastAnt = 0.0;
   }

   void empurra(double liq, double bruto) {
      m_liq[m_pos]   = liq;
      m_bruto[m_pos] = bruto;
      m_pos = (m_pos + 1) % m_janela;
      if(m_usados < m_janela)
         m_usados++;
   }

   void fechaMinuto() {
      empurra(m_liqMin, m_brutoMin);
      m_liqMin   = 0.0;
      m_brutoMin = 0.0;
   }

   void novoMinuto(long minuto) {
      if(m_minuto < 0) {
         m_minuto = minuto;
         return;
      }
      if(minuto <= m_minuto)
         return;

      // fecha o minuto corrente
      fechaMinuto();

      // minutos pulados (sem dado) entram como vazio, para a persistencia
      // nao ser inflada por buraco de liquidez
      long pulados = minuto - m_minuto - 1;
      for(long i = 0; i < pulados && i < m_janela; i++)
         empurra(0.0, 0.0);

      m_minuto = minuto;
   }

   int ladoDoTick(const MqlTick &t) {
      if(m_nivel == NIVEL_A) {
         bool compra = (t.flags & TICK_FLAG_BUY)  != 0;
         bool venda  = (t.flags & TICK_FLAG_SELL) != 0;
         if(compra && !venda) return(1);
         if(venda  && !compra) return(-1);
         return(0);
      }

      // NIVEL_B (e fallback do C): Lee-Ready
      if(t.ask > 0 && t.last >= t.ask) return(1);
      if(t.bid > 0 && t.last <= t.bid) return(-1);

      // tick rule: sem cruzamento, compara com o ultimo preco
      if(m_lastAnt > 0 && t.last > m_lastAnt) return(1);
      if(m_lastAnt > 0 && t.last < m_lastAnt) return(-1);
      return(0);
   }

public:
   CFluxo() {
      m_janela = 0;
      m_nivel  = NIVEL_NAO_DETECTADO;
      iniciaBuffers();
   }

   bool init(string simbolo, ENUM_NIVEL_FLUXO forcado = NIVEL_NAO_DETECTADO, int janela = 30) {
      if(janela < 1)                  return(false);
      if(janela > BRAVO_MAX_JANELA)   return(false);

      m_simbolo = simbolo;
      m_janela  = janela;
      m_nivel   = (forcado == NIVEL_NAO_DETECTADO) ? classificaNivel(simbolo) : forcado;

      //--- NIVEL_NAO_DETECTADO aqui e aceitavel: resolve no primeiro tick
      iniciaBuffers();
      return(true);
   }

   void reset() {
      iniciaBuffers();
   }

   ENUM_NIVEL_FLUXO nivel() const { return(m_nivel); }

   //--- nivel A / B
   bool atualiza(const MqlTick &t) {
      double vol = (t.volume_real > 0) ? t.volume_real : (double)t.volume;
      if(vol <= 0) return(false);

      //--- no tester o historico de tick do simbolo ainda nao esta
      //--- carregado no OnInit: a classificacao tenta de novo ate resolver
      if(m_nivel == NIVEL_NAO_DETECTADO) {
         m_nivel = classificaNivel(m_simbolo);
         if(m_nivel == NIVEL_NAO_DETECTADO)
            m_nivel = NIVEL_C;          // sem dado: assume o caminho conservador
      }

      novoMinuto((long)(t.time_msc / 60000));

      int lado = ladoDoTick(t);
      m_liqMin   += (double)lado * vol;
      m_brutoMin += vol;
      if(t.last > 0) m_lastAnt = t.last;

      return(true);
   }

   //--- nivel C
   bool atualiza(const MqlRates &r) {
      if(r.tick_volume <= 0) return(false);

      novoMinuto((long)(r.time / 60));

      double faixa = r.high - r.low;
      double clv   = (faixa > 0.0) ? (((r.close - r.low) - (r.high - r.close)) / faixa) : 0.0;
      double assinado = (double)r.tick_volume * clv;

      m_liqMin   += assinado;
      m_brutoMin += MathAbs(assinado);

      return(true);
   }

   MetricasFluxo metricas() const {
      MetricasFluxo m;
      m.cadencia     = 0.0;
      m.persistencia = 0.0;
      m.aceleracao   = 0.0;
      m.exaustao     = 0.0;
      m.minutos      = 0;
      m.lado         = 0;

      int n = (m_usados < m_janela) ? m_usados : m_janela;
      if(n <= 0) return(m);

      int inicio = (m_pos - n + m_janela) % m_janela;

      double somaPart = 0.0, somaLiq = 0.0, somaBruto = 0.0;
      for(int i = 0; i < n; i++) {
         int k = (inicio + i) % m_janela;
         double part = (m_bruto[k] > 0.0) ? (m_liq[k] / m_bruto[k]) : 0.0;
         somaPart += part;
         somaLiq  += m_liq[k];
         somaBruto += m_bruto[k];
      }

      m.minutos  = n;
      m.cadencia = somaPart / n;
      m.lado     = (somaLiq > 0.0) ? 1 : (somaLiq < 0.0 ? -1 : 0);
      m.exaustao = (somaBruto > 0.0) ? MathAbs(somaLiq) / somaBruto : 0.0;

      if(m.lado != 0) {
         int batem = 0, validos = 0;
         for(int i = 0; i < n; i++) {
            int k = (inicio + i) % m_janela;
            if(m_bruto[k] <= 0.0) continue;
            validos++;
            double part = m_liq[k] / m_bruto[k];
            if((part > 0.0 && m.lado > 0) || (part < 0.0 && m.lado < 0))
               batem++;
         }
         if(validos > 0) m.persistencia = (double)batem / validos;
      }

      int terco = n / 3;
      if(terco >= 1 && n - terco >= 1) {
         double recente = 0.0, antigo = 0.0;
         int nr = 0, na = 0;
         for(int i = 0; i < n; i++) {
            int k = (inicio + i) % m_janela;
            double part = (m_bruto[k] > 0.0) ? (m_liq[k] / m_bruto[k]) : 0.0;
            if(i >= n - terco) { recente += part; nr++; }
            else               { antigo  += part; na++; }
         }
         if(nr > 0 && na > 0)
            m.aceleracao = (recente / nr - antigo / na) * 0.5;   // /2 mantem em [-1,1]
      }

      if(m.aceleracao >  1.0) m.aceleracao =  1.0;
      if(m.aceleracao < -1.0) m.aceleracao = -1.0;

      return(m);
   }
};

//+------------------------------------------------------------------+
//| Basis a vista x futuro (IBOV x WIN) com z-score.                 |
//|                                                                  |
//| O ajuste de DI vem DESLIGADO: com tenor fixo ele desloca o nivel |
//| quase igual em toda a serie e nao muda o z. Medido em 1248 dias  |
//| (2021-2026): sd do z = 1,59 com e sem DI.                        |
//| Dividendos nao sao modelados: o z contra o proprio historico     |
//| absorve isso empiricamente, como o design decidiu.               |
//+------------------------------------------------------------------+
struct MetricasBasis {
   double base;
   double z;
   int    n;
   bool   valido;
};

class CBasis {
protected:
   string m_indice;
   string m_di;
   int    m_janela;
   bool   m_ajustaDI;
   double m_diasVenc;

   double baseDe(const string futuro, const int shift) {
      double cf = iClose(futuro, PERIOD_D1, shift);
      double ci = iClose(m_indice, PERIOD_D1, shift);
      if(cf <= 0.0 || ci <= 0.0)
         return(0.0);

      double b = MathLog(cf / ci);

      if(m_ajustaDI) {
         double taxa = iClose(m_di, PERIOD_D1, shift);
         if(taxa > 0.0)
            b -= (taxa / 100.0) * (m_diasVenc / 252.0);
      }
      return(b);
   }

public:
   CBasis() {
      m_janela   = 20;
      m_ajustaDI = false;
      m_diasVenc = 30.0;
   }

   bool init(string indice = "IBOV", string di = "DI1F27", int janela = 20,
             bool ajustaDI = false, double diasVenc = 30.0) {
      if(janela < 2) return(false);
      m_indice   = indice;
      m_di       = di;
      m_janela   = janela;
      m_ajustaDI = ajustaDI;
      m_diasVenc = diasVenc;
      return(SymbolSelect(indice, true));
   }

   MetricasBasis calcula(const string futuro, datetime t) {
      MetricasBasis m;
      m.base   = 0.0;
      m.z      = 0.0;
      m.n      = 0;
      m.valido = false;

      double atual = baseDe(futuro, 1);
      if(atual == 0.0)
         return(m);

      double soma = 0.0, soma2 = 0.0;
      int n = 0;
      for(int k = 2; k <= m_janela + 1; k++) {
         double b = baseDe(futuro, k);
         if(b == 0.0) continue;
         soma  += b;
         soma2 += b * b;
         n++;
      }
      if(n < 2)
         return(m);

      double media = soma / n;
      double var   = (soma2 / n) - media * media;
      if(var <= 0.0)
         return(m);

      m.base   = atual;
      m.z      = (atual - media) / MathSqrt(var);
      m.n      = n;
      m.valido = true;
      return(m);
   }
};
