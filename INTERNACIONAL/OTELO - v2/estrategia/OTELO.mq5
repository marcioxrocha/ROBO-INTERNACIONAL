//+------------------------------------------------------------------+
//|                                                     OTELO v2     |
//|  Metodo JUST: bandas % da ancora diaria | Bitcoin 24/7, Forex    |
//+------------------------------------------------------------------+
//| Roteiros do usuario de 18/12/2026: "Roteiro Tecnico: Expert      |
//| Advisor MQL5 - Metodo JUST Internacional (24/7)" e o modulo de   |
//| parciais, preco medio efetivo e reentradas ("gira-gira").        |
//| Um robo por grafico (_Symbol). O sinal usa o timeframe do        |
//| grafico; o filtro de tendencia usa InpFilterTF.                  |
//|                                                                  |
//|  1. Ancora no corte diario (hora UTC): fechamento anterior, VWAP |
//|     ou POC das ultimas 24h negociadas                            |
//|  2. Bandas: ancora +-InpBandPercent% (ou media +- k desvios)     |
//|  3. Filtros: EMA200, Z-Score, volume, meio de canal, janelas de  |
//|     liquidez, spread, sessao do ativo                            |
//|  4. Gatilho: toque direto na banda ou Up Bar / Down Bar          |
//|  5. Ciclo: entrada + escalonamento (ate 3), parcial P1 com stop  |
//|     no preco medio efetivo, parcial P2 com trava de lucro,       |
//|     reentradas "gira-gira" e runner com trailing por barras      |
//|  6. Trava diaria de perda (%) e meta opcional                    |
//|                                                                  |
//| INTERPRETACOES / DESVIOS DO ROTEIRO:                             |
//|  - Conta sempre hedging (usuario, 18/12/2026): em netting o      |
//|    OnInit recusa. A secao 4 do roteiro de parciais (netting)     |
//|    nao foi feita; PositionClosePartial nem funciona em netting.  |
//|  - Spread: InpMaxSpreadPoints=300 bloquearia TODO trade de BTC   |
//|    na XM (spread ~US$30 = 3000 pontos de 0,01 em 18/12/2026).    |
//|    O limite principal e InpMaxSpreadPctStop: % da MENOR          |
//|    distancia entre SL e TP. InpMaxSpreadPoints: 0 = desligado.   |
//|    Presets 25% (EURUSD, GOLD) e 40% (BTC) sairam de UMA leitura  |
//|    do spread (18/12/2026), nao do historico.                     |
//|  - TP: o roteiro usa InpTakeProfitPct "0,40 ou 0,10". Aqui sao   |
//|    dois inputs: InpTakeProfitPct (CLASSIC_2_1) e                 |
//|    InpTakeProfitAltaPct (HIGH_WINRATE_80).                       |
//|  - Lote por OrderCalcProfit, nao por tick value (o XM nao        |
//|    converte o tick value de alguns ativos); arredonda para BAIXO.|
//|  - Ciclo = todas as posicoes do robo no ativo, da 1a entrada ate |
//|    a ultima sair. Um ciclo por vez; no maximo InpMaxCiclosDia    |
//|    ciclos por ponta por dia (padrao 1).                          |
//|  - Risco do ciclo = InpRiskPerTradePct do saldo. Lote base =     |
//|    risco / InpMaxScaleIn ate o stop da 1a entrada. Escalonamento |
//|    usa o mesmo lote, o mesmo stop e o mesmo alvo da 1a entrada.  |
//|  - O teto sqrt(patrimonio/10000) x 0,1 vale para o VOLUME TOTAL  |
//|    do ciclo (InpMaxPositionLots, fora da tabela do roteiro: 0 =  |
//|    esse teto). Com US$10k e stop de 0,20% ele manda no lote: a   |
//|    1a entrada arrisca ~0,03% (BTC), ~0,07% (EURUSD) e ~0,24%     |
//|    (GOLD); o ciclo cheio, no maximo ~0,1%, ~0,2% e ~0,7%.        |
//|    InpLotCapFactor = 0 desliga o teto.                           |
//|  - Escalonamento: niveis iguais ate InpScaleZonaPctSL% do        |
//|    caminho entre a 1a entrada e o stop do ciclo (3 entradas e    |
//|    60%: niveis a 30% e 60%). So antes da 1a parcial. Sem         |
//|    martingale: lote igual.                                       |
//|  - Toda adicao de volume (escalonamento ou reentrada) passa por  |
//|    uma regra so: realizado + perda de todas as posicoes no stop  |
//|    comum >= -risco do ciclo. Senao, recusa.                      |
//|  - Parciais: P1 a InpPartial1TriggerPct% do caminho medio->alvo  |
//|    fecha InpPartial1ClosePct% do volume; P2 a                    |
//|    InpPartial2TriggerPct% fecha InpPartial2ClosePct% do resto.   |
//|    Fecha primeiro o ticket de pior preco. Se o lote nao divide,  |
//|    a fase avanca sem fechar (so mexe no stop): saida unica.      |
//|    InpUsePartialClose=false desliga a maquina toda (P1, P2, BE,  |
//|    trava, runner e giro): cada ticket sai no seu SL/TP ou tempo. |
//|  - Preco medio efetivo (InpUseEffectiveBE): com os padroes (P1   |
//|    em 50% de um alvo de 0,40%, fechando 50%), o BE efetivo cai   |
//|    EXATAMENTE no stop original: o colchao e p/(1-p) x distancia  |
//|    da P1 = 0,20%. O stop nao "sobe" na P1; o ciclo e que deixa   |
//|    de poder perder. Com InpUseEffectiveBE=false o stop vai para  |
//|    o preco medio.                                                |
//|  - O stop do ciclo so muda nas fases, nunca a cada tick: P1      |
//|    (BE), P2 (trava InpP2TravaPct% do caminho percorrido),        |
//|    reentrada e trailing do runner (a cada barra fechada, pela    |
//|    minima/maxima de InpTrailBarras barras). Nunca afrouxa.       |
//|  - Gira-gira: depois de uma parcial no lucro, se a minima        |
//|    (maxima) das ultimas InpZonaBarras barras voltar a            |
//|    InpGiroZonaPct% do caminho entre a 1a entrada e o alvo e a    |
//|    barra fechar Up Bar (Down Bar), recompoe ate o volume         |
//|    realizado nas parciais. Stop da recomposta = BE efetivo       |
//|    recalculado (sempre mais apertado que o anterior). Ate        |
//|    InpMaxReentries por ciclo. Exige InpUseEffectiveBE e          |
//|    InpMoveToBEAfterP1; sem eles o giro desliga, com aviso.       |
//|    Gatilho do giro: so Up/Down Bar ("pico de volume" nao). No    |
//|    giro o spread e medido contra a distancia ate o alvo.         |
//|  - Com stop de 0,20% e os spreads do XM, o escalonamento quase   |
//|    sempre cai no filtro de spread: o 2o nivel fica a 0,14% do    |
//|    stop (BTC: US$30 de spread = 47% disso).                      |
//|  - InpMaxTradeHours conta da 1a entrada e fecha o ciclo todo.    |
//|  - Toque direto: compra quando o ASK chega ao nivel, venda       |
//|    quando o BID chega (avaliado a cada tick). Ordem recusada     |
//|    pelo servidor: nova tentativa so na barra seguinte.           |
//|  - Up/Down Bar: so na virada da barra, barra 1 x barra 2; a      |
//|    "zona" e a minima (maxima) das ultimas InpZonaBarras barras   |
//|    ter tocado o nivel, com fechamento abaixo (acima) da ancora.  |
//|  - EMA e Z-Score valem juntos: a EMA e o regime e o Z confirma.  |
//|    No Up/Down Bar o Z tem de ter passado de -1,5 nas ultimas     |
//|    InpZJanela barras e ja ter voltado (>= -1,5). No toque        |
//|    direto, o Z do preco atual tem de estar <= -1,5.              |
//|  - Volume: so no Up/Down Bar (no toque o candle esta aberto).    |
//|  - OPERA 24/7 (usuario, 18/12/2026): a tabela do roteiro ligava  |
//|    InpUseSessionFilter, mas as janelas cortavam 85-95% dos       |
//|    sinais. Agora o filtro vem desligado; as janelas sao opcao.   |
//|  - Janelas (BRT): o roteiro da ~22h (Asia), 4h-5h (Londres) e    |
//|    10h-11h30 (NY). Padrao: 21:30-23:00, 04:00-05:00 e            |
//|    10:00-11:30. A largura da janela da Asia e escolha nossa.     |
//|    Valem para todo volume novo (entrada, escalonamento, giro).   |
//|  - "Dia" = do corte da ancora ate o proximo corte: ciclos, trava |
//|    e meta zeram no corte, nao na meia-noite do servidor.         |
//|  - Trava diaria soma TODOS os graficos com o mesmo magic         |
//|    (InpTravaGlobal): 3 ativos nao viram 9% de perda no dia. Ela  |
//|    bloqueia volume novo (roteiro); fechar as abertas e opcional  |
//|    (InpBreakerFecha).                                            |
//|  - BAR_2X_3X: stop na barra de rejeicao + spread, alvo InpAlvoR  |
//|    x risco. Com toque direto (sem barra), stop no extremo da     |
//|    zona, contando o preco atual.                                 |
//|  - ATR_STOP (pedido do usuario, 18/12/2026; nao esta no          |
//|    roteiro): stop = InpAtrMult x ATR(InpAtrPeriod) do timeframe  |
//|    do grafico, alvo = InpAlvoR x stop. O ATR e lido uma vez por  |
//|    barra.                                                        |
//|  - Otimizador do MT5: o OnInit so recusa valor invalido de UM    |
//|    parametro; combinacoes rodam com o significado literal (P2 <= |
//|    P1 dispara a P2 logo apos a P1; meio de canal >= banda nao    |
//|    opera). Na otimizacao o robo nao escreve log de eventos e, no |
//|    Testador, nao usa variaveis globais (nada passa de um passe   |
//|    a outro). InpCriterioOtim: composto da casa (padrao), PF com  |
//|    minimo de ciclos, ou numero de ciclos (diagnostico).          |
//|  - Fim de semana: pelas sessoes do proprio ativo. Fecha antes    |
//|    de pausa >= 6 h (Forex na sexta); BTC 24/7 nao tem pausa.     |
//|  - HIGH_WINRATE_80 no BTC: alvo 0,10% (~US$46 com o BTC a        |
//|    US$45,7 mil) contra spread de ~US$30 = 66% do alvo. O filtro  |
//|    de spread recusa tudo: o modo nao serve para BTC na XM.       |
//+------------------------------------------------------------------+
#property copyright "Expert Developer"
#property version   "2.00"
#property description "OTELO v2 - Metodo JUST (bandas da ancora diaria), BTC 24/7 e Forex"
#property strict

#include "..\BASE\otelo.tempo.mqh"
#include "..\BASE\otelo.sinal.mqh"
#include "..\BASE\otelo.risco.mqh"
#include "..\BASE\otelo.execucao.mqh"
#include "..\BASE\otelo.ciclo.mqh"

