//+------------------------------------------------------------------+
//|                                                       FALCON.mq5 |
//|  FALCON v2 INTERNACIONAL - Metodo JUST (preco, volume, variacao  |
//|  percentual e regioes historicas). XAUUSD / BTCUSD / indices CFD.|
//|                                                                  |
//|  Escrito 04/12/2026 a partir do roteiro "Metodo JUST             |
//|  Internacional" (secoes 1-9). Nomes de input do roteiro mantidos.|
//|  Nada de media movel nem padrao de candle isolado.               |
//|                                                                  |
//|  FLUXO                                                           |
//|  1. GuardaMesa()      prop firm guard (antes de tudo, tick+timer)|
//|  2. CalculaZonas()    camada macro: zonas de dominio (pivos com  |
//|                       queda/alta forte ANTES e reacao forte      |
//|                       DEPOIS) no InpTF_Macro                     |
//|  3. Micro (15s ou M1) evento de liquidez = barra viola o fundo   |
//|                       (topo) anterior com amplitude OU volume    |
//|                       anormal, DENTRO da zona compradora         |
//|                       (vendedora)                                |
//|  4. Falseada          nao continua + maxima maior (Onda 1),      |
//|                       respiro sem perder o fundo (Onda 2) e      |
//|                       fechamento acima do topo da Onda 1 (Onda 3)|
//|  5. Entrada           SL com folga ALEM do fundo varrido, alvo = |
//|                       origem do movimento (M15), payoff >= 2:1,  |
//|                       stop financeiro maximo, trava diaria       |
//|  6. Gestao            reentrada so com nova falseada na zona;    |
//|                       alivio do lote adicional no preco medio;   |
//|                       parcial -> SL no BE financeiro e residual  |
//|                       com alvo longo; stop por descaracterizacao |
//|                                                                  |
//|  O QUE O ROTEIRO NAO DEFINE (virou input no grupo 7):            |
//|  - formula do indicador proprietario: zona = pivo macro com      |
//|    InpZonaMovMinPct de queda antes e de reacao depois, +-        |
//|    InpZonaTolPct; "suporte de variacao" = variacao do dia <=     |
//|    -InpVariacaoMinimaPct (resistencia: >= +X%).                  |
//|  - regiao proibida: variacao do dia >= +X% E preco a ate         |
//|    InpProibidaTolPct% da maxima do dia => compra proibida        |
//|    (espelhado p/ venda).                                         |
//|  - "volume financeiro": CFD nao tem volume real -> tick volume   |
//|    (InpUsarVolumeReal=true usa o real quando o ativo tiver).     |
//|  - mercado travado: amplitude das ultimas InpVolatJanela barras  |
//|    do TF intermediario < InpVolatMinPct% => nao entra.           |
//|                                                                  |
//|  DESVIOS DO ROTEIRO POR REGRA DA CASA                            |
//|  - horarios em ENUM_TIMES (BASE/types.mqh, 00:00-23:55) em vez   |
//|    de string "10:30". Janelas, zeragem e sexta em horario de     |
//|    Brasilia (convertidos com InpOffsetServidorBRT); reset diario |
//|    da mesa em horario do SERVIDOR, como o roteiro pede.          |
//|  - InpOffsetServidorBRT padrao 5 (MetaQuotes-Demo GMT+2 = BRT+5) |
//|    e InpServidorSegueDST: servidor GMT+2/+3 que muda junto com o |
//|    horario de verao dos EUA (+1h entre mar e nov).               |
//|  - InpHoraZeragemDia (TIME_NONE = desligado): cancela pendentes  |
//|    E fecha a posicao (regra "fecha dia = cancela + fecha"); o    |
//|    residual protegido (apos a parcial) fica se                   |
//|    InpManterResidualSwing=true. Fim de janela so bloqueia        |
//|    entradas novas.                                               |
//|  - OnTester composto da casa copiado literal do TANGO v7.        |
//|                                                                  |
//|  UNIDADES                                                        |
//|  - Inputs "Pts" = diferenca de PRECO (XAU: 1,00 = US$1 no preco; |
//|    "15 pontos" do ouro = 15,00). NAO e _Point.                   |
//|  - Inputs USD = moeda da conta.                                  |
//|  - Precos lidos SEMPRE de SymbolInfoTick (nunca cache).          |
//|                                                                  |
//|  CONTA HEDGING x NETTING: tudo funciona nas duas. Preco medio =  |
//|  media ponderada de todos os tickets do magic/ativo; alivio e    |
//|  parcial fecham os tickets mais novos primeiro; SL/TP aplicados  |
//|  em todos os tickets.                                            |
//+------------------------------------------------------------------+
#property copyright "Expert Developer"
#property version   "2.01"
#property description "FALCON v2 - Metodo JUST Internacional"
#property strict

#include <Trade\Trade.mqh>
#include "./../BASE/types.mqh"

enum ENUM_TIPO_DD_TOTAL
{
   DD_STATIC   = 0, // Estatico (sobre o saldo inicial da conta)
   DD_TRAILING = 1  // Movel / Trailing (sobre o pico de Equity/Balance)
};

//=============================================================================
input group "=== 1. Identificacao e Ativo ==="
//=============================================================================
input ulong  InpMagicNumber        = 202601;     // Magic Number exclusivo do EA
input double InpLoteInicial        = 0.01;       // Lote inicial (ex: 0.01 conservador | 0.10 padrao ouro)
input bool   InpUsarModo24h        = false;      // true para BTCUSD (24h) | false para XAUUSD/Indices
input double InpSaldoPorLote       = 0;          // Lote proporcional: 1 lote inicial a cada X de saldo (0 = lote fixo)
input double InpSpreadMaxPts       = 1.0;        // Spread maximo em preco (XAU 1,00); acima = quote podre, nao opera
input int    InpDesvioPontos       = 50;         // Desvio maximo na execucao (em _Point)

//=============================================================================
input group "=== 2. Filtro de Horario (Horario de Brasilia / Offset do Servidor) ==="
//=============================================================================
input int        InpOffsetServidorBRT  = 5;         // Horas: servidor - BRT (MetaQuotes-Demo inverno: 5)
input bool       InpServidorSegueDST   = true;      // Servidor GMT+2/+3 (soma 1h no horario de verao dos EUA)
input bool       InpOperarSessaoNY     = true;      // Janela NY: 10:30 as 17:00 BRT
input ENUM_TIMES InpInicioNY           = TIME_1030; // Inicio NY (BRT)
input ENUM_TIMES InpFimNY              = TIME_1700; // Fim NY (BRT)
input bool       InpOperarSessaoAsia   = true;      // Janela Fuso Zero / Asia / HK50: 21:00 as 23:30 BRT
input ENUM_TIMES InpInicioAsia         = TIME_2100; // Inicio Asia (BRT)
input ENUM_TIMES InpFimAsia            = TIME_2330; // Fim Asia (BRT)
input ENUM_TIMES InpHoraZeragemDia     = TIME_NONE; // Zeragem diaria (BRT): cancela pendentes E fecha (TIME_NONE = desliga)

//=============================================================================
input group "=== 3. Multi-Timeframe e Variacao JUST ==="
//=============================================================================
input ENUM_TIMEFRAMES InpTF_Macro  = PERIOD_H1;  // Timeframe Macro (H1, H2 ou D1) - zonas de dominio
input ENUM_TIMEFRAMES InpTF_Inter  = PERIOD_M15; // Timeframe Intermediario (M15) - origem, volatilidade, descaracterizacao
input ENUM_TIMEFRAMES InpTF_Micro  = PERIOD_M1;  // Timeframe Micro (M5 ou M1) - usado se o agregador 15s estiver off
input bool   InpUsarAgregador15s   = true;       // Simular candles de 15 segundos em OnTick()
input double InpVariacaoMinimaPct  = 1.0;        // Variacao % de referencia para exaustao (evitar 0.5%)
input bool   InpAtivarSetupM15     = false;      // Modulo opcional de Maximas e Minimas no M15

//=============================================================================
input group "=== 4. Gestao de Risco, Medio e Parciais ==="
//=============================================================================
input double InpPayoffMinimo       = 2.0;        // Risco-retorno minimo (2.0 = 2:1 | recomendado 3.0+)
input int    InpMaxReentradas      = 1;          // Maximo de reentradas escalonadas na zona
input double InpLoteReentrada      = 0.01;       // Lote da reentrada (ex: 0.10 se inicial for 0.10)
input bool   InpAlivioRapidoMedio  = true;       // Zerar lote adicional assim que aliviar o preco medio
input double InpPercentualParcial  = 50.0;       // % do lote para parcial (20% a 50%)
input double InpDistanciaParcialPts= 15.0;       // Distancia (preco) a favor do preco medio para a 1a parcial (0 = 1R)
input bool   InpManterResidualSwing= true;       // Manter residual para alvos longos apos parciais
input double InpAlvoSwingR         = 5.0;        // Alvo do residual em R (multiplos do risco inicial)
input int    InpModoRiscoZero      = 1;          // SL apos parcial: 0=preco medio+offset, 1=BE financeiro (perda do resto = ganho realizado)
input double InpBEOffsetPts        = 0.30;       // Offset do modo 0 e da posicao de 1 lote minimo (preco)

//=============================================================================
input group "=== 5. Limites Financeiros (USD) ==="
//=============================================================================
input double InpStopMaxOperacaoUSD = 50.0;       // Stop financeiro maximo por operacao (ex: 50-60 no XAUUSD 0.10 | 2-40 no BTCUSD)
input double InpStopMaxDiarioUSD   = 150.0;      // Limite maximo de perda diaria (desliga o EA no dia)
input double InpAlvoPrincipalUSD   = 150.0;      // Alvo financeiro principal (ex: 150-200 no XAUUSD 0.10); 0 = so alvo tecnico

//=============================================================================
input group "=== 6. Controle de Mesa Proprietaria (Prop Firm Guard) ==="
//=============================================================================
input bool               InpAtivarModoMesa        = true;       // Ativar protecao de rebaixamento
input double             InpSaldoInicialConta     = 10000.0;    // Saldo inicial da conta da mesa (USD)
input double             InpMaxDrawdownDiarioPct  = 3.8;        // Limite preventivo diario % (ex: 3.8% para mesa de 5%)
input ENUM_TIPO_DD_TOTAL InpTipoDrawdownTotal     = DD_STATIC;  // Modo do rebaixamento total
input double             InpMaxDrawdownTotalPct   = 8.5;        // Limite preventivo total % (ex: 8.5% para mesa de 10%)
input bool               InpTrailingPorEquity     = true;       // Trailing HWM por Equity (false = por Balance fechado)
input ENUM_TIMES         InpHoraResetDiario       = TIME_0000;  // Horario de reset diario (horario do SERVIDOR da mesa)
input bool               InpFecharTodasContas     = true;       // true = fecha todas as ordens da conta | false = apenas MagicNumber
input bool               InpZerarFimDeSemana      = false;      // Zerar posicoes abertas na sexta-feira
input ENUM_TIMES         InpHoraFecharSexta       = TIME_1745;  // Horario de zeragem na sexta (BRT, se ativado)

