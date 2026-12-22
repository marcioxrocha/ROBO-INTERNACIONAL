//+------------------------------------------------------------------+
//|                                                     OTELO v1     |
//|  Desaceleracao + falso rompimento | multi-ativo | Asia + NY      |
//+------------------------------------------------------------------+
//| Roteiro do usuario de 13/12/2026 (Padrao da Desaceleracao). O    |
//| texto colado estava CORTADO na secao 2 ("Utilizar #include ...");|
//| a arquitetura dali em diante foi definida aqui.                  |
//|                                                                  |
//| A cada minuto, dentro da janela da sessao, para cada ativo:      |
//|  1. variacao % desde o fechamento anterior da bolsa da sessao    |
//|     >= InpVariacaoMinPct (queda = so compra, alta = so venda)    |
//|  2. extremos consecutivos encurtando: d3 < d2 < d1               |
//|  3. fura o ultimo extremo e FECHA de volta (falso rompimento)    |
//|  4. M1 com maxima maior e minima maior (compra) ou o inverso     |
//|  5. entre os validos, opera so o de melhor nota (rotacao)        |
//| Saida: parcial na 1a zona de conflito (limitada a 1R-1,5R), stop |
//| do saldo no preco de entrada, alvo na referencia do dia (2R-10R) |
//| e trailing por fundos/topos do M5.                               |
//| Risco: teto GLOBAL de US$50 por dia, somando ativos e sessoes.   |
//|                                                                  |
//| INTERPRETACOES (o roteiro nao fecha estes pontos):               |
//|  - Gatilho em M1: o MT5 nao tem 15 segundos.                     |
//|  - Sem book/VAP: o CFD do XM nao fornece. O filtro de fluxo usa  |
//|    volume de ticks e e opcional (desligado), como no roteiro.    |
//|  - "Fundo consecutivo" = pivo confirmado que renovou a minima da |
//|    perna. O ultimo extremo e o proprio falso rompimento.         |
//|  - Variacao % medida do fechamento anterior da MESMA bolsa       |
//|    (Toquio 15:30, NY 16:00), o relogio proprio de cada sessao.   |
//|  - Lucro do dia nao aumenta o teto de US$50.                     |
//|  - Risco planejado = min(risco, teto restante) - reserva para    |
//|    derrapagem. Gap pode estourar qualquer stop.                  |
//|  - So carrega overnight o saldo que ja fez a parcial.            |
//|                                                                  |
//| PESQUISA (ver relatorios/base_teorica.md e backtest.md):         |
//|  - InpEsperaMin = 5 (roteiro). Esperar 30 min foi testado e nao  |
//|    ajudou; esta em configs/2.                                    |
//|  - InpSpreadMaxStopPct: vantagens intradiarias de ~0,1R somem    |
//|    com o custo.                                                  |
//|  - InpOperaCompra/InpOperaVenda: desde 2020 o rompimento de ALTA |
//|    do Nasdaq tende a continuar (Chuk 2026), contra a venda.      |
//+------------------------------------------------------------------+
#property copyright "Expert Developer"
#property version   "1.00"
#property description "OTELO v1 - Desaceleracao + falso rompimento, multi-ativo, Asia e Nova York"
#property strict

#include "..\BASE\otelo.tempo.mqh"
#include "..\BASE\otelo.sinal.mqh"
#include "..\BASE\otelo.risco.mqh"
#include "..\BASE\otelo.execucao.mqh"

enum ENUM_OTELO_REF
{
   REF_FECHAMENTO = 0,   // Fechamento anterior da bolsa da sessao
   REF_ABERTURA   = 1,   // Abertura da sessao
   REF_MAIOR      = 2    // A que estiver mais longe do preco
};

input group "=== Ativos e sessoes ==="
input string         InpAtivosNY           = "US100,XAUUSD,BTCUSD";         // Cesta de Nova York (nome generico ou exato)
input string         InpAtivosAsia         = "JP225,USDJPY,XAUUSD,BTCUSD";  // Cesta da Asia
input bool           InpSessaoNY           = true;        // Opera Nova York
input string         InpNYAbertura         = "09:30";     // NY: abertura (horario de Nova York)
input int            InpNYDuracaoMin       = 120;         // NY: janela de entradas, minutos apos a abertura
input string         InpNYFechamento       = "16:00";     // NY: fechamento
input bool           InpSessaoAsia         = true;        // Opera Asia
input string         InpAsiaAbertura       = "09:00";     // Asia: abertura (horario de Toquio)
input int            InpAsiaDuracaoMin     = 180;         // Asia: janela de entradas, minutos apos a abertura
input string         InpAsiaFechamento     = "15:30";     // Asia: fechamento
input int            InpEsperaMin          = 5;           // Minutos iniciais ignorados em cada sessao
input int            InpServidorGMT        = 2;           // Fuso do servidor no inverno (XM = 2)
input ENUM_OTELO_DST InpServidorDST        = DST_EUROPA;  // Horario de verao do servidor

input group "=== Desaceleracao ==="
input bool            InpOperaCompra       = true;        // Compra exaustao de queda
input bool            InpOperaVenda        = true;        // Vende exaustao de alta
input double          InpVariacaoMinPct    = 1.5;         // Variacao minima (%) para considerar esticado
input string          InpVariacaoPorAtivo  = "USDJPY=0.6"; // Excecoes por ativo: ATIVO=%,ATIVO=%
input ENUM_OTELO_REF  InpReferencia        = REF_FECHAMENTO; // Base da variacao
input ENUM_TIMEFRAMES InpTFPivo            = PERIOD_M1;   // Timeframe dos pivos (M1 ou M5)
input int             InpForcaPivo         = 3;           // Candles de cada lado do pivo
input int             InpNumPivos          = 4;           // Extremos consecutivos (3 ou 4), contando o falso rompimento
input int             InpBarrasAnalise     = 240;         // Candles analisados no timeframe dos pivos
input double          InpEncurtamento      = 1.0;         // Cada perna < anterior x fator
input double          InpPernaMinATR       = 1.0;         // Primeira perna minima (x ATR dos pivos)
input double          InpRompMinATR        = 0.05;        // Falso rompimento minimo (x ATR dos pivos)