enum ENUM_JUST_ANCORA
{
   ANCORA_FECHAMENTO = 0,   // Fechamento antes do corte
   ANCORA_VWAP       = 1,   // VWAP das ultimas 24h negociadas
   ANCORA_POC        = 2    // POC (zona de acumulo) das ultimas 24h
};
enum ENUM_JUST_BANDA
{
   BANDA_PERCENTUAL = 0,   // Ancora +- InpBandPercent %
   BANDA_ZSCORE     = 1    // Media +- InpBandZ desvios (dinamica)
};
enum ENUM_JUST_GATILHO
{
   DIRECT_TOUCH = 0,   // Toque direto na banda
   UP_DOWN_BAR  = 1    // Up Bar / Down Bar na banda
};
enum ENUM_JUST_RISCO
{
   CLASSIC_2_1     = 0,   // SL % e TP % (2:1)
   HIGH_WINRATE_80 = 1,   // SL % e TP curto %
   BAR_2X_3X       = 2,   // SL na barra, TP = R x risco
   ATR_STOP        = 3    // SL = k x ATR, TP = R x risco
};
enum ENUM_JUST_CRITERIO
{
   CRIT_CASA   = 0,   // Composto da casa (padrao)
   CRIT_PF     = 1,   // Fator de lucro (0 com poucos ciclos)
   CRIT_CICLOS = 2    // Numero de ciclos (diagnostico)
};

input group "=== Geral ==="
input ulong             InpMagicNumber        = 202601;         // InpMagicNumber | Identificador unico das ordens do EA
input int               InpTimerSeconds       = 5;              // InpTimerSeconds | Intervalo do heartbeat OnTimer (s)
input int               InpServidorGMT        = 2;              // InpServidorGMT | Fuso do servidor no inverno (XM = 2)
input ENUM_JUST_DST     InpServidorDST        = JDST_EUROPA;    // InpServidorDST | Horario de verao do servidor
input bool              InpPainel             = true;           // InpPainel | Mostra o estado no grafico
input bool              InpLogDetalhado       = false;          // InpLogDetalhado | Registra sinais recusados (1 por motivo)

input group "=== JUST ==="
input int               InpAnchorHourUTC      = 0;              // InpAnchorHourUTC | Hora de corte da ancora (UTC)
input ENUM_JUST_ANCORA  InpAnchorMode         = ANCORA_FECHAMENTO; // InpAnchorMode | Ancora
input double            InpPocPassoPct        = 0.05;           // InpPocPassoPct | POC: largura da faixa (% do preco)
input ENUM_JUST_BANDA   InpBandMode           = BANDA_PERCENTUAL; // InpBandMode | Tipo de banda
input double            InpBandPercent        = 1.0;            // InpBandPercent | Distancia das bandas (%)
input double            InpBandZ              = 2.0;            // InpBandZ | Bandas Z: desvios da media
input double            InpMidBlockPct        = 0.30;           // InpMidBlockPct | Bloqueio de meio de canal (+-%)
input ENUM_JUST_GATILHO InpEntryTrigger       = UP_DOWN_BAR;    // InpEntryTrigger | Gatilho
input int               InpZonaBarras         = 3;              // InpZonaBarras | Up/Down Bar: barras para achar o toque na zona
input bool              InpOperaCompra        = true;           // InpOperaCompra | Compra na banda inferior
input bool              InpOperaVenda         = true;           // InpOperaVenda | Vende na banda superior
input int               InpMaxCiclosDia       = 1;              // InpMaxCiclosDia | Ciclos por ponta no dia

input group "=== Filtros ==="
input bool              InpUseEMA200Filter    = true;           // InpUseEMA200Filter | Filtro de tendencia (compra so acima da EMA)
input ENUM_TIMEFRAMES   InpFilterTF           = PERIOD_H1;      // InpFilterTF | Timeframe da EMA
input int               InpEmaPeriod          = 200;            // InpEmaPeriod | Periodo da EMA
input bool              InpUseZScoreFilter    = true;           // InpUseZScoreFilter | Confirmacao por Z-Score
input int               InpZPeriod            = 20;             // InpZPeriod | Z-Score: periodo (barras do grafico)
input double            InpZLimite            = 1.5;            // InpZLimite | Z-Score: limite (+-)
input int               InpZJanela            = 5;              // InpZJanela | Z-Score: barras para "esticou e voltou"
input bool              InpUseVolumeFilter    = true;           // InpUseVolumeFilter | Volume do gatilho acima da media
input int               InpVolPeriodo         = 20;             // InpVolPeriodo | Volume: barras da media
input double            InpVolFator           = 1.0;            // InpVolFator | Volume: gatilho >= media x fator
input bool              InpUseSessionFilter   = false;          // InpUseSessionFilter | Restringe as janelas de liquidez (padrao: 24/7)
input string            InpJanelas            = "21:30-23:00,04:00-05:00,10:00-11:30"; // InpJanelas | Janelas HH:MM-HH:MM
input ENUM_JUST_FUSO    InpJanelasFuso        = FUSO_BRT;       // InpJanelasFuso | Fuso das janelas
input double            InpMaxSpreadPctStop   = 25.0;           // InpMaxSpreadPctStop | Spread maximo (% da menor distancia SL/TP)
input int               InpMaxSpreadPoints    = 0;              // InpMaxSpreadPoints | Spread maximo em pontos (0 = desligado)

input group "=== Risco ==="
input ENUM_JUST_RISCO   InpRiskMode           = CLASSIC_2_1;    // InpRiskMode | Stop e alvo
input double            InpStopLossPct        = 0.20;           // InpStopLossPct | Stop Loss (%)
input double            InpTakeProfitPct      = 0.40;           // InpTakeProfitPct | Take Profit CLASSIC (%)
input double            InpTakeProfitAltaPct  = 0.10;           // InpTakeProfitAltaPct | Take Profit HIGH_WINRATE (%)
input double            InpBarBufferSpreads   = 1.0;            // InpBarBufferSpreads | BAR e trailing: folga alem da barra (x spread)
input double            InpAlvoR              = 2.0;            // InpAlvoR | BAR e ATR: alvo em multiplos do risco (2 ou 3)
input int               InpAtrPeriod          = 14;             // InpAtrPeriod | ATR: periodo (timeframe do grafico)
input double            InpAtrMult            = 1.5;            // InpAtrMult | ATR: stop = k x ATR
input double            InpRiskPerTradePct    = 1.0;            // InpRiskPerTradePct | Risco do ciclo (% do saldo)
input double            InpLotCapFactor       = 0.1;            // InpLotCapFactor | Teto do ciclo: sqrt(patrimonio/10000) x fator (0 = sem)
input double            InpMaxPositionLots    = 0.0;            // InpMaxPositionLots | Volume maximo do ciclo em lotes (0 = teto sqrt)
input double            InpComissaoLote       = 0.0;            // InpComissaoLote | Comissao ida e volta por lote (moeda da conta)

input group "=== Escalonamento ==="
input int               InpMaxScaleIn         = 3;              // InpMaxScaleIn | Maximo de entradas de escalonamento na zona
input double            InpScaleZonaPctSL     = 60.0;           // InpScaleZonaPctSL | Ultimo nivel a X% do caminho 1a entrada -> stop (niveis iguais)

input group "=== Parciais ==="
input bool              InpUsePartialClose    = true;           // InpUsePartialClose | Ativa a maquina de estados de parciais
input double            InpPartial1TriggerPct = 50.0;           // InpPartial1TriggerPct | P1: % do caminho ate o TP
input double            InpPartial1ClosePct   = 50.0;           // InpPartial1ClosePct | P1: % do lote fechado
input bool              InpMoveToBEAfterP1    = true;           // InpMoveToBEAfterP1 | Move SL para entrada ou BE efetivo apos P1
input bool              InpUseEffectiveBE     = true;           // InpUseEffectiveBE | Usa breakeven sintetico (desconta o lucro das parciais)
input double            InpBreakevenFolgaPct  = 0.0;            // InpBreakevenFolgaPct | Breakeven: + X% a favor (cobre custos)
input double            InpPartial2TriggerPct = 80.0;           // InpPartial2TriggerPct | P2: % do caminho ate o TP
input double            InpPartial2ClosePct   = 50.0;           // InpPartial2ClosePct | P2: % do lote restante fechado
input double            InpP2TravaPct         = 50.0;           // InpP2TravaPct | P2: stop trava X% do caminho percorrido

input group "=== Gira-gira e runner ==="
input bool              InpAllowGiraGira      = true;           // InpAllowGiraGira | Permite recompor o lote no reteste da entrada
input int               InpMaxReentries       = 2;              // InpMaxReentries | Limite de reentradas por ciclo
input double            InpGiroZonaPct        = 25.0;           // InpGiroZonaPct | Reteste: ate X% do caminho 1a entrada -> alvo
input bool              InpUseTrailingRunner  = true;           // InpUseTrailingRunner | Trailing no lote residual apos a P2
input int               InpTrailBarras        = 3;              // InpTrailBarras | Trailing: minima/maxima das ultimas N barras
input int               InpMaxTradeHours      = 12;             // InpMaxTradeHours | Encerramento maximo por tempo, horas (0 = sem)

input group "=== Protecao ==="
input double            InpMaxDailyLossPct    = 3.0;            // InpMaxDailyLossPct | Trava de perda diaria (% do saldo)
input double            InpDailyTargetPct     = 0.0;            // InpDailyTargetPct | Meta diaria (%, 0 = sem)
input bool              InpTravaGlobal        = true;           // InpTravaGlobal | Trava e meta somam todos os ativos deste magic
input bool              InpBreakerFecha       = false;          // InpBreakerFecha | Trava tambem fecha as posicoes abertas
input bool              InpFechaFimSemana     = true;           // InpFechaFimSemana | Fecha antes de pausa longa do ativo (Forex)
input int               InpMinutosAntesFechar = 15;             // InpMinutosAntesFechar | Minutos antes da pausa

input group "=== Otimizacao ==="
input ENUM_JUST_CRITERIO InpCriterioOtim      = CRIT_CASA;      // InpCriterioOtim | Criterio "Custom max" do otimizador
input int               InpMinCiclosOtim      = 25;             // InpMinCiclosOtim | CRIT_PF: minimo de ciclos para o passe valer

#define OTELO2_GAP_LONGO 21600   // pausa de 6 h ou mais = fim de semana

struct DiaJust
{
   datetime inicio;
   datetime proximo;       // proximo corte: ate la o dia nao muda
   double   ancora;
   bool     ok;
   datetime tentativa;
   int      feitas[2];     // ciclos abertos no dia: [0] compra, [1] venda
   double   saldoIni;
   bool     travado;
   string   trava;
};

struct CicloJust
{
   bool     ativo;
   int      dir;
   datetime inicio;        // 1a entrada
   double   entrada1, sl, tp, loteBase, risco;
   int      entradas;      // 1a + escalonamentos
   int      fase;          // 0 aberto, 1 P1 feita, 2 P2 feita (runner)
   int      giros;
   bool     teveParcial;   // ja realizou parcial: sem escalonamento, giro liberado
   bool     pendBE;        // BE da P1 a calcular quando o realizado entrar no historico
   double   volPico;       // volume das entradas (teto do giro)
   double   volGiro;       // volume realizado em parciais e ainda nao recomposto
   double   slAlvo;        // stop comum do ciclo (0 = cada ticket com o seu)
   datetime barraTrail;
   datetime espera;        // pausa depois de falha de envio
   double   realizado;
   bool     sujo;
   datetime calculado;
};

struct Agregado
{
   int    n;
   double vol, medio;
   ulong  tk[];
   double ab[], vl[], sl[];
};

