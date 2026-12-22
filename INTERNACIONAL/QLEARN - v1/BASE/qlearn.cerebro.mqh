//+------------------------------------------------------------------+
//|                                          qlearn.cerebro.mqh      |
//|  Fronteira com a DLL Rust qlearn_cerebro.dll (cerebro/src/ffi.rs)|
//+------------------------------------------------------------------+
//| Structs so com double (sem padding): a ordem dos campos e o      |
//| contrato com as structs #[repr(C)] do Rust. QlConfig repete a    |
//| ordem de cerebro/src/config.rs (67 valores).                     |
//| Codigos: >= 0 ok (ql_abrir: handle > 0); -1 argumento invalido;  |
//| -2 hash de configuracao diferente; -3 sem aprendizado; -4 arquivo|
//| corrompido; -5 panic na DLL; -6 E/S ou trava.                    |
//+------------------------------------------------------------------+
#ifndef QLEARN_CEREBRO_MQH
#define QLEARN_CEREBRO_MQH

#define QL_ERRO_ARGUMENTO      -1
#define QL_ERRO_HASH           -2
#define QL_ERRO_SEM_APRENDIZADO -3
#define QL_ERRO_CORROMPIDO     -4
#define QL_ERRO_PANIC          -5
#define QL_ERRO_IO             -6

// ambientes (Agente::Ambiente; Treino = 5 nao e exposto pela DLL)
#define QL_AMB_OTIMIZACAO 0
#define QL_AMB_APRENDER   1
#define QL_AMB_AVALIAR    2
#define QL_AMB_DEMO       3
#define QL_AMB_REAL       4

// acoes
#define QL_MANTER  0
#define QL_COMPRAR 1
#define QL_VENDER  2
#define QL_FECHAR  3

// lado da posicao
#define QL_SEM_POSICAO 0
#define QL_COMPRADO    1
#define QL_VENDIDO     2

struct QlConfig
  {
   // 0-15: entram no hash (definem o espaco de estados)
   double            ema_rapida;
   double            ema_lenta;
   double            adx_periodo;
   double            atr_periodo;
   double            rsi_periodo;
   double            bb_periodo;
   double            bb_desvio;
   double            janela_vol;
   double            adx_lateral;
   double            adx_tendencia;
   double            vol_calma;
   double            vol_volatil;
   double            vol_caos;
   double            peso_perda;
   double            bonus_rr_limiar;
   double            bonus_rr_mult;
   // 16-35: aprendizado, pausa e execucao
   double            alfa;
   double            gama;
   double            eps_ini;
   double            eps_min;
   double            eps_decai;
   double            eps_demo;
   double            eps_forcado;
   double            peso_demo;
   double            margem_caos;
   double            k_sl;
   double            k_tp;
   double            pausa_ativa;
   double            janela_pausa;
   double            min_trades_pausa;
   double            dd_max_pct;
   double            acerto_min;
   double            pf_min;
   double            liberar_pausa;
   double            tabela_avaliar;
   double            semente;
   // 36-65: multiplicadores por regime (0..9)
   double            mult_sl[10];
   double            mult_tp[10];
   double            mult_lote[10];
   // 66
   double            pausa_aprender;
  };

// observacao da barra fechada (regime.rs: Obs)
struct QlObs
  {
   double            ema_rapida;
   double            ema_lenta;
   double            fechamento;
   double            adx;
   double            atr;
   double            natr_media;
   double            rsi;
   double            bb_sup;
   double            bb_inf;
  };

// agente.rs: Decisao
struct QlDecisao
  {
   double            acao;
   double            regime;
   double            estado;
   double            exploracao;
   double            mult_sl;
   double            mult_tp;
   double            mult_lote;
   double            epsilon;
   double            q_escolhida;
   double            aviso;      // 0 ok, 1 obs invalida, 2 pausado, 3 releitura recusada, 4 recomecou (hash)
  };

// agente.rs: Status
struct QlStatus
  {
   double            pausado;
   double            motivo;     // 0 nenhum, 1 drawdown, 2 acerto, 3 fator de lucro
   double            episodios_backtest;
   double            episodios_demo;
   double            epsilon;
   double            geracao;
   double            pacote_criado_em;
   double            gravando;
  };

#import "qlearn_cerebro.dll"
int ql_abrir(string pasta_dados, string pasta_pacote, string chave, int ambiente, QlConfig &cfg);
int ql_decidir(int h, QlObs &obs, int lado, QlDecisao &saida);
int ql_trade_fechado(int h, double resultado_pts, double risco_pts, double dinheiro, double saldo, long tempo);
int ql_acao_nao_executada(int h);
int ql_status(int h, QlStatus &saida);
int ql_fechar(int h);
int ql_ultimo_erro(ushort &buf[], int cap);
#import

//+------------------------------------------------------------------+
//| Ultima mensagem de erro da DLL                                   |
//+------------------------------------------------------------------+
string QlUltimoErro()
  {
   ushort buf[1024];
   int n = ql_ultimo_erro(buf, 1024);
   if(n <= 0)
      return "(sem mensagem)";
   return ShortArrayToString(buf, 0, n);
  }

//+------------------------------------------------------------------+
//| Guarda contra deriva de layout entre MQL5 e Rust                 |
//+------------------------------------------------------------------+
bool QlTamanhosOk()
  {
   return sizeof(QlConfig) == 67 * 8 && sizeof(QlObs) == 9 * 8 &&
          sizeof(QlDecisao) == 10 * 8 && sizeof(QlStatus) == 8 * 8;
  }

string QlNomeAmbiente(const int a)
  {
   switch(a)
     {
      case QL_AMB_OTIMIZACAO: return "OTIMIZACAO";
      case QL_AMB_APRENDER:   return "APRENDER";
      case QL_AMB_AVALIAR:    return "AVALIAR";
      case QL_AMB_DEMO:       return "DEMO";
      case QL_AMB_REAL:       return "REAL";
     }
   return "?";
  }

string QlNomeRegime(const int r)
  {
   switch(r)
     {
      case 0: return "alta calma";
      case 1: return "alta normal";
      case 2: return "alta volatil";
      case 3: return "baixa calma";
      case 4: return "baixa normal";
      case 5: return "baixa volatil";
      case 6: return "lateral calmo";
      case 7: return "lateral volatil";
      case 8: return "caos";
      case 9: return "transicao";
     }
   return "?";
  }

string QlNomeMotivoPausa(const int m)
  {
   switch(m)
     {
      case 1: return "drawdown";
      case 2: return "taxa de acerto";
      case 3: return "fator de lucro";
     }
   return "nenhum";
  }

#endif
//+------------------------------------------------------------------+
