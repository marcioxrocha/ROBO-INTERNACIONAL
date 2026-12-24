//+------------------------------------------------------------------+
//|                                          qlearn.inputs.mqh       |
//|  Inputs do QLEARN v1: um por campo da Config (cerebro/config.rs) |
//+------------------------------------------------------------------+
//| Padroes = Config::default() do Rust. Os 16 primeiros campos      |
//| (indicadores, limiares de regime e recompensa) entram no hash: a |
//| tabela aprendida so vale com os MESMOS valores. Mudou um deles,  |
//| o aprendizado e outro (APRENDER recomeca; AVALIAR/otimizacao     |
//| recusam).                                                        |
//| QlChave() e a chave dos arquivos; o exportador e o --chave do    |
//| qlearn usam a mesma funcao.                                      |
//+------------------------------------------------------------------+
#ifndef QLEARN_INPUTS_MQH
#define QLEARN_INPUTS_MQH

#include "qlearn.tipos.mqh"

enum QlModoTeste
  {
   APRENDER = 0,   // Aprender (grava o backtest)
   AVALIAR  = 1    // Avaliar (so le; nao grava)
  };

enum QlDirecao
  {
   QL_DIR_AMBAS  = 0,   // Compra e venda
   QL_DIR_COMPRA = 1,   // So compra
   QL_DIR_VENDA  = 2    // So venda
  };

input group "QLEARN"
input QlModoTeste InpModoTeste      = APRENDER;  // Modo no Testador
input long        InpMagic          = 20261222;  // Magic
input string      InpChaveSimbolo   = "";        // Simbolo na chave ("" = simbolo do grafico)
input string      InpPastaPacote    = "";        // Pasta do pacote (REAL; "" = pasta de dados)
input double      InpRiscoPct       = 1.0;       // Risco por trade (% do saldo ate o SL)
input bool        InpLogDetalhado   = false;     // Log de decisao por barra (QLDEC)

input group "Frequencia e lote minimo (fora do hash)"
input double      InpLimiarEntrada  = 0.0;       // Folga minima Q(entrar) - Q(manter) para abrir (pode ser negativa)
input int         InpMaxTradesDia   = 0;         // Maximo de entradas por dia (0 = sem teto)
input int         InpMinVisitas     = 0;         // So entra em situacao vista ao menos N vezes no treino (0 = sem minimo)
input double      InpRiscoMaxPct    = 3.0;       // Lote minimo so se o risco nele <= este % do saldo
input QlDirecao   InpDirecao        = QL_DIR_AMBAS; // Operacoes: compra e venda, so compra ou so venda

input group "Indicadores e regimes (entram no hash)"
input int         InpEmaRapida      = 20;        // EMA rapida
input int         InpEmaLenta       = 50;        // EMA lenta
input int         InpAdxPeriodo     = 14;        // ADX periodo
input int         InpAtrPeriodo     = 14;        // ATR periodo
input int         InpRsiPeriodo     = 14;        // RSI periodo
input int         InpBbPeriodo      = 20;        // Bollinger periodo
input double      InpBbDesvio       = 2.0;       // Bollinger desvios
input int         InpJanelaVol      = 100;       // Janela da media de ATR% (barras)
input double      InpAdxLateral     = 20.0;      // ADX abaixo = lateral
input double      InpAdxTendencia   = 25.0;      // ADX a partir = tendencia
input double      InpVolCalma       = 0.8;       // ATR%/media abaixo = calma
input double      InpVolVolatil     = 1.3;       // ATR%/media acima = volatil
input double      InpVolCaos        = 1.8;       // ATR%/media acima (lateral) = caos
input double      InpPesoPerda      = 1.5;       // Peso da perda na recompensa
input double      InpBonusRrLimiar  = 1.5;       // R acima disto ganha bonus
input double      InpBonusRrMult    = 1.25;      // Multiplicador do bonus

input group "Aprendizado"
input double      InpAlfa           = 0.10;      // Alfa (taxa de aprendizado)
input double      InpGama           = 0.95;      // Gama (desconto)
input double      InpEpsIni         = 0.5;       // Epsilon inicial (backtest)
input double      InpEpsMin         = 0.05;      // Epsilon minimo
input double      InpEpsDecai       = 0.995;     // Decaimento do epsilon por episodio
input double      InpEpsDemo        = 0.2;       // Epsilon inicial na demo
input double      InpEpsForcado     = -1.0;      // Epsilon forcado no AVALIAR (-1 = 0)
input double      InpPesoDemo       = 3.0;       // Peso da demo na tabela combinada
input double      InpMargemCaos     = 0.05;      // Folga sobre manter para entrar no caos
input long        InpSemente        = 12345;     // Semente do sorteio

