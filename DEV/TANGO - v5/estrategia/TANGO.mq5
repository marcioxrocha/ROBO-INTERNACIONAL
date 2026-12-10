//+------------------------------------------------------------------+
//|                                                        TANGO.mq5 |
//|  TANGO v2 - OTR + JUST: retangulo de topos/fundos da sessao      |
//|  anterior, confluencia com as variacoes JUST, rompimento falso   |
//|  (piscina de liquidez), estrutura de ondas 1-2-3 e gatilho de    |
//|  candle na extremidade. Lote pelo risco financeiro fixo,         |
//|  ordem olheiro + medio consciente, parcial que zera o risco e    |
//|  amostragem estatistica em blocos de N trades.                   |
//|                                                                  |
//|  Leitura literal do roteiro (termos ambiguos viraram inputs):    |
//|  - OTR: maxima/minima das ultimas InpOTRDias sessoes, medidas    |
//|    em barras M5 do horario regular (sem leilao/barra das 19h).   |
//|  - Zona vendedora = faixa InpZonaPct% abaixo do topo; zona       |
//|    compradora = faixa InpZonaPct% acima do fundo.                |
//|  - Meio do caminho = faixa central InpMeioPct% do retangulo:     |
//|    preco ali => sinal ignorado. Venda so acima dela, compra so   |
//|    abaixo dela.                                                  |
//|  - JUST: ref = fechamento anterior (ou abertura) e linhas        |
//|    +-0,40/0,60/1,00%. Confluencia = topo OTR ou pico testado a   |
//|    ate InpJustTolPts de uma linha do mesmo lado.                 |
//|  - Rompimento falso = maxima acima do topo (minima abaixo do     |
//|    fundo) sem fechamento alem de InpRompVerdPts. Fechamento      |
//|    alem disso = rompimento verdadeiro => lado bloqueado no dia.  |
//|  - Filtro de amplitude (a partir da tentativa                    |
//|    InpAmplitudeAPartir): candle do rompimento menor que o da     |
//|    tentativa anterior E com sombra contraria >= InpPavioMinPct%  |
//|    do range ou vela contraria.                                   |
//|  - Onda 1 = reacao a partir do pico; Onda 2 = correcao que NAO   |
//|    pode passar do pico (se passar, o pico vira nova origem);     |
//|    Onda 3 = gatilho Downbar/Upbar (ou estrela cadente/martelo).  |
//|  - Entrada a mercado (m_trade): a BASE recusa ordens stop com SL |
//|    normal, entao o v2 nao usa novaCompraStop/novaVendaStop.      |
//|  - Contratos = floor(risco / (stop pts x 0,20)); 0 => nao opera. |
//|  - Parcial: o MT5 nao move o preco medio ao realizar parcial, o  |
//|    robo move o SL. Modo 1 (padrao) = SL no "preco medio do       |
//|    Profit" (onde a perda do restante = ganho realizado): risco   |
//|    financeiro zero. Modo 0 = SL no preco medio + offset.         |
//|  - Amostragem: 1 trade = ciclo zerado->zerado (parciais somam no |
//|    mesmo trade), liquido de InpCustoPorTrade por contrato.       |
//|    Contador persistido em variaveis globais (fora do tester).    |
//|    O EA nao consegue impedir edicao de parametros: ele detecta   |
//|    (hash dos inputs) e avisa; recusa iniciar so com              |
//|    InpTravaParametros=true.                                      |
//|                                                                  |
//|  v5 (12/11/2026): trailing do TANGO v3 removido; no lugar, o     |
//|  trailing stop do QUEN v37 copiado sem alteracao (struct         |
//|  PosicaoInfo, g_posicoes, ApplyTrailingStop e o registro de      |
//|  posicoes por ticket no OnTradeTransaction/OnInit).              |
//+------------------------------------------------------------------+
#property copyright "Expert Developer"
#property version   "5.2026.11.12"
#property description "TANGO v5 - TANGO v3 com o trailing stop do QUEN v37 (copia exata)"
#property strict

#include "./../BASE/base.bot.mqh"

//=============================================================================
input group "--- Gestao Financeira ---"
//=============================================================================
input double            InpMaxFinancialRisk       = 100.0; // Risco financeiro maximo por operacao (R$)
input double            InpMinPayoffRatio         = 2.0;   // Relacao risco x retorno minima (2 = 2:1)
input int               InpSampleTradeCount       = 40;    // Tamanho do bloco de amostragem (trades)
input double            InpValorPonto             = 0.20;  // R$ por ponto por contrato (100 pts = R$20)
input int               InpMaxContratos           = 10;    // Teto de contratos por operacao (seguranca da conta)
input bool              InpCustoNoRisco           = true;  // Soma o custo por contrato no risco do dimensionamento
input bool              InpExpandeAlvo            = true;  // Expande o alvo ate a origem (fundo/topo oposto do OTR)
input double            InpPayoffExpandido        = 3.0;   // So expande se a origem estiver a >= X R
input double            InpPayoffMax              = 4.0;   // Alvo expandido maximo (em R)

//=============================================================================
input group "--- Execucao de Lotes ---"
//=============================================================================
input bool              InpUseScoutOrder          = true;  // Ordem olheiro fracionada
input double            InpScoutLotRatio          = 33.0;  // % do lote total na ordem olheiro
input int               InpMaxAdicoes             = 2;     // Adicoes do medio consciente (0..3)
input double            InpAdicao1Pct             = 33.0;  // Nivel da 1a adicao (% da distancia entrada->SL)
input double            InpAdicao2Pct             = 66.0;  // Nivel da 2a adicao
input double            InpAdicao3Pct             = 85.0;  // Nivel da 3a adicao
input bool              InpEnablePartials         = true;  // Saidas parciais para eliminar o risco
input double            InpParcialPts             = 100.0; // Lucro (pts sobre o preco medio) que dispara a parcial
input double            InpParcialPct             = 50.0;  // % dos contratos realizados na parcial
input int               InpModoRiscoZero          = 1;     // SL apos parcial: 0=preco medio+offset, 1=BE financeiro (preco medio do Profit)
input double            InpBEOffsetPts            = 10.0;  // Offset do modo 0 (e da posicao de 1 contrato)

//=============================================================================
input group "PARÂMETROS DE TRAILING STOP"
//=============================================================================
input bool   InpTrailingStop       = true;   // Ativar Trailing Stop automático


//=============================================================================
input group "--- Configuracao do JUST ---"
//=============================================================================
input double            InpJustVar1               = 0.40;  // Variacao primaria (%)
input double            InpJustVar2               = 0.60;  // Variacao secundaria (%)
input double            InpJustVar3               = 1.00;  // Variacao de exaustao (%)
input bool              InpUsaJust                = true;  // Exige confluencia OTR x JUST
input int               InpJustRef                = 0;     // Referencia: 0=fechamento anterior, 1=abertura do dia
input double            InpJustTolPts             = 150.0; // Tolerancia da confluencia (pts)

//=============================================================================
input group "--- Mapeamento OTR (Onde) ---"
//=============================================================================
input int               InpOTRDias                = 1;     // Sessoes anteriores que formam o retangulo
input double            InpZonaPct                = 25.0;  // Largura das zonas compradora/vendedora (% do retangulo)
input double            InpMeioPct                = 40.0;  // Faixa central bloqueada (% do retangulo)
input ENUM_TIMES        InpSessaoInicio           = TIME_0900; // Inicio do pregao regular (para o OTR/JUST)
input ENUM_TIMES        InpSessaoTermino          = TIME_1800; // Fim do pregao regular (exclusivo)
input double            InpBarraMaxPts            = 2500;  // Barra M5 com range maior = quote podre, descartada

//=============================================================================
input group "--- Liquidez e Rompimentos Falsos ---"
//=============================================================================
input double            InpRompVerdPts            = 100.0; // Fechamento alem do extremo + X pts = rompimento verdadeiro
input int               InpMinFalsos              = 1;     // Rompimentos falsos minimos para operar a extremidade
input int               InpMaxFalsos              = 3;     // Rompimentos falsos maximos (acima disso a extremidade e ignorada)
input int               InpAmplitudeAPartir       = 3;     // Filtro de amplitude a partir desta tentativa (0 = desliga)
input double            InpPavioMinPct            = 40.0;  // Sombra contraria minima (% do range) no filtro de amplitude

//=============================================================================
input group "--- Ondas e Gatilhos ---"
//=============================================================================
input ENUM_TIMEFRAMES   InpTimeFrame              = PERIOD_M5; // Tempo grafico operacional
input double            InpOnda1MinPts            = 60.0;  // Tamanho minimo da Onda 1 (pts)
input double            InpOnda2RetMin            = 20.0;  // Retracao minima da Onda 2 (% da Onda 1)
input int               InpOndaMaxBarras          = 24;    // Validade do setup apos o teste da extremidade (velas)
input bool              InpUsaPadroes             = true;  // Aceita estrela cadente/martelo como gatilho da Onda 3
input double            InpPavioPadrao            = 2.0;   // Sombra >= X corpos (estrela cadente/martelo)
input bool              InpGatilhoNaZona          = true;  // Topo da Onda 2 (fundo) precisa estar na zona
input int               InpSLModo                 = 0;     // SL: 0=alem da Onda 2, 1=alem do pico (origem da Onda 1)
input double            InpSLOffsetPts            = 10.0;  // Margem alem do extremo do SL (pts)
input double            InpSLMinPts               = 50.0;  // Stop minimo (pts); menor e alargado