input group "=== Gatilho ==="
input int             InpBarrasRetorno     = 15;          // Maximo de candles M1 entre furar e dar o sinal
input bool            InpGatilhoFecha      = false;       // Exige fechar alem da maxima/minima do candle anterior
input bool            InpFiltroVolume      = false;       // Rejeicao com volume acima da media
input int             InpVolPeriodo        = 20;          // Candles da media de volume
input double          InpVolFator          = 1.2;         // Volume da rejeicao >= media x fator

input group "=== Risco ==="
input double          InpPerdaMaxDia       = 50.0;        // Perda maxima do dia (US$), todos os ativos e sessoes
input double          InpRiscoOperacao     = 50.0;        // Risco por operacao (US$), limitado ao que resta do dia
input double          InpReservaPct        = 10.0;        // Reserva para derrapagem (% do risco)
input double          InpComissaoLote      = 0.0;         // Comissao ida e volta por lote (US$)
input double          InpFolgaStopATR      = 1.0;         // Folga do stop alem do extremo (x ATR M5)
input double          InpSpreadMaxStopPct  = 10.0;        // Recusa se o spread passar deste % do stop

input group "=== Saidas ==="
input double          InpParcialPct        = 50.0;        // Parcial: % da posicao (50 a 60)
input double          InpParcialMinR       = 1.0;         // Parcial: distancia minima (R)
input double          InpParcialMaxR       = 1.5;         // Parcial: distancia maxima (R)
input double          InpBreakevenR        = 0.05;        // Stop do saldo: entrada + X R (cobre custos)
input double          InpAlvoMinR          = 2.0;         // Alvo do saldo: minimo (R)
input double          InpAlvoMaxR          = 10.0;        // Alvo do saldo: maximo (R)
input bool            InpTrailing          = true;        // Trailing por fundos/topos do M5 apos a parcial
input int             InpTrailingForca     = 2;           // Trailing: candles de cada lado do pivo M5
input double          InpTrailingFolgaATR  = 0.2;         // Trailing: folga (x ATR M5)
input bool            InpSaiSinalOposto    = true;        // Fecha o saldo em falso rompimento oposto
input bool            InpOvernight         = true;        // Carrega o saldo protegido alem da sessao
input bool            InpFechaSexta        = true;        // Fecha tudo antes do fim de semana

input group "=== Geral ==="
input ulong           InpMagicNumber       = 20261213;    // Magic exclusivo do OTELO
input bool            InpPainel            = true;        // Mostra o estado no grafico
input bool            InpLogDetalhado      = true;        // Registra entradas recusadas

#define OTELO_PERIODO_ATR 14

struct Slot
{
   string   nome;        // como escrito no input
   string   ativo;       // nome na corretora
   bool     sessao[OTELO_NSESS];
   double   varMin;
   double   variacao;
   datetime tExtremo;    // ultimo extremo ja operado
   string   estado;
};
struct Candidato
{
   int        slot;
   double     nota;
   double     base;
   OteloSinal sinal;
};
struct PosInfo
{
   long     id;
   ulong    ticket;
   string   ativo;
   int      dir;
   double   abertura;
   double   volInicial;
   double   r;           // distancia inicial do stop
   double   dParcial;
   datetime entrada;
   datetime prazo;
   datetime barraM5;
   datetime esperaAte;   // pausa depois de uma falha de envio
};

COteloRelogio  g_relogio;
COteloRisco    g_risco;
COteloExecucao g_exec;
OteloParams    g_par;
Slot           g_slots[];
PosInfo        g_pos;
datetime       g_minuto = 0;
bool           g_breaker = false;

int c_varreduras = 0, c_semDados = 0, c_variacao = 0, c_motivo[OTM_TOTAL], c_repetido = 0, c_spread = 0, c_lote = 0, c_direcao = 0;
int c_bloqueio = 0, c_entradas = 0, c_parciais = 0, c_be = 0, c_trail = 0, c_oposto = 0, c_prazo = 0, c_breaker = 0, c_ignorados = 0;

//+------------------------------------------------------------------+
//| Nome generico -> nome na corretora (US100 -> US100Cash no XM)    |
//+------------------------------------------------------------------+
bool ExisteAtivo(const string s)
{
   bool custom = false;
   return SymbolExist(s, custom);
}

string ResolveAtivo(const string nome)
{
   if(ExisteAtivo(nome)) return nome;
   string grupos[] = {"US100,US100Cash,NAS100,USTEC,USTECH,NAS100Cash,US100.cash,NDX100",
                      "XAUUSD,GOLD",
                      "JP225,JP225Cash,JPN225,JP225.cash,NI225,J225,JPN225Cash",
                      "US500,US500Cash,SPX500,US500.cash",
                      "US30,US30Cash,DJ30,US30.cash",
                      "HK50,HK50Cash,HK50.cash",
                      "BTCUSD,BTCUSDT,BITCOIN"};
   string lista[];
   int n = 0;
   for(int g = 0; g < ArraySize(grupos) && n == 0; g++)
      if(StringFind("," + grupos[g] + ",", "," + nome + ",") >= 0) n = StringSplit(grupos[g], ',', lista);
   if(n == 0)
   {
      ArrayResize(lista, 1);
      lista[0] = nome;
   }
   for(int i = 0; i < ArraySize(lista); i++)
      if(ExisteAtivo(lista[i])) return lista[i];
   //--- sufixo da corretora (EURUSDm, XAUUSD.r, BTCUSD#); com digito e contrato futuro ou variante
   for(int k = 0; k < SymbolsTotal(false); k++)
   {
      string s = SymbolName(k, false);
      for(int i = 0; i < ArraySize(lista); i++)
      {
         int t = StringLen(lista[i]);
         if(StringFind(s, lista[i]) != 0 || StringLen(s) - t > 5) continue;
         bool digito = false;
         for(int c = t; c < StringLen(s); c++)
         {
            ushort ch = StringGetCharacter(s, c);
            if(ch >= '0' && ch <= '9') digito = true;
         }
         if(!digito) return s;
      }
   }
   return "";
}