//=============================================================================
input group "=== 7. Modelo JUST (limiares nao divulgados no roteiro) ==="
//=============================================================================
input int    InpModoZona           = 0;          // Zona: 0=macro OU variacao, 1=macro E variacao, 2=so macro, 3=so variacao
input int    InpZonaLookback       = 240;        // Barras macro varridas para mapear zonas
input int    InpZonaFractal        = 3;          // Barras de cada lado do pivo macro
input int    InpZonaJanela         = 24;         // Barras macro antes/depois do pivo para medir queda e reacao
input double InpZonaMovMinPct      = 0.8;        // Queda (alta) minima ate o pivo E reacao minima depois (%)
input double InpZonaTolPct         = 0.15;       // Meia-largura da zona macro (% do preco)
input double InpProibidaTolPct     = 0.15;       // Topo/fundo esticado: distancia maxima da max/min do dia (%)
input int    InpVolatJanela        = 8;          // Barras do TF intermediario para medir amplitude
input double InpVolatMinPct        = 0.20;       // Amplitude minima (%) - abaixo disso o mercado esta travado
input int    InpBarrasFundo        = 20;         // Barras micro que formam o fundo/topo anterior
input int    InpMediaBarras        = 20;         // Barras para a media de amplitude e volume
input double InpFatorAmplitude     = 1.8;        // Evento: amplitude >= X vezes a media
input double InpFatorVolume        = 1.8;        // Evento: volume >= X vezes a media
input int    InpEventoModo         = 0;          // Evento: 0=amplitude OU volume, 1=amplitude E volume
input bool   InpUsarVolumeReal     = false;      // Usa volume real (se o ativo tiver); false = tick volume
input int    InpMaxNovasMinimas    = 3;          // Novas minimas apos o evento: acima disso o rompimento e verdadeiro
input bool   InpExigirOnda3        = true;       // Exige Onda 1 + Onda 2 antes do gatilho (Onda 3)
input double InpOnda1MinPts        = 2.0;        // Tamanho minimo da Onda 1 (preco)
input double InpOnda2RetMin        = 30.0;       // Retracao minima da Onda 2 (% da Onda 1)
input int    InpValidadeBarras     = 40;         // Validade do setup apos o evento (barras micro)
input double InpFolgaSLPts         = 1.0;        // Folga do SL alem do fundo/topo varrido (preco)
input double InpSLMinPts           = 2.0;        // Stop minimo (preco); menor e alargado
input int    InpOrigemBarras       = 16;         // Barras do TF intermediario para achar a origem do movimento (alvo)
input bool   InpStopDescaracterizacao = true;    // Fecha a mercado se o TF intermediario fechar alem da defesa
input double InpDistMinReentradaPts= 1.0;        // Reentrada so com preco a >= X contra o preco medio
input double InpAlivioFolgaPts     = 0.30;       // Alivio do adicional: preco >= medio + X
input bool   InpLogDetalhado       = true;       // Log de eventos/sinais recusados

//=============================================================================
input group "PARAMETROS DE TRAILING STOP (TANGO v7)"
//=============================================================================
//--- copiado do TANGO v7; valores = set XAU do TANGO v7, em POINTS (XAU 0,01: 300 = US$3)
input bool     InpTrailingStop            = true;
input double   InpTrailingStopStart       = 300;
input double   InpTrailingStopLimit       = 800;
input double   InpTrailingStopDiff1       = 150;
input double   InpTrailingStopDiff2       = 300;
input bool     InpTrailingPorCandle       = true;   // QUEN v28: avalia so na abertura do candle do grafico (ref = fechamento do candle anterior); false = por tick

//+------------------------------------------------------------------+
//| Tipos e estado                                                   |
//+------------------------------------------------------------------+
struct Barra
{
   datetime t;
   double   o, h, l, c;
   long     v;
};

//--- setup da falseada. Lado 0 = compra, 1 = venda. Tudo e calculado no
//--- espaco "compra": para a venda os precos sao espelhados (p -> -p), entao
//--- topo vira fundo e a mesma rotina serve os dois lados.
struct Setup
{
   int      estado;      // 0 aguardando evento, 1 onda 1, 2 onda 2
   double   fundo;       // extremo varrido (espelhado)
   double   topo1;       // topo da onda 1 (espelhado)
   double   fundo2;      // fundo da onda 2 (espelhado)
   double   refMax;      // maior maxima desde o evento (modo sem onda 3)
   int      barras;
   int      novasMin;
   datetime tEvento;
};

CTrade   trade;
Setup    g_setup[2];

//--- agregador 15s
Barra    g_b15[];             // fechadas, [0] = mais antiga
Barra    g_cur15;
long     g_cur15Bucket = -1;
bool     g_usar15s     = false;
bool     g_15sDecidido = false;
int      g_15sFechados = 0;
long     g_15sTicks    = 0;
bool     g_novaMicro   = false;
datetime g_ultMicroTF  = 0;

//--- zonas macro
double   g_zonaCompra[];
double   g_zonaVenda[];
datetime g_ultMacro    = 0;
datetime g_ultInter    = 0;
datetime g_ultM15Setup = 0;

//--- posicao (persistido em variaveis globais)
int      g_lado        = -1;  // -1 sem posicao
double   g_volInicial  = 0;
double   g_volAdicional= 0;
int      g_reentradas  = 0;
bool     g_parcialFeita= false;
double   g_defesa      = 0;   // fundo/topo varrido que defende a tese
double   g_risco1R     = 0;   // distancia entrada->SL da 1a entrada
double   g_slPendente  = 0;   // SL de risco zero aguardando o preco permitir

//--- mesa / risco diario
long     g_diaId       = -1;
double   g_diaBase     = 0;
double   g_hwm         = 0;
bool     g_travadoDia  = false;  // DD diario da mesa
bool     g_killSwitch  = false;  // DD total (ate reiniciar o EA)
bool     g_stopDiaEA   = false;  // InpStopMaxDiarioUSD
double   g_resultDiaEA = 0;      // fechado + flutuante do EA no dia
double   g_fechadoDiaEA= 0;
bool     g_histSujo    = true;
double   g_ddDiaUSD = 0, g_ddDiaPct = 0, g_ddTotUSD = 0, g_ddTotPct = 0;
string   g_statusMesa  = "ATIVO";

//--- eventos de horario ja executados (chave = dia BRT)
long     g_diaZeragem  = -1;
long     g_diaSexta    = -1;

//--- ativo
double   g_tickSize = 0, g_volMin = 0, g_volMax = 0, g_volStep = 0, g_point = 0;
string   g_pref;

//--- TANGO v7: Estrutura que representa cada item do array de controle
struct PosicaoInfo {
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
   double   ultmMaxDiff;
   double   ultmMaxDiffMov;
   long ultmGainTime;
};

int numTime = 0;

//--- Array global que guarda as posições monitoradas
PosicaoInfo g_posicoes[];

int        maximo_abertos;      // QUEN v37 (usados pelo OnTradeTransaction/RemoverPosicoesFechadas copiados)
datetime   ultimo_aberto;
datetime   g_lastBarTimeTrail = 0;   // QUEN v28: ultimo candle avaliado pelo trailing

//+------------------------------------------------------------------+
//| Utilitarios                                                      |
//+------------------------------------------------------------------+
void Log(string s) { Print("FALCON v2 | ", s); }
void LogD(string s) { if(InpLogDetalhado) Print("FALCON v2 | ", s); }

double NormPreco(double p)
{
   if(g_tickSize <= 0) return NormalizeDouble(p, _Digits);
   return NormalizeDouble(MathRound(p / g_tickSize) * g_tickSize, _Digits);
}

double NormVolume(double v)
{
   if(g_volStep <= 0) return v;
   double r = MathFloor(v / g_volStep + 1e-9) * g_volStep;
   if(r > g_volMax) r = g_volMax;
   return NormalizeDouble(r, 8);
}

//--- moeda da conta por 1,00 de preco por 1 lote
double ValorPorPreco()
{
   double tv = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE_LOSS);
   if(tv <= 0) tv = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);
   if(tv <= 0 && SymbolInfoString(_Symbol, SYMBOL_CURRENCY_PROFIT) == AccountInfoString(ACCOUNT_CURRENCY))
      tv = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_CONTRACT_SIZE) * g_tickSize;
   if(tv <= 0 || g_tickSize <= 0) return 0;
   return tv / g_tickSize;
}

//--- escala do lote proporcional ao saldo (1 = fixo). Limites USD escalam junto.
double Escala()
{
   if(InpSaldoPorLote <= 0) return 1.0;
   double e = MathFloor(AccountInfoDouble(ACCOUNT_BALANCE) / InpSaldoPorLote);
   return MathMax(1.0, e);
}

double LoteEntrada()    { return NormVolume(MathMax(g_volMin, InpLoteInicial   * Escala())); }
double LoteReentrada()  { return NormVolume(MathMax(g_volMin, InpLoteReentrada * Escala())); }
double StopMaxOpUSD()   { return InpStopMaxOperacaoUSD * Escala(); }
double StopMaxDiaUSD()  { return InpStopMaxDiarioUSD   * Escala(); }
double AlvoUSD()        { return InpAlvoPrincipalUSD   * Escala(); }

bool PrecoSano(MqlTick &t)
{
   if(!SymbolInfoTick(_Symbol, t)) return false;
   if(t.bid <= 0 || t.ask <= 0 || t.ask < t.bid) return false;
   if(InpSpreadMaxPts > 0 && (t.ask - t.bid) > InpSpreadMaxPts + 1e-9) return false;
   return true;
}

//--- minutos do dia de um ENUM_TIMES (via retornaData da BASE)
int MinutoEnum(ENUM_TIMES e)
{
   if(e == TIME_NONE) return -1;
   MqlDateTime s;
   TimeToStruct(retornaData(e), s);
   return s.hour * 60 + s.min;
}

//--- horario de verao dos EUA: 2o domingo de marco ate 1o domingo de novembro
bool VeraoEUA(datetime t)
{
   MqlDateTime s; TimeToStruct(t, s);
   if(s.mon < 3 || s.mon > 11) return false;
   if(s.mon > 3 && s.mon < 11) return true;
   MqlDateTime p = s; p.day = 1; p.hour = 0; p.min = 0; p.sec = 0;
   MqlDateTime q; TimeToStruct(StructToTime(p), q);
   int primeiroDom = 1 + (7 - q.day_of_week) % 7;
   if(s.mon == 3) return s.day >= primeiroDom + 7;
   return s.day < primeiroDom; // novembro
}

int OffsetAtual()
{
   int off = InpOffsetServidorBRT;
   if(InpServidorSegueDST && VeraoEUA(TimeCurrent())) off += 1;
   return off;
}

datetime AgoraBRT() { return TimeCurrent() - (datetime)(OffsetAtual() * 3600); }

int MinutoBRT()
{
   MqlDateTime s; TimeToStruct(AgoraBRT(), s);
   return s.hour * 60 + s.min;
}