//=============================================================================
input group "--- Horarios de Negociacao (B3) ---"
//=============================================================================
input ENUM_TIMES        manha_inicio              = TIME_0915; // Manha: inicio das entradas (TIME_NONE desliga)
input ENUM_TIMES        manha_termino             = TIME_1130; // Manha: limite para novas entradas
input ENUM_TIMES        tarde_inicio              = TIME_1330; // Tarde: inicio das entradas (TIME_NONE desliga)
input ENUM_TIMES        tarde_termino             = TIME_1630; // Tarde: limite para novas entradas
input ENUM_TIMES        termino                   = TIME_1730; // Fechamento forcado (day trade)

//=============================================================================
input group "--- Slippage ---"
//=============================================================================
input double                     InpSlippage                            = 10;
input double                     InpSlippageMin                         = 0;
input bool                       slippage_rand                          = false;
input bool                       a_cada                                 = false;
input int                        a_cada_ordens                          = 3;
input int                        perde_tantas_ordens                    = 1;
input bool                       isbacktest                             = false;

//=============================================================================
input group "--- Geral ---"
//=============================================================================
input ulong             InpMagicNumber            = 2005;  // Identificador unico do robo
input string            InpOrderComment           = "TANGO_v5";
input string            nmAtivo                   = "";    // Ativo ("" = simbolo do grafico)
input bool              InpTravaParametros        = false; // Recusa iniciar se os parametros mudarem no meio do bloco
input bool              InpReiniciaAmostra        = false; // Zera o bloco de amostragem atual ao iniciar

//=============================================================================
input group "--- Otimizacao (OnTester) ---"
//=============================================================================
input double            InpCustoPorTrade          = 0.51;  // Custo real por contrato (R$)
input int               InpMinTradesOtim          = 30;    // Minimo de trades para o passe valer
input int               InpCriterioOtim           = 0;     // OnTester: 0=score composto (v1, lucro liquido), 1=lucro liquido puro

//--- estado de uma extremidade. Tudo e calculado no espaco "topo": para o fundo
//--- os precos sao espelhados (p -> -p), entao fundo vira topo, Upbar vira
//--- Downbar e martelo vira estrela cadente; a mesma rotina serve os dois lados.
struct Extremidade {
   int      estado;      // 0 aguardando teste, 1 onda 1, 2 onda 2
   bool     rompido;     // rompimento verdadeiro hoje: lado bloqueado
   int      falsos;      // rompimentos falsos contados hoje
   double   rangeUlt;    // range do candle da ultima tentativa
   bool     amplitudeOk; // filtro de amplitude da ultima tentativa
   double   pico;        // origem da Onda 1 (pico testado)
   double   fimOnda1;    // extremo da Onda 1
   double   extOnda2;    // extremo da Onda 2
   int      barras;      // idade do setup (velas)
};

struct Barra { double o, h, l, c; };

//--- operacao em andamento
struct Plano {
   int      dir;         // +1 compra, -1 venda, 0 nada
   double   entrada;     // preco da ordem olheiro
   double   sl;
   double   tp;
   int      alvoTotal;   // contratos planejados (risco cheio)
   int      adicoes;     // adicoes executadas
   double   niveis[3];   // precos das adicoes
   bool     parcial;     // parcial ja executada
   bool     trailOn;     // trailing ligado
   datetime trailBarra;  // ultima vela avaliada pelo trailing
};

//--- amostragem
struct Amostra {
   int      n;
   int      ganhos;
   int      perdas;
   double   somaLucros;
   double   somaPerdas;
   double   ciclo;       // resultado do ciclo em aberto
   double   cicloVol;    // contratos negociados no ciclo
   bool     saida;       // houve saida no ciclo: fecha o trade quando zerar
};

//--- Estrutura que representa cada item do array de controle
struct PosicaoInfo
  {
   ulong    ticket;   // ticket da posição
   double   preco;    // Bid (se BUY) ou Ask (se SELL) NO MOMENTO DA ABERTURA
   long     tipo;     // tipo da posição (POSITION_TYPE_BUY / POSITION_TYPE_SELL)
   double   profit;
   double   sl;
   double   openSL;
   double   distSL;
   double   step;
   double   ultmTP;
   double   ultmMax;
  };
 
//--- Array global que guarda as posições monitoradas
PosicaoInfo g_posicoes[];

int        maximo_abertos;      // QUEN v37 (usados pelo OnTradeTransaction/RemoverPosicoesFechadas copiados)
datetime   ultimo_aberto;

double       g_contratosTeste = 0;   // contratos negociados no teste (custo no OnTester)

BaseBot     *m_bot;
Extremidade  g_top, g_fun;
Plano        g_plano;
Amostra      g_am;

datetime     g_dia        = 0;     // dia do mapeamento atual
bool         g_mapaOk     = false;
double       g_otrTopo    = 0, g_otrFundo = 0;
double       g_refJust    = 0;
double       g_justAlta[3], g_justBaixa[3];
double       g_hash       = 0;

string       GV(string k) { return "TANGO2_" + (string)InpMagicNumber + "_" + k; }
bool         Tester()     { return MQLInfoInteger(MQL_TESTER) || MQLInfoInteger(MQL_OPTIMIZATION); }

//+------------------------------------------------------------------+
int OnInit() {
   if(InpMaxFinancialRisk <= 0 || InpMinPayoffRatio <= 0 || InpValorPonto <= 0 || InpSampleTradeCount < 1 ||
      InpOTRDias < 1 || InpMaxAdicoes < 0 || InpMaxAdicoes > 3 || InpZonaPct <= 0 || InpMeioPct < 0 ||
      InpZonaPct * 2 + InpMeioPct > 100 || InpMaxContratos < 1)
      return(INIT_PARAMETERS_INCORRECT);

   ArrayResize(g_posicoes, 0);

   m_bot = new BaseBot(nmAtivo, InpTimeFrame, InpMagicNumber);

   m_bot.setBacktest(isbacktest, InpSlippage, InpSlippageMin, slippage_rand, a_cada, a_cada_ordens, perde_tantas_ordens);

   if(m_bot.m_nomeAtivo_original == "WIN") {
      if(!m_bot.AtualizaAtivoWINGrafico(true)) return(INIT_FAILED);
      if(!MQLInfoInteger(MQL_TESTER)) EventSetTimer(60);
   }

   m_bot.configuraContratos(1);
   m_bot.m_trade.SetExpertMagicNumber(InpMagicNumber);
   m_bot.m_trade.SetTypeFilling(ORDER_FILLING_RETURN);
   m_bot.m_trade.SetMarginMode();
   m_bot.m_trade.SetAsyncMode(false);
   m_bot.m_trade.SetDeviationInPoints((ulong)InpSlippage);

   ResetaDia();
   ZeroMemory(g_plano);

   AtualizarArrayPosicoes();

   if(!IniciaAmostra()) return(INIT_FAILED);

   PrintFormat("[%s] - TANGO v5 iniciado em %s %s | conta %s | risco R$%.2f | bloco %d/%d",
               (string)InpMagicNumber, m_bot.m_nomeAtivo, EnumToString(InpTimeFrame),
               AccountInfoInteger(ACCOUNT_MARGIN_MODE) == ACCOUNT_MARGIN_MODE_RETAIL_HEDGING ? "hedging" : "netting",
               InpMaxFinancialRisk, g_am.n, InpSampleTradeCount);
   return(INIT_SUCCEEDED);
}

void OnDeinit(const int reason) {
   EventKillTimer();
   ArrayFree(g_posicoes);
   FechaCicloSeZerado();
   SalvaAmostra();
   ObjectsDeleteAll(0, "TANGO2_");
   if(CheckPointer(m_bot) == POINTER_DYNAMIC) delete m_bot;
}

//+------------------------------------------------------------------+
//| Timer: troca do contrato WIN mesmo sem tick                       |
//+------------------------------------------------------------------+
void OnTimer() {
   if(m_bot.m_nomeAtivo_original == "WIN") m_bot.AtualizaAtivoWINGrafico();
}

//+------------------------------------------------------------------+
//| Utilitarios                                                       |
//+------------------------------------------------------------------+
datetime InicioDoDia(datetime t) { return t - (t % 86400); }

int MinutoDoDia(datetime t) { return (int)((t % 86400) / 60); }

//--- horario ENUM_TIMES no dia do servidor (retornaData da BASE so da a hora; a data vem do TimeCurrent)
datetime Hoje(ENUM_TIMES hora) {
   if(hora == TIME_NONE) return 0;
   return InicioDoDia(TimeCurrent()) + MinutoDoDia(retornaData(hora)) * 60;
}

//--- janela de entradas; TIME_NONE no inicio ou no termino desliga a janela
bool NaJanela(datetime agora, ENUM_TIMES ini, ENUM_TIMES fim) {
   if(ini == TIME_NONE || fim == TIME_NONE) return false;
   return agora >= Hoje(ini) && agora <= Hoje(fim);
}