enum ENUM_REC { RC_SESSAO, RC_MERCADO, RC_OPOSTA, RC_MEIO, RC_EMA, RC_Z, RC_VOLUME, RC_SPREAD, RC_LOTE, RC_RISCO, RC_BLOQUEIO, RC_TRAVA, RC_TOTAL };

CJustRelogio  g_relogio;
CJustRisco    g_risco;
CJustExecucao g_exec;
DiaJust       g_dia;
CicloJust     g_ciclo;
MqlRates      g_r[];              // barras fechadas do grafico, cronologicas
datetime      g_barra = 0;
double        g_sma = 0, g_std = 0, g_ema = 0;
int           g_hEma = INVALID_HANDLE;
int           g_hAtr = INVALID_HANDLE;
double        g_atr = 0;             // ATR da ultima barra fechada (lido so na virada da barra)
bool          g_log = true;          // falso na otimizacao: milhares de passes nao enchem o disco de log
int           g_jIni[], g_jFim[];
datetime      g_sessValidoAte = 0;   // ate esta hora o estado da sessao do ativo nao muda
bool          g_sessAberta = false;
datetime      g_fimLongo = 0;
bool          g_tester = false;
int           g_seg = 0;             // segundos do timeframe do grafico
datetime      g_ultimoTick = 0;
Agregado      g_ag;                  // posicoes do ciclo; refeito so quando uma transacao do ativo chega
bool          g_agSujo = true;
bool          g_texto = true;        // monta textos de recusa (log detalhado ou painel visivel)
datetime      g_recContada[2][RC_TOTAL];
datetime      g_sinalContado[2];
datetime      g_falhaEnvio[2];    // barra em que o servidor recusou a ultima ordem, por ponta
datetime      g_esperaBreaker = 0;
bool          g_conectado = true;
bool          g_giroLigado = true;
string        g_ultMotivo = "";
string        g_estado = "-";

int c_sinais = 0, c_ciclos = 0, c_escalas = 0, c_giros = 0, c_p1 = 0, c_p2 = 0, c_semParcial = 0, c_be = 0, c_trava = 0, c_trail = 0;
int c_tempo = 0, c_semana = 0, c_travas = 0, c_rec[RC_TOTAL];
double s_resultado = 0;

string NomeRec(const int r)
{
   switch(r)
   {
      case RC_SESSAO:   return "fora da janela";
      case RC_MERCADO:  return "mercado fechado/pausa";
      case RC_OPOSTA:   return "posicao oposta aberta";
      case RC_MEIO:     return "meio de canal";
      case RC_EMA:      return "contra a EMA";
      case RC_Z:        return "Z-Score";
      case RC_VOLUME:   return "volume baixo";
      case RC_SPREAD:   return "spread";
      case RC_LOTE:     return "lote";
      case RC_RISCO:    return "risco do ciclo";
      case RC_BLOQUEIO: return "bloqueio";
      case RC_TRAVA:    return "trava diaria";
   }
   return "-";
}

//--- junta o nome de cada parametro que falhou na validacao
void Exige(const bool ok, const string regra, string &erros)
{
   if(!ok) erros += " | " + regra;
}

//+------------------------------------------------------------------+
int OnInit()
{
   g_tester = MQLInfoInteger(MQL_TESTER) != 0;
   g_log    = MQLInfoInteger(MQL_OPTIMIZATION) == 0;
   //--- so regras de UM parametro: no otimizador, regra cruzada (A <= B) descarta passes inteiros.
   //--- Combinacoes estranhas rodam com o significado literal (ex.: P2 <= P1 dispara a P2 logo depois da P1).
   //--- a mensagem diz QUAL parametro falhou: no otimizador, "parametros invalidos" sem nome nao ajuda ninguem
   bool janelasOk = JustLeJanelas(InpJanelas, g_jIni, g_jFim);
   string erros = "";
   Exige(InpTimerSeconds >= 1, "InpTimerSeconds>=1", erros);
   Exige(InpAnchorHourUTC >= 0 && InpAnchorHourUTC <= 23, "InpAnchorHourUTC 0..23", erros);
   Exige(InpPocPassoPct > 0, "InpPocPassoPct>0", erros);
   Exige(InpBandPercent > 0, "InpBandPercent>0", erros);
   Exige(InpBandZ > 0, "InpBandZ>0", erros);
   Exige(InpMidBlockPct >= 0, "InpMidBlockPct>=0", erros);
   Exige(InpZonaBarras >= 1, "InpZonaBarras>=1", erros);
   Exige(InpMaxCiclosDia >= 1, "InpMaxCiclosDia>=1", erros);
   Exige(InpEmaPeriod >= 2, "InpEmaPeriod>=2", erros);
   Exige(InpZPeriod >= 5, "InpZPeriod>=5", erros);
   Exige(InpZLimite > 0, "InpZLimite>0", erros);
   Exige(InpZJanela >= 1, "InpZJanela>=1", erros);
   Exige(InpVolPeriodo >= 2, "InpVolPeriodo>=2", erros);
   Exige(InpVolFator > 0, "InpVolFator>0", erros);
   Exige(janelasOk, "InpJanelas (HH:MM-HH:MM separados por virgula)", erros);
   Exige(!InpUseSessionFilter || ArraySize(g_jIni) > 0, "InpJanelas vazio com InpUseSessionFilter", erros);
   Exige(InpMaxSpreadPctStop > 0, "InpMaxSpreadPctStop>0", erros);
   Exige(InpMaxSpreadPoints >= 0, "InpMaxSpreadPoints>=0", erros);
   Exige(InpStopLossPct > 0, "InpStopLossPct>0", erros);
   Exige(InpTakeProfitPct > 0, "InpTakeProfitPct>0", erros);
   Exige(InpTakeProfitAltaPct > 0, "InpTakeProfitAltaPct>0", erros);
   Exige(InpBarBufferSpreads >= 0, "InpBarBufferSpreads>=0", erros);
   Exige(InpAlvoR > 0, "InpAlvoR>0", erros);
   Exige(InpAtrPeriod >= 1, "InpAtrPeriod>=1", erros);
   Exige(InpAtrMult > 0, "InpAtrMult>0", erros);
   Exige(InpRiskPerTradePct > 0 && InpRiskPerTradePct <= 10, "InpRiskPerTradePct 0..10", erros);
   Exige(InpLotCapFactor >= 0, "InpLotCapFactor>=0", erros);
   Exige(InpMaxPositionLots >= 0, "InpMaxPositionLots>=0", erros);
   Exige(InpComissaoLote >= 0, "InpComissaoLote>=0", erros);
   Exige(InpMaxScaleIn >= 1 && InpMaxScaleIn <= 5, "InpMaxScaleIn 1..5", erros);
   Exige(InpScaleZonaPctSL > 0 && InpScaleZonaPctSL < 100, "InpScaleZonaPctSL 0..100", erros);
   Exige(InpPartial1TriggerPct > 0 && InpPartial1TriggerPct < 100, "InpPartial1TriggerPct 0..100", erros);
   Exige(InpPartial1ClosePct > 0 && InpPartial1ClosePct < 100, "InpPartial1ClosePct 0..100", erros);
   Exige(InpPartial2TriggerPct > 0 && InpPartial2TriggerPct < 100, "InpPartial2TriggerPct 0..100", erros);
   Exige(InpPartial2ClosePct > 0 && InpPartial2ClosePct < 100, "InpPartial2ClosePct 0..100", erros);
   Exige(InpP2TravaPct >= 0 && InpP2TravaPct < 100, "InpP2TravaPct 0..100", erros);
   Exige(InpBreakevenFolgaPct >= 0, "InpBreakevenFolgaPct>=0", erros);
   Exige(InpMaxReentries >= 0, "InpMaxReentries>=0", erros);
   Exige(InpGiroZonaPct >= 0 && InpGiroZonaPct < 100, "InpGiroZonaPct 0..100", erros);
   Exige(InpTrailBarras >= 1, "InpTrailBarras>=1", erros);
   Exige(InpMaxTradeHours >= 0, "InpMaxTradeHours>=0", erros);
   Exige(InpMaxDailyLossPct > 0, "InpMaxDailyLossPct>0", erros);
   Exige(InpDailyTargetPct >= 0, "InpDailyTargetPct>=0", erros);
   Exige(InpMinutosAntesFechar >= 0, "InpMinutosAntesFechar>=0", erros);
   Exige(InpMinCiclosOtim >= 0, "InpMinCiclosOtim>=0", erros);
   Exige(InpOperaCompra || InpOperaVenda, "InpOperaCompra ou InpOperaVenda", erros);
   if(erros != "")
   {
      Print("OTELO2: parametros invalidos:", erros);
      return INIT_PARAMETERS_INCORRECT;
   }
   if(AccountInfoInteger(ACCOUNT_MARGIN_MODE) != ACCOUNT_MARGIN_MODE_RETAIL_HEDGING)
   {
      Print("OTELO2: conta netting. O OTELO v2 e para conta hedging (cada entrada e uma posicao com SL/TP proprios).");
      return INIT_FAILED;
   }
   if(!MQLInfoInteger(MQL_TESTER))
      for(long ch = ChartFirst(); ch >= 0; ch = ChartNext(ch))
         if(ch != ChartID() && ChartSymbol(ch) == _Symbol && ChartGetString(ch, CHART_EXPERT_NAME) == MQLInfoString(MQL_PROGRAM_NAME))
         {
            Alert("OTELO2 ja esta em outro grafico de ", _Symbol, ". Use um so por ativo (ou mude o magic).");
            return INIT_FAILED;
         }
   g_giroLigado = InpAllowGiraGira && InpUsePartialClose && InpUseEffectiveBE && InpMoveToBEAfterP1;
   if(InpAllowGiraGira && !g_giroLigado && g_log)
      Print("OTELO2 AVISO: gira-gira desligado. Ele precisa de InpUsePartialClose, InpUseEffectiveBE e InpMoveToBEAfterP1 ligados.");

   g_relogio.Init(InpServidorGMT, InpServidorDST);
   g_risco.Init(InpMagicNumber, _Symbol, InpTravaGlobal);
   g_exec.Init(InpMagicNumber, _Symbol);
   g_exec.SetLog(g_log);
   if(InpUseEMA200Filter)
   {
      g_hEma = iMA(_Symbol, InpFilterTF, InpEmaPeriod, 0, MODE_EMA, PRICE_CLOSE);
      if(g_hEma == INVALID_HANDLE)
      {
         Print("OTELO2: falha ao criar a EMA");
         return INIT_FAILED;
      }
   }
   g_atr = 0;
   if(InpRiskMode == ATR_STOP)
   {
      g_hAtr = iATR(_Symbol, _Period, InpAtrPeriod);
      if(g_hAtr == INVALID_HANDLE)
      {
         Print("OTELO2: falha ao criar o ATR");
         return INIT_FAILED;
      }
   }
   g_seg           = PeriodSeconds(_Period);
   g_texto         = InpLogDetalhado || (InpPainel && (!g_tester || MQLInfoInteger(MQL_VISUAL_MODE)));
   g_ultimoTick    = 0;
   g_agSujo        = true;
   g_sessValidoAte = 0;
   g_dia.inicio    = 0;
   g_dia.proximo   = 0;
   g_dia.ancora    = 0;
   g_dia.ok        = false;
   g_dia.tentativa = 0;
   g_dia.feitas[0] = 0;
   g_dia.feitas[1] = 0;
   g_dia.saldoIni  = 0;
   g_dia.travado   = false;
   g_dia.trava     = "";
   ZeraCiclo();
   ArrayInitialize(c_rec, 0);
   for(int s = 0; s < 2; s++)
   {
      g_sinalContado[s] = 0;
      g_falhaEnvio[s]   = 0;
      for(int r = 0; r < RC_TOTAL; r++) g_recContada[s][r] = 0;
   }
   g_barra         = 0;
   g_esperaBreaker = 0;
   g_conectado     = true;
   LeCiclo();

   //--- ao vivo, confere o fuso informado com o relogio da corretora
   if(!MQLInfoInteger(MQL_TESTER) && TerminalInfoInteger(TERMINAL_CONNECTED))
   {
      int medido = (int)MathRound((double)(TimeTradeServer() - TimeGMT()) / 3600.0), usado = g_relogio.OffsetServidor(TimeGMT()) / 3600;
      if(medido != usado)
         Alert(StringFormat("OTELO2: o servidor esta em GMT%+d, mas a configuracao usa GMT%+d. Corrija InpServidorGMT/InpServidorDST.", medido, usado));
   }

   MqlTick t;
   bool temTick = SymbolInfoTick(_Symbol, t);
   double px = temTick ? t.bid : 0, spread = temTick ? t.ask - t.bid : 0, pt = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   double stop = px * InpStopLossPct / 100.0;
   if(g_log)
   {
      PrintFormat("OTELO2 %s %s | lote min %.3f passo %.3f | ponto %g | spread agora %.5g (%.0f pontos) = %.0f%% do stop de %.2f%%",
                  _Symbol, EnumToString(_Period), SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN), SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP),
                  pt, spread, pt > 0 ? spread / pt : 0, stop > 0 ? spread / stop * 100 : 0, InpStopLossPct);
      if((InpRiskMode == CLASSIC_2_1 || InpRiskMode == HIGH_WINRATE_80) && stop > 0 && spread > stop * InpMaxSpreadPctStop / 100.0)
         PrintFormat("OTELO2 AVISO: com o spread atual o filtro de %.0f%% recusa toda entrada (spread %.5g > %.5g).", InpMaxSpreadPctStop, spread, stop * InpMaxSpreadPctStop / 100.0);
      PrintFormat("OTELO2 v2 iniciado | magic %I64u | corte %02d:00 UTC | banda %.2f%% | gatilho %s | risco %s %.2f%% por ciclo | ate %d entradas | P1 %.0f%%/%.0f%% P2 %.0f%%/%.0f%% | giros %d%s | trava %.2f%% (%s)",
                  InpMagicNumber, InpAnchorHourUTC, InpBandPercent, EnumToString(InpEntryTrigger), EnumToString(InpRiskMode), InpRiskPerTradePct,
                  InpMaxScaleIn, InpPartial1TriggerPct, InpPartial1ClosePct, InpPartial2TriggerPct, InpPartial2ClosePct, InpMaxReentries,
                  g_giroLigado ? "" : " (desligado)", InpMaxDailyLossPct, InpTravaGlobal ? "todos os ativos deste magic" : "so este ativo");
   }

   //--- no Testador o heartbeat so serve quando faltam ticks: 60 s bastam e poupam milhoes de eventos
   if(!EventSetTimer(g_tester ? MathMax(InpTimerSeconds, 60) : InpTimerSeconds))
   {
      Print("OTELO2: falha ao criar o timer");
      return INIT_FAILED;
   }
   return INIT_SUCCEEDED;
}