input group "Execucao"
input double      InpKSl            = 1.0;       // SL = k x ATR x mult. do regime
input double      InpKTp            = 2.0;       // TP = k x ATR x mult. do regime

input group "Dois tempos"
input bool        InpDoisTempos     = false;     // Dois tempos (H1 + M1): regime do H1, RSI e entrada no M1

input group "Pausa automatica"
input bool        InpPausaAtiva     = true;      // Pausa na demo/real/avaliar
input int         InpJanelaPausa    = 30;        // Janela (trades)
input int         InpMinTradesPausa = 20;        // Minimo de trades para avaliar
input double      InpDdMaxPct       = 10.0;      // Drawdown maximo (%)
input double      InpAcertoMin      = 0.30;      // Taxa de acerto minima
input double      InpPfMin          = 0.9;       // Fator de lucro minimo
input bool        InpLiberarPausa   = false;     // Liberar a pausa ao iniciar
input bool        InpTabelaAvaliar  = false;     // AVALIAR com a tabela combinada (backtest+demo)
input bool        InpPausaAprender  = false;     // Pausa tambem no APRENDER

input group "SL por regime (x k x ATR)"
input double      InpSL_AltaCalma      = 0.8;
input double      InpSL_AltaNormal     = 1.0;
input double      InpSL_AltaVolatil    = 1.5;
input double      InpSL_BaixaCalma     = 0.8;
input double      InpSL_BaixaNormal    = 1.0;
input double      InpSL_BaixaVolatil   = 1.5;
input double      InpSL_LateralCalmo   = 0.8;
input double      InpSL_LateralVolatil = 0.8;
input double      InpSL_Caos           = 1.5;
input double      InpSL_Transicao      = 1.0;

input group "TP por regime (x k x ATR)"
input double      InpTP_AltaCalma      = 1.5;
input double      InpTP_AltaNormal     = 1.0;
input double      InpTP_AltaVolatil    = 1.5;
input double      InpTP_BaixaCalma     = 1.5;
input double      InpTP_BaixaNormal    = 1.0;
input double      InpTP_BaixaVolatil   = 1.5;
input double      InpTP_LateralCalmo   = 0.6;
input double      InpTP_LateralVolatil = 0.6;
input double      InpTP_Caos           = 1.0;
input double      InpTP_Transicao      = 1.0;

input group "Lote por regime (x risco)"
input double      InpLote_AltaCalma      = 1.0;
input double      InpLote_AltaNormal     = 1.0;
input double      InpLote_AltaVolatil    = 0.5;
input double      InpLote_BaixaCalma     = 1.0;
input double      InpLote_BaixaNormal    = 1.0;
input double      InpLote_BaixaVolatil   = 0.5;
input double      InpLote_LateralCalmo   = 1.0;
input double      InpLote_LateralVolatil = 0.7;
input double      InpLote_Caos           = 0.3;
input double      InpLote_Transicao      = 0.8;

//+------------------------------------------------------------------+
//| Chave dos arquivos: <simbolo>_<tf>_<magic>, ex. BTCUSD_M15_20261222|
//+------------------------------------------------------------------+
string QlChave()
  {
   string simbolo = (InpChaveSimbolo == "") ? _Symbol : InpChaveSimbolo;
   string tf = EnumToString((ENUM_TIMEFRAMES)_Period);
   StringReplace(tf, "PERIOD_", "");
   if(InpDoisTempos)
      tf = "H1M1";   // dois tempos: regime no H1, gatilho no M1
   return simbolo + "_" + tf + "_" + IntegerToString(InpMagic);
  }

//+------------------------------------------------------------------+
//| Tempo em que o robo decide: com dois tempos sempre o M1, qualquer |
//| que seja o grafico (ou o periodo do Testador); senao o do grafico |
//+------------------------------------------------------------------+
ENUM_TIMEFRAMES QlTfDecisao()
  {
   return InpDoisTempos ? PERIOD_M1 : (ENUM_TIMEFRAMES)_Period;
  }