bool NaSessao(datetime t) {
   int m = MinutoDoDia(t);
   return m >= MinutoDoDia(retornaData(InpSessaoInicio)) && m < MinutoDoDia(retornaData(InpSessaoTermino));
}

bool BarraSana(const MqlRates &r) {
   return r.low > 0 && r.high >= r.low && r.open > 0 && r.close > 0 &&
          r.high - r.low <= InpBarraMaxPts && r.open <= r.high && r.open >= r.low && r.close <= r.high && r.close >= r.low;
}

double Norm(double p) { return m_bot.normaliza(p); }

//--- barra no espaco do lado: dir -1 (topo/venda) = real; dir +1 (fundo/compra) = espelhada
Barra Lado(const MqlRates &r, int dir) {
   Barra b;
   if(dir < 0) { b.o = r.open;  b.h = r.high;  b.l = r.low;   b.c = r.close; }
   else        { b.o = -r.open; b.h = -r.low;  b.l = -r.high; b.c = -r.close; }
   return b;
}

double Real(double p, int dir) { return dir < 0 ? p : -p; }

//--- posicao agregada do robo (netting = 1 posicao; hedging = soma)
bool PosicaoAtual(int &dir, double &vol, double &medio) {
   dir = 0; vol = 0; medio = 0;
   double soma = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--) {
      ulong t = PositionGetTicket(i);
      if(t == 0 || !PositionSelectByTicket(t)) continue;
      if(PositionGetInteger(POSITION_MAGIC) != (long)InpMagicNumber) continue;
      if(PositionGetString(POSITION_SYMBOL) != m_bot.m_nomeAtivo) continue;
      double v = PositionGetDouble(POSITION_VOLUME);
      dir   = PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY ? +1 : -1;
      vol  += v;
      soma += v * PositionGetDouble(POSITION_PRICE_OPEN);
   }
   if(vol <= 0) return false;
   medio = soma / vol;
   return true;
}

//--- aplica SL/TP em todas as posicoes do robo
void AplicaSLTP(double sl, double tp) {
   sl = Norm(sl); tp = Norm(tp);
   for(int i = PositionsTotal() - 1; i >= 0; i--) {
      ulong t = PositionGetTicket(i);
      if(t == 0 || !PositionSelectByTicket(t)) continue;
      if(PositionGetInteger(POSITION_MAGIC) != (long)InpMagicNumber) continue;
      if(PositionGetString(POSITION_SYMBOL) != m_bot.m_nomeAtivo) continue;
      if(MathAbs(PositionGetDouble(POSITION_SL) - sl) < m_bot.ticket() / 2 &&
         MathAbs(PositionGetDouble(POSITION_TP) - tp) < m_bot.ticket() / 2) continue;
      if(!m_bot.m_trade.PositionModify(t, sl, tp))
         PrintFormat("[%s] - [TANGO] falha ao ajustar SL/TP: retcode %d", (string)InpMagicNumber, m_bot.m_trade.ResultRetcode());
   }
}

//--- risco aberto em R$ (posicao inteira ate o SL do plano, com custo)
double RiscoAberto() {
   int d; double vol, medio;
   if(!PosicaoAtual(d, vol, medio) || g_plano.dir == 0) return 0;
   double dist = d > 0 ? medio - g_plano.sl : g_plano.sl - medio;
   return MathMax(0, dist) * InpValorPonto * vol + (InpCustoNoRisco ? InpCustoPorTrade * vol : 0);
}

double RiscoPorContrato(double distPts) {
   return distPts * InpValorPonto + (InpCustoNoRisco ? InpCustoPorTrade : 0);
}

//+------------------------------------------------------------------+
//| Modulo 1: mapeamento OTR + JUST (1x por dia, barras M5 sanas do   |
//| pregao regular; o quote podre do leilao nao entra no retangulo)   |
//+------------------------------------------------------------------+
void ResetaExtremidade(Extremidade &e) { ZeroMemory(e); e.amplitudeOk = true; }

void ResetaDia() {
   ResetaExtremidade(g_top);
   ResetaExtremidade(g_fun);
   g_mapaOk = false;
   g_refJust = 0;
}

bool MapeiaDia() {
   datetime hoje = InicioDoDia(TimeCurrent());
   MqlRates r[];
   ArraySetAsSeries(r, false);
   int n = CopyRates(m_bot.m_nomeAtivo, PERIOD_M5, hoje - 15 * 86400, hoje - 1, r);
   if(n <= 0) return false;

   double topo = 0, fundo = 0, fechAnt = 0;
   int dias = 0;
   datetime diaAtual = 0;
   for(int i = n - 1; i >= 0; i--) {               // do mais recente para tras
      if(!NaSessao(r[i].time) || !BarraSana(r[i])) continue;
      datetime d = InicioDoDia(r[i].time);
      if(d != diaAtual) {
         if(dias == InpOTRDias) break;
         diaAtual = d;
         dias++;
         if(dias == 1) fechAnt = r[i].close;         // ultima barra sana da sessao anterior
      }
      if(topo == 0 || r[i].high > topo)  topo  = r[i].high;
      if(fundo == 0 || r[i].low < fundo) fundo = r[i].low;
   }
   if(dias < InpOTRDias || topo <= fundo) return false;

   double ref = fechAnt;
   if(InpJustRef == 1) {                            // abertura: primeira barra sana de hoje no pregao
      ref = 0;
      MqlRates h[];
      int k = CopyRates(m_bot.m_nomeAtivo, PERIOD_M5, hoje, TimeCurrent(), h);
      for(int i = 0; i < k; i++)
         if(NaSessao(h[i].time) && BarraSana(h[i])) { ref = h[i].open; break; }
      if(ref <= 0) return false;                    // abertura ainda nao existe
   }

   g_otrTopo  = topo;
   g_otrFundo = fundo;
   g_refJust  = ref;
   double v[3];
   v[0] = InpJustVar1; v[1] = InpJustVar2; v[2] = InpJustVar3;
   for(int i = 0; i < 3; i++) {
      g_justAlta[i]  = Norm(ref * (1.0 + v[i] / 100.0));
      g_justBaixa[i] = Norm(ref * (1.0 - v[i] / 100.0));
   }
   g_mapaOk = true;
   PrintFormat("[%s] - [TANGO] OTR %d sessao(oes): topo %.0f fundo %.0f meio %.0f | JUST ref %.0f: +%.0f/+%.0f/+%.0f  -%.0f/-%.0f/-%.0f",
               (string)InpMagicNumber, InpOTRDias, topo, fundo, (topo + fundo) / 2, ref,
               g_justAlta[0], g_justAlta[1], g_justAlta[2], g_justBaixa[0], g_justBaixa[1], g_justBaixa[2]);
   DesenhaMapa();
   return true;
}

void Linha(string nome, double preco, color cor, ENUM_LINE_STYLE estilo) {
   if(Tester() && !MQLInfoInteger(MQL_VISUAL_MODE)) return;
   string n = "TANGO2_" + nome;
   if(ObjectFind(0, n) < 0) ObjectCreate(0, n, OBJ_HLINE, 0, 0, preco);
   ObjectSetDouble(0, n, OBJPROP_PRICE, preco);
   ObjectSetInteger(0, n, OBJPROP_COLOR, cor);
   ObjectSetInteger(0, n, OBJPROP_STYLE, estilo);
   ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
}

void DesenhaMapa() {
   double alt = g_otrTopo - g_otrFundo;
   Linha("OTR_TOPO",  g_otrTopo,  clrRed,   STYLE_SOLID);
   Linha("OTR_FUNDO", g_otrFundo, clrLime,  STYLE_SOLID);
   Linha("ZONA_V",    g_otrTopo  - alt * InpZonaPct / 100, clrRed,  STYLE_DOT);
   Linha("ZONA_C",    g_otrFundo + alt * InpZonaPct / 100, clrLime, STYLE_DOT);
   Linha("MEIO_SUP",  g_otrFundo + alt * (50 + InpMeioPct / 2) / 100, clrGray, STYLE_DASHDOT);
   Linha("MEIO_INF",  g_otrFundo + alt * (50 - InpMeioPct / 2) / 100, clrGray, STYLE_DASHDOT);
   for(int i = 0; i < 3; i++) {
      Linha("JUST_A" + (string)i, g_justAlta[i],  clrOrange,     STYLE_DASH);
      Linha("JUST_B" + (string)i, g_justBaixa[i], clrDodgerBlue, STYLE_DASH);
   }
}

//--- confluencia com o JUST no espaco do lado
bool ConfluenciaJust(double otrExtLado, double picoLado, int dir) {
   if(!InpUsaJust) return true;
   for(int i = 0; i < 3; i++) {
      double nivel = dir < 0 ? g_justAlta[i] : -g_justBaixa[i];
      if(MathAbs(otrExtLado - nivel) <= InpJustTolPts || MathAbs(picoLado - nivel) <= InpJustTolPts) return true;
   }
   return false;
}

//+------------------------------------------------------------------+
//| Padroes de candle (espaco "topo")                                 |
//+------------------------------------------------------------------+
//--- Downbar: Minima < Minima anterior e Maxima <= Maxima anterior (espelhado = Upbar literal)
bool Downbar(const Barra &b, const Barra &p) { return b.l < p.l && b.h <= p.h; }