bool DentroJanela(ENUM_TIMES ini, ENUM_TIMES fim)
{
   int a = MinutoEnum(ini), b = MinutoEnum(fim);
   if(a < 0 || b < 0) return false;
   int m = MinutoBRT();
   if(a <= b) return (m >= a && m < b);
   return (m >= a || m < b); // janela que cruza a meia-noite
}

bool JanelaAberta()
{
   if(InpUsarModo24h) return true;
   if(InpOperarSessaoNY   && DentroJanela(InpInicioNY,   InpFimNY))   return true;
   if(InpOperarSessaoAsia && DentroJanela(InpInicioAsia, InpFimAsia)) return true;
   return false;
}

//--- dia de negociacao da mesa (vira em InpHoraResetDiario, horario do servidor)
long DiaMesaId()
{
   int r = MinutoEnum(InpHoraResetDiario);
   if(r < 0) r = 0;
   return (long)((TimeCurrent() - (datetime)(r * 60)) / 86400);
}

datetime InicioDiaMesa()
{
   int r = MinutoEnum(InpHoraResetDiario);
   if(r < 0) r = 0;
   return (datetime)(DiaMesaId() * 86400 + r * 60);
}

//--- variaveis globais persistentes
void GSet(string k, double v) { GlobalVariableSet(g_pref + k, v); }
double GGet(string k, double def) { return GlobalVariableCheck(g_pref + k) ? GlobalVariableGet(g_pref + k) : def; }

void SalvaEstadoPosicao()
{
   GSet("lado", g_lado); GSet("volIni", g_volInicial); GSet("volAdd", g_volAdicional);
   GSet("reent", g_reentradas); GSet("parc", g_parcialFeita ? 1 : 0);
   GSet("def", g_defesa); GSet("r1", g_risco1R); GSet("slPend", g_slPendente);
}

void CarregaEstadoPosicao()
{
   g_lado        = (int)GGet("lado", -1);
   g_volInicial  = GGet("volIni", 0);
   g_volAdicional= GGet("volAdd", 0);
   g_reentradas  = (int)GGet("reent", 0);
   g_parcialFeita= GGet("parc", 0) > 0.5;
   g_defesa      = GGet("def", 0);
   g_risco1R     = GGet("r1", 0);
   g_slPendente  = GGet("slPend", 0);
}

void ZeraEstadoPosicao()
{
   g_lado = -1; g_volInicial = 0; g_volAdicional = 0; g_reentradas = 0;
   g_parcialFeita = false; g_defesa = 0; g_risco1R = 0; g_slPendente = 0;
   SalvaEstadoPosicao();
}

//+------------------------------------------------------------------+
//| Posicoes do EA (hedging ou netting)                              |
//+------------------------------------------------------------------+
struct Grupo
{
   int    n;
   int    lado;      // 0 compra, 1 venda, -1 nenhum
   double vol;
   double medio;
   double sl;        // SL mais conservador entre os tickets
   double tp;
   double flutuante; // lucro + swap
};

void LeGrupo(Grupo &g)
{
   g.n = 0; g.lado = -1; g.vol = 0; g.medio = 0; g.sl = 0; g.tp = 0; g.flutuante = 0;
   double soma = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong tk = PositionGetTicket(i);
      if(!PositionSelectByTicket(tk)) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if((ulong)PositionGetInteger(POSITION_MAGIC) != InpMagicNumber) continue;
      double v  = PositionGetDouble(POSITION_VOLUME);
      double op = PositionGetDouble(POSITION_PRICE_OPEN);
      double sl = PositionGetDouble(POSITION_SL);
      double tp = PositionGetDouble(POSITION_TP);
      int    ld = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY) ? 0 : 1;
      g.n++;
      g.lado = ld;
      g.vol += v;
      soma  += v * op;
      g.flutuante += PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);
      if(sl > 0)
      {
         if(g.sl == 0) g.sl = sl;
         else g.sl = (ld == 0) ? MathMin(g.sl, sl) : MathMax(g.sl, sl);
      }
      if(tp > 0) g.tp = tp;
   }
   if(g.vol > 0) g.medio = soma / g.vol;
}

//--- distancia minima de stop exigida pela corretora (preco)
double DistMinStop()
{
   long sl = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL);
   long fz = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_FREEZE_LEVEL);
   return (double)MathMax(sl, fz) * g_point;
}

//--- aplica SL/TP em todos os tickets do EA
bool AplicaSLTP(double sl, double tp)
{
   bool ok = true;
   sl = (sl > 0) ? NormPreco(sl) : 0;
   tp = (tp > 0) ? NormPreco(tp) : 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong tk = PositionGetTicket(i);
      if(!PositionSelectByTicket(tk)) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if((ulong)PositionGetInteger(POSITION_MAGIC) != InpMagicNumber) continue;
      double csl = PositionGetDouble(POSITION_SL), ctp = PositionGetDouble(POSITION_TP);
      if(MathAbs(csl - sl) < g_tickSize / 2 && MathAbs(ctp - tp) < g_tickSize / 2) continue;
      if(!trade.PositionModify(tk, sl, tp))
      {
         ok = false;
         Log(StringFormat("PositionModify %I64u falhou rc=%u %s", tk, trade.ResultRetcode(), trade.ResultRetcodeDescription()));
      }
   }
   return ok;
}

//--- fecha 'vol' do EA comecando pelos tickets mais novos (o lote adicional)
double FechaVolume(double vol, string motivo)
{
   ulong  tks[]; long tms[];
   int n = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong tk = PositionGetTicket(i);
      if(!PositionSelectByTicket(tk)) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if((ulong)PositionGetInteger(POSITION_MAGIC) != InpMagicNumber) continue;
      ArrayResize(tks, n + 1); ArrayResize(tms, n + 1);
      tks[n] = tk; tms[n] = PositionGetInteger(POSITION_TIME_MSC); n++;
   }
   //--- ordena do mais novo para o mais antigo
   for(int a = 0; a < n - 1; a++)
      for(int b = a + 1; b < n; b++)
         if(tms[b] > tms[a]) { long t = tms[a]; tms[a] = tms[b]; tms[b] = t; ulong k = tks[a]; tks[a] = tks[b]; tks[b] = k; }

   double fechado = 0, resta = NormVolume(vol);
   for(int i = 0; i < n && resta >= g_volMin - 1e-9; i++)
   {
      if(!PositionSelectByTicket(tks[i])) continue;
      double pv = PositionGetDouble(POSITION_VOLUME);
      double v  = MathMin(pv, resta);
      bool ok;
      if(v >= pv - 1e-9) ok = trade.PositionClose(tks[i], InpDesvioPontos);
      else               ok = trade.PositionClosePartial(tks[i], v, InpDesvioPontos);
      if(ok && (trade.ResultRetcode() == TRADE_RETCODE_DONE || trade.ResultRetcode() == TRADE_RETCODE_DONE_PARTIAL))
      {
         fechado += v; resta = NormVolume(resta - v);
      }
      else
         Log(StringFormat("fechamento %s ticket %I64u falhou rc=%u %s", motivo, tks[i], trade.ResultRetcode(), trade.ResultRetcodeDescription()));
   }
   if(fechado > 0) Log(StringFormat("%s: fechado %.2f lote", motivo, fechado));
   return fechado;
}

//--- fecha tudo (conta inteira ou so o magic) e cancela pendentes
void FechaTudo(bool contaInteira, string motivo)
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong tk = PositionGetTicket(i);
      if(!PositionSelectByTicket(tk)) continue;
      if(!contaInteira)
      {
         if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
         if((ulong)PositionGetInteger(POSITION_MAGIC) != InpMagicNumber) continue;
      }
      if(!trade.PositionClose(tk, InpDesvioPontos))
         Log(StringFormat("%s: PositionClose %I64u falhou rc=%u", motivo, tk, trade.ResultRetcode()));
      else
         Log(StringFormat("%s: posicao %I64u fechada", motivo, tk));
   }
   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      ulong tk = OrderGetTicket(i);
      if(!OrderSelect(tk)) continue;
      if(!contaInteira)
      {
         if(OrderGetString(ORDER_SYMBOL) != _Symbol) continue;
         if((ulong)OrderGetInteger(ORDER_MAGIC) != InpMagicNumber) continue;
      }
      if(trade.OrderDelete(tk)) Log(StringFormat("%s: pendente %I64u cancelada", motivo, tk));
   }
}

//+------------------------------------------------------------------+
//| Envio de ordem a mercado com tratamento de requote               |
//+------------------------------------------------------------------+
bool EnviaMercado(int lado, double vol, double sl, double tp, string coment)
{
   vol = NormVolume(vol);
   if(vol < g_volMin - 1e-9) { Log("volume abaixo do minimo"); return false; }

   for(int k = 0; k < 3; k++)
   {
      MqlTick t;
      if(!PrecoSano(t)) { Log("envio cancelado: quote invalido/spread alto"); return false; }
      double preco = (lado == 0) ? t.ask : t.bid;

      //--- stops validos pela corretora
      double dmin = DistMinStop();
      if(sl > 0 && ((lado == 0 && preco - sl <= dmin) || (lado == 1 && sl - preco <= dmin))) { Log("SL dentro do stops level"); return false; }
      if(tp > 0 && ((lado == 0 && tp - preco <= dmin) || (lado == 1 && preco - tp <= dmin))) { Log("TP dentro do stops level"); return false; }

      //--- margem
      double margem = 0;
      if(OrderCalcMargin(lado == 0 ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, _Symbol, vol, preco, margem) &&
         margem > AccountInfoDouble(ACCOUNT_MARGIN_FREE))
      {
         Log(StringFormat("margem insuficiente: precisa %.2f, livre %.2f", margem, AccountInfoDouble(ACCOUNT_MARGIN_FREE)));
         return false;
      }

      bool ok = (lado == 0) ? trade.Buy(vol, _Symbol, preco, NormPreco(sl), NormPreco(tp), coment)
                            : trade.Sell(vol, _Symbol, preco, NormPreco(sl), NormPreco(tp), coment);
      uint rc = trade.ResultRetcode();
      if(ok && (rc == TRADE_RETCODE_DONE || rc == TRADE_RETCODE_PLACED || rc == TRADE_RETCODE_DONE_PARTIAL))
      {
         Log(StringFormat("%s %s %.2f @ %.*f SL %.*f TP %.*f", (lado == 0 ? "COMPRA" : "VENDA"), coment, vol,
             _Digits, trade.ResultPrice(), _Digits, sl, _Digits, tp));
         return true;
      }
      if(rc == TRADE_RETCODE_REQUOTE || rc == TRADE_RETCODE_PRICE_CHANGED || rc == TRADE_RETCODE_PRICE_OFF)
      {
         Log(StringFormat("requote (rc=%u), tentativa %d", rc, k + 1));
         if(!MQLInfoInteger(MQL_TESTER)) Sleep(250);
         continue;
      }
      Log(StringFormat("ordem recusada rc=%u %s", rc, trade.ResultRetcodeDescription()));
      return false;
   }
   return false;
}