string GvExtremo(const string ativo) { return StringFormat("OTELO_%I64u_EXT_%s", InpMagicNumber, ativo); }
string GvPos(const string campo, const long id) { return StringFormat("OTELO_%I64u_%s_%I64d", InpMagicNumber, campo, id); }

double VariacaoDoAtivo(const string nome, const string ativo)
{
   string itens[];
   int n = StringSplit(InpVariacaoPorAtivo, ',', itens);
   for(int i = 0; i < n; i++)
   {
      string kv[];
      if(StringSplit(itens[i], '=', kv) != 2) continue;
      string chave = kv[0];
      StringTrimLeft(chave);
      StringTrimRight(chave);
      double v = StringToDouble(kv[1]);
      if((chave == nome || chave == ativo) && v > 0) return v;
   }
   return InpVariacaoMinPct;
}

void CarregaCesta(const string cesta, const int sessao)
{
   string itens[];
   int n = StringSplit(cesta, ',', itens);
   for(int i = 0; i < n; i++)
   {
      string nome = itens[i];
      StringTrimLeft(nome);
      StringTrimRight(nome);
      if(nome == "") continue;
      string ativo = ResolveAtivo(nome);
      if(ativo == "" || !SymbolSelect(ativo, true))
      {
         PrintFormat("OTELO: ativo %s nao existe nesta corretora, ignorado", nome);
         c_ignorados++;
         continue;
      }
      int k = -1;
      for(int j = 0; j < ArraySize(g_slots); j++) if(g_slots[j].ativo == ativo) k = j;
      if(k < 0)
      {
         k = ArraySize(g_slots);
         ArrayResize(g_slots, k + 1);
         g_slots[k].nome     = nome;
         g_slots[k].ativo    = ativo;
         g_slots[k].varMin   = VariacaoDoAtivo(nome, ativo);
         g_slots[k].variacao = 0;
         g_slots[k].estado   = "-";
         g_slots[k].tExtremo = GlobalVariableCheck(GvExtremo(ativo)) ? (datetime)GlobalVariableGet(GvExtremo(ativo)) : 0;
         for(int s = 0; s < OTELO_NSESS; s++) g_slots[k].sessao[s] = false;
         MqlRates aquece[];
         CopyRates(ativo, PERIOD_M1, 0, 100, aquece);   // dispara o download do historico
      }
      g_slots[k].sessao[sessao] = true;
   }
}

void ConfiguraSessao(const int s, const string nome, const bool ativa, const int abre, const int duracao, const int fecha)
{
   g_relogio.sessao[s].nome       = nome;
   g_relogio.sessao[s].ativa      = ativa;
   g_relogio.sessao[s].abertura   = abre;
   g_relogio.sessao[s].espera     = InpEsperaMin;
   g_relogio.sessao[s].duracao    = duracao;
   g_relogio.sessao[s].fechamento = fecha;
}