//--- Estrela cadente: sombra superior >= X corpos e sombra inferior pequena (espelhado = martelo)
bool EstrelaCadente(const Barra &b) {
   double rng = b.h - b.l;
   if(rng <= 0) return false;
   double corpo = MathMax(MathAbs(b.c - b.o), rng * 0.05);
   double sup = b.h - MathMax(b.o, b.c);
   double inf = MathMin(b.o, b.c) - b.l;
   return sup >= InpPavioPadrao * corpo && inf <= corpo;
}

//+------------------------------------------------------------------+
//| Modulos 2 e 3: liquidez, rompimentos falsos e ondas.              |
//| Retorna true quando a Onda 3 dispara nesta vela fechada.          |
//+------------------------------------------------------------------+
bool ProcessaExtremidade(Extremidade &e, int dir, const MqlRates &r1, const MqlRates &r2, double &slLado) {
   if(e.rompido) return false;
   Barra b = Lado(r1, dir), p = Lado(r2, dir);
   double T   = dir < 0 ? g_otrTopo  : -g_otrFundo;   // extremidade no espaco do lado
   double B   = dir < 0 ? g_otrFundo : -g_otrTopo;
   double alt = T - B;
   double zonaIni = T - alt * InpZonaPct / 100;
   string lado = dir < 0 ? "TOPO" : "FUNDO";

   //--- rompimento verdadeiro: fechou alem da extremidade + margem
   if(b.c > T + InpRompVerdPts) {
      PrintFormat("[%s] - [TANGO] %s rompido de verdade (fech %.0f) - lado bloqueado hoje", (string)InpMagicNumber, lado, Real(b.c, dir));
      ResetaExtremidade(e);
      e.rompido = true;
      return false;
   }

   //--- nova tentativa de rompimento (a vela anterior nao estava alem do extremo)
   if(b.h > T && p.h <= T) {
      e.falsos++;
      double rng = b.h - b.l;
      if(InpAmplitudeAPartir > 0 && e.falsos >= InpAmplitudeAPartir) {
         double pavio = b.h - MathMax(b.o, b.c);
         e.amplitudeOk = rng < e.rangeUlt && (pavio >= rng * InpPavioMinPct / 100 || b.c < b.o);
      } else e.amplitudeOk = true;
      e.rangeUlt = rng;
      PrintFormat("[%s] - [TANGO] %s tentativa %d na piscina de liquidez (extremo %.0f, range %.0f, amplitude %s)",
                  (string)InpMagicNumber, lado, e.falsos, Real(b.h, dir), rng, e.amplitudeOk ? "ok" : "forte");
   }

   //--- teste da extremidade: o pico vira a origem da Onda 1. Se a Onda 2 passar do pico,
   //--- a correcao rompeu a origem e a estrutura recomeca a partir do novo pico.
   if(b.h >= zonaIni && (e.estado == 0 || b.h > e.pico)) {
      e.estado = 1; e.pico = b.h; e.fimOnda1 = b.l; e.extOnda2 = 0; e.barras = 0;
      return false;
   }
   if(e.estado == 0) return false;

   if(++e.barras > InpOndaMaxBarras) { e.estado = 0; return false; }

   if(e.estado == 1) {                              // Onda 1: reacao a partir do pico
      e.fimOnda1 = MathMin(e.fimOnda1, b.l);
      if(b.h > p.h && e.pico - e.fimOnda1 >= InpOnda1MinPts) { e.estado = 2; e.extOnda2 = b.h; }
      return false;
   }

   //--- Onda 2: correcao sem passar do pico
   if(b.l < e.fimOnda1) { e.estado = 1; e.fimOnda1 = b.l; return false; }   // Onda 1 se estendeu
   e.extOnda2 = MathMax(e.extOnda2, b.h);

   bool gatilho = Downbar(b, p) || (InpUsaPadroes && EstrelaCadente(b));
   if(!gatilho) return false;

   double onda1 = e.pico - e.fimOnda1;
   double ret   = onda1 > 0 ? (e.extOnda2 - e.fimOnda1) / onda1 * 100 : 0;
   double meioSup = B + alt * (50 + InpMeioPct / 2) / 100;
   string motivo = "";
   if(ret < InpOnda2RetMin)                                    motivo = StringFormat("retracao da Onda 2 %.0f%%", ret);
   else if(InpGatilhoNaZona && e.extOnda2 < zonaIni)           motivo = "Onda 2 fora da zona";
   else if(e.falsos < InpMinFalsos)                            motivo = StringFormat("%d rompimento(s) falso(s)", e.falsos);
   else if(e.falsos > InpMaxFalsos)                            motivo = StringFormat("%d tentativas (> maximo)", e.falsos);
   else if(!e.amplitudeOk)                                     motivo = "sem perda de forca no rompimento";
   else if(!ConfluenciaJust(T, e.pico, dir))                   motivo = "sem confluencia JUST";
   else if(b.c <= meioSup)                                     motivo = "preco no meio do caminho";

   PrintFormat("[%s] - [TANGO] %s gatilho Onda 3 (%s) pico %.0f onda1 %.0f onda2 %.0f ret %.0f%% falsos %d -> %s",
               (string)InpMagicNumber, lado, Downbar(b, p) ? (dir < 0 ? "Downbar" : "Upbar") : (dir < 0 ? "estrela cadente" : "martelo"),
               Real(e.pico, dir), Real(e.fimOnda1, dir), Real(e.extOnda2, dir), ret, e.falsos, motivo == "" ? "ENTRA" : "ignorado: " + motivo);
   if(motivo != "") return false;

   slLado = (InpSLModo == 1 ? e.pico : e.extOnda2) + InpSLOffsetPts;
   e.estado = 0;                                    // setup consumido
   return true;
}

//+------------------------------------------------------------------+
//| Modulos 4 e 5: dimensionamento, olheiro e entrada                 |
//+------------------------------------------------------------------+
void Entra(int dir, double slLado) {
   if(!m_bot.PrecoSano()) return;
   double entrada = dir > 0 ? m_bot.venda() : m_bot.compra();     // compra no ask, venda no bid
   double entLado = dir < 0 ? entrada : -entrada;
   double dist = slLado - entLado;
   if(dist < InpSLMinPts) { slLado = entLado + InpSLMinPts; dist = InpSLMinPts; }
   double sl = Norm(Real(slLado, dir));
   dist = MathAbs(entrada - sl);

   int total = (int)MathFloor(InpMaxFinancialRisk / RiscoPorContrato(dist));
   if(total > InpMaxContratos) total = InpMaxContratos;
   if(total < 1) {
      PrintFormat("[%s] - [TANGO] stop de %.0f pts custa R$%.2f/contrato > risco R$%.2f - nao opera",
                  (string)InpMagicNumber, dist, RiscoPorContrato(dist), InpMaxFinancialRisk);
      return;
   }

   //--- alvo: no minimo payoff x risco; expande ate a origem (extremo oposto do OTR) se couber 3:1+
   double payoff = InpMinPayoffRatio;
   double origemLado = dir < 0 ? g_otrFundo : -g_otrTopo;
   double espaco = entLado - origemLado;                           // distancia ate a origem
   if(InpExpandeAlvo && espaco >= InpPayoffExpandido * dist) payoff = MathMax(payoff, MathMin(espaco / dist, InpPayoffMax));
   double tp = Norm(Real(entLado - payoff * dist, dir));

   m_bot.cancelaTodasOrdens();

   int olheiro = total;
   if(InpUseScoutOrder && total > 1) olheiro = (int)MathMax(1, MathFloor(total * InpScoutLotRatio / 100.0));

   if(m_bot.pulaOrdem()) return;
   bool ok = dir > 0 ? m_bot.m_trade.Buy(olheiro, m_bot.m_nomeAtivo, 0, sl, tp, InpOrderComment + " olheiro")
                     : m_bot.m_trade.Sell(olheiro, m_bot.m_nomeAtivo, 0, sl, tp, InpOrderComment + " olheiro");
   uint rc = m_bot.m_trade.ResultRetcode();
   if(!ok || (rc != TRADE_RETCODE_DONE && rc != TRADE_RETCODE_PLACED)) {
      PrintFormat("[%s] - [TANGO] entrada recusada: retcode %d", (string)InpMagicNumber, rc);
      return;
   }

   ZeroMemory(g_plano);
   g_plano.dir       = dir;
   g_plano.entrada   = entrada;
   g_plano.sl        = sl;
   g_plano.tp        = tp;
   g_plano.alvoTotal = total;
   double niv[3];
   niv[0] = InpAdicao1Pct; niv[1] = InpAdicao2Pct; niv[2] = InpAdicao3Pct;
   for(int i = 0; i < 3; i++) g_plano.niveis[i] = Norm(entrada - dir * dist * niv[i] / 100.0);
   AplicaSLTP(sl, tp);

   PrintFormat("[%s] - [TANGO] %s olheiro %d de %d contratos @%.0f SL %.0f (%.0f pts = R$%.2f/contrato) TP %.0f (%.1f:1)",
               (string)InpMagicNumber, dir > 0 ? "COMPRA" : "VENDA", olheiro, total, entrada, sl, dist,
               RiscoPorContrato(dist), tp, payoff);
}