//+------------------------------------------------------------------+
//| 1. PROP FIRM GUARD                                               |
//+------------------------------------------------------------------+
void AtualizaResultadoDiaEA(double flutuante)
{
   if(g_histSujo)
   {
      g_fechadoDiaEA = 0;
      if(HistorySelect(InicioDiaMesa(), TimeCurrent() + 60))
      {
         for(int i = HistoryDealsTotal() - 1; i >= 0; i--)
         {
            ulong d = HistoryDealGetTicket(i);
            if(HistoryDealGetString(d, DEAL_SYMBOL) != _Symbol) continue;
            if((ulong)HistoryDealGetInteger(d, DEAL_MAGIC) != InpMagicNumber) continue;
            g_fechadoDiaEA += HistoryDealGetDouble(d, DEAL_PROFIT) + HistoryDealGetDouble(d, DEAL_SWAP) +
                              HistoryDealGetDouble(d, DEAL_COMMISSION) + HistoryDealGetDouble(d, DEAL_FEE);
         }
      }
      g_histSujo = false;
   }
   g_resultDiaEA = g_fechadoDiaEA + flutuante;
}

void GuardaMesa()
{
   double bal = AccountInfoDouble(ACCOUNT_BALANCE);
   double eq  = AccountInfoDouble(ACCOUNT_EQUITY);

   //--- virada do dia da mesa
   long dia = DiaMesaId();
   if(dia != g_diaId)
   {
      g_diaId      = dia;
      g_diaBase    = MathMax(bal, eq);
      g_travadoDia = false;
      g_stopDiaEA  = false;
      g_histSujo   = true;
      GSet("diaId", (double)g_diaId);
      GSet("diaBase", g_diaBase);
      Log(StringFormat("novo dia da mesa: DiaBase = %.2f", g_diaBase));
   }

   //--- rebaixamento diario
   g_ddDiaUSD = g_diaBase - eq;
   g_ddDiaPct = (g_diaBase > 0) ? g_ddDiaUSD / g_diaBase * 100.0 : 0;

   //--- rebaixamento total
   if(InpTipoDrawdownTotal == DD_STATIC)
   {
      g_ddTotUSD = InpSaldoInicialConta - eq;
      g_ddTotPct = (InpSaldoInicialConta > 0) ? g_ddTotUSD / InpSaldoInicialConta * 100.0 : 0;
   }
   else
   {
      double ref = InpTrailingPorEquity ? eq : bal;
      if(ref > g_hwm) { g_hwm = ref; GSet("hwm", g_hwm); }
      g_ddTotUSD = g_hwm - eq;
      g_ddTotPct = (g_hwm > 0) ? g_ddTotUSD / g_hwm * 100.0 : 0;
   }

   //--- stop diario do proprio EA (vale com ou sem modo mesa)
   Grupo g; LeGrupo(g);
   AtualizaResultadoDiaEA(g.flutuante);
   if(!g_stopDiaEA && InpStopMaxDiarioUSD > 0 && g_resultDiaEA <= -StopMaxDiaUSD())
   {
      g_stopDiaEA = true;
      Log(StringFormat("STOP DIARIO DO EA: resultado do dia %.2f <= -%.2f. EA desligado ate o proximo dia.", g_resultDiaEA, StopMaxDiaUSD()));
   }
   if(g_stopDiaEA && g.n > 0) FechaTudo(false, "stop diario EA");

   if(InpAtivarModoMesa)
   {
      if(!g_killSwitch && InpMaxDrawdownTotalPct > 0 && g_ddTotPct >= InpMaxDrawdownTotalPct)
      {
         g_killSwitch = true;
         Log(StringFormat("KILL SWITCH TOTAL: DD total %.2f%% (%.2f) >= %.2f%%. Reinicie o EA manualmente.", g_ddTotPct, g_ddTotUSD, InpMaxDrawdownTotalPct));
      }
      if(!g_travadoDia && InpMaxDrawdownDiarioPct > 0 && g_ddDiaPct >= InpMaxDrawdownDiarioPct)
      {
         g_travadoDia = true;
         Log(StringFormat("TRAVADO DIARIO: DD do dia %.2f%% (%.2f) >= %.2f%%.", g_ddDiaPct, g_ddDiaUSD, InpMaxDrawdownDiarioPct));
      }
      if(g_killSwitch || g_travadoDia)
      {
         bool temAlgo = InpFecharTodasContas ? (PositionsTotal() > 0 || OrdersTotal() > 0) : (g.n > 0);
         if(temAlgo) FechaTudo(InpFecharTodasContas, g_killSwitch ? "kill switch" : "DD diario mesa");
      }
   }

   g_statusMesa = g_killSwitch ? "KILL SWITCH TOTAL" : g_travadoDia ? "TRAVADO DIARIO" : g_stopDiaEA ? "STOP DIARIO EA" : "ATIVO";
}

bool PodeOperar() { return !g_killSwitch && !g_travadoDia && !g_stopDiaEA; }

//--- trava de reentrada: stop da nova operacao + perda do dia cabe nos limites?
bool CabeNoLimiteDiario(double riscoUSD)
{
   if(InpStopMaxDiarioUSD > 0 && (-g_resultDiaEA) + riscoUSD > StopMaxDiaUSD())
   {
      LogD(StringFormat("recusado: perda do dia %.2f + risco %.2f > limite diario EA %.2f", -g_resultDiaEA, riscoUSD, StopMaxDiaUSD()));
      return false;
   }
   if(InpAtivarModoMesa && InpMaxDrawdownDiarioPct > 0)
   {
      double limite = g_diaBase * InpMaxDrawdownDiarioPct / 100.0;
      if(MathMax(0.0, g_ddDiaUSD) + riscoUSD > limite)
      {
         LogD(StringFormat("recusado: DD do dia %.2f + risco %.2f > limite da mesa %.2f", g_ddDiaUSD, riscoUSD, limite));
         return false;
      }
   }
   return true;
}

//+------------------------------------------------------------------+
//| Horarios: zeragem diaria e sexta-feira                           |
//+------------------------------------------------------------------+
void ControlaHorarios()
{
   datetime brt = AgoraBRT();
   MqlDateTime s; TimeToStruct(brt, s);
   long diaBRT = (long)(brt / 86400);
   int  m = s.hour * 60 + s.min;

   //--- sexta-feira: zera tudo (sem excecao do residual)
   if(InpZerarFimDeSemana && s.day_of_week == 5)
   {
      int alvo = MinutoEnum(InpHoraFecharSexta);
      if(alvo >= 0 && m >= alvo && g_diaSexta != diaBRT)
      {
         g_diaSexta = diaBRT;
         Grupo g; LeGrupo(g);
         if(g.n > 0 || OrdersTotal() > 0) FechaTudo(InpFecharTodasContas, "zeragem de sexta");
      }
   }

   //--- zeragem diaria: cancela pendentes E fecha posicao
   int z = MinutoEnum(InpHoraZeragemDia);
   if(z >= 0 && m >= z && g_diaZeragem != diaBRT)
   {
      g_diaZeragem = diaBRT;
      bool residualProtegido = InpManterResidualSwing && g_parcialFeita;
      if(residualProtegido)
      {
         Log("zeragem diaria: residual protegido (apos parcial) mantido para swing; pendentes canceladas");
         for(int i = OrdersTotal() - 1; i >= 0; i--)
         {
            ulong tk = OrderGetTicket(i);
            if(OrderSelect(tk) && OrderGetString(ORDER_SYMBOL) == _Symbol && (ulong)OrderGetInteger(ORDER_MAGIC) == InpMagicNumber)
               trade.OrderDelete(tk);
         }
      }
      else
         FechaTudo(false, "zeragem diaria");
   }
}

//+------------------------------------------------------------------+
//| 2. Camada macro: zonas de dominio                                |
//+------------------------------------------------------------------+
void CalculaZonas()
{
   ArrayResize(g_zonaCompra, 0);
   ArrayResize(g_zonaVenda, 0);
   MqlRates r[];
   ArraySetAsSeries(r, true);
   int n = CopyRates(_Symbol, InpTF_Macro, 1, InpZonaLookback, r); // so barras fechadas, r[0] = mais nova
   int F = MathMax(1, InpZonaFractal), J = MathMax(F, InpZonaJanela);
   if(n < 2 * F + 2) return;

   for(int i = F; i < n - F; i++)
   {
      //--- pivo de fundo -> zona compradora
      bool piv = true;
      for(int k = 1; k <= F && piv; k++) if(r[i - k].low < r[i].low || r[i + k].low <= r[i].low) piv = false;
      if(piv)
      {
         double antes = r[i].high, depois = r[i].high;
         for(int k = i + 1; k <= MathMin(n - 1, i + J); k++) antes  = MathMax(antes,  r[k].high);
         for(int k = i - 1; k >= MathMax(0, i - J);     k--) depois = MathMax(depois, r[k].high);
         double queda  = (antes  - r[i].low) / r[i].low * 100.0;
         double reacao = (depois - r[i].low) / r[i].low * 100.0;
         if(queda >= InpZonaMovMinPct && reacao >= InpZonaMovMinPct)
         {
            int z = ArraySize(g_zonaCompra); ArrayResize(g_zonaCompra, z + 1); g_zonaCompra[z] = r[i].low;
         }
      }
      //--- pivo de topo -> zona vendedora
      piv = true;
      for(int k = 1; k <= F && piv; k++) if(r[i - k].high > r[i].high || r[i + k].high >= r[i].high) piv = false;
      if(piv)
      {
         double antes = r[i].low, depois = r[i].low;
         for(int k = i + 1; k <= MathMin(n - 1, i + J); k++) antes  = MathMin(antes,  r[k].low);
         for(int k = i - 1; k >= MathMax(0, i - J);     k--) depois = MathMin(depois, r[k].low);
         double alta   = (r[i].high - antes)  / r[i].high * 100.0;
         double reacao = (r[i].high - depois) / r[i].high * 100.0;
         if(alta >= InpZonaMovMinPct && reacao >= InpZonaMovMinPct)
         {
            int z = ArraySize(g_zonaVenda); ArrayResize(g_zonaVenda, z + 1); g_zonaVenda[z] = r[i].high;
         }
      }
   }
   LogD(StringFormat("zonas macro (%s): %d compradoras, %d vendedoras", EnumToString(InpTF_Macro), ArraySize(g_zonaCompra), ArraySize(g_zonaVenda)));
}

double RefVariacao() { return iClose(_Symbol, PERIOD_D1, 1); }

double VariacaoPct(double p)
{
   double ref = RefVariacao();
   return (ref > 0) ? (p / ref - 1.0) * 100.0 : 0;
}

bool NaZonaMacro(int lado, double p)
{
   double tol = p * InpZonaTolPct / 100.0;
   if(lado == 0) { for(int i = 0; i < ArraySize(g_zonaCompra); i++) if(MathAbs(p - g_zonaCompra[i]) <= tol) return true; }
   else          { for(int i = 0; i < ArraySize(g_zonaVenda);  i++) if(MathAbs(p - g_zonaVenda[i])  <= tol) return true; }
   return false;
}

bool NaZonaVariacao(int lado, double p)
{
   double v = VariacaoPct(p);
   return (lado == 0) ? (v <= -InpVariacaoMinimaPct) : (v >= InpVariacaoMinimaPct);
}