//+------------------------------------------------------------------+
int OnInit()
{
   int nyA = OteloMinutos(InpNYAbertura), nyF = OteloMinutos(InpNYFechamento);
   int asA = OteloMinutos(InpAsiaAbertura), asF = OteloMinutos(InpAsiaFechamento);
   if(nyA < 0 || nyF <= nyA || asA < 0 || asF <= asA || InpEsperaMin < 0 || InpNYDuracaoMin <= InpEsperaMin || InpAsiaDuracaoMin <= InpEsperaMin ||
      InpVariacaoMinPct <= 0 || InpForcaPivo < 1 || InpNumPivos < 3 || InpBarrasAnalise < 50 || InpEncurtamento <= 0 || InpEncurtamento > 1.0 ||
      InpPernaMinATR < 0 || InpRompMinATR < 0 || InpBarrasRetorno < 3 || InpVolPeriodo < 2 || InpPerdaMaxDia <= 0 || InpRiscoOperacao <= 0 ||
      InpReservaPct < 0 || InpReservaPct >= 90 || InpFolgaStopATR < 0 || InpSpreadMaxStopPct <= 0 || InpParcialPct <= 0 || InpParcialPct >= 100 ||
      InpParcialMinR <= 0 || InpParcialMaxR < InpParcialMinR || InpAlvoMinR <= InpParcialMaxR || InpAlvoMaxR < InpAlvoMinR ||
      InpBreakevenR < 0 || InpBreakevenR >= InpParcialMinR || InpTrailingForca < 1 || InpComissaoLote < 0)
   {
      Print("OTELO: parametros invalidos");
      return INIT_PARAMETERS_INCORRECT;
   }
   //--- dois OTELO no mesmo terminal disputariam o mesmo teto do dia
   if(!MQLInfoInteger(MQL_TESTER))
      for(long ch = ChartFirst(); ch >= 0; ch = ChartNext(ch))
         if(ch != ChartID() && ChartGetString(ch, CHART_EXPERT_NAME) == MQLInfoString(MQL_PROGRAM_NAME))
         {
            Alert("OTELO ja esta em outro grafico. Use um so: ele monitora todos os ativos.");
            return INIT_FAILED;
         }
   if(AccountInfoString(ACCOUNT_CURRENCY) != "USD")
      PrintFormat("OTELO AVISO: conta em %s. O teto de %.2f vale nessa moeda, nao em dolar.", AccountInfoString(ACCOUNT_CURRENCY), InpPerdaMaxDia);

   g_relogio.Init(InpServidorGMT, InpServidorDST);
   ConfiguraSessao(OTELO_NY, "NY", InpSessaoNY, nyA, InpNYDuracaoMin, nyF);
   ConfiguraSessao(OTELO_ASIA, "ASIA", InpSessaoAsia, asA, InpAsiaDuracaoMin, asF);

   g_par.numPivos      = InpNumPivos;
   g_par.forca         = InpForcaPivo;
   g_par.encurtamento  = InpEncurtamento;
   g_par.pernaMinATR   = InpPernaMinATR;
   g_par.rompMinATR    = InpRompMinATR;
   g_par.barrasRetorno = InpBarrasRetorno;
   g_par.gatilhoFecha  = InpGatilhoFecha;
   g_par.filtroVolume  = InpFiltroVolume;
   g_par.volPeriodo    = InpVolPeriodo;
   g_par.volFator      = InpVolFator;

   g_risco.Init(InpMagicNumber, InpPerdaMaxDia, InpReservaPct, InpComissaoLote);
   g_exec.Init(InpMagicNumber, GetPointer(g_risco));
   g_pos.id     = 0;
   g_pos.ticket = 0;
   ArrayInitialize(c_motivo, 0);

   ArrayResize(g_slots, 0);
   if(InpSessaoNY)   CarregaCesta(InpAtivosNY, OTELO_NY);
   if(InpSessaoAsia) CarregaCesta(InpAtivosAsia, OTELO_ASIA);
   if(ArraySize(g_slots) == 0)
   {
      Print("OTELO: nenhum ativo valido nas cestas");
      return INIT_FAILED;
   }

   datetime agora = TimeCurrent();
   for(int s = 0; s < OTELO_NSESS; s++)
      if(g_relogio.sessao[s].ativa)
         PrintFormat("OTELO sessao %s: abre %s e fecha %s no servidor", g_relogio.sessao[s].nome,
                     TimeToString(g_relogio.Abertura(s, agora)), TimeToString(g_relogio.Fechamento(s, agora)));
   //--- ao vivo, confere o fuso informado com o relogio da corretora
   if(!MQLInfoInteger(MQL_TESTER) && TerminalInfoInteger(TERMINAL_CONNECTED))
   {
      int medido = (int)MathRound((double)(TimeTradeServer() - TimeGMT()) / 3600.0), usado = g_relogio.OffsetServidor(TimeGMT()) / 3600;
      if(medido != usado)
         Alert(StringFormat("OTELO: o servidor esta em GMT%+d, mas a configuracao usa GMT%+d. Corrija InpServidorGMT/InpServidorDST.", medido, usado));
   }
   for(int i = 0; i < ArraySize(g_slots); i++)
   {
      string a = g_slots[i].ativo;
      double px = SymbolInfoDouble(a, SYMBOL_ASK);
      PrintFormat("OTELO ativo %s -> %s | variacao min %.2f%% | lote min %.3f passo %.3f | 1%% de 1 lote = %.2f %s", g_slots[i].nome, a, g_slots[i].varMin,
                  SymbolInfoDouble(a, SYMBOL_VOLUME_MIN), SymbolInfoDouble(a, SYMBOL_VOLUME_STEP),
                  px > 0 ? g_risco.PerdaPorLote(a, 1, px, px * 0.99) : 0, AccountInfoString(ACCOUNT_CURRENCY));
   }
   PrintFormat("OTELO v1 iniciado | magic %I64u | teto do dia %.2f | risco por operacao %.2f | reserva %.0f%% | espera %d min | variacao min %.2f%%",
               InpMagicNumber, InpPerdaMaxDia, InpRiscoOperacao, InpReservaPct, InpEsperaMin, InpVariacaoMinPct);

   if(!EventSetTimer(1))
   {
      Print("OTELO: falha ao criar o timer");
      return INIT_FAILED;
   }
   return INIT_SUCCEEDED;
}

//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
   EventKillTimer();
   Comment("");
   PrintFormat("OTELO resumo: varreduras %d | sem dados %d | variacao insuficiente %d | direcao desligada %d | extremo %d | faltam pivos %d | acelerou %d | amplitude %d | sem retorno %d | sem gatilho %d | volume %d | sinais %d",
               c_varreduras, c_semDados + c_motivo[OTM_DADOS], c_variacao, c_direcao, c_motivo[OTM_EXTREMO], c_motivo[OTM_PIVOS], c_motivo[OTM_ACELEROU],
               c_motivo[OTM_AMPLITUDE], c_motivo[OTM_RETORNO], c_motivo[OTM_GATILHO], c_motivo[OTM_VOLUME], c_motivo[OTM_OK]);
   PrintFormat("OTELO resumo: repetido %d | spread %d | lote %d | bloqueio %d | entradas %d | parciais %d | breakeven %d | trailing %d | sinal oposto %d | prazo %d | breaker %d | ativos ignorados %d",
               c_repetido, c_spread, c_lote, c_bloqueio, c_entradas, c_parciais, c_be, c_trail, c_oposto, c_prazo, c_breaker, c_ignorados);
}

void OnTick()  { Protege(); }
void OnTimer() { Protege(); Varre(); Painel(); }

void OnTradeTransaction(const MqlTradeTransaction &trans, const MqlTradeRequest &req, const MqlTradeResult &res)
{
   if(trans.type == TRADE_TRANSACTION_DEAL_ADD) g_risco.Suja();
}