//--- medio consciente: adiciona nos niveis se a zona segurou (vela fechada rejeitou o nivel)
void MedioConsciente(const MqlRates &r1) {
   if(g_plano.dir == 0 || g_plano.parcial || g_plano.adicoes >= InpMaxAdicoes) return;
   int d; double vol, medio;
   if(!PosicaoAtual(d, vol, medio) || d != g_plano.dir) return;
   if(vol >= g_plano.alvoTotal) return;

   int dir = g_plano.dir;
   double nivel = g_plano.niveis[g_plano.adicoes];
   bool tocou    = dir > 0 ? r1.low <= nivel : r1.high >= nivel;
   bool segurou  = dir > 0 ? (r1.close > nivel && r1.close > r1.open) : (r1.close < nivel && r1.close < r1.open);
   bool viva     = dir > 0 ? r1.low > g_plano.sl : r1.high < g_plano.sl;
   if(!tocou || !segurou || !viva) return;
   if(!m_bot.PrecoSano()) return;

   double preco = dir > 0 ? m_bot.venda() : m_bot.compra();
   double dist  = dir > 0 ? preco - g_plano.sl : g_plano.sl - preco;
   if(dist <= 0) return;

   //--- trava: a soma de todos os lotes nao pode passar do risco financeiro maximo
   double folga = InpMaxFinancialRisk - RiscoAberto();
   int restantes = g_plano.alvoTotal - (int)vol;
   int niveisRest = InpMaxAdicoes - g_plano.adicoes;
   int q = (int)MathCeil((double)restantes / niveisRest);
   q = (int)MathMin(q, MathFloor(folga / RiscoPorContrato(dist)));
   q = (int)MathMin(q, InpMaxContratos - (int)vol);
   g_plano.adicoes++;                                // nivel consumido, executando ou nao
   if(q < 1) {
      PrintFormat("[%s] - [TANGO] adicao %d sem folga de risco (R$%.2f livres)", (string)InpMagicNumber, g_plano.adicoes, folga);
      return;
   }

   if(m_bot.pulaOrdem()) return;
   bool ok = dir > 0 ? m_bot.m_trade.Buy(q, m_bot.m_nomeAtivo, 0, g_plano.sl, g_plano.tp, InpOrderComment + " medio")
                     : m_bot.m_trade.Sell(q, m_bot.m_nomeAtivo, 0, g_plano.sl, g_plano.tp, InpOrderComment + " medio");
   if(!ok) { PrintFormat("[%s] - [TANGO] adicao recusada: retcode %d", (string)InpMagicNumber, m_bot.m_trade.ResultRetcode()); return; }
   AplicaSLTP(g_plano.sl, g_plano.tp);
   PrintFormat("[%s] - [TANGO] medio consciente %d: +%d @%.0f | risco aberto R$%.2f de R$%.2f",
               (string)InpMagicNumber, g_plano.adicoes, q, preco, RiscoAberto(), InpMaxFinancialRisk);
}

//--- parcial que zera o risco financeiro (por tick)
void GerenciaPosicao() {
   int d; double vol, medio;
   if(!PosicaoAtual(d, vol, medio)) {
      if(g_plano.dir != 0) ZeroMemory(g_plano);
      return;
   }
   if(g_plano.dir == 0) {                            // posicao sem plano (reinicio do EA): adota SL/TP atuais
      if(!PositionSelect(m_bot.m_nomeAtivo)) return;
      g_plano.dir = d; g_plano.entrada = medio;
      g_plano.sl = PositionGetDouble(POSITION_SL); g_plano.tp = PositionGetDouble(POSITION_TP);
      g_plano.alvoTotal = (int)vol; g_plano.adicoes = InpMaxAdicoes;
   }
   if(PositionSelect(m_bot.m_nomeAtivo)) {          // SL movido pelo trailing do QUEN v37 vira o SL do plano
      double slPos = PositionGetDouble(POSITION_SL);
      if(slPos > 0 && (d > 0 ? slPos > g_plano.sl : (g_plano.sl == 0 || slPos < g_plano.sl))) g_plano.sl = slPos;
   }
   if(!InpEnablePartials || g_plano.parcial) return;

   double saida = d > 0 ? m_bot.compra() : m_bot.venda();
   double lucro = d > 0 ? saida - medio : medio - saida;
   if(lucro < InpParcialPts) return;
   if(!m_bot.PrecoSano()) return;

   g_plano.parcial = true;
   double novoSL;
   if(vol >= 2) {
      int fecha = (int)MathMin(vol - 1, MathMax(1, MathFloor(vol * InpParcialPct / 100.0)));
      if(!FechaParcial(fecha)) { g_plano.parcial = false; return; }
      double resto = vol - fecha;
      double realizado = lucro * InpValorPonto * fecha - InpCustoPorTrade * vol;   // custo de todos os contratos do ciclo
      if(InpModoRiscoZero == 1)                      // "preco medio do Profit": perda do resto = ganho realizado
         novoSL = d > 0 ? medio - realizado / (resto * InpValorPonto) : medio + realizado / (resto * InpValorPonto);
      else
         novoSL = d > 0 ? medio + InpBEOffsetPts : medio - InpBEOffsetPts;
      PrintFormat("[%s] - [TANGO] parcial: %d de %.0f contratos a +%.0f pts (R$%.2f liquido)", (string)InpMagicNumber, fecha, vol, lucro, realizado);
   } else {
      novoSL = d > 0 ? medio + InpBEOffsetPts : medio - InpBEOffsetPts;   // 1 contrato: so breakeven
   }

   novoSL = Norm(novoSL);
   bool melhora = d > 0 ? novoSL > g_plano.sl : novoSL < g_plano.sl;
   bool valido  = d > 0 ? novoSL < m_bot.compra() - m_bot.ticket() : novoSL > m_bot.venda() + m_bot.ticket();
   if(melhora && valido) {
      PrintFormat("[%s] - [TANGO] risco zerado: SL %.0f -> %.0f", (string)InpMagicNumber, g_plano.sl, novoSL);
      g_plano.sl = novoSL;
      AplicaSLTP(g_plano.sl, g_plano.tp);
   }
}

bool FechaParcial(int qtd) {
   for(int i = PositionsTotal() - 1; i >= 0 && qtd > 0; i--) {
      ulong t = PositionGetTicket(i);
      if(t == 0 || !PositionSelectByTicket(t)) continue;
      if(PositionGetInteger(POSITION_MAGIC) != (long)InpMagicNumber) continue;
      if(PositionGetString(POSITION_SYMBOL) != m_bot.m_nomeAtivo) continue;
      double v = PositionGetDouble(POSITION_VOLUME);
      double f = MathMin(v, qtd);
      bool ok = f >= v ? m_bot.m_trade.PositionClose(t) : m_bot.m_trade.PositionClosePartial(t, f);
      if(!ok) { PrintFormat("[%s] - [TANGO] falha na parcial: retcode %d", (string)InpMagicNumber, m_bot.m_trade.ResultRetcode()); return false; }
      qtd -= (int)f;
   }
   return qtd == 0;
}

//+------------------------------------------------------------------+
void OnTick() {
   datetime agora = TimeCurrent();

   //--- virada do dia: novo mapa, extremidades zeradas
   datetime dia = InicioDoDia(agora);
   if(dia != g_dia) { g_dia = dia; ResetaDia(); }

   //--- fechamento compulsorio (day trade)
   if(termino != TIME_NONE && agora >= Hoje(termino)) {
      m_bot.cancelaTodasOrdens();
      if(m_bot.numPosicao() > 0) {
         MqlRates r[];
         if(CopyRates(m_bot.m_nomeAtivo, InpTimeFrame, 0, 1, r) == 1) m_bot.fechaTodasPosicoes(r[0]);
      }
      FechaCicloSeZerado();
      return;
   }

   FechaCicloSeZerado();
   ApplyTrailingStop(m_bot.m_nomeAtivo);
   GerenciaPosicao();

   if(!m_bot.novoCandle()) return;

   if(!g_mapaOk && !MapeiaDia()) return;

   MqlRates rt[];
   ArraySetAsSeries(rt, true);
   if(CopyRates(m_bot.m_nomeAtivo, InpTimeFrame, 0, 3, rt) != 3) return;
   if(!BarraSana(rt[1]) || !BarraSana(rt[2])) return;
   if(InicioDoDia(rt[1].time) != g_dia || !NaSessao(rt[1].time)) return;   // so velas do pregao de hoje

   MedioConsciente(rt[1]);

   //--- as extremidades sao acompanhadas o dia todo (contagem de rompimentos e ondas)
   double slV = 0, slC = 0;
   bool venda  = ProcessaExtremidade(g_top, -1, rt[1], rt[2], slV);
   bool compra = ProcessaExtremidade(g_fun, +1, rt[1], rt[2], slC);

   //--- entradas so dentro da janela da manha ou da tarde (posicao aberta segue sendo gerida fora delas)
   bool manha = NaJanela(agora, manha_inicio, manha_termino);
   bool tarde = NaJanela(agora, tarde_inicio, tarde_termino);
   if(!(manha || tarde) || m_bot.numPosicao() > 0) {
      if(venda || compra) PrintFormat("[%s] - [TANGO] gatilho ignorado: %s", (string)InpMagicNumber,
                                      m_bot.numPosicao() > 0 ? "ja ha posicao aberta" : "fora das janelas de entrada (manha/tarde)");
      return;
   }
   if(venda && compra) return;                       // sinais opostos na mesma vela: fica de fora
   if(venda)  Entra(-1, slV);
   if(compra) Entra(+1, slC);
}