bool ZonaAtiva(int lado, double p)
{
   bool m = NaZonaMacro(lado, p), v = NaZonaVariacao(lado, p);
   switch(InpModoZona)
   {
      case 1:  return m && v;
      case 2:  return m;
      case 3:  return v;
      default: return m || v;
   }
}

//--- "nao compra topo, nao vende fundo"
bool Proibida(int lado, double p)
{
   double var = VariacaoPct(p);
   if(lado == 0)
   {
      double mx = iHigh(_Symbol, PERIOD_D1, 0);
      return (var >= InpVariacaoMinimaPct && mx > 0 && p >= mx * (1.0 - InpProibidaTolPct / 100.0));
   }
   double mn = iLow(_Symbol, PERIOD_D1, 0);
   return (var <= -InpVariacaoMinimaPct && mn > 0 && p <= mn * (1.0 + InpProibidaTolPct / 100.0));
}

double AmplitudeInterPct()
{
   int n = MathMax(1, InpVolatJanela);
   int ih = iHighest(_Symbol, InpTF_Inter, MODE_HIGH, n, 0);
   int il = iLowest(_Symbol, InpTF_Inter, MODE_LOW, n, 0);
   if(ih < 0 || il < 0) return 0;
   double h = iHigh(_Symbol, InpTF_Inter, ih), l = iLow(_Symbol, InpTF_Inter, il);
   return (l > 0) ? (h - l) / l * 100.0 : 0;
}

bool VolatilidadeOk() { return AmplitudeInterPct() >= InpVolatMinPct; }

//+------------------------------------------------------------------+
//| Agregador de 15 segundos                                         |
//+------------------------------------------------------------------+
void Agrega15s(MqlTick &t)
{
   if(!InpUsarAgregador15s) return;
   long bucket = (long)(t.time_msc / 15000);
   double p = t.bid;
   long vol = InpUsarVolumeReal && t.volume > 0 ? (long)t.volume : 1;

   if(bucket != g_cur15Bucket)
   {
      if(g_cur15Bucket >= 0)
      {
         int n = ArraySize(g_b15);
         if(n >= 600) { ArrayCopy(g_b15, g_b15, 0, 100, n - 100); n -= 100; ArrayResize(g_b15, n); }
         ArrayResize(g_b15, n + 1);
         g_b15[n] = g_cur15;
         g_novaMicro = g_usar15s;
         if(!g_15sDecidido)
         {
            g_15sFechados++;
            g_15sTicks += g_cur15.v;
            if(g_15sFechados >= 40)
            {
               g_15sDecidido = true;
               double media = (double)g_15sTicks / g_15sFechados;
               if(media < 3.0 && !InpUsarVolumeReal)
               {
                  g_usar15s = false;
                  Log(StringFormat("ATENCAO: %.1f ticks por candle de 15s (testador sem ticks reais?) -> usando %s nativo", media, EnumToString(InpTF_Micro)));
               }
               else
               {
                  g_usar15s = true;
                  Log(StringFormat("agregador 15s ATIVO (%.1f ticks por candle)", media));
               }
            }
         }
      }
      g_cur15Bucket = bucket;
      g_cur15.t = (datetime)(bucket * 15);
      g_cur15.o = p; g_cur15.h = p; g_cur15.l = p; g_cur15.c = p; g_cur15.v = vol;
   }
   else
   {
      if(p > g_cur15.h) g_cur15.h = p;
      if(p < g_cur15.l) g_cur15.l = p;
      g_cur15.c = p;
      g_cur15.v += vol;
   }
}

//--- barras micro FECHADAS, a[0] = a mais recente
int LeMicro(Barra &a[], int n)
{
   if(g_usar15s)
   {
      int tot = ArraySize(g_b15);
      int m = MathMin(n, tot);
      ArrayResize(a, m);
      for(int i = 0; i < m; i++) a[i] = g_b15[tot - 1 - i];
      return m;
   }
   MqlRates r[];
   ArraySetAsSeries(r, true);
   int c = CopyRates(_Symbol, InpTF_Micro, 1, n, r);
   if(c <= 0) return 0;
   ArrayResize(a, c);
   for(int i = 0; i < c; i++)
   {
      a[i].t = r[i].time; a[i].o = r[i].open; a[i].h = r[i].high; a[i].l = r[i].low; a[i].c = r[i].close;
      a[i].v = (InpUsarVolumeReal && r[i].real_volume > 0) ? r[i].real_volume : r[i].tick_volume;
   }
   return c;
}

//--- espelhamento: lado 0 usa o preco, lado 1 usa -preco (topo vira fundo)
double MH(Barra &b, int lado) { return lado == 0 ? b.h : -b.l; }
double ML(Barra &b, int lado) { return lado == 0 ? b.l : -b.h; }
double MC(Barra &b, int lado) { return lado == 0 ? b.c : -b.c; }
double Real(double x, int lado) { return lado == 0 ? x : -x; }

void ResetSetup(int lado) { g_setup[lado].estado = 0; g_setup[lado].barras = 0; g_setup[lado].novasMin = 0; }

string NomeLado(int lado) { return lado == 0 ? "COMPRA" : "VENDA"; }

//+------------------------------------------------------------------+
//| 3-4. Evento de liquidez + falseada (ondas 1-2-3)                 |
//+------------------------------------------------------------------+
void ProcessaLado(int lado, Barra &a[], int n)
{
   Setup s = g_setup[lado];
   Barra b = a[0];

   if(s.estado == 0)
   {
      int nf = MathMin(InpBarrasFundo, n - 1);
      int nm = MathMin(InpMediaBarras, n - 1);
      if(nf < 3 || nm < 3) return;

      double minAnt = DBL_MAX;
      for(int i = 1; i <= nf; i++) minAnt = MathMin(minAnt, ML(a[i], lado));
      if(ML(b, lado) >= minAnt) return;                       // nao violou o fundo anterior

      if(!ZonaAtiva(lado, lado == 0 ? b.l : b.h)) return;     // fora da zona de dominio / variacao

      double sr = 0, sv = 0;
      for(int i = 1; i <= nm; i++) { sr += a[i].h - a[i].l; sv += (double)a[i].v; }
      double mr = sr / nm, mv = sv / nm;
      bool amp = (b.h - b.l) >= InpFatorAmplitude * mr && mr > 0;
      bool vol = (double)b.v >= InpFatorVolume * mv && mv > 0;
      bool ev  = (InpEventoModo == 1) ? (amp && vol) : (amp || vol);
      if(!ev) return;

      s.estado   = 1;
      s.fundo    = ML(b, lado);
      s.topo1    = MH(b, lado);
      s.refMax   = MH(b, lado);
      s.fundo2   = 0;
      s.barras   = 0;
      s.novasMin = 0;
      s.tEvento  = b.t;
      g_setup[lado] = s;
      LogD(StringFormat("evento de liquidez %s: varreu %.*f (amplitude %s, volume %s, var dia %.2f%%)",
           NomeLado(lado), _Digits, Real(s.fundo, lado), amp ? "SIM" : "nao", vol ? "SIM" : "nao", VariacaoPct(b.c)));
      return;
   }

   s.barras++;
   if(s.barras > InpValidadeBarras)
   {
      LogD(StringFormat("setup %s expirou sem gatilho", NomeLado(lado)));
      ResetSetup(lado);
      return;
   }

   //--- continuou violando: ainda varrendo (ou rompimento verdadeiro)
   if(ML(b, lado) < s.fundo)
   {
      s.novasMin++;
      if(s.novasMin > InpMaxNovasMinimas)
      {
         LogD(StringFormat("setup %s cancelado: rompimento com continuidade (%d novos extremos)", NomeLado(lado), s.novasMin));
         ResetSetup(lado);
         return;
      }
      s.fundo  = ML(b, lado);
      s.topo1  = MH(b, lado);
      s.refMax = MH(b, lado);
      s.estado = 1;
      g_setup[lado] = s;
      return;
   }

   bool gatilho = false;
   if(!InpExigirOnda3)
   {
      //--- maxima maior que as anteriores desde o evento
      if(MC(b, lado) > s.refMax) gatilho = true;
      s.refMax = MathMax(s.refMax, MH(b, lado));
   }
   else if(s.estado == 1)
   {
      if(MH(b, lado) >= s.topo1) s.topo1 = MH(b, lado);              // onda 1 crescendo
      else if(s.topo1 - s.fundo >= InpOnda1MinPts)                    // respiro: comeca a onda 2
      {
         s.estado = 2;
         s.fundo2 = ML(b, lado);
      }
   }
   else // estado 2
   {
      s.fundo2 = MathMin(s.fundo2, ML(b, lado));
      if(MC(b, lado) > s.topo1)
      {
         double onda1 = s.topo1 - s.fundo;
         double ret = (onda1 > 0) ? (s.topo1 - s.fundo2) / onda1 * 100.0 : 0;
         if(ret >= InpOnda2RetMin) gatilho = true;
         else { s.topo1 = MH(b, lado); s.estado = 1; }                // respiro raso: onda 1 continua
      }
      else if(MH(b, lado) > s.topo1) { s.topo1 = MH(b, lado); s.estado = 1; }
   }

   g_setup[lado] = s;
   if(gatilho)
   {
      double defesa = Real(s.fundo, lado);
      LogD(StringFormat("GATILHO %s (falseada%s): defesa %.*f", NomeLado(lado), InpExigirOnda3 ? " + onda 3" : "", _Digits, defesa));
      ResetSetup(lado);
      Entrar(lado, defesa, "JUST");
   }
}

//+------------------------------------------------------------------+
//| 5. Entrada / reentrada                                           |
//+------------------------------------------------------------------+
double OrigemMovimento(int lado)
{
   int n = MathMax(2, InpOrigemBarras);
   if(lado == 0)
   {
      int i = iHighest(_Symbol, InpTF_Inter, MODE_HIGH, n, 0);
      return (i >= 0) ? iHigh(_Symbol, InpTF_Inter, i) : 0;
   }
   int i = iLowest(_Symbol, InpTF_Inter, MODE_LOW, n, 0);
   return (i >= 0) ? iLow(_Symbol, InpTF_Inter, i) : 0;
}