//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
   EventKillTimer();
   if(g_hEma != INVALID_HANDLE) IndicatorRelease(g_hEma);
   if(g_hAtr != INVALID_HANDLE) IndicatorRelease(g_hAtr);
   Comment("");
   if(!g_log) return;
   string r = "";
   for(int i = 0; i < RC_TOTAL; i++) r += StringFormat(" | %s %d", NomeRec(i), c_rec[i]);
   PrintFormat("OTELO2 resumo: sinais %d | ciclos %d | escalonamentos %d | giros %d | P1 %d | P2 %d | fase sem parcial (lote) %d | BE %d | trava P2 %d | trailing %d | prazo %d | fim de semana %d | travas do dia %d | resultado dos ciclos fechados %.2f",
               c_sinais, c_ciclos, c_escalas, c_giros, c_p1, c_p2, c_semParcial, c_be, c_trava, c_trail, c_tempo, c_semana, c_travas, s_resultado);
   Print("OTELO2 recusas (barras por motivo):", r);
}

//--- hora para regras de tempo: ao vivo TimeCurrent() para quando faltam ticks; TimeTradeServer() nao
datetime Agora() { return g_tester ? TimeCurrent() : TimeTradeServer(); }

void OnTick()
{
   g_ultimoTick = TimeCurrent();
   AtualizaDia();
   Gerencia();
   if(NovaBarra())
   {
      if(InpEntryTrigger == UP_DOWN_BAR) AvaliaBarra();
      AvaliaGiro();
   }
   if(InpEntryTrigger == DIRECT_TOUCH) AvaliaToque();
}

//--- heartbeat: conexao, painel e, so quando os ticks param (BTC de madrugada), dia e gestao do ciclo
void OnTimer()
{
   if(!g_tester)
   {
      bool con = TerminalInfoInteger(TERMINAL_CONNECTED) != 0;
      if(con != g_conectado)
      {
         g_conectado = con;
         Print(con ? "OTELO2 conexao com o servidor restabelecida" : "OTELO2 SEM CONEXAO com o servidor");
      }
   }
   if(Agora() - g_ultimoTick >= InpTimerSeconds)
   {
      AtualizaDia();
      Gerencia();
   }
   Painel();
}

void OnTradeTransaction(const MqlTradeTransaction &trans, const MqlTradeRequest &req, const MqlTradeResult &res)
{
   if(trans.symbol == _Symbol) g_agSujo = true;    // posicao abriu, fechou ou mudou de stop
   if(trans.type != TRADE_TRANSACTION_DEAL_ADD) return;
   g_risco.Suja();                              // a trava global soma deals de todos os ativos
   if(trans.symbol == _Symbol) g_ciclo.sujo = true;
}

//+------------------------------------------------------------------+
//| Dia da ancora                                                    |
//+------------------------------------------------------------------+
int Lado(const int dir) { return dir > 0 ? 0 : 1; }

string GvDia(const int lado) { return StringFormat("OTELO2_%I64u_%s_D_%I64d_%d", InpMagicNumber, _Symbol, (long)g_dia.inicio, lado); }

void AtualizaDia()
{
   datetime agora = Agora();
   if(g_dia.ok && agora < g_dia.proximo) return;      // caminho de todo tick: nada muda ate o proximo corte
   datetime corte = g_relogio.CorteAnterior(agora, InpAnchorHourUTC);
   if(corte != g_dia.inicio)
   {
      g_dia.inicio    = corte;
      g_dia.proximo   = g_relogio.ProximoCorte(corte);
      g_dia.ok        = false;
      g_dia.tentativa = 0;
      g_dia.travado   = false;
      g_dia.trava     = "";
      g_risco.Suja();
      g_dia.saldoIni  = AccountInfoDouble(ACCOUNT_BALANCE) - g_risco.Realizado(corte);
      for(int s = 0; s < 2; s++) g_dia.feitas[s] = (!g_tester && GlobalVariableCheck(GvDia(s))) ? (int)GlobalVariableGet(GvDia(s)) : 0;
   }
   if(g_dia.ok || agora - g_dia.tentativa < 60) return;
   g_dia.tentativa = agora;
   double a = CalculaAncora(corte);
   if(a <= 0) return;
   g_dia.ancora = a;
   g_dia.ok     = true;
   if(!g_log) return;
   int dg = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
   PrintFormat("OTELO2 DIA %s | ancora %s | bandas %s / %s | saldo base %.2f | ciclos ja feitos C%d V%d",
               TimeToString(corte), DoubleToString(a, dg), DoubleToString(JustNivel(a, InpBandPercent, 0, 0, 1), dg),
               DoubleToString(JustNivel(a, InpBandPercent, 0, 0, -1), dg), g_dia.saldoIni, g_dia.feitas[0], g_dia.feitas[1]);
}

double CalculaAncora(const datetime corte)
{
   MqlRates r[];
   ArraySetAsSeries(r, false);
   if(InpAnchorMode == ANCORA_FECHAMENTO)
   {
      //--- ultimo M1 antes do corte; Forex na segunda: o fechamento de sexta (ate 4 dias)
      if(CopyRates(_Symbol, PERIOD_M1, corte - 1, 1, r) != 1 || corte - r[0].time > 4 * 86400) return 0;
      return r[0].close;
   }
   //--- 24h NEGOCIADAS antes do corte (288 barras M5): no Forex a segunda usa a sexta, nao o fim de semana
   int n = CopyRates(_Symbol, PERIOD_M5, corte - 1, 288, r);
   if(n < 48 || corte - r[n - 1].time > 4 * 86400) return 0;
   return InpAnchorMode == ANCORA_VWAP ? JustVWAP(r) : JustPOC(r, InpPocPassoPct);
}

//+------------------------------------------------------------------+
//| Barras fechadas, media/desvio e EMA                              |
//+------------------------------------------------------------------+
int BarrasNecessarias()
{
   return MathMax(InpZPeriod + InpZJanela + 2, MathMax(InpVolPeriodo + 2, MathMax(InpZonaBarras, InpTrailBarras) + 2)) + 5;
}

bool NovaBarra()
{
   //--- caminho de todo tick: antes de completar o timeframe nao ha barra nova (MN1 tem meses curtos: sempre pergunta)
   if(g_barra > 0 && g_seg <= 604800 && TimeCurrent() < g_barra + g_seg) return false;
   datetime b = iTime(_Symbol, _Period, 0);
   if(b == 0 || b == g_barra) return false;
   ArraySetAsSeries(g_r, false);
   int precisa = BarrasNecessarias();
   if(CopyRates(_Symbol, _Period, 1, precisa, g_r) < precisa) return false;   // tenta de novo no proximo tick
   double buf[];
   if(g_hEma != INVALID_HANDLE)
   {
      if(CopyBuffer(g_hEma, 0, 1, 1, buf) != 1) return false;
      g_ema = buf[0];
   }
   if(g_hAtr != INVALID_HANDLE)
   {
      if(CopyBuffer(g_hAtr, 0, 1, 1, buf) != 1) return false;
      g_atr = buf[0];
   }
   JustMediaDesvio(g_r, ArraySize(g_r) - 1, InpZPeriod, g_sma, g_std);
   g_barra  = b;
   g_agSujo = true;                               // rede de seguranca: refaz o retrato das posicoes a cada barra
   return true;
}

//--- linha neutra: ancora (bandas %) ou media (bandas Z)
double Referencia()
{
   return InpBandMode == BANDA_PERCENTUAL ? g_dia.ancora : g_sma;
}

//--- banda da ponta dir
double Banda(const int dir)
{
   if(InpBandMode == BANDA_PERCENTUAL) return JustNivel(g_dia.ancora, InpBandPercent, 0, 0, dir);
   return g_sma - dir * InpBandZ * g_std;
}

bool BandasProntas()
{
   if(!g_dia.ok || g_barra == 0) return false;
   return InpBandMode == BANDA_PERCENTUAL || g_std > 0;
}