//+------------------------------------------------------------------+
//| Circuit breaker e gestao: a cada tick e a cada segundo           |
//+------------------------------------------------------------------+
void Protege()
{
   if(g_exec.Quantidade() == 0)
   {
      g_breaker = false;
      return;
   }
   if(!g_risco.DisparaBreaker())
   {
      Gerencia();
      return;
   }
   if(!g_breaker) c_breaker++;
   g_breaker = true;
   if(TimeCurrent() < g_pos.esperaAte) return;
   g_exec.FecharTudo("circuit breaker");
   g_pos.esperaAte = TimeCurrent() + 2;
}

//--- candles ja fechados, em ordem cronologica
bool Candles(const string ativo, const ENUM_TIMEFRAMES tf, const int qtd, MqlRates &r[])
{
   ArraySetAsSeries(r, false);
   int n = CopyRates(ativo, tf, 0, qtd + 1, r);
   if(n < 20) return false;
   datetime corrente = TimeCurrent() - TimeCurrent() % PeriodSeconds(tf);
   if(r[n - 1].time >= corrente) ArrayResize(r, n - 1);
   return true;
}

int BarrasGatilho() { return MathMax(InpBarrasAnalise * PeriodSeconds(InpTFPivo) / 60, InpVolPeriodo + InpBarrasRetorno + 10); }

//+------------------------------------------------------------------+
//| Varredura da cesta, uma vez por minuto                           |
//+------------------------------------------------------------------+
void Varre()
{
   datetime agora = TimeCurrent(), minuto = agora - agora % 60;
   if(minuto == g_minuto || agora - minuto < 1) return;      // 1 s para os candles dos outros ativos chegarem
   g_minuto = minuto;

   if(g_exec.Quantidade() > 0)
   {
      if(InpSaiSinalOposto) SinalOposto();
      return;
   }
   int sess = -1;
   for(int s = 0; s < OTELO_NSESS; s++) if(g_relogio.JanelaAberta(s, agora)) sess = s;
   if(sess < 0 || g_risco.Travado() || (InpFechaSexta && g_relogio.FimDeSemana(agora))) return;

   Candidato cand[];
   for(int i = 0; i < ArraySize(g_slots); i++)
   {
      if(!g_slots[i].sessao[sess]) continue;
      Candidato c;
      ZeroMemory(c);
      if(!Avalia(i, sess, agora, c)) continue;
      int p = ArraySize(cand);
      ArrayResize(cand, p + 1);
      while(p > 0 && cand[p - 1].nota < c.nota) { cand[p] = cand[p - 1]; p--; }
      cand[p] = c;
   }
   for(int i = 0; i < ArraySize(cand); i++)
      if(Entra(cand[i], sess)) break;
}

double PrecoBase(const string ativo, const int sess, const datetime agora, const double preco)
{
   double fech = 0, aber = 0;
   MqlRates r[];
   //--- ultimo preco ate o fechamento anterior; em feriado, o mais recente antes dele (ate 4 dias)
   datetime tf = g_relogio.FechamentoAnterior(sess, agora);
   if(CopyRates(ativo, PERIOD_M1, tf - 60, 1, r) == 1 && tf - r[0].time < 4 * 86400) fech = r[0].close;
   if(InpReferencia == REF_FECHAMENTO) return fech;
   if(CopyRates(ativo, PERIOD_M1, g_relogio.Abertura(sess, agora), agora, r) > 0) aber = r[0].open;
   if(InpReferencia == REF_ABERTURA) return aber;
   if(fech <= 0 || aber <= 0) return MathMax(fech, aber);
   return MathAbs(preco - fech) >= MathAbs(preco - aber) ? fech : aber;
}

bool Avalia(const int i, const int sess, const datetime agora, Candidato &c)
{
   string ativo = g_slots[i].ativo;
   c_varreduras++;
   MqlRates g[], p[];
   if(!Candles(ativo, PERIOD_M1, BarrasGatilho(), g) || !Candles(ativo, InpTFPivo, InpBarrasAnalise, p) ||
      g[ArraySize(g) - 1].time != agora - agora % 60 - 60)     // o ultimo M1 fechado tem de ser o do minuto passado
   {
      c_semDados++;
      g_slots[i].estado = "sem dados atuais";
      return false;
   }
   double preco = g[ArraySize(g) - 1].close, base = PrecoBase(ativo, sess, agora, preco);
   if(base <= 0)
   {
      c_semDados++;
      g_slots[i].estado = "sem preco de referencia";
      return false;
   }
   double variacao = (preco / base - 1.0) * 100.0;
   g_slots[i].variacao = variacao;
   if(MathAbs(variacao) < g_slots[i].varMin)
   {
      c_variacao++;
      g_slots[i].estado = "variacao pequena";
      return false;
   }
   int dir = variacao < 0 ? 1 : -1;
   if((dir > 0 && !InpOperaCompra) || (dir < 0 && !InpOperaVenda))
   {
      c_direcao++;
      g_slots[i].estado = "direcao desligada";
      return false;
   }

   c.slot = i;
   c.base = base;
   ENUM_OTELO_MOTIVO m = OteloDetecta(p, PeriodSeconds(InpTFPivo), g, OteloATR(p, OTELO_PERIODO_ATR), dir, g_par, c.sinal);
   c_motivo[m]++;
   g_slots[i].estado = Motivo(m);
   if(m != OTM_OK) return false;
   if(c.sinal.tExtremo <= g_slots[i].tExtremo)
   {
      c_repetido++;
      g_slots[i].estado = "extremo ja operado";
      return false;
   }
   //--- rotacao: mais esticado e com encurtamento mais forte primeiro
   c.nota = MathAbs(variacao) / g_slots[i].varMin + (1.0 - c.sinal.razao);
   return true;
}