void Entrar(int lado, double defesa, string motivo, double alvoFixo = 0)
{
   if(!PodeOperar())       { LogD("sinal ignorado: " + g_statusMesa); return; }
   if(!JanelaAberta())     { LogD("sinal ignorado: fora da janela de horario"); return; }
   MqlTick t;
   if(!PrecoSano(t))       { LogD("sinal ignorado: quote invalido/spread alto"); return; }
   if(!VolatilidadeOk())   { LogD(StringFormat("sinal ignorado: mercado travado (amplitude %.2f%% < %.2f%%)", AmplitudeInterPct(), InpVolatMinPct)); return; }
   double e = (lado == 0) ? t.ask : t.bid;
   if(Proibida(lado, e))   { LogD(StringFormat("sinal %s ignorado: regiao PROIBIDA (var dia %.2f%%)", NomeLado(lado), VariacaoPct(e))); return; }

   double vpp = ValorPorPreco();
   if(vpp <= 0) { Log("valor por preco indisponivel"); return; }
   int d = (lado == 0) ? 1 : -1;

   Grupo g; LeGrupo(g);
   if(g.n > 0 && g.lado != lado) { LogD("sinal contrario a posicao aberta ignorado"); return; }

   //--- SL tecnico: folga alem do extremo varrido (nunca colado)
   double sl = defesa - d * InpFolgaSLPts;
   if(d * (e - sl) < InpSLMinPts) sl = e - d * InpSLMinPts;

   if(g.n == 0)
   {
      double lote  = LoteEntrada();
      double risco = d * (e - sl);
      double riscoUSD = risco * vpp * lote;

      //--- alvo: origem do movimento, limitado pelo alvo financeiro
      double distAlvo;
      if(alvoFixo > 0) distAlvo = d * (alvoFixo - e);
      else
      {
         double origem = OrigemMovimento(lado);
         distAlvo = d * (origem - e);
         if(InpAlvoPrincipalUSD > 0)
         {
            double distFin = AlvoUSD() / (vpp * lote);
            if(distFin < distAlvo) distAlvo = distFin;
         }
      }
      if(distAlvo <= 0) { LogD("sinal ignorado: sem espaco ate a origem do movimento"); return; }
      double payoff = distAlvo / risco;
      if(payoff < InpPayoffMinimo)
      {
         LogD(StringFormat("sinal %s ignorado: payoff %.2f < %.2f (risco %.2f, alvo %.2f)", NomeLado(lado), payoff, InpPayoffMinimo, risco, distAlvo));
         return;
      }
      if(InpStopMaxOperacaoUSD > 0 && riscoUSD > StopMaxOpUSD())
      {
         LogD(StringFormat("sinal %s ignorado: risco %.2f > stop maximo por operacao %.2f", NomeLado(lado), riscoUSD, StopMaxOpUSD()));
         return;
      }
      if(!CabeNoLimiteDiario(riscoUSD)) return;

      double tp = e + d * distAlvo;
      if(EnviaMercado(lado, lote, sl, tp, motivo))
      {
         g_lado = lado; g_volInicial = lote; g_volAdicional = 0; g_reentradas = 0;
         g_parcialFeita = false; g_defesa = defesa; g_risco1R = risco; g_slPendente = 0;
         SalvaEstadoPosicao();
         Log(StringFormat("entrada %s: risco %.2f (%.2f na moeda da conta), payoff %.2f, var dia %.2f%%", NomeLado(lado), risco, riscoUSD, payoff, VariacaoPct(e)));
      }
      return;
   }

   //--- reentrada (preco medio planejado)
   if(g_parcialFeita)                         { LogD("reentrada ignorada: parcial ja realizada"); return; }
   if(g_reentradas >= InpMaxReentradas)       { LogD("reentrada ignorada: maximo de reentradas"); return; }
   if(d * (g.medio - e) < InpDistMinReentradaPts) { LogD("reentrada ignorada: preco nao esta contra o medio"); return; }

   double slNovo = g.sl;
   if(slNovo == 0 || d * (slNovo - sl) > 0) slNovo = sl;     // o mais distante dos dois
   if(d * (e - slNovo) <= InpSLMinPts / 2) { LogD("reentrada ignorada: preco colado no SL"); return; }
   double loteAdd = LoteReentrada();
   double volTot  = g.vol + loteAdd;
   double medioN  = (g.medio * g.vol + e * loteAdd) / volTot;
   double riscoUSD = d * (medioN - slNovo) * vpp * volTot;
   double riscoAtual = (g.sl > 0) ? d * (g.medio - g.sl) * vpp * g.vol : 0;
   if(InpStopMaxOperacaoUSD > 0 && riscoUSD > StopMaxOpUSD())
   {
      LogD(StringFormat("reentrada ignorada: risco total %.2f > stop maximo por operacao %.2f", riscoUSD, StopMaxOpUSD()));
      return;
   }
   if(!CabeNoLimiteDiario(MathMax(0.0, riscoUSD - riscoAtual))) return;

   if(EnviaMercado(lado, loteAdd, slNovo, g.tp, motivo + " reentrada"))
   {
      g_reentradas++;
      g_volAdicional += loteAdd;
      if(d * (g_defesa - defesa) > 0) g_defesa = defesa;     // defesa mais profunda
      SalvaEstadoPosicao();
      AplicaSLTP(slNovo, g.tp);
      Log(StringFormat("reentrada %d/%d: medio %.*f -> %.*f, risco total %.2f (moeda da conta)", g_reentradas, InpMaxReentradas, _Digits, g.medio, _Digits, medioN, riscoUSD));
   }
}

//--- setup auxiliar: maximas e minimas no M15 durante aceleracao
void SetupM15()
{
   if(!InpAtivarSetupM15) return;
   Grupo g; LeGrupo(g);
   if(g.n > 0) return;
   datetime t0 = iTime(_Symbol, InpTF_Inter, 0);
   if(t0 == g_ultM15Setup) return;                          // 1 entrada por barra

   MqlRates r[];
   ArraySetAsSeries(r, true);
   int nm = MathMax(3, InpMediaBarras);
   if(CopyRates(_Symbol, InpTF_Inter, 1, nm + 1, r) < nm + 1) return;
   double sr = 0;
   for(int i = 1; i <= nm; i++) sr += r[i].high - r[i].low;
   double mr = sr / nm;
   double rg = r[0].high - r[0].low;
   if(mr <= 0 || rg < InpFatorAmplitude * mr) return;      // barra anterior nao acelerou

   MqlTick t;
   if(!PrecoSano(t)) return;
   int lado = -1;
   if(r[0].close > r[0].open && t.ask > r[0].high) lado = 0;
   if(r[0].close < r[0].open && t.bid < r[0].low)  lado = 1;
   if(lado < 0) return;

   g_ultM15Setup = t0;
   double e = (lado == 0) ? t.ask : t.bid;
   double defesa = (lado == 0) ? r[0].low : r[0].high;
   int d = (lado == 0) ? 1 : -1;
   double sl = defesa - d * InpFolgaSLPts;
   double risco = MathMax(InpSLMinPts, d * (e - sl));
   double alvo = e + d * InpPayoffMinimo * risco;
   LogD(StringFormat("setup M15 %s: rompimento da %s da barra de aceleracao", NomeLado(lado), lado == 0 ? "maxima" : "minima"));
   Entrar(lado, defesa, "M15", alvo);
}

//+------------------------------------------------------------------+
//| 6. Gestao: alivio, parcial, risco zero, descaracterizacao        |
//+------------------------------------------------------------------+
void Gerencia()
{
   Grupo g; LeGrupo(g);
   if(g.n == 0)
   {
      if(g_lado >= 0) { Log("operacao encerrada"); ZeraEstadoPosicao(); }
      return;
   }
   if(g_lado < 0)
   {
      //--- posicao sem estado (EA reiniciado sem globais): assume entrada unica
      g_lado = g.lado; g_volInicial = g.vol; g_risco1R = (g.sl > 0) ? MathAbs(g.medio - g.sl) : InpSLMinPts;
      g_defesa = (g.sl > 0) ? g.sl : g.medio; SalvaEstadoPosicao();
      Log("posicao existente adotada");
   }

   MqlTick t;
   if(!PrecoSano(t)) return;
   int lado = g.lado, d = (lado == 0) ? 1 : -1;
   double px = (lado == 0) ? t.bid : t.ask;                  // preco de saida
   double favor = d * (px - g.medio);
   double vpp = ValorPorPreco();
   double dmin = DistMinStop();

   //--- SL de risco zero pendente (o preco ainda nao permitia)
   if(g_slPendente > 0 && d * (px - g_slPendente) > dmin && (g.sl == 0 || d * (g_slPendente - g.sl) > 0))
   {
      if(AplicaSLTP(g_slPendente, g.tp)) { Log(StringFormat("SL de risco zero aplicado em %.*f", _Digits, g_slPendente)); g_slPendente = 0; SalvaEstadoPosicao(); }
      LeGrupo(g);
   }

   //--- alivio rapido do lote adicional no preco medio
   if(InpAlivioRapidoMedio && g_volAdicional > 0 && favor >= InpAlivioFolgaPts)
   {
      double f = FechaVolume(MathMin(g_volAdicional, g.vol - g_volMin), "alivio do lote adicional");
      if(f > 0) { g_volAdicional = MathMax(0.0, NormVolume(g_volAdicional - f)); SalvaEstadoPosicao(); }
      LeGrupo(g);
      if(g.n == 0) return;
      favor = d * (px - g.medio);
   }

   //--- parcial
   double distParcial = (InpDistanciaParcialPts > 0) ? InpDistanciaParcialPts : g_risco1R;
   if(!g_parcialFeita && distParcial > 0 && favor >= distParcial)
   {
      double vParc = NormVolume(g.vol * InpPercentualParcial / 100.0);
      if(InpAlivioRapidoMedio && g_volAdicional > vParc) vParc = NormVolume(g_volAdicional);
      if(g.vol - vParc < g_volMin - 1e-9) vParc = NormVolume(g.vol - g_volMin);
      double novoSL = 0;
      double medio = g.medio;
      double fechouParc = 0;
      if(InpPercentualParcial > 0 && vParc >= g_volMin - 1e-9)
      {
         double f = FechaVolume(vParc, "PARCIAL");
         if(f <= 0) return;
         fechouParc = f;
         double ganho = favor * vpp * f;                     // realizado (estimado no preco de disparo)
         double resto = g.vol - f;
         if(InpModoRiscoZero == 1 && vpp > 0 && resto > 0) novoSL = medio - d * ganho / (vpp * resto);
         else                                                novoSL = medio + d * InpBEOffsetPts;
      }
      else
         novoSL = medio + d * InpBEOffsetPts;                // 1 lote minimo: so BE

      g_parcialFeita = true;
      g_volAdicional = 0;
      LeGrupo(g);
      if(g.n == 0) { SalvaEstadoPosicao(); return; }

      double tp = g.tp;
      if(InpManterResidualSwing && g_risco1R > 0)
      {
         double tpSwing = medio + d * InpAlvoSwingR * g_risco1R;
         if(tp == 0 || d * (tpSwing - tp) > 0) tp = tpSwing;
      }
      novoSL = NormPreco(novoSL);
      string slMsg;
      if(g.sl == 0 || d * (novoSL - g.sl) > 0)
      {
         if(d * (px - novoSL) > dmin) { AplicaSLTP(novoSL, tp); slMsg = StringFormat("SL movido para %.*f (risco zero)", _Digits, novoSL); }
         else { g_slPendente = novoSL; AplicaSLTP(g.sl, tp); slMsg = StringFormat("SL de risco zero %.*f PENDENTE (preco nao permite)", _Digits, novoSL); }
      }
      else { AplicaSLTP(g.sl, tp); slMsg = StringFormat("SL mantido em %.*f (ja melhor que o BE %.*f)", _Digits, g.sl, _Digits, novoSL); }
      SalvaEstadoPosicao();
      if(fechouParc > 0)
         Log(StringFormat("PARCIAL feita a %.2f do medio (%.2f lote realizado): %s, TP -> %.*f, residual %.2f lote", favor, fechouParc, slMsg, _Digits, tp, g.vol));
      else
         Log(StringFormat("BE sem parcial (lote minimo nao divide) a %.2f do medio: %s, TP -> %.*f", favor, slMsg, _Digits, tp));
   }

   //--- stop por descaracterizacao: barra do TF intermediario fecha alem da defesa
   datetime ti = iTime(_Symbol, InpTF_Inter, 0);
   if(ti != g_ultInter)
   {
      g_ultInter = ti;
      if(InpStopDescaracterizacao && !g_parcialFeita && g_defesa > 0)
      {
         double c1 = iClose(_Symbol, InpTF_Inter, 1);
         if(c1 > 0 && d * (c1 - g_defesa) < 0)
         {
            Log(StringFormat("STOP POR DESCARACTERIZACAO: %s fechou em %.*f alem da defesa %.*f", EnumToString(InpTF_Inter), _Digits, c1, _Digits, g_defesa));
            FechaTudo(false, "descaracterizacao");
         }
      }
   }
}