//+------------------------------------------------------------------+
//| Sessoes do ativo: aberto agora? quando comeca a proxima pausa    |
//| longa (fim de semana)? Recalculado so quando a sessao atual      |
//| acaba (BTC 24/7: uma vez por dia).                               |
//+------------------------------------------------------------------+
bool SessaoNoDia(const datetime dia, const int i, datetime &ini, datetime &fim)
{
   MqlDateTime q;
   TimeToStruct(dia, q);
   datetime de, ate;
   if(!SymbolInfoSessionTrade(_Symbol, (ENUM_DAY_OF_WEEK)q.day_of_week, i, de, ate)) return false;
   ini = dia + (de % 86400);
   fim = dia + ate;
   if(ate <= de) fim += 86400;
   return true;
}

//--- sessao que contem t (fim > t); false se fechado
bool SessaoEm(const datetime t, datetime &fim)
{
   for(int d = 0; d <= 1; d++)                 // sessao de ontem que passa da meia-noite
   {
      datetime dia = t - t % 86400 - d * 86400, ini, f;
      for(int i = 0; i < 10 && SessaoNoDia(dia, i, ini, f); i++)
         if(t >= ini && t < f) { fim = f; return true; }
   }
   return false;
}

datetime ProximoInicio(const datetime t)
{
   datetime melhor = 0;
   for(int d = 0; d <= 7; d++)
   {
      datetime dia = t - t % 86400 + d * 86400, ini, f;
      for(int i = 0; i < 10 && SessaoNoDia(dia, i, ini, f); i++)
         if(ini >= t && (melhor == 0 || ini < melhor)) melhor = ini;
      if(melhor > 0) return melhor;
   }
   return 0;
}

void AtualizaSessao()
{
   datetime agora = TimeCurrent();
   if(agora < g_sessValidoAte) return;
   datetime fim;
   g_sessAberta = SessaoEm(agora, fim);
   g_fimLongo = 0;
   if(!g_sessAberta)
   {
      datetime prox = ProximoInicio(agora);
      g_sessValidoAte = prox > agora ? prox : agora + 60;
      return;
   }
   g_sessValidoAte = fim;                       // ate o fim desta sessao nada muda
   for(int k = 0; k < 16; k++)
   {
      datetime prox = ProximoInicio(fim), f2;
      if(prox == 0 || prox - fim >= OTELO2_GAP_LONGO) { g_fimLongo = fim; return; }
      if(!SessaoEm(prox, f2) || f2 <= fim) { g_fimLongo = fim; return; }
      fim = f2;
   }
}

//--- minutos ate a proxima pausa longa (-1 se nao houver nos proximos dias: 24/7)
int MinutosAtePausa()
{
   AtualizaSessao();
   if(g_fimLongo == 0) return -1;
   return (int)((g_fimLongo - TimeCurrent()) / 60);
}

bool NaJanela()
{
   if(!InpUseSessionFilter) return true;
   int m = g_relogio.Minuto(TimeCurrent(), InpJanelasFuso);
   for(int i = 0; i < ArraySize(g_jIni); i++) if(JustDentro(m, g_jIni[i], g_jFim[i])) return true;
   return false;
}

//+------------------------------------------------------------------+
//| Estado do ciclo: memoria, variaveis globais e historico          |
//+------------------------------------------------------------------+
void ZeraCiclo()
{
   g_ciclo.ativo       = false;
   g_ciclo.dir         = 0;
   g_ciclo.inicio      = 0;
   g_ciclo.entrada1    = 0;
   g_ciclo.sl          = 0;
   g_ciclo.tp          = 0;
   g_ciclo.loteBase    = 0;
   g_ciclo.risco       = 0;
   g_ciclo.entradas    = 0;
   g_ciclo.fase        = 0;
   g_ciclo.giros       = 0;
   g_ciclo.teveParcial = false;
   g_ciclo.pendBE      = false;
   g_ciclo.volPico     = 0;
   g_ciclo.volGiro     = 0;
   g_ciclo.slAlvo      = 0;
   g_ciclo.barraTrail  = 0;
   g_ciclo.espera      = 0;
   g_ciclo.realizado   = 0;
   g_ciclo.sujo        = true;
   g_ciclo.calculado   = 0;
}

string GvC(const string campo) { return StringFormat("OTELO2_%I64u_%s_C_%s", InpMagicNumber, _Symbol, campo); }
double LeGv(const string campo) { return GlobalVariableCheck(GvC(campo)) ? GlobalVariableGet(GvC(campo)) : 0; }

void SalvaCiclo()
{
   if(g_tester) return;                          // no Testador o estado fica so na memoria
   GlobalVariableSet(GvC("DIR"), g_ciclo.dir);
   GlobalVariableSet(GvC("INI"), (double)g_ciclo.inicio);
   GlobalVariableSet(GvC("E1"), g_ciclo.entrada1);
   GlobalVariableSet(GvC("SL"), g_ciclo.sl);
   GlobalVariableSet(GvC("TP"), g_ciclo.tp);
   GlobalVariableSet(GvC("LB"), g_ciclo.loteBase);
   GlobalVariableSet(GvC("RISCO"), g_ciclo.risco);
   GlobalVariableSet(GvC("NE"), g_ciclo.entradas);
   GlobalVariableSet(GvC("FASE"), g_ciclo.fase);
   GlobalVariableSet(GvC("GIROS"), g_ciclo.giros);
   GlobalVariableSet(GvC("PARC"), g_ciclo.teveParcial ? 1 : 0);
   GlobalVariableSet(GvC("PEND"), g_ciclo.pendBE ? 1 : 0);
   GlobalVariableSet(GvC("VP"), g_ciclo.volPico);
   GlobalVariableSet(GvC("VG"), g_ciclo.volGiro);
   GlobalVariableSet(GvC("SLA"), g_ciclo.slAlvo);
   GlobalVariableSet(GvC("OK"), 1);                 // por ultimo: o registro esta completo
   GlobalVariablesFlush();
}

void ApagaCiclo()
{
   if(g_tester) return;
   GlobalVariablesDeleteAll(StringFormat("OTELO2_%I64u_%s_C_", InpMagicNumber, _Symbol));
   GlobalVariablesFlush();
}

//--- reinicio do terminal: recupera o ciclo das variaveis globais ou, sem elas, das posicoes abertas
void LeCiclo()
{
   if(g_tester) return;                          // passes do otimizador nunca herdam estado
   Agregado a;
   Agrega(a);
   if(a.n == 0)
   {
      ApagaCiclo();
      return;
   }
   if(LeGv("OK") == 1 && LeGv("INI") > 0)
   {
      g_ciclo.ativo       = true;
      g_ciclo.dir         = (int)LeGv("DIR");
      g_ciclo.inicio      = (datetime)LeGv("INI");
      g_ciclo.entrada1    = LeGv("E1");
      g_ciclo.sl          = LeGv("SL");
      g_ciclo.tp          = LeGv("TP");
      g_ciclo.loteBase    = LeGv("LB");
      g_ciclo.risco       = LeGv("RISCO");
      g_ciclo.entradas    = (int)LeGv("NE");
      g_ciclo.fase        = (int)LeGv("FASE");
      g_ciclo.giros       = (int)LeGv("GIROS");
      g_ciclo.teveParcial = LeGv("PARC") == 1;
      g_ciclo.pendBE      = LeGv("PEND") == 1;
      g_ciclo.volPico     = LeGv("VP");
      g_ciclo.volGiro     = LeGv("VG");
      g_ciclo.slAlvo      = LeGv("SLA");
      if(g_log) PrintFormat("OTELO2 ciclo recuperado: %s | %d posicoes | fase %d | giros %d", g_ciclo.dir > 0 ? "COMPRA" : "VENDA", a.n, g_ciclo.fase, g_ciclo.giros);
      return;
   }
   Reconstroi(a);
}

//--- sem variaveis globais: o ciclo vem das posicoes abertas (giro desligado ate a proxima parcial)
void Reconstroi(const Agregado &a)
{
   ZeraCiclo();
   int pri = 0;
   datetime t0 = 0;
   for(int i = 0; i < a.n; i++)
   {
      if(!PositionSelectByTicket(a.tk[i])) continue;
      datetime t = (datetime)PositionGetInteger(POSITION_TIME);
      if(t0 == 0 || t < t0) { t0 = t; pri = i; }
   }
   if(!PositionSelectByTicket(a.tk[pri])) return;
   g_ciclo.ativo    = true;
   g_ciclo.dir      = PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY ? 1 : -1;
   g_ciclo.inicio   = t0;
   g_ciclo.entrada1 = a.ab[pri];
   g_ciclo.sl       = a.sl[pri];
   g_ciclo.tp       = PositionGetDouble(POSITION_TP);
   g_ciclo.loteBase = a.vl[pri];
   g_ciclo.entradas = a.n;
   g_ciclo.volPico  = a.vol;
   double v = 0;
   for(int i = 0; i < a.n; i++)
      if(a.sl[i] > 0 && OrderCalcProfit(g_ciclo.dir > 0 ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, _Symbol, a.vl[i], a.ab[i], a.sl[i], v) && v < 0) g_ciclo.risco -= v;
   g_ciclo.teveParcial = RealizadoCiclo(true) > 0;
   g_ciclo.fase        = g_ciclo.teveParcial ? 1 : 0;
   for(int i = 0; i < a.n && g_ciclo.teveParcial; i++) g_ciclo.slAlvo = JustMaisApertado(g_ciclo.slAlvo, a.sl[i], g_ciclo.dir);
   SalvaCiclo();
   if(g_log) PrintFormat("OTELO2 ciclo reconstruido das posicoes abertas: %s | %d posicoes | fase %d", g_ciclo.dir > 0 ? "COMPRA" : "VENDA", a.n, g_ciclo.fase);
}

//--- posicoes abertas do robo neste ativo
void Agrega(Agregado &a)
{
   a.n = 0;
   a.vol = 0;
   a.medio = 0;
   ArrayResize(a.tk, 0);
   ArrayResize(a.ab, 0);
   ArrayResize(a.vl, 0);
   ArrayResize(a.sl, 0);
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong tk = PositionGetTicket(i);
      if(tk == 0 || !g_exec.Minha()) continue;
      int k = a.n++;
      ArrayResize(a.tk, a.n);
      ArrayResize(a.ab, a.n);
      ArrayResize(a.vl, a.n);
      ArrayResize(a.sl, a.n);
      a.tk[k] = tk;
      a.ab[k] = PositionGetDouble(POSITION_PRICE_OPEN);
      a.vl[k] = PositionGetDouble(POSITION_VOLUME);
      a.sl[k] = PositionGetDouble(POSITION_SL);
      a.vol  += a.vl[k];
   }
   a.medio = JustMedio(a.ab, a.vl);
}