//+------------------------------------------------------------------+
//| Modulo 5C: amostragem estatistica (1 trade = ciclo zerado->zerado)|
//+------------------------------------------------------------------+
double HashInputs() {
   string s = StringFormat("%.2f|%.2f|%d|%.2f|%d|%d|%.1f|%d|%.1f|%.1f|%.1f|%d|%.1f|%.1f|%d|%.1f|%.2f|%.2f|%.2f|%d|%d|%.1f|%d|%.1f|%.1f|%.1f|%d|%d|%d|%.1f|%d|%.1f|%.1f|%d|%d|%.1f|%d|%.1f|%.1f|%d-%d|%d-%d|%d",
                 InpMaxFinancialRisk, InpMinPayoffRatio, InpSampleTradeCount, InpValorPonto, InpMaxContratos, (int)InpExpandeAlvo,
                 InpPayoffMax, (int)InpUseScoutOrder, InpScoutLotRatio, InpAdicao1Pct, InpAdicao2Pct, InpMaxAdicoes,
                 InpParcialPts, InpParcialPct, InpModoRiscoZero, InpBEOffsetPts, InpJustVar1, InpJustVar2, InpJustVar3,
                 (int)InpUsaJust, InpJustRef, InpJustTolPts, InpOTRDias, InpZonaPct, InpMeioPct, InpRompVerdPts,
                 InpMinFalsos, InpMaxFalsos, InpAmplitudeAPartir, InpPavioMinPct, (int)InpTimeFrame, InpOnda1MinPts,
                 InpOnda2RetMin, InpOndaMaxBarras, (int)InpUsaPadroes, InpPavioPadrao, InpSLModo, InpSLOffsetPts, InpSLMinPts,
                 (int)manha_inicio, (int)manha_termino, (int)tarde_inicio, (int)tarde_termino,
                 (int)InpTrailingStop);
   ulong h = 5381;
   for(int i = 0; i < StringLen(s); i++) h = (h * 33 + StringGetCharacter(s, i)) % 4294967291;
   return (double)h;
}

bool IniciaAmostra() {
   ZeroMemory(g_am);
   g_hash = HashInputs();
   if(Tester()) return true;                         // no tester cada passe comeca do zero

   if(InpReiniciaAmostra) { SalvaAmostra(); return true; }
   if(GlobalVariableCheck(GV("n"))) {
      g_am.n          = (int)GlobalVariableGet(GV("n"));
      g_am.ganhos     = (int)GlobalVariableGet(GV("g"));
      g_am.perdas     = (int)GlobalVariableGet(GV("p"));
      g_am.somaLucros = GlobalVariableGet(GV("sl"));
      g_am.somaPerdas = GlobalVariableGet(GV("sp"));
      double h = GlobalVariableGet(GV("hash"));
      if(g_am.n > 0 && h != g_hash) {
         PrintFormat("[%s] - [TANGO] ATENCAO: parametros alterados no meio do bloco (%d/%d trades). O bloco so pode ser avaliado inteiro.",
                     (string)InpMagicNumber, g_am.n, InpSampleTradeCount);
         if(InpTravaParametros) {
            Alert("TANGO v2: parametros alterados no meio do bloco de amostragem - EA nao iniciado (InpTravaParametros)");
            return false;
         }
      }
   }
   SalvaAmostra();
   return true;
}

void SalvaAmostra() {
   if(Tester()) return;
   GlobalVariableSet(GV("n"),    g_am.n);
   GlobalVariableSet(GV("g"),    g_am.ganhos);
   GlobalVariableSet(GV("p"),    g_am.perdas);
   GlobalVariableSet(GV("sl"),   g_am.somaLucros);
   GlobalVariableSet(GV("sp"),   g_am.somaPerdas);
   GlobalVariableSet(GV("hash"), g_hash);
}

void OnTradeTransaction(const MqlTradeTransaction &trans, const MqlTradeRequest &request, const MqlTradeResult &result) {
   //--- amostragem do TANGO (sem return, para nao pular o bloco do QUEN v37 abaixo)
   if(trans.type == TRADE_TRANSACTION_DEAL_ADD && HistoryDealSelect(trans.deal) &&
      HistoryDealGetInteger(trans.deal, DEAL_MAGIC) == (long)InpMagicNumber &&
      HistoryDealGetString(trans.deal, DEAL_SYMBOL) == m_bot.m_nomeAtivo) {
      double vol = HistoryDealGetDouble(trans.deal, DEAL_VOLUME);
      g_am.ciclo += HistoryDealGetDouble(trans.deal, DEAL_PROFIT) + HistoryDealGetDouble(trans.deal, DEAL_COMMISSION) +
                    HistoryDealGetDouble(trans.deal, DEAL_SWAP);
      long entry = HistoryDealGetInteger(trans.deal, DEAL_ENTRY);
      if(entry == DEAL_ENTRY_IN) { g_am.cicloVol += vol; g_contratosTeste += vol; }   // custo por contrato negociado (entrada)
      if(entry == DEAL_ENTRY_OUT || entry == DEAL_ENTRY_INOUT || entry == DEAL_ENTRY_OUT_BY) g_am.saida = true;
   }

   //--- QUEN v37 (OnTradeTransaction copiado sem alteracao): registra/remove os tickets do trailing stop
   if(trans.type == TRADE_TRANSACTION_DEAL_ADD){

      if(!HistoryDealSelect(trans.deal))
         return;

      long entrada = HistoryDealGetInteger(trans.deal, DEAL_ENTRY);

      if(entrada == DEAL_ENTRY_IN) {
         if(!VerificaNaAberturaPertenceAoBot(trans.deal)){
            return;
         }

         ultimo_aberto = TimeCurrent();
         maximo_abertos++;
         // posição aberta -> captura o preço e adiciona ao array
         AdicionarPosicaoAbertaPorDeal(trans.deal);
      } else {
         if(entrada == DEAL_ENTRY_OUT || entrada == DEAL_ENTRY_OUT_BY) {
            // posição fechada (total ou parcialmente) -> remove do array
            // qualquer ticket que não exista mais como posição aberta
            RemoverPosicoesFechadas();
         }
      }
    }
}

//--- o trade so fecha quando o robo zerou. Nao decide dentro do OnTradeTransaction: com varias
//--- posicoes (hedging) o SL fecha todas de uma vez e os eventos chegam depois, partindo o ciclo.
void FechaCicloSeZerado() {
   if(!g_am.saida) return;
   int d; double v, m;
   if(PosicaoAtual(d, v, m)) return;                 // parcial: o trade continua
   g_am.saida = false;

   double liquido = g_am.ciclo - InpCustoPorTrade * g_am.cicloVol;
   g_am.n++;
   if(liquido > 0) { g_am.ganhos++; g_am.somaLucros += liquido; }
   else            { g_am.perdas++; g_am.somaPerdas += -liquido; }
   PrintFormat("[%s] - [TANGO] trade %d/%d do bloco: R$%.2f liquido (%.0f contratos)",
               (string)InpMagicNumber, g_am.n, InpSampleTradeCount, liquido, g_am.cicloVol);
   g_am.ciclo = 0; g_am.cicloVol = 0;

   if(g_am.n >= InpSampleTradeCount) FechaBloco();
   SalvaAmostra();
}

void FechaBloco() {
   double mediaLucro = g_am.ganhos > 0 ? g_am.somaLucros / g_am.ganhos : 0;
   double mediaPerda = g_am.perdas > 0 ? g_am.somaPerdas / g_am.perdas : 0;
   double acerto     = g_am.n > 0 ? (double)g_am.ganhos / g_am.n : 0;
   double expect     = acerto * mediaLucro - (1 - acerto) * mediaPerda;
   string txt = StringFormat("[%s] - [TANGO] BLOCO DE %d TRADES: acerto %.1f%% | media de lucro R$%.2f | media de prejuizo R$%.2f | payoff %.2f | expectativa R$%.2f/trade | resultado R$%.2f",
                             (string)InpMagicNumber, g_am.n, acerto * 100, mediaLucro, mediaPerda,
                             mediaPerda > 0 ? mediaLucro / mediaPerda : 0, expect, g_am.somaLucros - g_am.somaPerdas);
   Print(txt);

   int f = FileOpen("TANGO_v2_" + (string)InpMagicNumber + "_blocos.csv", FILE_READ | FILE_WRITE | FILE_CSV | FILE_ANSI, ';');
   if(f != INVALID_HANDLE) {
      if(FileSize(f) == 0) FileWrite(f, "fim", "trades", "ganhos", "perdas", "media_lucro", "media_prejuizo", "expectativa", "resultado");
      FileSeek(f, 0, SEEK_END);
      FileWrite(f, TimeToString(TimeCurrent()), g_am.n, g_am.ganhos, g_am.perdas,
                DoubleToString(mediaLucro, 2), DoubleToString(mediaPerda, 2), DoubleToString(expect, 2),
                DoubleToString(g_am.somaLucros - g_am.somaPerdas, 2));
      FileClose(f);
   }

   ZeroMemory(g_am);
   g_hash = HashInputs();                            // novo bloco: parametros podem ser revistos agora
}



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