string Motivo(const ENUM_OTELO_MOTIVO m)
{
   switch(m)
   {
      case OTM_OK:        return "SINAL";
      case OTM_DADOS:     return "historico insuficiente";
      case OTM_EXTREMO:   return "aguardando novo extremo";
      case OTM_PIVOS:     return "faltam extremos consecutivos";
      case OTM_ACELEROU:  return "sem desaceleracao";
      case OTM_AMPLITUDE: return "movimento pequeno";
      case OTM_RETORNO:   return "sem retorno ao intervalo";
      case OTM_GATILHO:   return "aguardando gatilho M1";
      case OTM_VOLUME:    return "volume baixo";
   }
   return "-";
}

bool Recusa(const Candidato &c, int &contador, const string motivo)
{
   contador++;
   g_slots[c.slot].estado = motivo;
   if(InpLogDetalhado) PrintFormat("OTELO recusou %s %s: %s", c.sinal.dir > 0 ? "COMPRA" : "VENDA", g_slots[c.slot].ativo, motivo);
   return false;
}

//+------------------------------------------------------------------+
bool Entra(const Candidato &c, const int sess)
{
   string ativo = g_slots[c.slot].ativo, motivo = "";
   int dir = c.sinal.dir;
   if(!COteloExecucao::NegociacaoLiberada(ativo, dir, motivo)) return Recusa(c, c_bloqueio, motivo);
   if(AccountInfoInteger(ACCOUNT_MARGIN_MODE) != ACCOUNT_MARGIN_MODE_RETAIL_HEDGING && PositionSelect(ativo))
      return Recusa(c, c_bloqueio, "conta netting ja tem posicao de outro robo neste ativo");

   MqlRates m5[];
   MqlTick t;
   if(!Candles(ativo, PERIOD_M5, OTELO_PERIODO_ATR * 3, m5) || !SymbolInfoTick(ativo, t) || t.bid <= 0 || t.ask < t.bid || TimeCurrent() - t.time > 30)
      return Recusa(c, c_bloqueio, "cotacao invalida ou atrasada");

   double atr = OteloATR(m5, OTELO_PERIODO_ATR), spread = t.ask - t.bid;
   double entrada = dir > 0 ? t.ask : t.bid;
   //--- candles usam o bid; o stop da venda dispara no ask
   double sl = COteloExecucao::Ajusta(ativo, c.sinal.extremo - dir * InpFolgaStopATR * atr + (dir < 0 ? spread : 0));
   double r = dir * (entrada - sl);
   double minimo = (double)SymbolInfoInteger(ativo, SYMBOL_TRADE_STOPS_LEVEL) * SymbolInfoDouble(ativo, SYMBOL_POINT);
   if(atr <= 0 || r <= minimo + spread) return Recusa(c, c_bloqueio, "stop invalido");
   if(spread > r * InpSpreadMaxStopPct / 100.0)
      return Recusa(c, c_spread, StringFormat("spread %.5g = %.0f%% do stop", spread, spread / r * 100));

   double lote = 0, parcial = 0;
   if(!g_risco.Lote(ativo, dir, entrada, sl, InpRiscoOperacao, InpParcialPct, lote, parcial, motivo)) return Recusa(c, c_lote, motivo);

   double dParcial = MathMin(MathMax(dir * (c.sinal.zona - entrada), InpParcialMinR * r), InpParcialMaxR * r);
   double dAlvo    = MathMin(MathMax(dir * (c.base - entrada), InpAlvoMinR * r), InpAlvoMaxR * r);
   double tp       = COteloExecucao::Ajusta(ativo, entrada + dir * dAlvo);
   double risco    = lote * g_risco.PerdaPorLote(ativo, dir, entrada, sl);

   if(!g_exec.Abrir(ativo, dir, sl, tp, lote, r * 0.1, "OTELO v1 " + g_relogio.sessao[sess].nome)) return Recusa(c, c_bloqueio, "ordem nao executada");
   c_entradas++;
   g_slots[c.slot].tExtremo = c.sinal.tExtremo;
   GlobalVariableSet(GvExtremo(ativo), (double)c.sinal.tExtremo);

   int dg = (int)SymbolInfoInteger(ativo, SYMBOL_DIGITS);
   PrintFormat("OTELO ENTRADA %s %s %.3f | sessao %s | variacao %.2f%% | pernas %.5g -> %.5g | extremo %s | entrada %s SL %s TP %s | parcial %.3f a %.2fR | alvo %.1fR | risco %.2f",
               dir > 0 ? "COMPRA" : "VENDA", ativo, lote, g_relogio.sessao[sess].nome, g_slots[c.slot].variacao, c.sinal.pernaInicial, c.sinal.pernaFinal,
               DoubleToString(c.sinal.extremo, dg), DoubleToString(entrada, dg), DoubleToString(sl, dg), DoubleToString(tp, dg),
               parcial, dParcial / r, dAlvo / r, risco);

   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      if(PositionGetTicket(i) == 0 || (ulong)PositionGetInteger(POSITION_MAGIC) != InpMagicNumber) continue;
      long id = PositionGetInteger(POSITION_IDENTIFIER);
      GlobalVariableSet(GvPos("R", id), r);
      GlobalVariableSet(GvPos("P", id), dParcial);
      GlobalVariableSet(GvPos("V", id), PositionGetDouble(POSITION_VOLUME));
      GlobalVariablesFlush();
   }
   return true;
}