//--- resultado liquido ja realizado pelo ciclo: todos os deals das posicoes abertas desde a 1a entrada
//--- (parciais, tickets fechados, comissoes de entrada e saida, swaps)
double RealizadoCiclo(const bool forca = false)
{
   //--- so muda com deal novo do ativo (OnTradeTransaction suja). Ao vivo, refaz a cada 60 s por seguranca.
   datetime agora = TimeCurrent();
   if(!forca && !g_ciclo.sujo && (g_tester || agora - g_ciclo.calculado < 60)) return g_ciclo.realizado;
   if(g_ciclo.inicio <= 0 || !HistorySelect(g_ciclo.inicio - 1, agora + 86400)) return g_ciclo.realizado;
   long ids[];
   int n = HistoryDealsTotal();
   for(int i = 0; i < n; i++)
   {
      ulong d = HistoryDealGetTicket(i);
      if(d == 0 || HistoryDealGetString(d, DEAL_SYMBOL) != _Symbol || (ulong)HistoryDealGetInteger(d, DEAL_MAGIC) != InpMagicNumber ||
         HistoryDealGetInteger(d, DEAL_ENTRY) != DEAL_ENTRY_IN) continue;
      int k = ArraySize(ids);
      ArrayResize(ids, k + 1);
      ids[k] = HistoryDealGetInteger(d, DEAL_POSITION_ID);
   }
   double total = 0;
   for(int i = 0; i < n; i++)
   {
      ulong d = HistoryDealGetTicket(i);
      if(d == 0) continue;
      long id = HistoryDealGetInteger(d, DEAL_POSITION_ID);
      for(int k = 0; k < ArraySize(ids); k++)
         if(ids[k] == id) { total += CJustRisco::LiquidoDeal(d); break; }
   }
   g_ciclo.realizado = total;
   g_ciclo.sujo      = false;
   g_ciclo.calculado = agora;
   return total;
}

//--- dinheiro por 1,0 de preco por lote (OrderCalcProfit converte a moeda de lucro)
double ValorUnidade(const int dir, const double preco)
{
   double delta = preco * 0.01, v = 0;
   if(delta <= 0 || !OrderCalcProfit(dir > 0 ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, _Symbol, 1.0, preco, preco + dir * delta, v)) return 0;
   return v / delta;
}

//--- resultado do ciclo se TODAS as posicoes (e a adicao planejada) sairem no stop `sl`
double PiorCaso(const Agregado &a, const double sl, const double volExtra, const double precoExtra)
{
   int dir = g_ciclo.dir;
   ENUM_ORDER_TYPE tipo = dir > 0 ? ORDER_TYPE_BUY : ORDER_TYPE_SELL;
   double total = RealizadoCiclo(), v = 0;
   for(int i = 0; i < a.n; i++)
   {
      if(!OrderCalcProfit(tipo, _Symbol, a.vl[i], a.ab[i], sl, v)) return -DBL_MAX;
      total += v - InpComissaoLote * a.vl[i];
   }
   if(volExtra > 0)
   {
      if(!OrderCalcProfit(tipo, _Symbol, volExtra, precoExtra, sl, v)) return -DBL_MAX;
      total += v - InpComissaoLote * volExtra;
   }
   return total;
}

//--- volume maximo do ciclo: InpMaxPositionLots ou o teto sqrt do patrimonio (0 = sem teto)
double CapCiclo()
{
   if(InpMaxPositionLots > 0) return InpMaxPositionLots;
   if(InpLotCapFactor <= 0) return 0;
   return CJustRisco::TetoPatrimonio(AccountInfoDouble(ACCOUNT_EQUITY), InpLotCapFactor);
}

//--- descricao do que o lote permite: P1 e P2, so P1 ou saida unica
string PlanoParciais(const double lote)
{
   if(!InpUsePartialClose) return "sem parciais";
   double vmin = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN), passo = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP), p1 = 0, p2 = 0;
   if(!CJustRisco::DivideLote(lote, InpPartial1ClosePct, vmin, passo, p1)) return "lote nao divide: saida unica (so o stop anda)";
   if(!CJustRisco::DivideLote(lote - p1, InpPartial2ClosePct, vmin, passo, p2)) return StringFormat("P1 %.3f, P2 sem volume", p1);
   return StringFormat("P1 %.3f, P2 %.3f, runner %.3f", p1, p2, lote - p1 - p2);
}

//+------------------------------------------------------------------+
//| Avaliacao do sinal                                               |
//+------------------------------------------------------------------+
bool Recusa(const int dir, const int rec, const string extra = "")
{
   int lado = Lado(dir);
   if(g_recContada[lado][rec] != g_barra)     // cada motivo conta uma vez por barra e ponta
   {
      g_recContada[lado][rec] = g_barra;
      c_rec[rec]++;
   }
   if(!g_texto) return false;                   // no Testador sem tela ninguem le o texto: nao monta
   string m = StringFormat("%s recusada: %s%s", dir > 0 ? "COMPRA" : "VENDA", NomeRec(rec), extra == "" ? "" : " (" + extra + ")");
   g_estado = m;
   if(InpLogDetalhado && m != g_ultMotivo) Print("OTELO2 ", m);
   g_ultMotivo = m;
   return false;
}

//--- proxima entrada da ponta dir: novo ciclo na banda ou escalonamento do ciclo aberto
bool ProximaEntrada(const int dir, double &nivel, bool &escala)
{
   if((dir > 0 && !InpOperaCompra) || (dir < 0 && !InpOperaVenda) || !BandasProntas()) return false;
   if(g_ciclo.ativo)
   {
      if(g_ciclo.dir != dir || g_ciclo.teveParcial || g_ciclo.entradas >= InpMaxScaleIn) return false;
      //--- niveis iguais ate InpScaleZonaPctSL% do caminho 1a entrada -> stop (3 entradas e 60%: 30% e 60%)
      double frac = (double)g_ciclo.entradas / (InpMaxScaleIn - 1) * InpScaleZonaPctSL / 100.0;
      nivel  = g_ciclo.entrada1 - dir * frac * MathAbs(g_ciclo.entrada1 - g_ciclo.sl);
      escala = true;
      return true;
   }
   if(g_dia.feitas[Lado(dir)] >= InpMaxCiclosDia) return false;
   nivel  = Banda(dir);
   escala = false;
   return true;
}

//--- travas de volume novo que nao dependem do sinal
bool Liberado(const int dir)
{
   AtualizaTrava(g_exec.Quantidade());           // a trava so precisa estar em dia na hora de entrar
   if(g_dia.travado) return Recusa(dir, RC_TRAVA, g_dia.trava);
   int pausa = MinutosAtePausa();
   if(!g_sessAberta || (InpFechaFimSemana && pausa >= 0 && pausa <= 2 * InpMinutosAntesFechar)) return Recusa(dir, RC_MERCADO);
   if(!NaJanela()) return Recusa(dir, RC_SESSAO);
   if(g_exec.Quantidade(-dir) > 0) return Recusa(dir, RC_OPOSTA);
   return true;
}

//--- filtros depois que o preco esta na zona
bool Filtros(const int dir, const double preco, const bool porBarra)
{
   int lado = Lado(dir);
   if(g_sinalContado[lado] != g_barra)
   {
      g_sinalContado[lado] = g_barra;
      c_sinais++;
   }
   if(!Liberado(dir)) return false;
   double ref = Referencia();
   if(ref <= 0) return false;
   double dist = (preco / ref - 1.0) * 100.0;
   if(MathAbs(dist) < InpMidBlockPct || dir * dist > 0) return Recusa(dir, RC_MEIO, g_texto ? StringFormat("%.2f%% da linha neutra", dist) : "");
   if(InpUseEMA200Filter && (g_ema <= 0 || dir * (preco - g_ema) <= 0)) return Recusa(dir, RC_EMA);
   if(InpUseZScoreFilter)
   {
      if(porBarra && !JustZRecuperou(g_r, InpZPeriod, InpZLimite, InpZJanela, dir)) return Recusa(dir, RC_Z);
      if(!porBarra && (g_std <= 0 || dir * (preco - g_sma) / g_std > -InpZLimite)) return Recusa(dir, RC_Z);
   }
   if(porBarra && InpUseVolumeFilter && !JustVolumeAcima(g_r, InpVolPeriodo, InpVolFator)) return Recusa(dir, RC_VOLUME);
   return true;
}

//--- Gatilho A: toque direto, a cada tick
void AvaliaToque()
{
   MqlTick t;
   if(!SymbolInfoTick(_Symbol, t) || t.bid <= 0 || t.ask < t.bid) return;
   for(int dir = 1; dir >= -1; dir -= 2)
   {
      double nivel;
      bool escala;
      if(!ProximaEntrada(dir, nivel, escala) || g_falhaEnvio[Lado(dir)] == g_barra) continue;
      double preco = dir > 0 ? t.ask : t.bid;
      if(dir * (preco - nivel) > 0) continue;                                  // ainda nao tocou o nivel
      if(escala && dir * ((dir > 0 ? t.bid : t.ask) - g_ciclo.sl) <= 0) continue;   // ja passou do stop
      if(Filtros(dir, preco, false))
      {
         if(escala) Escala(dir);
         else AbreCiclo(dir, 0);
      }
   }
}

//--- Gatilho B: Up Bar / Down Bar, so na virada da barra
void AvaliaBarra()
{
   int n = ArraySize(g_r);
   if(n < 3) return;
   for(int dir = 1; dir >= -1; dir -= 2)
   {
      double nivel;
      bool escala;
      if(!ProximaEntrada(dir, nivel, escala)) continue;
      bool padrao = dir > 0 ? JustUpBar(g_r[n - 2], g_r[n - 1]) : JustDownBar(g_r[n - 2], g_r[n - 1]);
      if(!padrao || dir * (JustExtremo(g_r, InpZonaBarras, dir) - nivel) > 0) continue;   // sem rejeicao no nivel
      if(Filtros(dir, g_r[n - 1].close, true))
      {
         if(escala) Escala(dir);
         else AbreCiclo(dir, dir > 0 ? g_r[n - 1].low : g_r[n - 1].high);
      }
   }
}

//+------------------------------------------------------------------+
//| Entradas: novo ciclo, escalonamento e reentrada (gira-gira)      |
//+------------------------------------------------------------------+
bool Cotacao(const int dir, MqlTick &t)
{
   if(!SymbolInfoTick(_Symbol, t) || t.bid <= 0 || t.ask < t.bid || TimeCurrent() - t.time > 60)
      return Recusa(dir, RC_BLOQUEIO, "cotacao invalida ou atrasada");
   return true;
}

//--- stop/alvo validos e spread dentro do limite (% da menor distancia; no giro, % do alvo:
//--- o stop do giro e o BE efetivo, ja financiado pelo realizado, e o pior caso ja desconta o spread)
bool DistanciasOk(const int dir, const double entrada, const double sl, const double tp, const double spread, const bool soAlvo = false)
{
   double r = dir * (entrada - sl), g = dir * (tp - entrada);
   double pt = SymbolInfoDouble(_Symbol, SYMBOL_POINT), minimo = (double)SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL) * pt;
   if(r <= minimo + spread || g <= minimo) return Recusa(dir, RC_BLOQUEIO, "stop/alvo invalido");
   double base = soAlvo ? g : MathMin(r, g);
   if(spread > base * InpMaxSpreadPctStop / 100.0)
      return Recusa(dir, RC_SPREAD, g_texto ? StringFormat("%.5g = %.0f%% da %s", spread, spread / base * 100, soAlvo ? "distancia ao alvo" : "menor distancia") : "");
   if(InpMaxSpreadPoints > 0 && pt > 0 && spread / pt > InpMaxSpreadPoints) return Recusa(dir, RC_SPREAD, g_texto ? StringFormat("%.0f pontos", spread / pt) : "");
   return true;
}