//+------------------------------------------------------------------+
//| Preenche a QlConfig na ordem de config.rs                        |
//+------------------------------------------------------------------+
void QlPreencherConfig(QlConfig &c)
  {
   c.ema_rapida       = InpEmaRapida;
   c.ema_lenta        = InpEmaLenta;
   c.adx_periodo      = InpAdxPeriodo;
   c.atr_periodo      = InpAtrPeriodo;
   c.rsi_periodo      = InpRsiPeriodo;
   c.bb_periodo       = InpBbPeriodo;
   c.bb_desvio        = InpBbDesvio;
   c.janela_vol       = InpJanelaVol;
   c.adx_lateral      = InpAdxLateral;
   c.adx_tendencia    = InpAdxTendencia;
   c.vol_calma        = InpVolCalma;
   c.vol_volatil      = InpVolVolatil;
   c.vol_caos         = InpVolCaos;
   c.peso_perda       = InpPesoPerda;
   c.bonus_rr_limiar  = InpBonusRrLimiar;
   c.bonus_rr_mult    = InpBonusRrMult;
   c.alfa             = InpAlfa;
   c.gama             = InpGama;
   c.eps_ini          = InpEpsIni;
   c.eps_min          = InpEpsMin;
   c.eps_decai        = InpEpsDecai;
   c.eps_demo         = InpEpsDemo;
   c.eps_forcado      = InpEpsForcado;
   c.peso_demo        = InpPesoDemo;
   c.margem_caos      = InpMargemCaos;
   c.k_sl             = InpKSl;
   c.k_tp             = InpKTp;
   c.pausa_ativa      = InpPausaAtiva ? 1.0 : 0.0;
   c.janela_pausa     = InpJanelaPausa;
   c.min_trades_pausa = InpMinTradesPausa;
   c.dd_max_pct       = InpDdMaxPct;
   c.acerto_min       = InpAcertoMin;
   c.pf_min           = InpPfMin;
   c.liberar_pausa    = InpLiberarPausa ? 1.0 : 0.0;
   c.tabela_avaliar   = InpTabelaAvaliar ? 1.0 : 0.0;
   c.semente          = (double)InpSemente;

   c.mult_sl[0] = InpSL_AltaCalma;
   c.mult_sl[1] = InpSL_AltaNormal;
   c.mult_sl[2] = InpSL_AltaVolatil;
   c.mult_sl[3] = InpSL_BaixaCalma;
   c.mult_sl[4] = InpSL_BaixaNormal;
   c.mult_sl[5] = InpSL_BaixaVolatil;
   c.mult_sl[6] = InpSL_LateralCalmo;
   c.mult_sl[7] = InpSL_LateralVolatil;
   c.mult_sl[8] = InpSL_Caos;
   c.mult_sl[9] = InpSL_Transicao;

   c.mult_tp[0] = InpTP_AltaCalma;
   c.mult_tp[1] = InpTP_AltaNormal;
   c.mult_tp[2] = InpTP_AltaVolatil;
   c.mult_tp[3] = InpTP_BaixaCalma;
   c.mult_tp[4] = InpTP_BaixaNormal;
   c.mult_tp[5] = InpTP_BaixaVolatil;
   c.mult_tp[6] = InpTP_LateralCalmo;
   c.mult_tp[7] = InpTP_LateralVolatil;
   c.mult_tp[8] = InpTP_Caos;
   c.mult_tp[9] = InpTP_Transicao;

   c.mult_lote[0] = InpLote_AltaCalma;
   c.mult_lote[1] = InpLote_AltaNormal;
   c.mult_lote[2] = InpLote_AltaVolatil;
   c.mult_lote[3] = InpLote_BaixaCalma;
   c.mult_lote[4] = InpLote_BaixaNormal;
   c.mult_lote[5] = InpLote_BaixaVolatil;
   c.mult_lote[6] = InpLote_LateralCalmo;
   c.mult_lote[7] = InpLote_LateralVolatil;
   c.mult_lote[8] = InpLote_Caos;
   c.mult_lote[9] = InpLote_Transicao;

   c.pausa_aprender = InpPausaAprender ? 1.0 : 0.0;

   // 67-68 (fora do hash); InpRiscoMaxPct e so da EA (nao entra na Config)
   c.limiar_entrada = InpLimiarEntrada;
   c.max_trades_dia = (double)InpMaxTradesDia;
   c.min_visitas = (double)InpMinVisitas;   // 69 (fora do hash)
  }

#endif
//+------------------------------------------------------------------+