void ApplyTrailingStop(string symbol)
{
   if(!InpTrailingStop) return;
   if(!m_bot.PrecoSano(symbol)) return; // feed corrompido -> nao move SL

   double point = SymbolInfoDouble(symbol, SYMBOL_POINT);

   for(int i = PositionsTotal() - 1; i >= 0; i--) {
      ulong ticket = PositionGetTicket(i);
      if(!PositionSelectByTicket(ticket))              continue;
      if(PositionGetInteger(POSITION_MAGIC) != m_bot.m_magic_number) continue;
      if(PositionGetString(POSITION_SYMBOL) != symbol) continue;

      double openPrice = PositionGetDouble(POSITION_PRICE_OPEN);
      double currentPrice = PositionGetDouble(POSITION_PRICE_CURRENT);
      double currentSL = PositionGetDouble(POSITION_SL);
      double currentTP = PositionGetDouble(POSITION_TP);
      double bid       = SymbolInfoDouble(symbol, SYMBOL_BID);
      double ask       = SymbolInfoDouble(symbol, SYMBOL_ASK);
      long   posType   = PositionGetInteger(POSITION_TYPE);

      if(currentTP == 0) continue;

      double tpDist  = 0;
      double profit  = 0;
      double newSL   = 0;
      double ultmTp  = -1;
      
      int idx = BuscarIndicePorTicket(ticket);
      if(idx < 0){
         continue;
      }
      
      if(posType == POSITION_TYPE_BUY)
      {
         tpDist = (currentTP - openPrice) / point;

         double tpUltmDist = g_posicoes[idx].ultmTP > 0 ? (bid - g_posicoes[idx].ultmTP) / point : (bid - openPrice) / point;
         ultmTp = bid;
                  
         profit = (bid - openPrice) / point;
         
         if(profit > 20) {
            if(g_posicoes[idx].ultmMax > 0) {
               if(profit <= 50 && g_posicoes[idx].ultmMax - profit >= 200) {
                  m_bot.m_trade.PositionClose(ticket);
                  continue;
               } else if (profit <= 200 && g_posicoes[idx].ultmMax - profit >= 500) {
                  m_bot.m_trade.PositionClose(ticket);
                  continue;
               } else if (profit <= 500 && g_posicoes[idx].ultmMax - profit >= 750) {
                  m_bot.m_trade.PositionClose(ticket);
                  continue;
               } else if (profit <= 750 && g_posicoes[idx].ultmMax - profit >= 1100) {
                  m_bot.m_trade.PositionClose(ticket);
                  continue;
               } else if (profit <= 1100 && g_posicoes[idx].ultmMax - profit >= 1500) {
                  m_bot.m_trade.PositionClose(ticket);
                  continue;
               } else if (profit <= 1500 && g_posicoes[idx].ultmMax - profit >= 2000) {
                  m_bot.m_trade.PositionClose(ticket);
                  continue;
               } else if (profit <= 2000 && g_posicoes[idx].ultmMax - profit >= 2500) {
                  m_bot.m_trade.PositionClose(ticket);
                  continue;
               } else if (profit <= 2500 && g_posicoes[idx].ultmMax - profit >= 3000) {
                  m_bot.m_trade.PositionClose(ticket);
                  continue;
               } else if (profit <= 3000 && g_posicoes[idx].ultmMax - profit >= 3500) {
                  m_bot.m_trade.PositionClose(ticket);
                  continue;
               } else if (profit <= 3500 && g_posicoes[idx].ultmMax - profit >= 4000) {
                  m_bot.m_trade.PositionClose(ticket);
                  continue;
               }
            } else {
               if(MathAbs(g_posicoes[idx].ultmMax - profit) >= 50) {
                  m_bot.m_trade.PositionClose(ticket);
                  continue;
               }
            }
            
            if(profit > g_posicoes[idx].ultmMax || (g_posicoes[idx].ultmMax>0 && profit<0)) {
               g_posicoes[idx].ultmMax = profit;
            }
            
            continue;  
         } else if(g_posicoes[idx].ultmMax < 0 || (profit < 0 && g_posicoes[idx].ultmMax > profit)) {
            bool proc = false;
            
            if(g_posicoes[idx].ultmMax - profit >= 200) {
               newSL = currentSL + 50;
               proc = true;
            }
            
            if(profit > g_posicoes[idx].ultmMax || (g_posicoes[idx].ultmMax>0 && profit<0)) {
               g_posicoes[idx].ultmMax = profit;
            }           
            
            if(!proc) {
               continue;
            }
         } else {
            if(profit > g_posicoes[idx].ultmMax || (g_posicoes[idx].ultmMax>0 && profit<0)) {
               g_posicoes[idx].ultmMax = profit;
            }
                     
            continue;
         }

         if(newSL <= 0) {
            continue;
         }
         
         if(bid - newSL < 60){
            if(bid - 60 > currentSL) {
               newSL = bid - 60;
            } else {
               continue;
            }
         }
         
         if(MathAbs(newSL - currentSL) <= 10 || MathAbs(newSL - currentPrice) <= 10){
            continue;
         }
      }
      else if(posType == POSITION_TYPE_SELL)
      {
         tpDist = (openPrice - currentTP) / point;
         
         double tpUltmDist = g_posicoes[idx].ultmTP > 0 ? (g_posicoes[idx].ultmTP - ask) / point : (openPrice - ask) / point;
         ultmTp = ask;
         
         profit = (openPrice - ask) / point;

         if(profit > 20) {
            if(g_posicoes[idx].ultmMax > 0) {
               if(profit <= 50 && g_posicoes[idx].ultmMax - profit >= 150) {
                  m_bot.m_trade.PositionClose(ticket);
                  continue;
               } else if (profit <= 150 && g_posicoes[idx].ultmMax - profit >= 500) {
                  m_bot.m_trade.PositionClose(ticket);
                  continue;
               } else if (profit <= 500 && g_posicoes[idx].ultmMax - profit >= 750) {
                  m_bot.m_trade.PositionClose(ticket);
                  continue;
               } else if (profit <= 750 && g_posicoes[idx].ultmMax - profit >= 1100) {
                  m_bot.m_trade.PositionClose(ticket);
                  continue;
               } else if (profit <= 1100 && g_posicoes[idx].ultmMax - profit >= 1500) {
                  m_bot.m_trade.PositionClose(ticket);
                  continue;
               } else if (profit <= 1500 && g_posicoes[idx].ultmMax - profit >= 2000) {
                  m_bot.m_trade.PositionClose(ticket);
                  continue;
               } else if (profit <= 2000 && g_posicoes[idx].ultmMax - profit >= 2500) {
                  m_bot.m_trade.PositionClose(ticket);
                  continue;
               } else if (profit <= 2500 && g_posicoes[idx].ultmMax - profit >= 3000) {
                  m_bot.m_trade.PositionClose(ticket);
                  continue;
               } else if (profit <= 3000 && g_posicoes[idx].ultmMax - profit >= 3500) {
                  m_bot.m_trade.PositionClose(ticket);
                  continue;
               } else if (profit <= 3500 && g_posicoes[idx].ultmMax - profit >= 4000) {
                  m_bot.m_trade.PositionClose(ticket);
                  continue;
               }
            } else {
               if(MathAbs(g_posicoes[idx].ultmMax - profit) >= 50) {
                  m_bot.m_trade.PositionClose(ticket);
                  continue;
               }
            }
            
            if(profit > g_posicoes[idx].ultmMax || (g_posicoes[idx].ultmMax>0 && profit<0)) {
               g_posicoes[idx].ultmMax = profit;
            }
            
            continue;
         } else if(g_posicoes[idx].ultmMax < 0 || (profit < 0 && g_posicoes[idx].ultmMax > profit)) {
            bool proc = false;
            
            if(g_posicoes[idx].ultmMax - profit >= 200) {
               newSL = currentSL - 50;
               proc = true;
            }
            
            if(profit > g_posicoes[idx].ultmMax || (g_posicoes[idx].ultmMax>0 && profit<0)) {
               g_posicoes[idx].ultmMax = profit;
            }
            
            if(!proc) {
               continue;
            }
         } else {
            if(profit > g_posicoes[idx].ultmMax || (g_posicoes[idx].ultmMax>0 && profit<0)) {
               g_posicoes[idx].ultmMax = profit;
            }         
            continue;
         }
         
         if(newSL <= 0) {
            continue;
         }
         
         if(newSL - ask < 60){
            if(ask + 60 < currentSL) {
               newSL = ask + 60;
            } else {
               continue;
            }
         }
         
         if(MathAbs(newSL - currentSL) <= 10 || MathAbs(newSL - currentPrice) <= 10){
            continue;
         }         
      }
      else continue;
      
      newSL = m_bot.normaliza(newSL);

      if(!m_bot.m_trade.PositionModify(ticket, newSL, currentTP)) {
         Print("[" + m_bot.m_magic_number + "] - [Trailing] Erro ao mover SL: ", m_bot.m_trade.ResultRetcode());
         m_bot.m_trade.PositionClose(ticket);
      } else {
         PrintFormat("[" + m_bot.m_magic_number + "] - [Trailing] #%d SL movido %.0f -> %.0f (step=%.0f pts, lucro=%.0f pts / %.0f%% TP)",
                     ticket, currentSL, newSL, 0, profit, profit / tpDist * 100.0);
         g_posicoes[idx].ultmTP = ultmTp;
      }
   }
}