bool Envia(const int dir, const double sl, const double tp, const double lote, const double desvio, const string coment)
{
   string motivo = "";
   if(!CJustExecucao::NegociacaoLiberada(_Symbol, dir, motivo)) return Recusa(dir, RC_BLOQUEIO, motivo);
   if(g_exec.Abrir(dir, sl, tp, lote, desvio, coment)) return true;
   g_falhaEnvio[Lado(dir)] = g_barra;                   // nova tentativa so na proxima barra
   return Recusa(dir, RC_BLOQUEIO, "ordem nao executada");
}

bool AbreCiclo(const int dir, const double extremoBarra)
{
   MqlTick t;
   if(!Cotacao(dir, t)) return false;
   double spread = t.ask - t.bid, entrada = dir > 0 ? t.ask : t.bid, sl, tp;
   if(InpRiskMode == BAR_2X_3X)
   {
      //--- toque direto nao tem barra de rejeicao: usa o extremo da zona, incluindo o preco atual
      double ext = extremoBarra;
      if(ext <= 0)
      {
         ext = JustExtremo(g_r, InpZonaBarras, dir);
         ext = dir > 0 ? MathMin(ext, t.bid) : MathMax(ext, t.bid);
      }
      //--- candles sao de bid: o stop da venda dispara no ask, por isso + spread
      sl = dir > 0 ? ext - InpBarBufferSpreads * spread : ext + spread + InpBarBufferSpreads * spread;
      tp = entrada + InpAlvoR * (entrada - sl);          // entrada - sl ja tem o sinal da direcao
   }
   else if(InpRiskMode == ATR_STOP)
   {
      if(g_atr <= 0) return Recusa(dir, RC_BLOQUEIO, "ATR indisponivel");
      sl = entrada - dir * InpAtrMult * g_atr;
      tp = entrada + dir * InpAlvoR * InpAtrMult * g_atr;
   }
   else
   {
      double alvo = InpRiskMode == CLASSIC_2_1 ? InpTakeProfitPct : InpTakeProfitAltaPct;
      sl = entrada * (1.0 - dir * InpStopLossPct / 100.0);
      tp = entrada * (1.0 + dir * alvo / 100.0);
   }
   sl = CJustExecucao::Ajusta(_Symbol, sl);
   tp = CJustExecucao::Ajusta(_Symbol, tp);
   if(!DistanciasOk(dir, entrada, sl, tp, spread)) return false;

   double risco = AccountInfoDouble(ACCOUNT_BALANCE) * InpRiskPerTradePct / 100.0, cap = CapCiclo(), lote = 0;
   string motivo = "";
   if(!CJustRisco::Lote(_Symbol, dir, entrada, sl, risco / InpMaxScaleIn, cap / InpMaxScaleIn, InpComissaoLote, lote, motivo))
      return Recusa(dir, RC_LOTE, motivo);
   if(!Envia(dir, sl, tp, lote, MathMax(spread, dir * (entrada - sl) * 0.1), "OTELO2 E0")) return false;

   ZeraCiclo();
   g_ciclo.ativo    = true;
   g_ciclo.dir      = dir;
   g_ciclo.inicio   = TimeCurrent();
   g_ciclo.entrada1 = entrada;
   g_ciclo.sl       = sl;
   g_ciclo.tp       = tp;
   g_ciclo.loteBase = lote;
   g_ciclo.risco    = risco;
   g_ciclo.entradas = 1;
   g_ciclo.volPico  = lote;
   SalvaCiclo();
   g_dia.feitas[Lado(dir)]++;
   if(!g_tester) GlobalVariableSet(GvDia(Lado(dir)), g_dia.feitas[Lado(dir)]);
   c_ciclos++;
   if(!g_log) return true;
   g_estado = StringFormat("CICLO %s aberto", dir > 0 ? "COMPRA" : "VENDA");
   int dg = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
   PrintFormat("OTELO2 CICLO %s %s %.3f | ancora %s ref %s | entrada %s SL %s TP %s | risco desta entrada %.2f de %.2f do ciclo | %s",
               dir > 0 ? "COMPRA" : "VENDA", _Symbol, lote, DoubleToString(g_dia.ancora, dg), DoubleToString(Referencia(), dg),
               DoubleToString(entrada, dg), DoubleToString(sl, dg), DoubleToString(tp, dg),
               lote * CJustRisco::PerdaPorLote(_Symbol, dir, entrada, sl, InpComissaoLote), risco, PlanoParciais(lote));
   return true;
}

//--- Fase A: escalonamento, mesmo lote, stop e alvo da 1a entrada
bool Escala(const int dir)
{
   MqlTick t;
   if(!Cotacao(dir, t)) return false;
   double spread = t.ask - t.bid, entrada = dir > 0 ? t.ask : t.bid, lote = g_ciclo.loteBase;
   if(!DistanciasOk(dir, entrada, g_ciclo.sl, g_ciclo.tp, spread)) return false;
   Agregado a;
   Agrega(a);
   double cap = CapCiclo(), passo = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   if(cap > 0 && a.vol + lote > cap + passo * 0.5) return Recusa(dir, RC_RISCO, StringFormat("volume do ciclo passaria de %.3f", cap));
   double pior = PiorCaso(a, g_ciclo.sl, lote, entrada);
   if(pior < -g_ciclo.risco * 1.001) return Recusa(dir, RC_RISCO, StringFormat("perda no stop %.2f > risco %.2f", -pior, g_ciclo.risco));
   if(!Envia(dir, g_ciclo.sl, g_ciclo.tp, lote, MathMax(spread, dir * (entrada - g_ciclo.sl) * 0.1), StringFormat("OTELO2 E%d", g_ciclo.entradas)))
      return false;
   g_ciclo.entradas++;
   g_ciclo.volPico += lote;
   g_ciclo.sujo = true;
   SalvaCiclo();
   c_escalas++;
   g_estado = StringFormat("ESCALONOU %s (%d de %d)", dir > 0 ? "COMPRA" : "VENDA", g_ciclo.entradas, InpMaxScaleIn);
   if(g_log) PrintFormat("OTELO2 ESCALONAMENTO %d/%d %s %.3f a %s | pior caso no stop %.2f (risco do ciclo %.2f)", g_ciclo.entradas, InpMaxScaleIn,
               dir > 0 ? "COMPRA" : "VENDA", lote, DoubleToString(entrada, (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS)), pior, g_ciclo.risco);
   return true;
}

//--- Fase C: reentrada no reteste da regiao de entrada, depois de parcial no lucro
void AvaliaGiro()
{
   if(!g_giroLigado || !g_ciclo.ativo || !g_ciclo.teveParcial || g_ciclo.giros >= InpMaxReentries || g_ciclo.volGiro <= 0) return;
   int dir = g_ciclo.dir, n = ArraySize(g_r);
   if(n < 3) return;
   bool padrao = dir > 0 ? JustUpBar(g_r[n - 2], g_r[n - 1]) : JustDownBar(g_r[n - 2], g_r[n - 1]);
   double regiao = g_ciclo.entrada1 + dir * InpGiroZonaPct / 100.0 * MathAbs(g_ciclo.tp - g_ciclo.entrada1);
   if(!padrao || dir * (JustExtremo(g_r, InpZonaBarras, dir) - regiao) > 0) return;
   if(!Liberado(dir)) return;

   MqlTick t;
   if(!Cotacao(dir, t)) return;
   double spread = t.ask - t.bid, entrada = dir > 0 ? t.ask : t.bid;
   double vmin = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN), passo = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   Agregado a;
   Agrega(a);
   if(a.n == 0) return;
   double teto = MathMin(g_ciclo.volPico, CapCiclo() > 0 ? CapCiclo() : g_ciclo.volPico);
   double lote = CJustRisco::Arredonda(MathMin(g_ciclo.volGiro, teto - a.vol), vmin, SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX), passo);
   if(lote <= 0) { Recusa(dir, RC_LOTE, "sem volume para recompor"); return; }

   //--- stop da posicao recomposta: BE efetivo com o novo volume (mais apertado que o atual), nunca mais largo que o stop do ciclo
   double vu = ValorUnidade(dir, entrada);
   if(vu <= 0) { Recusa(dir, RC_BLOQUEIO, "valor por unidade indisponivel"); return; }
   double medio = (a.medio * a.vol + entrada * lote) / (a.vol + lote);
   double be = JustBEEfetivo(medio, RealizadoCiclo(true) - InpComissaoLote * (a.vol + lote), a.vol + lote, vu, dir) * (1.0 + dir * InpBreakevenFolgaPct / 100.0);
   double sl = CJustExecucao::Ajusta(_Symbol, JustMaisApertado(g_ciclo.slAlvo, be, dir));
   if(!DistanciasOk(dir, entrada, sl, g_ciclo.tp, spread, true)) return;
   double pior = PiorCaso(a, sl, lote, entrada);
   if(pior < -g_ciclo.risco * 0.001) { Recusa(dir, RC_RISCO, StringFormat("giro nao financiado: %.2f no stop", pior)); return; }
   if(!Envia(dir, sl, g_ciclo.tp, lote, MathMax(spread, dir * (entrada - sl) * 0.1), StringFormat("OTELO2 R%d", g_ciclo.giros + 1))) return;

   g_ciclo.giros++;
   g_ciclo.volGiro = MathMax(0.0, g_ciclo.volGiro - lote);
   g_ciclo.fase    = 0;                                  // a P1 volta a valer sobre o novo medio
   g_ciclo.slAlvo  = sl;
   g_ciclo.sujo    = true;
   SalvaCiclo();
   c_giros++;
   int dg = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
   g_estado = StringFormat("GIRO %d de %d", g_ciclo.giros, InpMaxReentries);
   if(g_log) PrintFormat("OTELO2 GIRO %d/%d %s %.3f a %s | novo medio %s | stop do ciclo %s | resultado no stop %.2f", g_ciclo.giros, InpMaxReentries,
               dir > 0 ? "COMPRA" : "VENDA", lote, DoubleToString(entrada, dg), DoubleToString(medio, dg), DoubleToString(sl, dg), pior);
}

//+------------------------------------------------------------------+
//| Gestao do ciclo: trava diaria, tempo, P1, P2, BE, trailing        |
//+------------------------------------------------------------------+
void Trava(const string motivo)
{
   if(g_dia.travado) return;
   g_dia.travado = true;
   g_dia.trava   = motivo;
   c_travas++;
   if(g_log) PrintFormat("OTELO2 TRAVA DO DIA: %s. Sem volume novo ate o proximo corte.", motivo);
}

void FimCiclo()
{
   double res = RealizadoCiclo(true);
   s_resultado += res;
   if(g_log) PrintFormat("OTELO2 CICLO FIM %s | resultado %.2f | entradas %d | parciais %s | giros %d | duracao %.1f h",
               g_ciclo.dir > 0 ? "COMPRA" : "VENDA", res, g_ciclo.entradas, g_ciclo.teveParcial ? "sim" : "nao", g_ciclo.giros,
               (TimeCurrent() - g_ciclo.inicio) / 3600.0);
   ApagaCiclo();
   ZeraCiclo();
}

//--- fecha `alvo` lotes do ciclo, do ticket de pior preco para o melhor; devolve o volume fechado
double FechaVolume(const Agregado &a, const double alvo, const string motivo)
{
   double fechar[], total = 0;
   double vmin = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN), passo = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   JustPlanoFechamento(a.vl, a.ab, g_ciclo.dir, alvo, vmin, passo, fechar);
   for(int i = 0; i < a.n; i++)
   {
      if(fechar[i] <= 0) continue;
      bool inteiro = fechar[i] >= a.vl[i] - passo * 0.5;
      if(!g_exec.Fechar(a.tk[i], inteiro ? 0 : fechar[i], motivo)) break;
      total += fechar[i];
   }
   return total;
}