//+------------------------------------------------------------------+
//| Dados da posicao: variaveis globais; sem elas, refaz pelo        |
//| negocio de entrada (volume e stop originais)                     |
//+------------------------------------------------------------------+
void CarregaPosicao(const ulong ticket)
{
   long id = PositionGetInteger(POSITION_IDENTIFIER);
   if(g_pos.id == id && g_pos.ticket == ticket) return;
   g_pos.id         = id;
   g_pos.ticket     = ticket;
   g_pos.ativo      = PositionGetString(POSITION_SYMBOL);
   g_pos.dir        = PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY ? 1 : -1;
   g_pos.abertura   = PositionGetDouble(POSITION_PRICE_OPEN);
   g_pos.entrada    = (datetime)PositionGetInteger(POSITION_TIME);
   g_pos.prazo      = g_relogio.PrazoDaEntrada(g_pos.entrada);
   g_pos.barraM5    = 0;
   g_pos.esperaAte  = 0;
   g_pos.r          = GlobalVariableCheck(GvPos("R", id)) ? GlobalVariableGet(GvPos("R", id)) : 0;
   g_pos.dParcial   = GlobalVariableCheck(GvPos("P", id)) ? GlobalVariableGet(GvPos("P", id)) : 0;
   g_pos.volInicial = GlobalVariableCheck(GvPos("V", id)) ? GlobalVariableGet(GvPos("V", id)) : 0;
   double volAtual = PositionGetDouble(POSITION_VOLUME), slAtual = PositionGetDouble(POSITION_SL);

   if((g_pos.r <= 0 || g_pos.volInicial <= 0) && HistorySelectByPosition(id))
   {
      double vol = 0;
      for(int i = 0; i < HistoryDealsTotal(); i++)
      {
         ulong d = HistoryDealGetTicket(i);
         if(HistoryDealGetInteger(d, DEAL_ENTRY) != DEAL_ENTRY_IN) continue;
         vol += HistoryDealGetDouble(d, DEAL_VOLUME);
         double sl = HistoryDealGetDouble(d, DEAL_SL);
         if(g_pos.r <= 0 && sl > 0) g_pos.r = MathAbs(g_pos.abertura - sl);
      }
      if(g_pos.volInicial <= 0) g_pos.volInicial = vol;
   }
   if(g_pos.r <= 0 && slAtual > 0) g_pos.r = MathAbs(g_pos.abertura - slAtual);
   if(g_pos.volInicial <= 0) g_pos.volInicial = volAtual;
   if(g_pos.dParcial <= 0) g_pos.dParcial = InpParcialMinR * g_pos.r;
}

void Gerencia()
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong tk = PositionGetTicket(i);
      if(tk == 0 || (ulong)PositionGetInteger(POSITION_MAGIC) != InpMagicNumber) continue;
      CarregaPosicao(tk);
      if(PositionSelectByTicket(tk)) GerenciaUma(tk);
      return;                                   // o robo so mantem uma posicao
   }
}

bool ParcialFeita()
{
   return PositionGetDouble(POSITION_VOLUME) < g_pos.volInicial - SymbolInfoDouble(g_pos.ativo, SYMBOL_VOLUME_STEP) * 0.5;
}

void GerenciaUma(const ulong tk)
{
   datetime agora = TimeCurrent();
   MqlTick t;
   if(agora < g_pos.esperaAte || !SymbolInfoTick(g_pos.ativo, t) || t.bid <= 0 || t.ask <= 0) return;
   double preco = g_pos.dir > 0 ? t.bid : t.ask;
   double andou = g_pos.dir * (preco - g_pos.abertura);
   bool feita = ParcialFeita();

   string motivo = "";
   if(InpFechaSexta && g_relogio.FimDeSemana(agora)) motivo = "fim de semana";
   else if(agora >= g_pos.prazo && (!feita || !InpOvernight)) motivo = feita ? "fim da sessao" : "fim da sessao sem parcial";
   if(motivo != "")
   {
      if(g_exec.Fechar(tk, 0, motivo)) c_prazo++;
      else g_pos.esperaAte = agora + 5;
      return;
   }

   if(!feita)
   {
      if(g_pos.r <= 0 || andou < g_pos.dParcial) return;
      double parte = 0;
      if(!COteloRisco::Divide(g_pos.ativo, g_pos.volInicial, InpParcialPct, parte))
      {
         g_pos.esperaAte = agora + 60;
         return;
      }
      if(!g_exec.Fechar(tk, parte, StringFormat("parcial em %.2fR", andou / g_pos.r)))
      {
         g_pos.esperaAte = agora + 2;
         return;
      }
      c_parciais++;
      if(!PositionSelectByTicket(tk)) return;
   }

   //--- saldo: primeiro o breakeven, depois o trailing
   double be = COteloExecucao::Ajusta(g_pos.ativo, g_pos.abertura + g_pos.dir * InpBreakevenR * g_pos.r);
   double sl = PositionGetDouble(POSITION_SL), pt = SymbolInfoDouble(g_pos.ativo, SYMBOL_POINT);
   if(sl <= 0 || g_pos.dir * (sl - be) < -pt * 0.5)
   {
      if(g_pos.dir * (preco - be) <= 0)         // voltou ate a entrada antes de o stop ser movido
      {
         if(!g_exec.Fechar(tk, 0, "breakeven a mercado")) g_pos.esperaAte = agora + 2;
      }
      else if(g_exec.MoveSL(tk, be)) c_be++;
      else g_pos.esperaAte = agora + 1;
      return;
   }

   datetime barra = agora - agora % 300;
   if(!InpTrailing || barra == g_pos.barraM5) return;
   MqlRates m5[];
   if(!Candles(g_pos.ativo, PERIOD_M5, 200, m5)) return;
   g_pos.barraM5 = barra;
   double pivo = OteloUltimoPivo(m5, g_pos.dir, InpTrailingForca, g_pos.entrada);
   if(pivo <= 0) return;
   double novo = pivo - g_pos.dir * InpTrailingFolgaATR * OteloATR(m5, OTELO_PERIODO_ATR) + (g_pos.dir < 0 ? t.ask - t.bid : 0);
   if(g_pos.dir * (novo - sl) > pt * 0.5 && g_exec.MoveSL(tk, novo)) c_trail++;
}