//+------------------------------------------------------------------+
//| Usada SOMENTE no OnInit, para popular o array com as posições    |
//| que já estavam abertas antes do EA ser carregado (o             |
//| OnTradeTransaction só reage a eventos futuros).                  |
//+------------------------------------------------------------------+
void AtualizarArrayPosicoes(){
   int total = PositionsTotal();
   for(int i = 0; i < total; i++)
     {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0)
         continue;
 
      if(!PositionSelectByTicket(ticket))
         continue;
 
      // Só processa se ainda não estiver no array
      if(BuscarIndicePorTicket(ticket) >= 0)
         continue;
 
      long   tipo = PositionGetInteger(POSITION_TYPE);
      double precoReferencia = ObterPrecoBidAskNaAbertura(ticket, tipo);
 
      AdicionarPosicao(ticket, precoReferencia, tipo);
     }
}
  
bool VerificaNaAtualizacaoPertenceAoBot(ulong positionTicket){
   int idx = BuscarIndicePorTicket(positionTicket);
   if(idx < 0)
      return false;   // posição não está (ou ainda não está) no array
   if(!PositionSelectByTicket(positionTicket))
      return false;   // pode ter sido fechada entre o evento e esta checagem
   string ativo = PositionGetString(POSITION_SYMBOL);
   double mn = PositionGetInteger(POSITION_MAGIC);

   return m_bot.m_nomeAtivo == ativo && m_bot.m_magic_number == mn;
}  
 
//+------------------------------------------------------------------+
//| Chamada a partir de OnTradeTransaction quando um deal de ENTRADA |
//| (DEAL_ENTRY_IN) é processado. Resolve a posição associada ao     |
//| deal e adiciona seu ticket ao array, se ainda não estiver nele.  |
//+------------------------------------------------------------------+
void AdicionarPosicaoAbertaPorDeal(ulong dealTicket){
   ulong positionId = (ulong)HistoryDealGetInteger(dealTicket, DEAL_POSITION_ID);
   if(positionId == 0)
      return;
 
   if(!PositionSelectByTicket(positionId))
      return;   // posição pode já ter sido fechada (ex.: hedge/scalp muito rápido)
 
   if(BuscarIndicePorTicket(positionId) >= 0)
      return;   // já registrada
 
   long   tipo = PositionGetInteger(POSITION_TYPE);
   double precoReferencia = ObterPrecoBidAskNaAbertura(positionId, tipo);
 
   AdicionarPosicao(positionId, precoReferencia, tipo);
}
 
//+------------------------------------------------------------------+
//| Remove do array qualquer item cujo ticket não seja mais uma      |
//| posição aberta (ou seja, a posição foi fechada).                 |
//+------------------------------------------------------------------+
void RemoverPosicoesFechadas(){
      for(int idx = ArraySize(g_posicoes) - 1; idx >= 0; idx--) {
         if(!PositionSelectByTicket(g_posicoes[idx].ticket)){
            maximo_abertos--;
            RemoverPosicaoPorIndice(idx);
         }
      }
}
 
//+------------------------------------------------------------------+
//| Retorna o preço Bid (se BUY) ou Ask (se SELL) vigente no MOMENTO |
//| exato em que a posição foi aberta, lendo o deal de entrada no    |
//| histórico (DEAL_ENTRY_IN). É o preço "oposto" ao tipo da posição |
//| e fica congelado — nunca é recalculado depois.                   |
//+------------------------------------------------------------------+
double ObterPrecoBidAskNaAbertura(ulong ticket, long tipo){
   string symbol = PositionGetString(POSITION_SYMBOL);
 
//--- Busca no histórico o deal de entrada (DEAL_ENTRY_IN) desta posição
//    para pegar o Bid/Ask exatamente no instante da abertura.
   if(HistorySelectByPosition(PositionGetInteger(POSITION_IDENTIFIER))){
      int totalDeals = HistoryDealsTotal();
      for(int d = 0; d < totalDeals; d++)
        {
         ulong dealTicket = HistoryDealGetTicket(d);
         if(dealTicket == 0)
            continue;
 
         if((ulong)HistoryDealGetInteger(dealTicket, DEAL_ENTRY) != DEAL_ENTRY_IN)
            continue;
 
         // MqlTick histórico não é acessível diretamente; usamos o
         // preço do deal (execução real) e derivamos Bid/Ask via
         // spread simbólico no instante do deal, quando disponível.
         datetime tempoDeal = (datetime)HistoryDealGetInteger(dealTicket, DEAL_TIME);
         double   precoDeal = HistoryDealGetDouble(dealTicket, DEAL_PRICE);
 
         MqlTick ticksAbertura[];
         int copiados = CopyTicks(symbol, ticksAbertura, COPY_TICKS_ALL, (ulong)tempoDeal * 1000, 1);
 
         if(copiados > 0)
           {
            if(tipo == POSITION_TYPE_BUY)
               return ticksAbertura[0].ask;   // BUY -> guarda o Bid na abertura
            else
               return ticksAbertura[0].bid;   // SELL -> guarda o Ask na abertura
           }
 
         // Fallback: se não houver histórico de ticks disponível,
         // usa o próprio preço de execução do deal.
         return precoDeal;
        }
   }
 
//--- Fallback final: usa o Bid/Ask atual (só ocorre se o histórico
//    de deals não estiver disponível, ex.: histórico não carregado).
   if(tipo == POSITION_TYPE_BUY)
      return SymbolInfoDouble(symbol, SYMBOL_ASK);
   else
      return SymbolInfoDouble(symbol, SYMBOL_BID);
}
 
//+------------------------------------------------------------------+
//| Retorna o índice de um ticket no array, ou -1 se não encontrado  |
//+------------------------------------------------------------------+
int BuscarIndicePorTicket(ulong ticket){
   for(int i = 0; i < ArraySize(g_posicoes); i++){
      if(g_posicoes[i].ticket == ticket)
         return i;
   }
   return -1;
}

 bool VerificaNaAberturaPertenceAoBot(ulong dealTicket){
   ulong positionId = (ulong)HistoryDealGetInteger(dealTicket, DEAL_POSITION_ID);
   if(positionId == 0)
      return false;
   if(!PositionSelectByTicket(positionId))
      return false;   // posição pode já ter sido fechada (ex.: hedge/scalp muito rápido)
   string ativo = PositionGetString(POSITION_SYMBOL);
   double mn = PositionGetInteger(POSITION_MAGIC);

   return m_bot.m_nomeAtivo == ativo && m_bot.m_magic_number == mn;
 }
 
//+------------------------------------------------------------------+
//| Adiciona uma nova posição ao array                               |
//+------------------------------------------------------------------+
void AdicionarPosicao(ulong ticket, double preco, long tipo){
   int novoTamanho = ArraySize(g_posicoes) + 1;
   ArrayResize(g_posicoes, novoTamanho);
 
   g_posicoes[novoTamanho - 1].ticket = ticket;
   g_posicoes[novoTamanho - 1].preco  = preco;
   g_posicoes[novoTamanho - 1].tipo   = tipo;
   g_posicoes[novoTamanho - 1].profit = -999999999999;
   g_posicoes[novoTamanho - 1].ultmTP = -999999999999;
   g_posicoes[novoTamanho - 1].ultmMax = -999999999999;
   g_posicoes[novoTamanho - 1].sl     = 0;
   g_posicoes[novoTamanho - 1].openSL = 0;
   g_posicoes[novoTamanho - 1].distSL = 0;
   g_posicoes[novoTamanho - 1].step   = -1;
 
   PrintFormat("[" + m_bot.m_magic_number + "] - Posição adicionada: ticket=%I64u tipo=%s preco_referencia=%.5f",
               ticket,
               (tipo == POSITION_TYPE_BUY ? "BUY" : "SELL"),
               preco);
}
 
//+------------------------------------------------------------------+
//| Remove uma posição do array pelo índice                          |
//+------------------------------------------------------------------+
void RemoverPosicaoPorIndice(int idx){
   int tamanho = ArraySize(g_posicoes);
   if(idx < 0 || idx >= tamanho)
      return;
 
   PrintFormat("[" + m_bot.m_magic_number + "] - Posição removida (fechada): ticket=%I64u", g_posicoes[idx].ticket);
 
   // desloca os elementos seguintes uma posição para trás
   for(int i = idx; i < tamanho - 1; i++)
      g_posicoes[i] = g_posicoes[i + 1];
 
   ArrayResize(g_posicoes, tamanho - 1);
}