//--- P1 ou P2: fecha a fracao e avanca a fase; lote que nao divide avanca sem fechar
void Parcial(const int n, const Agregado &a, const double preco, const datetime agora)
{
   double pct = n == 1 ? InpPartial1ClosePct : InpPartial2ClosePct, parte = 0, fechou = 0;
   double vmin = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN), passo = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   if(InpUsePartialClose && CJustRisco::DivideLote(a.vol, pct, vmin, passo, parte))
   {
      fechou = FechaVolume(a, parte, StringFormat("P%d: %.0f%% do volume", n, pct));
      if(fechou <= 0)
      {
         g_ciclo.espera = agora + 2;                    // falha de envio: tenta de novo
         return;
      }
   }
   else c_semParcial++;
   if(fechou > 0)
   {
      g_ciclo.teveParcial = true;
      g_ciclo.volGiro    += fechou;
      if(n == 1) c_p1++;
      else c_p2++;
   }
   g_ciclo.fase = n;
   g_ciclo.sujo = true;
   if(n == 1 && InpMoveToBEAfterP1) g_ciclo.pendBE = true;   // calcula com o realizado ja no historico
   if(n == 2)
   {
      double trava = CJustExecucao::Ajusta(_Symbol, a.medio + g_ciclo.dir * InpP2TravaPct / 100.0 * (preco - a.medio));
      g_ciclo.slAlvo = JustMaisApertado(g_ciclo.slAlvo, trava, g_ciclo.dir);
      c_trava++;
   }
   SalvaCiclo();
}

//--- leva o stop de cada ticket ao stop comum do ciclo (nunca afrouxa); passou dele, fecha a mercado
void SincronizaStop(const Agregado &a, const MqlTick &t, const datetime agora)
{
   if(g_ciclo.slAlvo <= 0) return;
   int dir = g_ciclo.dir;
   double alvo = CJustExecucao::Ajusta(_Symbol, g_ciclo.slAlvo), pt = SymbolInfoDouble(_Symbol, SYMBOL_POINT);
   double gatilho = dir > 0 ? t.bid : t.ask;
   for(int i = 0; i < a.n; i++)
   {
      if(a.sl[i] > 0 && dir * (a.sl[i] - alvo) >= -pt * 0.5) continue;
      bool ok = dir * (gatilho - alvo) <= 0 ? g_exec.Fechar(a.tk[i], 0, "stop do ciclo a mercado") : g_exec.MoveSL(a.tk[i], alvo);
      if(!ok)
      {
         g_ciclo.espera = agora + 2;
         return;
      }
   }
}

//--- trava diaria: realizado desde o corte + aberto (deste ativo ou de todos, InpTravaGlobal)
void AtualizaTrava(const int qtd)
{
   if(g_dia.saldoIni <= 0 || (g_dia.travado && qtd == 0)) return;
   double res = g_risco.Realizado(g_dia.inicio) + g_risco.Flutuante();
   if(res <= -g_dia.saldoIni * InpMaxDailyLossPct / 100.0)
   {
      Trava(StringFormat("perda %.2f >= %.2f%% de %.2f", res, InpMaxDailyLossPct, g_dia.saldoIni));
      datetime agora = Agora();
      if(InpBreakerFecha && qtd > 0 && agora >= g_esperaBreaker)
      {
         g_exec.FecharTudo("trava diaria");
         g_esperaBreaker = agora + 10;
      }
   }
   else if(InpDailyTargetPct > 0 && res >= g_dia.saldoIni * InpDailyTargetPct / 100.0)
      Trava(StringFormat("meta %.2f >= %.2f%%", res, InpDailyTargetPct));
}

void Gerencia()
{
   int qtd = g_exec.Quantidade();
   if(qtd > 0) AtualizaTrava(qtd);            // sem posicao, a trava so importa na hora de entrar (Liberado)
   if(qtd == 0 && !g_ciclo.ativo) return;     // caminho de todo tick sem posicao: nada a fazer
   if(g_agSujo || qtd != g_ag.n)
   {
      Agrega(g_ag);
      g_agSujo = false;
   }
   GerenciaCiclo(g_ag, Agora());
}

void GerenciaCiclo(const Agregado &a, const datetime agora)
{
   if(g_ciclo.ativo && a.n == 0) { FimCiclo(); return; }
   if(!g_ciclo.ativo && a.n > 0) Reconstroi(a);
   if(!g_ciclo.ativo || agora < g_ciclo.espera) return;

   MqlTick t;
   if(!SymbolInfoTick(_Symbol, t) || t.bid <= 0 || t.ask <= 0) return;
   int dir = g_ciclo.dir;
   double preco = dir > 0 ? t.bid : t.ask;

   //--- Fase D (tempo): antes da pausa longa do ativo e no prazo maximo do ciclo
   int pausa = InpFechaFimSemana ? MinutosAtePausa() : -1;
   bool semana = pausa >= 0 && pausa <= InpMinutosAntesFechar;
   bool prazo = InpMaxTradeHours > 0 && agora - g_ciclo.inicio >= (long)InpMaxTradeHours * 3600;
   if(semana || prazo)
   {
      for(int i = 0; i < a.n; i++)
         if(!g_exec.Fechar(a.tk[i], 0, semana ? "pausa longa do ativo (fim de semana)" : StringFormat("ciclo passou de %d h", InpMaxTradeHours)))
         {
            g_ciclo.espera = agora + 60;
            return;
         }
      if(semana) c_semana++;
      else c_tempo++;
      return;
   }

   //--- BE da P1: preco medio efetivo (ou entrada), com o realizado da parcial ja no historico
   if(g_ciclo.pendBE && !g_ciclo.sujo)
   {
      double be = a.medio;
      if(InpUseEffectiveBE)
      {
         double vu = ValorUnidade(dir, a.medio);
         if(vu <= 0) return;
         be = JustBEEfetivo(a.medio, RealizadoCiclo() - InpComissaoLote * a.vol, a.vol, vu, dir);
      }
      be = CJustExecucao::Ajusta(_Symbol, be * (1.0 + dir * InpBreakevenFolgaPct / 100.0));
      g_ciclo.slAlvo = JustMaisApertado(g_ciclo.slAlvo, be, dir);
      g_ciclo.pendBE = false;
      SalvaCiclo();
      c_be++;
      if(g_log) PrintFormat("OTELO2 BE apos P1 | medio %s | realizado %.2f | stop do ciclo %s", DoubleToString(a.medio, (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS)),
                  RealizadoCiclo(), DoubleToString(g_ciclo.slAlvo, (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS)));
   }
   else if(g_ciclo.pendBE) RealizadoCiclo();          // atualiza; o BE sai na proxima chamada

   //--- Fase B: parciais pelo caminho medio -> alvo
   double caminho = dir * (g_ciclo.tp - a.medio), andou = dir * (preco - a.medio);
   if(caminho > 0 && !g_ciclo.pendBE && InpUsePartialClose)   // desligado: cada ticket sai no seu SL/TP
   {
      if(g_ciclo.fase == 0 && andou >= caminho * InpPartial1TriggerPct / 100.0) { Parcial(1, a, preco, agora); return; }
      if(g_ciclo.fase == 1 && andou >= caminho * InpPartial2TriggerPct / 100.0) { Parcial(2, a, preco, agora); return; }
   }

   //--- runner: trailing pela minima/maxima das ultimas barras fechadas, uma vez por barra
   if(g_ciclo.fase == 2 && InpUseTrailingRunner && g_barra != g_ciclo.barraTrail && ArraySize(g_r) >= InpTrailBarras)
   {
      g_ciclo.barraTrail = g_barra;
      double spread = t.ask - t.bid;
      double cand = JustExtremo(g_r, InpTrailBarras, dir) - dir * InpBarBufferSpreads * spread + (dir < 0 ? spread : 0);
      cand = CJustExecucao::Ajusta(_Symbol, cand);
      if(dir * (preco - cand) > 0 && dir * (cand - g_ciclo.slAlvo) > SymbolInfoDouble(_Symbol, SYMBOL_POINT) * 0.5)
      {
         g_ciclo.slAlvo = cand;
         SalvaCiclo();
         c_trail++;
      }
   }
   SincronizaStop(a, t, agora);
}

//+------------------------------------------------------------------+
void Painel()
{
   if(!InpPainel || (MQLInfoInteger(MQL_TESTER) && !MQLInfoInteger(MQL_VISUAL_MODE))) return;
   int dg = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
   string x = StringFormat("OTELO v2 (JUST) | %s %s | %s\n", _Symbol, EnumToString(_Period), TimeToString(TimeCurrent(), TIME_DATE | TIME_SECONDS));
   if(BandasProntas())
      x += StringFormat("Ancora %s | compra <= %s | venda >= %s | EMA %s\n", DoubleToString(g_dia.ancora, dg),
                        DoubleToString(Banda(1), dg), DoubleToString(Banda(-1), dg), DoubleToString(g_ema, dg));
   else x += "Aguardando ancora/barras/EMA\n";
   if(g_ciclo.ativo)
   {
      Agregado a;
      Agrega(a);
      x += StringFormat("Ciclo %s | %d posicoes %.3f lote | medio %s | realizado %.2f | fase %s | entradas %d/%d | giros %d/%d | stop do ciclo %s\n",
                        g_ciclo.dir > 0 ? "COMPRA" : "VENDA", a.n, a.vol, DoubleToString(a.medio, dg), RealizadoCiclo(),
                        g_ciclo.fase == 0 ? "aberta" : g_ciclo.fase == 1 ? "P1 feita" : "runner", g_ciclo.entradas, InpMaxScaleIn,
                        g_ciclo.giros, InpMaxReentries, g_ciclo.slAlvo > 0 ? DoubleToString(g_ciclo.slAlvo, dg) : "por ticket");
   }
   int pausa = MinutosAtePausa();
   x += StringFormat("Dia desde %s | realizado %.2f (%s) | ciclos C%d V%d de %d | %s | janela %s | %s\n", TimeToString(g_dia.inicio),
                     g_risco.Realizado(g_dia.inicio), InpTravaGlobal ? "todos os ativos" : "este ativo", g_dia.feitas[0], g_dia.feitas[1], InpMaxCiclosDia,
                     g_dia.travado ? "TRAVADO: " + g_dia.trava : "liberado", NaJanela() ? "sim" : "nao",
                     !g_sessAberta ? "mercado fechado" : pausa < 0 ? "24/7" : StringFormat("pausa em %d min", pausa));
   x += g_estado;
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
   //--- criterios do OTELO v2 (InpCriterioOtim); o composto da casa abaixo continua o padrao, sem mudanca
   if(InpCriterioOtim == CRIT_CICLOS) return c_ciclos;
   if(InpCriterioOtim == CRIT_PF)
   {
      if(c_ciclos < InpMinCiclosOtim) return 0;
      double pf = TesterStatistics(STAT_PROFIT_FACTOR);
      if(!IsFiniteMQL5(pf) || pf <= 0) return TesterStatistics(STAT_PROFIT) > 0 ? 100.0 : 0.0;   // sem perdas: PF infinito
      return pf;
   }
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