//+------------------------------------------------------------------+
//| Painel                                                           |
//+------------------------------------------------------------------+
string NomeEstado(int e) { return e == 0 ? "aguardando" : e == 1 ? "onda 1" : "onda 2"; }

void Painel()
{
   MqlTick t;
   SymbolInfoTick(_Symbol, t);
   double p = t.bid;
   string zona = "NEUTRA";
   bool pc = Proibida(0, p), pv = Proibida(1, p);
   if(pc)      zona = "PROIBIDA p/ COMPRA (topo esticado)";
   else if(pv) zona = "PROIBIDA p/ VENDA (fundo esticado)";
   else if(ZonaAtiva(0, p)) zona = "COMPRADORA";
   else if(ZonaAtiva(1, p)) zona = "VENDEDORA";

   Grupo g; LeGrupo(g);
   string pos = "sem posicao";
   if(g.n > 0)
      pos = StringFormat("%s %.2f lote | PM %.*f | flutuante %.2f | reentradas %d | parcial %s",
                         g.lado == 0 ? "COMPRADO" : "VENDIDO", g.vol, _Digits, g.medio, g.flutuante, g_reentradas, g_parcialFeita ? "SIM" : "nao");

   string hwm = (InpTipoDrawdownTotal == DD_TRAILING) ? StringFormat("%.2f", g_hwm) : StringFormat("estatico %.2f", InpSaldoInicialConta);
   string s = "FALCON v2 - Metodo JUST Internacional\n";
   s += StringFormat("Horario: %s | BRT %s (offset %+d)\n", JanelaAberta() ? "JANELA ABERTA" : "fora da janela",
                     TimeToString(AgoraBRT(), TIME_MINUTES), OffsetAtual());
   s += StringFormat("Volatilidade: %s (amplitude %.2f%% / min %.2f%%)\n", VolatilidadeOk() ? "OK" : "TRAVADO", AmplitudeInterPct(), InpVolatMinPct);
   s += StringFormat("Variacao do dia: %+.2f%% (ref %.*f)\n", VariacaoPct(p), _Digits, RefVariacao());
   s += StringFormat("Zona atual: %s | zonas macro C %d / V %d\n", zona, ArraySize(g_zonaCompra), ArraySize(g_zonaVenda));
   s += StringFormat("Micro: %s | setup C: %s | setup V: %s\n", g_usar15s ? "15s" : EnumToString(InpTF_Micro),
                     NomeEstado(g_setup[0].estado), NomeEstado(g_setup[1].estado));
   s += "Posicao: " + pos + "\n";
   s += StringFormat("Risco diario EA: %.2f / limite -%.2f\n", g_resultDiaEA, StopMaxDiaUSD());
   if(InpAtivarModoMesa)
   {
      s += StringFormat("Mesa: DD diario %.2f%% (%.2f) / limite %.2f%% | DiaBase %.2f\n", g_ddDiaPct, g_ddDiaUSD, InpMaxDrawdownDiarioPct, g_diaBase);
      s += StringFormat("Mesa: DD total %.2f%% (%.2f) / limite %.2f%% | HWM %s\n", g_ddTotPct, g_ddTotUSD, InpMaxDrawdownTotalPct, hwm);
   }
   s += "Status: " + g_statusMesa;
   Comment(s);
}

//+------------------------------------------------------------------+
//| Eventos                                                          |
//+------------------------------------------------------------------+
int OnInit()
{
   g_tickSize = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   g_point    = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   g_volMin   = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   g_volMax   = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   g_volStep  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   if(g_tickSize <= 0) g_tickSize = g_point;
   if(g_volStep <= 0) g_volStep = g_volMin;

   if(InpLoteInicial < g_volMin || InpLoteReentrada < g_volMin)
   {
      Print("FALCON v2 | lote inicial/reentrada abaixo do minimo do ativo (", g_volMin, ")");
      return INIT_PARAMETERS_INCORRECT;
   }
   if(InpPercentualParcial < 0 || InpPercentualParcial > 100 || InpPayoffMinimo <= 0)
      return INIT_PARAMETERS_INCORRECT;

   ArrayResize(g_posicoes, 0);   // TANGO v7

   trade.SetExpertMagicNumber(InpMagicNumber);
   trade.SetDeviationInPoints(InpDesvioPontos);
   trade.SetTypeFillingBySymbol(_Symbol);
   trade.SetMarginMode();
   trade.LogLevel(LOG_LEVEL_ERRORS);

   g_pref = StringFormat("FALCON2_%I64u_%s_", InpMagicNumber, _Symbol);
   for(int i = 0; i < 2; i++) { ZeroMemory(g_setup[i]); g_setup[i].estado = 0; }

   //--- estado persistido
   g_diaId   = (long)GGet("diaId", -1);
   g_diaBase = GGet("diaBase", 0);
   if(g_diaId != DiaMesaId()) g_diaId = -1;                 // outro dia: GuardaMesa recalcula
   g_hwm = MathMax(GGet("hwm", 0), InpSaldoInicialConta);
   CarregaEstadoPosicao();
   g_killSwitch = false;                                    // reinicio manual libera o kill switch
   g_usar15s = false; g_15sDecidido = !InpUsarAgregador15s;

   CalculaZonas();
   g_ultMacro = iTime(_Symbol, InpTF_Macro, 0);
   g_ultInter = iTime(_Symbol, InpTF_Inter, 0);
   //--- trava de largada: limite da mesa ja estourado => nao inicia (evita fechar a conta inteira no 1o tick)
   if(InpAtivarModoMesa)
   {
      double eq0 = AccountInfoDouble(ACCOUNT_EQUITY);
      double base0 = (InpTipoDrawdownTotal == DD_STATIC) ? InpSaldoInicialConta : g_hwm;
      double dd0 = (base0 > 0) ? (base0 - eq0) / base0 * 100.0 : 0;
      if(InpMaxDrawdownTotalPct > 0 && dd0 >= InpMaxDrawdownTotalPct)
      {
         Print(StringFormat("FALCON v2 | NAO INICIADO: equity %.2f ja esta %.2f%% abaixo da referencia %.2f (limite total %.2f%%). Ajuste InpSaldoInicialConta.", eq0, dd0, base0, InpMaxDrawdownTotalPct));
         return INIT_PARAMETERS_INCORRECT;
      }
   }
   GuardaMesa();
   if(g_travadoDia)
   {
      Print("FALCON v2 | NAO INICIADO: DD diario da mesa ja estourado hoje");
      return INIT_PARAMETERS_INCORRECT;
   }
   if(!MQLInfoInteger(MQL_TESTER)) EventSetTimer(1);   // no testador o OnTick ja roda a guarda

   AtualizarArrayPosicoes();   // TANGO v7
   Log(StringFormat("trailing TANGO v7 %s | start %.0f limit %.0f diff1 %.0f diff2 %.0f (points) | %s",
       InpTrailingStop ? "LIGADO" : "desligado", InpTrailingStopStart, InpTrailingStopLimit, InpTrailingStopDiff1, InpTrailingStopDiff2,
       InpTrailingPorCandle ? "1x por candle " + EnumToString((ENUM_TIMEFRAMES)_Period) + " (ref = fechamento anterior)" : "por tick"));

   double vpp = ValorPorPreco();
   Log(StringFormat("FALCON v2 JUST iniciado | %s | magic %I64u | lote %.2f (min %.2f passo %.2f) | %.2f %s por 1,00 de preco por lote | conta %s | filling %s | offset BRT %+d",
       _Symbol, InpMagicNumber, LoteEntrada(), g_volMin, g_volStep, vpp, AccountInfoString(ACCOUNT_CURRENCY),
       AccountInfoInteger(ACCOUNT_MARGIN_MODE) == ACCOUNT_MARGIN_MODE_RETAIL_HEDGING ? "HEDGING" : "NETTING",
       EnumToString((ENUM_ORDER_TYPE_FILLING)trade.RequestTypeFilling()), OffsetAtual()));
   return INIT_SUCCEEDED;
}

void OnDeinit(const int reason)
{
   EventKillTimer();
   SalvaEstadoPosicao();
   ArrayFree(g_posicoes);   // TANGO v7
   Comment("");
}

void OnTrade() { g_histSujo = true; }