//--- falso rompimento contra o saldo: encerra antes de devolver o ganho
void SinalOposto()
{
   if(g_pos.ticket == 0 || !PositionSelectByTicket(g_pos.ticket) || !ParcialFeita()) return;
   MqlRates g[], p[];
   if(!Candles(g_pos.ativo, PERIOD_M1, BarrasGatilho(), g) || !Candles(g_pos.ativo, InpTFPivo, InpBarrasAnalise, p)) return;
   OteloSinal s;
   if(OteloDetecta(p, PeriodSeconds(InpTFPivo), g, OteloATR(p, OTELO_PERIODO_ATR), -g_pos.dir, g_par, s) != OTM_OK) return;
   if(s.tExtremo > g_pos.entrada && g_exec.Fechar(g_pos.ticket, 0, "falso rompimento oposto")) c_oposto++;
}

//+------------------------------------------------------------------+
void Painel()
{
   if(!InpPainel || (MQLInfoInteger(MQL_TESTER) && !MQLInfoInteger(MQL_VISUAL_MODE))) return;
   datetime agora = TimeCurrent();
   string sess = "fora da janela";
   for(int s = 0; s < OTELO_NSESS; s++) if(g_relogio.JanelaAberta(s, agora)) sess = g_relogio.sessao[s].nome;
   double aberto = 0, risco = 0;
   int q = 0;
   g_risco.Aberto(aberto, risco, q);
   string x = StringFormat("OTELO v1 | %s | %s\nDia: realizado %.2f  aberto %.2f  ainda pode perder %.2f de %.2f%s\n",
                           TimeToString(agora, TIME_DATE | TIME_SECONDS), sess, g_risco.Realizado(), aberto, g_risco.Orcamento(), InpPerdaMaxDia,
                           g_risco.Travado() ? "  ** TRAVADO ATE AMANHA **" : "");
   if(q > 0) x += StringFormat("Posicao: %s %s  |  %s\n", g_pos.ativo, g_pos.dir > 0 ? "comprada" : "vendida",
                               risco <= 0 ? "protegida, sem risco no stop" : StringFormat("risco no stop %.2f", risco));
   for(int i = 0; i < ArraySize(g_slots); i++)
      x += StringFormat("%-10s  var %+.2f%% (min %.2f%%)  %s\n", g_slots[i].ativo, g_slots[i].variacao, g_slots[i].varMin, g_slots[i].estado);
   Comment(x);
}

//+------------------------------------------------------------------+
//| OnTester composto da casa (copiado literal do FALCON v6)      |
//+------------------------------------------------------------------+
bool IsFiniteMQL5(double x){
   if(x != x) return false;
   const double LIM = 1e290;
   if(x > LIM || x < -LIM) return false;
   return true;
}

//+------------------------------------------------------------------+
//| Custom optimization criterion                                    |
//+------------------------------------------------------------------+
double OnTester() {
   double lucro        = TesterStatistics(STAT_PROFIT);
   double recovery     = TesterStatistics(STAT_RECOVERY_FACTOR);
   double dd_abs       = TesterStatistics(STAT_BALANCE_DD);
   double balac_min    = TesterStatistics(STAT_BALANCEMIN);
   double equity_min   = TesterStatistics(STAT_EQUITYMIN);
   double gains        = TesterStatistics(STAT_PROFIT_TRADES);
   double loss         = TesterStatistics(STAT_LOSS_TRADES);
   double cgains       = TesterStatistics(STAT_PROFITTRADES_AVGCON);
   double closs        = TesterStatistics(STAT_LOSSTRADES_AVGCON);
   double trades       = TesterStatistics(STAT_TRADES);
   double gainFac      = TesterStatistics(STAT_PROFIT_FACTOR);
   double sharpeRatio  = TesterStatistics(STAT_SHARPE_RATIO);
   double avgGainValue = (gains > 0) ? TesterStatistics(STAT_GROSS_PROFIT) / gains : 0.0;

   if(!IsFiniteMQL5(lucro))      lucro          = 0.0;
   if(!IsFiniteMQL5(recovery))   recovery       = 0.0;
   if(!IsFiniteMQL5(dd_abs))     dd_abs         = 0.0;
   if(!IsFiniteMQL5(gains))      gains          = 0.0;
   if(!IsFiniteMQL5(loss))       loss           = 0.0;
   if(!IsFiniteMQL5(cgains))     cgains         = 0.0;
   if(!IsFiniteMQL5(closs))      closs          = 0.0;
   if(!IsFiniteMQL5(trades))     trades         = 0.0;
   if(!IsFiniteMQL5(balac_min))  balac_min      = 0.0;
   if(!IsFiniteMQL5(gainFac))    gainFac        = 0.0;

   double winRate = (trades > 0) ? (gains / trades) * 100.0 : 0.0;
   double lossRate = (trades > 0) ? (loss / trades) * 100.0 : 0.0;
   double cgainVScloss = (closs > 0) ? (cgains / 2*closs) * 100.0 : 0.0;
   double sharpe = sharpeRatio < 0.15 ? (MathAbs(sharpeRatio) - 0.15) * 100 : sharpeRatio >= 10 ? MathAbs(sharpeRatio+1) * -100 : 10000 * (sharpeRatio + 1);

   if(dd_abs < 0) dd_abs = 0;
   if(loss < 0) loss = 0;

   double score = (lucro         * 10000)          +
                  (recovery      * 100)            -
                  (dd_abs        * 10000)          -
                  (balac_min     * 100)            -
                  (equity_min    * 100)            -
                  (closs         * 1)              -
                  (loss          * 1)              +
                  (gainFac       * 1000)           +
                  (avgGainValue  * 10)             +
                  (cgainVScloss  * 1)              +
                  (winRate       * 1)              +
                  (trades        * 1)              +
                  sharpe;

   return score;
}
//+------------------------------------------------------------------+