void OnTradeTransaction(const MqlTradeTransaction &trans, const MqlTradeRequest &req, const MqlTradeResult &res)
{
   if(trans.type == TRADE_TRANSACTION_DEAL_ADD) g_histSujo = true;

   //--- TANGO v7 / QUEN v37 (copiado sem alteracao): registra/remove os tickets do trailing stop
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

void OnTimer()
{
   GuardaMesa();
   ControlaHorarios();
   if(!MQLInfoInteger(MQL_TESTER)) Painel();
}

void OnTick()
{
   //--- 1. protecao da mesa SEMPRE primeiro
   GuardaMesa();
   ControlaHorarios();

   MqlTick t;
   if(SymbolInfoTick(_Symbol, t) && t.bid > 0) Agrega15s(t);

   //--- macro
   datetime tm = iTime(_Symbol, InpTF_Macro, 0);
   if(tm != g_ultMacro) { g_ultMacro = tm; CalculaZonas(); }

   //--- gestao da posicao aberta (trailing do TANGO v7 antes, como no TANGO)
   ApplyTrailingStop(_Symbol);
   Gerencia();

   //--- nova barra micro (15s ou TF micro nativo)
   bool nova = false;
   if(g_usar15s) { nova = g_novaMicro; g_novaMicro = false; }
   else if(g_15sDecidido)
   {
      datetime tmi = iTime(_Symbol, InpTF_Micro, 0);
      if(tmi != g_ultMicroTF) { g_ultMicroTF = tmi; nova = true; }
   }
   if(nova)
   {
      Barra a[];
      int need = MathMax(InpBarrasFundo, InpMediaBarras) + 2;
      int n = LeMicro(a, need);
      if(n >= MathMin(need, 8))
      {
         ProcessaLado(0, a, n);
         ProcessaLado(1, a, n);
      }
   }

   SetupM15();

   if(MQLInfoInteger(MQL_VISUAL_MODE) || !MQLInfoInteger(MQL_TESTER)) Painel();
}

//+------------------------------------------------------------------+
//| OnTester composto da casa (copiado literal do TANGO v7)          |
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
//| GUIA RAPIDO DE PARAMETROS (backtest)                             |
//+------------------------------------------------------------------+
//|                                                                  |
//| XAUUSD (MetaQuotes-Demo: 2 digitos, contrato 100 oz, 0,01 lote = |
//| US$1 por 1,00 de preco; hedging; filling FOK)                    |
//|   InpLoteInicial 0.01 (ou 0.10) | InpLoteReentrada = inicial     |
//|   InpUsarModo24h false | NY 10:30-17:00 + Asia 21:00-23:30 BRT   |
//|   InpOffsetServidorBRT 5 + InpServidorSegueDST true              |
//|   InpPayoffMinimo 2.0 (3.0 mais seletivo) | InpMaxReentradas 1   |
//|   InpDistanciaParcialPts 15 (US$15 no preco; roteiro: 12-15 vs 9 |
//|   de risco) | InpPercentualParcial 50                            |
//|   InpFolgaSLPts 1.0 | InpSLMinPts 2.0 | InpOnda1MinPts 2.0       |
//|   InpSpreadMaxPts 1.0 | InpVariacaoMinimaPct 1.0                 |
//|   Com 0.10 lote: InpStopMaxOperacaoUSD 30-60, InpAlvoPrincipalUSD|
//|   150-200, InpStopMaxDiarioUSD ~150.                             |
//|   Com 0.01 lote: dividir os tres por 10 (3-6 / 15-20 / 15).      |
//|   Testador: M1 OHLC => o agregador 15s cai sozinho para M1       |
//|   (log "ATENCAO"); com "Every tick based on real ticks" usa 15s. |
//|                                                                  |
//| BTCUSD (NAO existe no MetaQuotes-Demo desta maquina - conferir   |
//| digitos, contrato e tick value na corretora antes de usar)       |
//|   InpUsarModo24h true | InpVariacaoMinimaPct 1.0 (BTC anda 2-4%  |
//|   ao dia: 1.5-2.0 e mais seletivo)                               |
//|   Distancias "Pts" escalam com o PRECO do BTC (~25x o ouro):     |
//|   InpFolgaSLPts ~25 | InpSLMinPts ~50 | InpOnda1MinPts ~50 |     |
//|   InpDistanciaParcialPts ~400 | InpSpreadMaxPts ~30              |
//|   InpZonaTolPct 0.30 | InpZonaMovMinPct 1.5 | InpVolatMinPct 0.40|
//|   Lote 0.01 (contrato 1 BTC => US$0,01 por 1,00 de preco):       |
//|   InpStopMaxOperacaoUSD 2 | InpAlvoPrincipalUSD 4 (2:1) ou 40/80 |
//|   para alvo longo com 0.20-0.25 lote.                            |
//|                                                                  |
//| CALIBRAR OS LIMITES USD QUANDO MUDAR O LOTE                      |
//|   O risco em USD e linear no lote:                               |
//|     riscoUSD = distancia_do_stop(preco) x valor_por_preco x lote |
//|   Logo, ao multiplicar InpLoteInicial por K, multiplique         |
//|   InpStopMaxOperacaoUSD, InpAlvoPrincipalUSD e                   |
//|   InpStopMaxDiarioUSD pelo mesmo K. Exemplos:                    |
//|   - Ouro 0.01 -> 0.10 (K=10): stop 5 -> 50, alvo 15 -> 150.      |
//|   - Bitcoin 0.01 -> 0.20 (K=20): stop 2 -> 40, alvo 4 -> 80.     |
//|   Se o stop tecnico (fundo varrido + folga) custar mais que      |
//|   InpStopMaxOperacaoUSD, o EA NAO entra (nao reduz o lote abaixo |
//|   do inicial). O log "risco X > stop maximo" mostra quanto falta.|
//|   Com InpSaldoPorLote > 0 o lote e os tres limites escalam       |
//|   sozinhos pelo saldo (1 lote inicial a cada X de saldo).        |
//+------------------------------------------------------------------+

//+------------------------------------------------------------------+
//| Trailing stop do TANGO v7 (linhas 1051-1330). Trocas so de nome: |
//| m_bot.m_trade->trade, InpSlippage->InpDesvioPontos,              |
//| m_bot.m_magic_number->InpMagicNumber, m_nomeAtivo->_Symbol,      |
//| m_bot.PrecoSano(symbol)->PrecoSano(tick) do FALCON v2            |
//+------------------------------------------------------------------+
void ApplyTrailingStop(string symbol)
{
   if(!InpTrailingStop) return;
   MqlTick tkTrail; if(!PrecoSano(tkTrail)) return; // FALCON v2: PrecoSano proprio (feed corrompido -> nao move SL)

   //--- QUEN v28 (copiado): por candle, o trailing roda 1x na abertura de cada candle e usa o
   //    fechamento do candle anterior como preco de referencia (igual no teste e
   //    ao vivo; por tick o resultado depende de quantos ticks o terminal recebe)
   double refClose = 0;
   if(InpTrailingPorCandle)
   {
      ENUM_TIMEFRAMES tfTrail = (ENUM_TIMEFRAMES)_Period;   // FALCON v2: timeframe do grafico (QUEN: m_intervalo_tempo_grafico)
      datetime barTime = iTime(symbol, tfTrail, 0);
      if(barTime == 0 || barTime == g_lastBarTimeTrail) return;
      refClose = iClose(symbol, tfTrail, 1);
      if(refClose <= 0) return;
      g_lastBarTimeTrail = barTime;
   }

   double point = SymbolInfoDouble(symbol, SYMBOL_POINT);

   for(int i = PositionsTotal() - 1; i >= 0; i--) {
      ulong ticket = PositionGetTicket(i);
      if(!PositionSelectByTicket(ticket))              continue;
      if(PositionGetInteger(POSITION_MAGIC) != InpMagicNumber) continue;
      if(PositionGetString(POSITION_SYMBOL) != symbol) continue;

      double openPrice = PositionGetDouble(POSITION_PRICE_OPEN);
      double currentPrice = PositionGetDouble(POSITION_PRICE_CURRENT);
      double currentSL = PositionGetDouble(POSITION_SL);
      double currentTP = PositionGetDouble(POSITION_TP);
      double bid       = SymbolInfoDouble(symbol, SYMBOL_BID);
      double ask       = SymbolInfoDouble(symbol, SYMBOL_ASK);
      long   posType   = PositionGetInteger(POSITION_TYPE);

      if(currentTP == 0) continue;

      double profit  = 0;
      double newSL   = 0;

      datetime time = TimeCurrent();
      
      MqlDateTime data;
      TimeToStruct(time, data);
      if(data.day == 19 && data.mon == 6 && data.year == 2026 && data.hour == 16 && data.min == 31 && data.sec == 13){
         Print("teste");
      }      
      
      int idx = BuscarIndicePorTicket(ticket);
      if(idx < 0){
         continue;
      }

      if(profit > 0 && g_posicoes[idx].ultmGainTime > 0 && time - g_posicoes[idx].ultmGainTime >= 3200) {
         if(trade.PositionClose(ticket, InpDesvioPontos)){
            numTime++;
            continue;
         }
      }
      
      if(posType == POSITION_TYPE_BUY){
      
         double px = InpTrailingPorCandle ? refClose : bid;   // QUEN v28: referencia do trailing
         profit = (px - openPrice) / point;

      } else if(posType == POSITION_TYPE_SELL) {
      
         double px = InpTrailingPorCandle ? refClose : ask;   // QUEN v28: referencia do trailing
         profit = (openPrice - px) / point;

      }
      
      double ultmMaxDiff = (g_posicoes[idx].ultmMax == -999999999999 ? 0: 1)*(g_posicoes[idx].ultmMax>0 && profit<0 || g_posicoes[idx].ultmMax<0 && profit>0 || g_posicoes[idx].ultmMax>0 && profit>0 && profit < g_posicoes[idx].ultmMax?-1:1)*MathAbs(g_posicoes[idx].ultmMax - profit);
      
      if(profit > InpTrailingStopStart) {
      
         if(profit <= InpTrailingStopLimit && ultmMaxDiff <= -1*MathAbs(InpTrailingStopDiff1)) {
            if(trade.PositionClose(ticket, InpDesvioPontos)){
               numTime++;
               g_posicoes[idx].ultmMaxDiff = ultmMaxDiff;
               continue;
            }
         } else if (profit > InpTrailingStopLimit && ultmMaxDiff <= -1*MathAbs(InpTrailingStopDiff2)) {
            if(trade.PositionClose(ticket, InpDesvioPontos)){
               numTime++;
               g_posicoes[idx].ultmMaxDiff = ultmMaxDiff;
               continue;
            }
         }
         
         if(profit > g_posicoes[idx].ultmMax || g_posicoes[idx].ultmMax == -999999999999) {
            g_posicoes[idx].ultmMax = profit;
            g_posicoes[idx].ultmGainTime = time;
         }
         
         g_posicoes[idx].ultmMaxDiff = ultmMaxDiff;            
         continue;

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

   return _Symbol == ativo && InpMagicNumber == mn;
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

   return _Symbol == ativo && InpMagicNumber == mn;
 }
 
//+------------------------------------------------------------------+
//| Adiciona uma nova posição ao array                               |
//+------------------------------------------------------------------+
void AdicionarPosicao(ulong ticket, double preco, long tipo)
  {
   int novoTamanho = ArraySize(g_posicoes) + 1;
   ArrayResize(g_posicoes, novoTamanho);
 
   g_posicoes[novoTamanho - 1].ticket = ticket;
   g_posicoes[novoTamanho - 1].preco  = preco;
   g_posicoes[novoTamanho - 1].tipo   = tipo;
   g_posicoes[novoTamanho - 1].profit = -999999999999;
   g_posicoes[novoTamanho - 1].ultmTP = -999999999999;
   g_posicoes[novoTamanho - 1].ultmMax = -999999999999;
   g_posicoes[novoTamanho - 1].ultmMaxDiff = -999999999999;
   g_posicoes[novoTamanho - 1].ultmMaxDiffMov = -999999999999;
   g_posicoes[novoTamanho - 1].ultmGainTime = -1;
   g_posicoes[novoTamanho - 1].sl     = 0;
   g_posicoes[novoTamanho - 1].openSL = 0;
   g_posicoes[novoTamanho - 1].distSL = 0;
   g_posicoes[novoTamanho - 1].step   = -1;
 
   PrintFormat("[" + (string)InpMagicNumber + "] - Posição adicionada: ticket=%I64u tipo=%s preco_referencia=%.5f",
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
 
   PrintFormat("[" + (string)InpMagicNumber + "] - Posição removida (fechada): ticket=%I64u", g_posicoes[idx].ticket);
 
   // desloca os elementos seguintes uma posição para trás
   for(int i = idx; i < tamanho - 1; i++)
      g_posicoes[i] = g_posicoes[i + 1];
 
   ArrayResize(g_posicoes, tamanho - 1);
}
