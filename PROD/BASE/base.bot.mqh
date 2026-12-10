#include "./types.mqh"
#include "./painel.mqh"
#include "./gerencia.risco.mqh"
#include <Trade/Trade.mqh>
#include <Trade/SymbolInfo.mqh>

class BaseBot: IBaseBot {
   protected:

      datetime             m_time;
      CSymbolInfo          m_simbolo;

      int                  m_indice_candle;
      
      bool                 m_calculaContratos;
      double               m_perda_maxima;
      double               m_perda_maxima_perc;
      double               m_maximoContratos;
      double               m_saldo_inicial;
      double               qtd_ganho;
      bool                 m_gravar_log;

   public: 

      ENUM_TIMEFRAMES         m_intervalo_tempo_grafico;

      Painel                  m_painel;      
      CTrade                  m_trade;
      
      ulong                   m_magic_number;
      string                  m_nomeAtivo;
      string                  m_nomeAtivo_original;
      double                  m_qtd_contratos_inicial;
      double                  m_qtd_contratos;
      int                     m_digitos_lotes;
      double                  m_to_currency;
      double                  m_sl;
      double                  m_tp;
      double                  m_sl_tp_factor;
      bool                    m_salva_contratos;
      
      double                  m_fator_contratos;
      int                     m_ganhos_consecutivos;
      int                     m_perdas_consecutivas;
      int                     m_ganhos_consecutivos_flag;
      double                  m_last_perda;
      double                  m_last_perda2;
      double                  m_last_perda_diff;
      
      double                  m_perc_perda_maxima;
      double                  m_perc_perda_maxima_retomada;
      bool                    m_backtest;
      
      bool                    m_cp;
      double                  m_cp_buy_deviation;
      double                  m_cp_sell_deviation;
      double                  m_cp_buy_perc;
      double                  m_cp_sell_perc;
      double                  m_cp_buy_perc_reg;
      double                  m_cp_sell_perc_reg;
      double                  m_cp_buy_tp;
      double                  m_cp_sell_tp;
      bool                    m_cp_day;
      datetime                m_cp_time;
      
      bool                    useNewsFilter;
      int                     minsBefore;
      int                     minsAfter;
      int                     minImportance;      
      
      bool                    m_isBacktest;
      double                  m_backtest_slippage_max;
      double                  m_backtest_slippage_min;
      bool                    m_backtest_slippage_rand;
      int                     m_backtest_a_cada_ordens;
      int                     m_backtest_perde_tantas_ordens;
      int                     m_backtest_perde_tantas_ordens_contador;
      int                     m_backtest_perde_tantas_ordens_contador2;
      bool                    m_backtest_a_cada;
      
      int                     m_ultima_perda_consecutiva;
      
      double                  m_volume_liquedez_periodo_media;
      double                  m_volume_liquedez_percentual;
      
      //--- parametros da gestao diaria (iguais aos do JS)
      double                  Start;    // Start: P/L que liga o trailing
      double                  High;    // High: passo do trailing (devolucao = High/2)
      double                  Low;  // Low: perda maxima do dia
      int                     DayShiftHour;       // Hora de virada do dia (0 = meia-noite do servidor)
      bool                    ShowPanel;    // Mostrar painel no grafico
      bool                    PublishGlobals;    // Espelhar estado em variaveis globais      
      
      CDailyRiskManager       risk;
      
      ~BaseBot(){
         m_painel.deInit();
      }
      
      BaseBot(
         string               _nomeAtivo,
         ENUM_TIMEFRAMES      _intervalo_tempo_grafico,
         ulong                _magic_number,
         double               _to_currency=1,
         double               _sl=0,
         double               _tp=0,
         int                  _ganhos_consecutivos = 2,
         int                  _perdas_consecutivas = 2,
         double               _fator_contratos = 0.02,
         int                  _fack_order = -1,
         bool                 _salva_contratos = false,
         double               _perc_perda_maxima = 0.2,
         double               _perc_perda_maxima_retomada = 0.03,         
         bool                 _backtest = true,
         bool                 _cp = false,
         double               _cp_buy_deviation = 10,
         double               _cp_sell_deviation = 10,
         double               _cp_buy_perc = 0.6,
         double               _cp_sell_perc = 0.6,
         double               _cp_buy_perc_reg = 0.05,
         double               _cp_sell_perc_reg = 0.05,
         double               _cp_buy_tp = -1,
         double               _cp_sell_tp = -1,
         bool                 _useNewsFilter = true,
         int                  _minsBefore = 5,
         int                  _minsAfter = 5,
         int                  _minImportance = CALENDAR_IMPORTANCE_HIGH
      ) {
         this.m_sl = _sl;
         this.m_tp = _tp;
         this.m_sl_tp_factor = this.m_sl>this.m_tp ? m_tp/this.m_sl : 1;
         this.m_nomeAtivo = _nomeAtivo;
         this.m_nomeAtivo_original = _nomeAtivo;
                  
         this.m_nomeAtivo = this.m_nomeAtivo != "" ? this.m_nomeAtivo : _Symbol;
         
         this.m_intervalo_tempo_grafico = _intervalo_tempo_grafico;
         this.m_magic_number = _magic_number;

         this.m_cp = _cp;         
         this.m_cp_buy_deviation = _cp_buy_deviation;
         this.m_cp_sell_deviation = _cp_sell_deviation;
         this.m_cp_buy_perc = _cp_buy_perc;
         this.m_cp_sell_perc = _cp_sell_perc;
         this.m_cp_buy_perc_reg = _cp_buy_perc_reg;
         this.m_cp_sell_perc_reg = _cp_sell_perc_reg;
         this.m_cp_buy_tp = _cp_buy_tp;
         this.m_cp_sell_tp = _cp_sell_tp;
         this.m_cp_day = false;
         
         this.useNewsFilter = _useNewsFilter;
         this.minsBefore = _minsBefore;
         this.minsAfter = _minsAfter;
         this.minImportance = _minImportance;
         
         this.m_ganhos_consecutivos_flag = 0;
         this.qtd_ganho = 1;
         this.m_last_perda = 0;
         this.m_last_perda2 = 0;
         this.m_last_perda_diff = 0;

         this.m_perc_perda_maxima = _perc_perda_maxima;
         this.m_perc_perda_maxima_retomada = _perc_perda_maxima_retomada;
         this.m_backtest = _backtest;
         
         //this.LoadStateJSON(); 

         this.m_to_currency = _to_currency;
         this.m_ganhos_consecutivos = _ganhos_consecutivos;
         this.m_perdas_consecutivas = _perdas_consecutivas;
         this.m_fator_contratos = _fator_contratos;
         this.m_salva_contratos = _salva_contratos;
         
         this.m_trade.SetTypeFilling(ORDER_FILLING_RETURN);
         this.m_trade.SetMarginMode();
         this.m_trade.SetAsyncMode(false);
         this.m_trade.SetExpertMagicNumber(_magic_number);
         
         this.m_isBacktest = false;
         this.m_backtest_slippage_rand = false;
         this.m_backtest_slippage_max = 50;
         this.m_backtest_slippage_min = 0;
         this.m_backtest_a_cada = false;
         
         this.m_ultima_perda_consecutiva = 0;
         
         if(ChartPeriod(0) != ENUM_TIMEFRAMES(m_intervalo_tempo_grafico))
           ChartSetSymbolPeriod(0, _Symbol, ENUM_TIMEFRAMES(m_intervalo_tempo_grafico));
           
         this.m_painel.init(&this, this.m_backtest);
         
         Start          = 50.0;    // Start: P/L que liga o trailing
         High           = 50.0;    // High: passo do trailing (devolucao = High/2)
         Low            = -200.0;  // Low: perda maxima do dia
         DayShiftHour   = 0;       // Hora de virada do dia (0 = meia-noite do servidor)
         ShowPanel      = true;    // Mostrar painel no grafico
         PublishGlobals = true;    // Espelhar estado em variaveis globais         
         
         risk.Init(Start,High,Low);
         risk.SetDayShiftHour(DayShiftHour);
         risk.SetPublishGlobals(PublishGlobals,"DRM_");
         //--- conta inteira: nao definimos filtro de magic.
         //--- para limitar a um grupo de robos, descomente:
         // long magics[] = {123456, 123457, 123458};
         // risk.SetMagicFilter(magics);
      
         risk.SetIgnoreTradesOpenedAfterBlock(true);
         risk.Update(true);         
      }

      void setLiquidez(double _volume_liquedez_periodo_media = 20, double _volume_liquedez_percentual = 0.1){
         m_volume_liquedez_periodo_media = _volume_liquedez_periodo_media;
         m_volume_liquedez_percentual = _volume_liquedez_percentual;
      }
      
      void setBacktest(bool _isBacktest = false, double _backtest_slippage_max = 50, double _backtest_slippage_min = 0, bool _backtest_slippage_rand = false, bool _backtest_a_cada = false, int _backtest_a_cada_ordens = 0, int _backtest_perde_tantas_ordens = 0){
         this.m_isBacktest = _isBacktest;
         this.m_backtest_slippage_max = _backtest_slippage_max;
         this.m_backtest_slippage_min = _backtest_slippage_min;
         this.m_backtest_slippage_rand = _backtest_slippage_rand;
         this.m_backtest_a_cada_ordens = _backtest_a_cada_ordens;
         this.m_backtest_a_cada = _backtest_a_cada;
         this.m_backtest_perde_tantas_ordens = _backtest_perde_tantas_ordens;
         this.m_backtest_perde_tantas_ordens_contador = 0;
         this.m_backtest_perde_tantas_ordens_contador2 = 0;
      }
      
      ulong gerarSeed()
      {
         ulong seed = this.m_magic_number;
         seed ^= (ulong)TimeCurrent() * 2654435761ULL;
         for(int i = 0; i < StringLen(this.m_nomeAtivo); i++)
            seed ^= ((ulong)StringGetCharacter(this.m_nomeAtivo, i)) << (i % 56);
         return seed;
      }      

      double slipPage() {
         if(!MQLInfoInteger(MQL_TESTER) || !this.m_isBacktest) {
            return 0;
         }
         ulong seed = this.gerarSeed();
         seed = seed * 6364136223846793005ULL + 1442695040888963407ULL;
         double ratio = this.m_backtest_slippage_rand ? ((double)MathRand() / 32767.0) : (double)(seed >> 11) / (double)(1ULL << 53);
         double slip =  this.m_backtest_slippage_min + (this.m_backtest_slippage_max - this.m_backtest_slippage_min) * ratio;
         return slip;
      }
      
      ulong magic_number()
      {
         return this.m_magic_number;
      }

      string nomeAtivo()
      {
         return this.m_nomeAtivo;
      }      
      
      bool salvaContratos() {
         return this.m_salva_contratos;
      }
   
      ENUM_TIMEFRAMES intervaloTempoGrafico(){
         return this.m_intervalo_tempo_grafico;
      }
      
      string retornaAtivo() {
         return this.m_nomeAtivo;
      }
      
      double saldoInicial() {
         return this.m_saldo_inicial;
      }
      
      void onTick(){
         this.m_time = TimeCurrent();
         
         if(this.m_nomeAtivo_original == "WIN") {
            this.AtualizaAtivoWINGrafico();
         }         
         
         if(ChartPeriod(0) != ENUM_TIMEFRAMES(this.m_intervalo_tempo_grafico))
           ChartSetSymbolPeriod(0, this.m_nomeAtivo, ENUM_TIMEFRAMES(this.m_intervalo_tempo_grafico));         
         
         MqlDateTime data;
         TimeToStruct(TimeCurrent(), data);
         
         if(data.min<10){
            data.min = 0;
         } else if(data.min<20){
            data.min = 10;
         } else if(data.min<30){
            data.min = 20;
         } else if(data.min<40){
            data.min = 30;
         } else if(data.min<50){
            data.min = 40;
         } else {
            data.min = 50;
         }
         
         data.sec = 0;
         datetime atual = StructToTime(data);         

         this.m_painel.tick(atual);
      }
      
      void onEndTick(bool force=false){
      }
      
      ulong retornaMagic(){
         return this.m_magic_number;
      }
      
      bool pulaOrdem(){
         if(!MQLInfoInteger(MQL_TESTER) || !this.m_isBacktest || this.m_backtest_a_cada_ordens == 0 || this.m_backtest_perde_tantas_ordens == 0 || !this.m_backtest_a_cada) return false;
         
         int last = this.m_backtest_perde_tantas_ordens_contador;
         
         if(MathMod(this.m_backtest_perde_tantas_ordens_contador, this.m_backtest_a_cada_ordens) == 0) {
            if(this.m_backtest_perde_tantas_ordens_contador2 < this.m_backtest_perde_tantas_ordens && (MathRand()/32767) < 0.8) {
               this.m_backtest_perde_tantas_ordens_contador = last;
               this.m_backtest_perde_tantas_ordens_contador2++;
               if(this.m_backtest_perde_tantas_ordens_contador2 <= this.m_backtest_perde_tantas_ordens) {
                  if(this.m_backtest_perde_tantas_ordens_contador2 >= this.m_backtest_perde_tantas_ordens) {
                     this.m_backtest_perde_tantas_ordens_contador++;
                     this.m_backtest_perde_tantas_ordens_contador2 = 0;
                  }
                  this.m_backtest_perde_tantas_ordens_contador++;
                  return true;
               } else {
                  this.m_backtest_perde_tantas_ordens_contador2 = 0;
               }
            } else {
               this.m_backtest_perde_tantas_ordens_contador2 = 0;
            }
         }

         this.m_backtest_perde_tantas_ordens_contador++;         
         return false;
      }
      
      bool IsNewsTime()
      {
         if(MQLInfoInteger(MQL_TESTER)) return false;
      
         if(!useNewsFilter) return false;
         
         datetime time = TimeCurrent();
         
         datetime dtFrom = time - (minsAfter * 60);
         datetime dtTo   = time + (minsBefore * 60);         
         
         MqlCalendarValue values[];
         
         string countries[] = {"BR", "US"};
      
         for(int c = 0; c < ArraySize(countries); c++)
         {         
            if(CalendarValueHistory(values, dtFrom, dtTo, countries[c], NULL) > 0)
            {
               for(int i=0; i<ArraySize(values); i++)
               {
                  MqlCalendarEvent event;
                  // Obtemos a descrição do evento para checar a importância
                  if(CalendarEventById(values[i].event_id, event))
                  {
                     // Filtra por importância (3 touros = HIGH)
                     if(event.importance >= minImportance)
                     {
                        Print("[" + m_magic_number + "] - Filtro de Notícia Ativo: ", event.name, " às ", values[i].time);
                        return true; // Existe uma notícia importante no período
                     }
                  }
               }
            }
         }

         return false; // Caminho livre para operar
      }      
      
      void configuraContratos(double contratos){
         this.m_qtd_contratos_inicial = contratos;
         this.m_qtd_contratos = contratos;
      }

      int configuraInfoCalculoContratosPorPerdaMaxima (
         ENUM_CALCULA_CONTRATOS    _calculaContratos,
         double  _maximoContratos,
         double  _saldo_inicial,
         double  _perda_maxima,
         double  _perda_maxima_perc,
         const MqlRates &candle
      ){
         if(_calculaContratos == CALCULA_GRADUAL) {
            calculoContratosGradual (
               _calculaContratos,
               _maximoContratos,
               _saldo_inicial,
               _perda_maxima,
               _perda_maxima_perc,
               candle
            );
         } else if(_calculaContratos == CALCULA_FIXO){
            calculoContratosFixo (
               _calculaContratos,
               _maximoContratos,
               _saldo_inicial,
               _perda_maxima,
               _perda_maxima_perc,
               candle
            );
         }
         
         return this.m_qtd_contratos;
      }
      
      void calculoContratosGradual (
         ENUM_CALCULA_CONTRATOS    _calculaContratos,
         double  _maximoContratos,
         double  _saldo_inicial,
         double  _perda_maxima,
         double  _perda_maxima_perc,
         const MqlRates &candle
      ){
         int totalGanhosConsecutivo = this.m_painel.totalGanhosConsecutivo;
         int totalPerdasConsecutivo = this.m_painel.totalPerdasConsecutivo;
         
         double balance = this.m_painel.lucroTotal_historico + this.m_painel.lucroTotal + this.m_painel.prejuizoTotal_historico + this.m_painel.prejuizoTotal;
         double perda_maxima = this.m_perda_maxima*this.m_qtd_contratos;
                  
         this.m_calculaContratos = _calculaContratos;
         this.m_maximoContratos = _maximoContratos;
         this.m_saldo_inicial = _saldo_inicial;
         this.m_perda_maxima = _perda_maxima;
         this.m_perda_maxima_perc = _perda_maxima_perc;

         double livre = this.m_saldo_inicial + balance;

         if(totalPerdasConsecutivo == this.m_perdas_consecutivas) {
            
            this.qtd_ganho++;
            if(m_sl > 0 && m_sl*this.qtd_ganho>(balance/this.m_to_currency)*this.m_fator_contratos) {
               double qtd = MathRound(((balance/this.m_to_currency)*this.m_fator_contratos)/m_sl);
               qtd = qtd>0 ? qtd : 1;
               this.qtd_ganho = qtd;

               if(this.qtd_ganho > this.m_maximoContratos){
                  this.qtd_ganho = this.m_maximoContratos;
               }
            }
         }

         if(livre < this.m_saldo_inicial) {
            this.m_qtd_contratos = 1;
         }

         if(this.m_qtd_contratos > 1 && this.m_painel.max - balance > (livre>this.m_saldo_inicial?livre:this.m_saldo_inicial)*this.m_perc_perda_maxima && this.m_painel.max - balance > this.m_last_perda2) {
            if(this.m_last_perda == 0) {
               this.m_last_perda = MathAbs(this.m_painel.max - balance);
            }
            
            double diff = this.m_last_perda - MathAbs(this.m_painel.max - balance);
            double part = this.m_last_perda*this.m_perc_perda_maxima_retomada;

            if(diff > this.m_last_perda || diff >= part || (this.m_last_perda_diff != 0 && MathAbs(diff - this.m_last_perda_diff) > part)) {
               this.m_last_perda = 0;
               this.m_last_perda_diff = 0;
               this.m_last_perda2 = MathAbs(this.m_painel.max - balance);
            } else {
               this.m_qtd_contratos = 1;
               if(this.m_last_perda_diff == 0) {
                  this.m_last_perda_diff = diff;
               }
            }
         }

         if(this.m_qtd_contratos < this.m_qtd_contratos_inicial){
            this.m_qtd_contratos = this.m_qtd_contratos_inicial;
         }

         if(this.m_qtd_contratos > this.m_maximoContratos){
            this.m_qtd_contratos = this.m_maximoContratos;
         }
      }

      int numConsecutivasDisponiveis(bool soPosicao = false) {
         int count = 0;
         int total = PositionsTotal();
          
         for(int i = 0; i < total; i++){
            ulong ticket = PositionGetTicket(i);
          
            if(ticket > 0){
                  PositionSelectByTicket(ticket);
            
                  string ativo = PositionGetString(POSITION_SYMBOL);
                  ulong magic = PositionGetInteger(POSITION_MAGIC);
                  double lote = PositionGetDouble(POSITION_VOLUME);
                  
                  if(ativo == this.m_nomeAtivo && magic == this.m_magic_number && lote > 1){
                     count++;
                  }
              }
         }
         
         if(soPosicao) {
            total = OrdersTotal();
             
            for(int i = 0; i < total; i++){
               ulong ticket = OrderGetTicket(i);
             
               if(ticket > 0){
                     OrderSelect(ticket);
               
                     string ativo = OrderGetString(ORDER_SYMBOL);
                     ulong magic = OrderGetInteger(ORDER_MAGIC);
                     double lote = OrderGetDouble(ORDER_VOLUME_CURRENT);
                     
                     if(ativo == this.m_nomeAtivo && magic == this.m_magic_number && lote > 1){
                        count++;
                     }
                 }
            }
         }
         
         return this.m_ganhos_consecutivos - count;
      }

      void calculoContratosFixo (
         ENUM_CALCULA_CONTRATOS    _calculaContratos,
         double  _maximoContratos,
         double  _saldo_inicial,
         double  _perda_maxima,
         double  _perda_maxima_perc,
         const MqlRates &candle
      ){
         MqlDateTime data;
         TimeToStruct(TimeCurrent(), data);
         
         if(numConsecutivasDisponiveis(true) <= 0){
            cancelaTodasOrdens();
            return;
         }
      
         int qtd = numConsecutivasDisponiveis() <=0 ? 1 : this.m_qtd_contratos_inicial;
         
         int totalGanhosConsecutivo = this.m_painel.totalGanhosConsecutivoHistorico;
         int totalPerdasConsecutiva = this.m_painel.totalPerdasConsecutivoHistorico;

         if(totalPerdasConsecutiva > 0) {
            this.m_ultima_perda_consecutiva = totalPerdasConsecutiva;
         }

         double balance = this.m_painel.lucroTotal_historico + this.m_painel.lucroTotal + this.m_painel.prejuizoTotal_historico + this.m_painel.prejuizoTotal;
         double perda_maxima = this.m_perda_maxima*this.m_qtd_contratos;
                  
         this.m_calculaContratos = _calculaContratos;
         this.m_maximoContratos = _maximoContratos;
         this.m_saldo_inicial = _saldo_inicial;
         this.m_perda_maxima = _perda_maxima;
         this.m_perda_maxima_perc = _perda_maxima_perc;

         double livre = this.m_saldo_inicial + balance;

         if(livre < this.m_saldo_inicial) {
            qtd = 1;
         }

         if(this.m_qtd_contratos < 1){
            qtd = 1;
         }

         bool test1 = totalGanhosConsecutivo >= m_ganhos_consecutivos + (this.m_ultima_perda_consecutiva > 0 ? this.m_perdas_consecutivas : 0);
         bool test2 = this.m_ultima_perda_consecutiva > 0 && totalGanhosConsecutivo <= this.m_perdas_consecutivas;
         bool test3 = totalGanhosConsecutivo <= this.m_ultima_perda_consecutiva - 1;
         
         if(test1 || test2 || test3) {
            qtd = 1;
         }

         if(this.m_qtd_contratos > this.m_maximoContratos){
            qtd = this.m_maximoContratos;
         }
         
          this.m_qtd_contratos = qtd;
      }
      
      double numHistoricoPosicoes(){
         MqlDateTime data;
         TimeToStruct(TimeCurrent(), data);
         data.hour = 9;
         data.min = 0;
         data.sec = 0;
         datetime inicio_dia = StructToTime(data);
      
         data.hour = 18;
         data.min = 30;
         data.sec = 0;
         datetime fim_dia = StructToTime(data);
                        
         double volume = 0;
                        
         if(HistorySelect(inicio_dia, fim_dia)){
            int total = HistoryDealsTotal();
            
            for(int i = 0; i < total; i++)
            {
               ulong ticket = HistoryDealGetTicket(i);

               string ativo = HistoryDealGetString(ticket, DEAL_SYMBOL);
               double lote = HistoryDealGetDouble(ticket, DEAL_VOLUME);
               ulong magic = HistoryDealGetInteger(ticket, DEAL_MAGIC);
               ulong entry = HistoryDealGetInteger(ticket, DEAL_ENTRY);
               ulong tipo = HistoryDealGetInteger(ticket, DEAL_TYPE);
               
               if(entry != DEAL_ENTRY_IN && entry != DEAL_ENTRY_OUT){
                  continue;
               }

               if(magic == 0){
                  magic = m_painel.GetMagicNumberByDealTicket(ticket);
               }
               
               if(magic != 0 && ativo == this.m_nomeAtivo &&
                  magic == this.m_magic_number &&
                  (tipo == DEAL_TYPE_BUY || tipo == DEAL_TYPE_SELL)){
                  volume += lote;
               }
            }
         }
         
         return volume;
      }
      
      double numHistoricoPosicoesVenda(){
         double volume = 0;
         
         MqlDateTime data;
         TimeToStruct(TimeCurrent(), data);
         data.hour = 9;
         data.min = 0;
         data.sec = 0;
         datetime inicio_dia = StructToTime(data);
      
         data.hour = 18;
         data.min = 30;
         data.sec = 0;
         datetime fim_dia = StructToTime(data);
                        
         if(HistorySelect(inicio_dia, fim_dia)){
            int total = HistoryDealsTotal();
            
            for(int i = 0; i < total; i++)
            {
               ulong ticket = HistoryDealGetTicket(i);

               string ativo = HistoryDealGetString(ticket, DEAL_SYMBOL);
               double lote = HistoryDealGetDouble(ticket, DEAL_VOLUME);
               ulong magic = HistoryDealGetInteger(ticket, DEAL_MAGIC);
               ulong entry = HistoryDealGetInteger(ticket, DEAL_ENTRY);
               ulong tipo = HistoryDealGetInteger(ticket, DEAL_TYPE);
               
               if(entry != DEAL_ENTRY_IN && entry != DEAL_ENTRY_OUT){
                  continue;
               }

               if(magic == 0){
                  magic = m_painel.GetMagicNumberByDealTicket(ticket);
               }
               
               if(magic != 0 && ativo == this.m_nomeAtivo &&
                  magic == this.m_magic_number &&
                  (tipo == DEAL_TYPE_SELL)){
                  volume += lote;
               }
            }
         }
         
         return volume;
      }

      double numHistoricoPosicoesComprar(){
         double volume = 0;
         
         MqlDateTime data;
         TimeToStruct(TimeCurrent(), data);
         data.hour = 9;
         data.min = 0;
         data.sec = 0;
         datetime inicio_dia = StructToTime(data);
      
         data.hour = 18;
         data.min = 30;
         data.sec = 0;
         datetime fim_dia = StructToTime(data);
                        
         if(HistorySelect(inicio_dia, fim_dia)){
            int total = HistoryDealsTotal();
            
            for(int i = 0; i < total; i++)
            {
               ulong ticket = HistoryDealGetTicket(i);

               string ativo = HistoryDealGetString(ticket, DEAL_SYMBOL);
               double lote = HistoryDealGetDouble(ticket, DEAL_VOLUME);
               ulong magic = HistoryDealGetInteger(ticket, DEAL_MAGIC);
               ulong entry = HistoryDealGetInteger(ticket, DEAL_ENTRY);
               ulong tipo = HistoryDealGetInteger(ticket, DEAL_TYPE);
               
               if(entry != DEAL_ENTRY_IN && entry != DEAL_ENTRY_OUT){
                  continue;
               }

               if(magic == 0){
                  magic = m_painel.GetMagicNumberByDealTicket(ticket);
               }
               
               if(magic != 0 && ativo == this.m_nomeAtivo &&
                  magic == this.m_magic_number &&
                  (tipo == DEAL_TYPE_BUY)){
                  volume += lote;
               }
            }
         }
         
         return volume;
      } 
      
      double numOrdem(){
          double count = 0;
          int total = OrdersTotal();
          
          for(int i = total - 1; i >= 0; i--){
            ulong ticket = OrderGetTicket(i);
          
            if(ticket > 0){
                  OrderSelect(ticket);
            
                  string ativo = OrderGetString(ORDER_SYMBOL);
                  ulong magic = OrderGetInteger(ORDER_MAGIC);
                  double lote = OrderGetDouble(ORDER_VOLUME_CURRENT);
                  
                  if(ativo == this.m_nomeAtivo && magic == this.m_magic_number){
                     count += lote;
                  }
              }
          }
           
          return count;
      }

      
      double compra(string ativo = NULL) {
         if(ativo == NULL) ativo = this.m_nomeAtivo;
         return SymbolInfoDouble(ativo, SYMBOL_BID);
      }

      double venda(string ativo = NULL) {
         if(ativo == NULL) ativo = this.m_nomeAtivo;
         return SymbolInfoDouble(ativo, SYMBOL_ASK);
      }      
      
      double ticket(string ativo = NULL){
          if(ativo == NULL) ativo = this.m_nomeAtivo;
          
          double tickSize = SymbolInfoDouble(ativo, SYMBOL_TRADE_TICK_SIZE);
          
          if(tickSize <= 0)
          {
              Print("[" + m_magic_number + "] - Erro ao obter tick size para ", ativo);
              return 0;
          }
          
          return tickSize;
      }
      
      double obterDesvioMinimo(string ativo = NULL)
      {
          if(ativo == NULL) ativo = this.m_nomeAtivo;
          double nivelMinimo = (double)SymbolInfoInteger(ativo, SYMBOL_TRADE_STOPS_LEVEL);
          return nivelMinimo;
      }      
      
      bool atualizaSimbolo() {
         return this.m_simbolo.RefreshRates();
      }
      
      bool novoCandle(){
         int indice = Bars(this.m_nomeAtivo, this.m_intervalo_tempo_grafico);
         
         double max = -1;
         double spread = (SymbolInfoDouble(this.m_nomeAtivo, SYMBOL_ASK) - SymbolInfoDouble(this.m_nomeAtivo, SYMBOL_BID)) / _Point;
         if (spread > max && max > 0) {
            Print("[" + m_magic_number + "] - [NOVO CANDLE] - cancelado devido spread " + spread + " maior que " + max);
            return false;
         }
         
         datetime last_tick = (datetime)SymbolInfoInteger(this.m_nomeAtivo, SYMBOL_TIME);
         if (TimeCurrent() - last_tick > 10) {
             return false;
         }         
         
         if(this.m_indice_candle != indice){
            this.m_indice_candle = indice;
            return true;
         }
         
         return false;
      }
      
      
      bool verificaInputs(){
         return true;
      }
      
      double numPosicao(){
          double count = 0;
          int total = PositionsTotal();
          
          for(int i = total - 1; i >= 0; i--){
            ulong ticket = PositionGetTicket(i);
          
            if(ticket > 0){
                  PositionSelectByTicket(ticket);
            
                  string pos_ativo = PositionGetString(POSITION_SYMBOL);
                  ulong pos_magic = PositionGetInteger(POSITION_MAGIC);
                  double pos_lote = PositionGetDouble(POSITION_VOLUME);
                  
                  if(pos_ativo == this.m_nomeAtivo && pos_magic == this.m_magic_number){
                     count += pos_lote;
                  }
              }
          }
           
          return count;
      }      
      
      int temPosicao(){
         bool resultado = this.numPosicao() > 0;
         return resultado;
      }

      void fechaTodasPosicoes(const MqlRates &candle, ulong deviation = 0){
          int total = PositionsTotal();
          
          for(int i=0; i<total; i++){
               ulong ticket = PositionGetTicket(i);
               if(ticket > 0){
                  PositionSelectByTicket(ticket);
                  string pos_ativo = PositionGetString(POSITION_SYMBOL);
                  ulong pos_magic = PositionGetInteger(POSITION_MAGIC);
                  
                  if(pos_ativo == this.m_nomeAtivo && pos_magic == this.m_magic_number){
                     if(deviation != 0) {
                        this.m_trade.PositionClose(ticket, deviation);
                     } else {
                        this.m_trade.PositionClose(ticket);
                     }
                  }
              }
          }
      }
      
      void fechamentos(double &values[], int num = 2, int start = -1){
         this.fechamentos(this.m_intervalo_tempo_grafico, values, num, start);
      }
      
      void fechamentos(ENUM_TIMEFRAMES intervalo, double &values[], int num = 2, int start = -1){
         if(this.intervaloCorrente(intervalo)){
            CopyClose(this.m_nomeAtivo, intervalo, start!=-1?start:1, num, values);
            ArraySetAsSeries(values, true);
         } else if(!this.primeiroCandleDoDia()) {
            CopyClose(this.m_nomeAtivo, intervalo, start!=-1?start:0, num, values);
            ArraySetAsSeries(values, true);
         } else {
            ArrayResize(values, num);
            for(int i=0; i<num; i++){
               values[i] = 0;
            }
         }
      }

      void aberturas(double &values[], int num = 2, int start = -1){
         this.aberturas(this.m_intervalo_tempo_grafico, values, num, start);
      }
      
      void aberturas(ENUM_TIMEFRAMES intervalo, double &values[], int num = 2, int start = -1){
         if(this.intervaloCorrente(intervalo)){
            CopyOpen(this.m_nomeAtivo, intervalo, start!=-1?start:1, num, values);
            ArraySetAsSeries(values, true);
         } else if(!this.primeiroCandleDoDia()){
            CopyOpen(this.m_nomeAtivo, intervalo, start!=-1?start:0, num, values);
            ArraySetAsSeries(values, true);
         } else {
            ArrayResize(values, num);
            for(int i=0; i<num; i++){
               values[i] = 0;
            }
         }
      }
      
      bool intervaloCorrente(ENUM_TIMEFRAMES intervalo){
         int p1 = PeriodSeconds(this.m_intervalo_tempo_grafico);
         int p2 = PeriodSeconds(intervalo);
         bool e = p1 == p2;
         return e;
      }

      void baixas(double &values[], int num = 2, int start = -1){
         this.baixas(this.m_intervalo_tempo_grafico, values, num, start);
      }

      void baixas(ENUM_TIMEFRAMES intervalo, double &values[], int num = 2, int start = -1){
         if(this.intervaloCorrente(intervalo)){
            CopyLow(this.m_nomeAtivo, intervalo, start!=-1?start:1, num, values);
            ArraySetAsSeries(values, true);
         } else if(!this.primeiroCandleDoDia()){
            CopyLow(this.m_nomeAtivo, intervalo, start!=-1?start:0, num, values);
            ArraySetAsSeries(values, true);
         } else {
            ArrayResize(values, num);
            for(int i=0; i<num; i++){
               values[i] = 0;
            }
         }
      }

      void altas(double &values[], int num = 2, int start = -1){
         this.altas(this.m_intervalo_tempo_grafico, values, num, start);
      }
 
      void altas(ENUM_TIMEFRAMES intervalo, double &values[], int num = 2, int start = -1){
         if(this.intervaloCorrente(intervalo)){
            CopyHigh(this.m_nomeAtivo, intervalo, start!=-1?start:1, num, values);
            ArraySetAsSeries(values, true);
         } else if(!this.primeiroCandleDoDia()){
            CopyHigh(this.m_nomeAtivo, intervalo, start!=-1?start:0, num, values);
            ArraySetAsSeries(values, true);
         } else {
            ArrayResize(values, num);
            for(int i=0; i<num; i++){
               values[i] = 0;
            }
         }
      }
      
      double normaliza(double valor, bool ceil=false) {
         valor = NormalizeDouble(valor, _Digits);
         double ticket = this.ticket();
         double diff = NormalizeDouble(MathMod(valor, ticket), _Digits);
         if(!ceil) {
            if(diff < ticket) {
               valor = valor - diff;
            }         
         } else {
            if(diff > 0 && diff < ticket) {
               valor = valor + (ticket - diff);
            }
         }
         return NormalizeDouble(valor, _Digits);
      }
      
      void cancelaTodasOrdens(bool test=true){
          int total = OrdersTotal();
          for(int i=0; i<total; i++){
            ulong ticket = OrderGetTicket(i);
            if (OrderSelect(ticket)){
                long magic = OrderGetInteger(ORDER_MAGIC);
                string ativo = OrderGetString(ORDER_SYMBOL);
                
                if(this.m_magic_number == magic && this.m_nomeAtivo == ativo){
                   this.m_trade.OrderDelete(ticket);
                }                
            }
          }
      }
      
      void cancelaTodasOrdensCompra(double preco = 0){
          int total = OrdersTotal();
          for(int i=0; i<total; i++){
            ulong ticket = OrderGetTicket(i);
            if (OrderSelect(ticket)){
                long magic = OrderGetInteger(ORDER_MAGIC);
                string ativo = OrderGetString(ORDER_SYMBOL);
                ENUM_ORDER_TYPE tipo = (ENUM_ORDER_TYPE)OrderGetInteger(ORDER_TYPE);
                double ord_preco = OrderGetDouble(ORDER_PRICE_OPEN);
                
                if(preco != 0 && ord_preco == preco){
                  return;
                }
                
                if(this.m_magic_number == magic && this.m_nomeAtivo == ativo && (tipo == ORDER_TYPE_BUY || tipo == ORDER_TYPE_BUY_LIMIT || tipo == ORDER_TYPE_BUY_STOP || tipo == ORDER_TYPE_BUY_STOP_LIMIT)){
                   this.m_trade.OrderDelete(ticket);
                }
            }
          }
      }
      
      void cancelaTodasOrdensVenda(double preco = 0){
          int total = OrdersTotal();
          for(int i=0; i<total; i++){
            ulong ticket = OrderGetTicket(i);
            if (OrderSelect(ticket)){
                long magic = OrderGetInteger(ORDER_MAGIC);
                string ativo = OrderGetString(ORDER_SYMBOL);
                ENUM_ORDER_TYPE tipo = (ENUM_ORDER_TYPE)OrderGetInteger(ORDER_TYPE);
                double ord_preco = OrderGetDouble(ORDER_PRICE_OPEN);
                
                if(preco != 0 && ord_preco == preco){
                  return;
                }
                
                if(this.m_magic_number == magic && this.m_nomeAtivo == ativo && (tipo == ORDER_TYPE_SELL || tipo == ORDER_TYPE_SELL_LIMIT || tipo == ORDER_TYPE_SELL_STOP || tipo == ORDER_TYPE_SELL_STOP_LIMIT)){
                   this.m_trade.OrderDelete(ticket);
                }
            }
          }
      }
      
      bool primeiroCandleDoDia() {
         datetime tempos[];
         CopyTime(_Symbol, this.m_intervalo_tempo_grafico, 0, 2, tempos);
         
         ArraySetAsSeries(tempos, true);
         
         MqlDateTime estruturaAtual, estruturaAnterior;
         
         TimeToStruct(tempos[0], estruturaAtual);
         TimeToStruct(tempos[1], estruturaAnterior);
         
         if(
            estruturaAtual.day != estruturaAnterior.day || 
            estruturaAtual.mon != estruturaAnterior.mon || 
            estruturaAtual.year != estruturaAnterior.year
         ){
            return true;
         }
         
         return false;
      }
      
      double numPosicaoCompra(bool todos = false)
      {
          double vendas = 0;
          double compras = 0;
          int positions = PositionsTotal();
          for (int i = 0; i < positions; i++){
              if (PositionSelectByTicket(PositionGetTicket(i))){
                   long magic = PositionGetInteger(POSITION_MAGIC);
                   long positionType = PositionGetInteger(POSITION_TYPE);
                   double lote = PositionGetDouble(POSITION_VOLUME);
                   string ativo = PositionGetString(POSITION_SYMBOL);
                   
                   if (this.m_magic_number == magic && this.m_nomeAtivo == ativo){
                       if(positionType == POSITION_TYPE_BUY){
                           compras += lote;
                       }
                   }
              }
          }
          
          double resultado = compras;
          
          return resultado;
      }
      
      double numPosicaoVenda(bool todos = false)
      {
          double vendas = 0;
          double compras = 0;
          int positions = PositionsTotal();
          for (int i = 0; i < positions; i++){
              if (PositionSelectByTicket(PositionGetTicket(i))){
                   long magic = PositionGetInteger(POSITION_MAGIC);
                   long positionType = PositionGetInteger(POSITION_TYPE);
                   double lote = PositionGetDouble(POSITION_VOLUME);
                   string ativo = PositionGetString(POSITION_SYMBOL);
                   
                   if (this.m_magic_number == magic && this.m_nomeAtivo == ativo){
                       if(positionType == POSITION_TYPE_SELL){
                           vendas += lote;
                       }
                   }
              }
          }
          
          double resultado = vendas;
          
          return resultado;
      }
      
      double numOrdemVenda()
      {
          double resultado = 0;
          int ordens = OrdersTotal();
          for (int i = 0; i < ordens; i++){
              if (OrderSelect(OrderGetTicket(i))){
                   long magic = OrderGetInteger(ORDER_MAGIC);
                   long ordType = OrderGetInteger(ORDER_TYPE);
                   string ativo = OrderGetString(ORDER_SYMBOL);
                   double lote = OrderGetDouble(ORDER_VOLUME_CURRENT);
                   
                   if (this.m_magic_number == magic && this.m_nomeAtivo == ativo){
                       if(ordType == ORDER_TYPE_SELL || ordType == ORDER_TYPE_SELL_LIMIT || ordType == ORDER_TYPE_SELL_STOP || ordType == ORDER_TYPE_SELL_STOP_LIMIT){
                           resultado += lote;
                       }
                   }
              }
          }
          
          return resultado;
      }
      
      double numOrdemCompra()
      {
          double resultado = 0;
          int ordens = OrdersTotal();
          for (int i = 0; i < ordens; i++){
              if (OrderSelect(OrderGetTicket(i))){
                   long magic = OrderGetInteger(ORDER_MAGIC);
                   long ordType = OrderGetInteger(ORDER_TYPE);
                   string ativo = OrderGetString(ORDER_SYMBOL);
                   double lote = OrderGetDouble(ORDER_VOLUME_CURRENT);
                   
                   if (this.m_magic_number == magic && this.m_nomeAtivo == ativo){
                       if(ordType == ORDER_TYPE_BUY || ordType == ORDER_TYPE_BUY_LIMIT || ordType == ORDER_TYPE_BUY_STOP || ordType == ORDER_TYPE_BUY_STOP_LIMIT){
                           resultado += lote;
                       }
                   }
              }
          }
          
          return resultado;
      }      
      
      double precoCompra()
      {
          double price = 0;
          double vol = 0;
          int positions = PositionsTotal();
          for (int i = 0; i < positions; i++)
          {
              if (PositionSelectByTicket(PositionGetTicket(i)))
              {
                   long magic = PositionGetInteger(POSITION_MAGIC);
                   long positionType = PositionGetInteger(POSITION_TYPE);
                   string ativo = PositionGetString(POSITION_SYMBOL);
                   
                   if (positionType == POSITION_TYPE_BUY && magic == this.m_magic_number && this.m_nomeAtivo == ativo)
                   {
                        double v;
                        double p;
                        PositionGetDouble(POSITION_PRICE_OPEN, p);
                        PositionGetDouble(POSITION_VOLUME, v);
                       
                        if(v>0) {
                           price += p*v;
                           vol += v;
                        }
                   }
              }
          }
          
          return price;
      }
      
      double precoVenda()
      {
          double price = 0;
          double vol = 0;
          int positions = PositionsTotal();
          for (int i = 0; i < positions; i++)
          {
              if (PositionSelectByTicket(PositionGetTicket(i)))
              {
                   long magic = PositionGetInteger(POSITION_MAGIC);
                   long positionType = PositionGetInteger(POSITION_TYPE);
                   string ativo = PositionGetString(POSITION_SYMBOL);
                   
                   if (positionType == POSITION_TYPE_SELL && magic == this.m_magic_number && this.m_nomeAtivo == ativo)
                   {
                        double v;
                        double p;
                        PositionGetDouble(POSITION_PRICE_OPEN, p);
                        PositionGetDouble(POSITION_VOLUME, v);
                       
                        if(v>0) {
                           price += p*v;
                           vol += v;
                        }
                   }
              }
          }
          
          return price;
      }

      ulong novaCompra(double price, double lote, double sl = 0, double tp = 0, string descricao = "COMPRA"){
         if(!PrecoSano()) {
            Print("[" + m_magic_number + "] - [ERRO] - Feed corrompido (quote invalido); ordem nao enviada");
            return 0;
         }

         
         if(MathAbs(venda() - price) > 10000 || price <= 0) {
            Print("[" + m_magic_number + "] - [ERRO] - Preco muito diferente de mercado");
            return 0;
         }
         
         if(pulaOrdem()) {
            return 0;
         }
         
         price = price != 0 ? normaliza(price) + normaliza(this.slipPage(), true) : 0;
         sl = sl != 0 ? normaliza(sl) - normaliza(this.slipPage(), true) : 0;
         tp = tp != 0 ? normaliza(tp) + normaliza(this.slipPage(), true) : 0;

         double atual = this.venda();
         
         if(price <= 0){
            return 0;
         }
         
         if(sl > 0 && sl >= atual) {
            return 0;
         }

         MqlTradeRequest requisicao;
         MqlTradeResult resposta;
         
         ZeroMemory(requisicao);
         ZeroMemory(resposta);
         
         requisicao.action = TRADE_ACTION_PENDING;
         requisicao.symbol = this.m_nomeAtivo;
         requisicao.volume = lote;
         requisicao.type = ORDER_TYPE_BUY_LIMIT;
         requisicao.sl = sl;
         requisicao.tp = tp;
         requisicao.price = price;

         requisicao.magic = this.m_magic_number;
         
         requisicao.comment = descricao;
         requisicao.type_time = ORDER_TIME_DAY;
         requisicao.type_filling = ORDER_FILLING_RETURN;
         requisicao.expiration = 0;
         
         if(!this.m_trade.OrderSend(requisicao, resposta))
         {
            int erro = GetLastError();
            Print("[" + m_magic_number + "] - Erro ao criar ordem: ", erro);
            Print("[" + m_magic_number + "] - Close: " + DoubleToString(iClose(m_nomeAtivo, m_intervalo_tempo_grafico, 1)) + ", Open: " + DoubleToString(iOpen(m_nomeAtivo, m_intervalo_tempo_grafico, 1)) + ", Low: " + DoubleToString(iLow(m_nomeAtivo, m_intervalo_tempo_grafico, 1)) + ", Higth: " + DoubleToString(iHigh(m_nomeAtivo, m_intervalo_tempo_grafico, 1)) + ", Bid: " + DoubleToString(this.compra()) + ", Ask: " + DoubleToString(this.venda()));
            return -1;
         } else {
            return 1;
         }
      }
      
      ulong novaVenda(double price, double lote, double sl = 0, double tp = 0, string descricao = "VENDA"){
         if(!PrecoSano()) {
            Print("[" + m_magic_number + "] - [ERRO] - Feed corrompido (quote invalido); ordem nao enviada");
            return 0;
         }

         
         if(MathAbs(compra() - price) > 10000 || price <= 0) {
            Print("[" + m_magic_number + "] - [ERRO] - Preco muito diferente de mercado");
            return 0;
         }         
         
         if(pulaOrdem()) {
            return 0;
         }
         
         price = price != 0 ? normaliza(price) - normaliza(this.slipPage(), true) : 0;
         sl = sl != 0 ? normaliza(sl) + normaliza(this.slipPage(), true) : 0;
         tp = tp != 0 ? normaliza(tp) - normaliza(this.slipPage(), true) : 0;

         double atual = this.compra();

         if(price <= 0){
            return 0;
         }
         
         if(sl > 0 && sl <= atual) {
            return 0;
         }

         MqlTradeRequest requisicao;
         MqlTradeResult resposta;
         
         ZeroMemory(requisicao);
         ZeroMemory(resposta);
         
         requisicao.action = TRADE_ACTION_PENDING;
         requisicao.symbol = this.m_nomeAtivo;
         requisicao.volume = lote;
         requisicao.type = ORDER_TYPE_SELL_LIMIT;
         requisicao.sl = sl;
         requisicao.tp = tp;
         requisicao.price = price;
         
         requisicao.magic = this.m_magic_number;
         
         requisicao.comment = descricao;
         requisicao.type_time = ORDER_TIME_DAY;
         requisicao.type_filling = ORDER_FILLING_RETURN;
         requisicao.expiration = 0;
         
         if(!this.m_trade.OrderSend(requisicao, resposta))
         {
            int erro = GetLastError();
            Print("[" + m_magic_number + "] - Erro ao criar ordem: ", erro);
            Print("[" + m_magic_number + "] - Close: " + DoubleToString(iClose(m_nomeAtivo, m_intervalo_tempo_grafico, 1)) + ", Open: " + DoubleToString(iOpen(m_nomeAtivo, m_intervalo_tempo_grafico, 1)) + ", Low: " + DoubleToString(iLow(m_nomeAtivo, m_intervalo_tempo_grafico, 1)) + ", Higth: " + DoubleToString(iHigh(m_nomeAtivo, m_intervalo_tempo_grafico, 1)) + ", Bid: " + DoubleToString(this.compra()) + ", Ask: " + DoubleToString(this.venda()));
            return -1;
         } else {
            return 1;
         }
      }

      ulong novaCompraStop(double price, double lote, double sl = 0, double tp = 0, string descricao = "COMPRA"){
         if(!PrecoSano()) {
            Print("[" + m_magic_number + "] - [ERRO] - Feed corrompido (quote invalido); ordem nao enviada");
            return 0;
         }

         if(pulaOrdem()) {
            return 0;
         }
         
         price = price != 0 ? normaliza(price) + normaliza(this.slipPage(), true) : 0;
         sl = sl != 0 ? normaliza(sl) - normaliza(this.slipPage(), true) : 0;
         tp = tp != 0 ? normaliza(tp) + normaliza(this.slipPage(), true) : 0;

         double atual = this.venda();
         
         if(price <= 0){
            return 0;
         }
         
         if((sl > 0 && sl <= atual) || price <= atual) {
            return 0;
         }

         MqlTradeRequest requisicao;
         MqlTradeResult resposta;
         
         ZeroMemory(requisicao);
         ZeroMemory(resposta);
         
         requisicao.action = TRADE_ACTION_PENDING;
         requisicao.symbol = this.m_nomeAtivo;
         requisicao.volume = lote;
         requisicao.type = ORDER_TYPE_BUY_STOP;
         requisicao.sl = sl;
         requisicao.tp = tp;
         requisicao.price = price;

         requisicao.magic = this.m_magic_number;
         
         requisicao.comment = descricao;
         requisicao.type_time = ORDER_TIME_DAY;
         requisicao.type_filling = ORDER_FILLING_RETURN;
         requisicao.expiration = 0;
         
         if(!this.m_trade.OrderSend(requisicao, resposta))
         {
            int erro = GetLastError();
            Print("[" + m_magic_number + "] - Erro ao criar ordem: ", erro);
            Print("[" + m_magic_number + "] - Close: " + DoubleToString(iClose(m_nomeAtivo, m_intervalo_tempo_grafico, 1)) + ", Open: " + DoubleToString(iOpen(m_nomeAtivo, m_intervalo_tempo_grafico, 1)) + ", Low: " + DoubleToString(iLow(m_nomeAtivo, m_intervalo_tempo_grafico, 1)) + ", Higth: " + DoubleToString(iHigh(m_nomeAtivo, m_intervalo_tempo_grafico, 1)) + ", Bid: " + DoubleToString(this.compra()) + ", Ask: " + DoubleToString(this.venda()));
            return -1;
         } else {
            return 1;
         }
      }
      
      ulong novaVendaStop(double price, double lote, double sl = 0, double tp = 0, string descricao = "VENDA"){
         if(!PrecoSano()) {
            Print("[" + m_magic_number + "] - [ERRO] - Feed corrompido (quote invalido); ordem nao enviada");
            return 0;
         }

         if(pulaOrdem()) {
            return 0;
         }
         
         price = price != 0 ? normaliza(price) - normaliza(this.slipPage(), true) : 0;
         sl = sl != 0 ? normaliza(sl) + normaliza(this.slipPage(), true) : 0;
         tp = tp != 0 ? normaliza(tp) - normaliza(this.slipPage(), true) : 0;

         double atual = this.compra();

         if(price <= 0){
            return 0;
         }
         
         if((sl > 0 && sl >= atual) || price >= atual) {
            return 0;
         }

         MqlTradeRequest requisicao;
         MqlTradeResult resposta;
         
         ZeroMemory(requisicao);
         ZeroMemory(resposta);
         
         requisicao.action = TRADE_ACTION_PENDING;
         requisicao.symbol = this.m_nomeAtivo;
         requisicao.volume = lote;
         requisicao.type = ORDER_TYPE_SELL_STOP;
         requisicao.sl = sl;
         requisicao.tp = tp;
         requisicao.price = price;
         
         requisicao.magic = this.m_magic_number;
         
         requisicao.comment = descricao;
         requisicao.type_time = ORDER_TIME_DAY;
         requisicao.type_filling = ORDER_FILLING_RETURN;
         requisicao.expiration = 0;
         
         if(!this.m_trade.OrderSend(requisicao, resposta))
         {
            int erro = GetLastError();
            Print("[" + m_magic_number + "] - Erro ao criar ordem: ", erro);
            Print("[" + m_magic_number + "] - Close: " + DoubleToString(iClose(m_nomeAtivo, m_intervalo_tempo_grafico, 1)) + ", Open: " + DoubleToString(iOpen(m_nomeAtivo, m_intervalo_tempo_grafico, 1)) + ", Low: " + DoubleToString(iLow(m_nomeAtivo, m_intervalo_tempo_grafico, 1)) + ", Higth: " + DoubleToString(iHigh(m_nomeAtivo, m_intervalo_tempo_grafico, 1)) + ", Bid: " + DoubleToString(this.compra()) + ", Ask: " + DoubleToString(this.venda()));
            return -1;
         } else {
            return 1;
         }
      }
      
      void modificaPosicoesCompras(double lote, double sl = 0, double tp = 0) {
         sl = normaliza(sl);
         tp = normaliza(tp);
         
         double atual = this.compra();
         
         int total = PositionsTotal();
         
         bool all = lote == -1;

         for(int i = total - 1; i >= 0 && (lote > 0 || all); i--){
           ulong ticket = PositionGetTicket(i);

           if(ticket > 0){
               PositionSelectByTicket(ticket);
               
               string pos_ativo = PositionGetString(POSITION_SYMBOL);
               ulong pos_magic = PositionGetInteger(POSITION_MAGIC);
               double pos_vol = PositionGetDouble(POSITION_VOLUME);
               double pos_preco = PositionGetDouble(POSITION_PRICE_OPEN);
               double pos_sl = PositionGetDouble(POSITION_SL);
               double pos_tp = PositionGetDouble(POSITION_TP);
               ENUM_POSITION_TYPE type = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);

               if(pos_ativo != this.m_nomeAtivo) continue;
               if(pos_magic != this.m_magic_number) continue;

               if(lote == -1) {
                  lote = pos_vol;
               }
               
               lote -= pos_vol;

               if(sl > 0 && sl >= atual) {
                  this.m_trade.PositionClose(ticket, 15);
                  continue;
               }

               if(tp > 0 && tp <= atual) {
                  this.m_trade.PositionClose(ticket, 15);
                  continue;
               }
               
               if(pos_ativo == this.m_nomeAtivo && pos_magic == this.m_magic_number && type == POSITION_TYPE_BUY && (sl != pos_sl || tp != pos_tp)){
                  if(!this.m_trade.PositionModify(ticket, sl, tp)) {
                     Print("[" + m_magic_number + "] - >>> ERRO MODIFICA POSICAO");
                  }
               }
               
               if(lote <= 0 && !all){
                  break;
               }
           }
         }
      }
      
      void modificaPosicoesVendas(double lote, double sl = 0, double tp = 0) {
         sl = normaliza(sl);
         tp = normaliza(tp);
         
         double atual = this.venda();
         
         int total = PositionsTotal();
         
         bool all = lote == -1;
         
         for(int i = total - 1; i >= 0 && (lote > 0 || all); i--){
           ulong ticket = PositionGetTicket(i);

           if(ticket > 0){
               PositionSelectByTicket(ticket);
               
               string pos_ativo = PositionGetString(POSITION_SYMBOL);
               ulong pos_magic = PositionGetInteger(POSITION_MAGIC);
               double pos_vol = PositionGetDouble(POSITION_VOLUME);
               double pos_preco = PositionGetDouble(POSITION_PRICE_OPEN);
               double pos_sl = PositionGetDouble(POSITION_SL);
               double pos_tp = PositionGetDouble(POSITION_TP);
               ENUM_POSITION_TYPE type = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
               
               if(pos_ativo != this.m_nomeAtivo) continue;
               if(pos_magic != this.m_magic_number) continue;               

               if(lote == -1) {
                  lote = pos_vol;
               }
               
               lote -= pos_vol;

               if(sl > 0 && sl <= atual) {
                  this.m_trade.PositionClose(ticket, 15);
                  continue;
               }

               if(tp > 0 && tp >= atual) {
                  this.m_trade.PositionClose(ticket, 15);
                  continue;
               }
               
               if(pos_ativo == this.m_nomeAtivo && pos_magic == this.m_magic_number && type == POSITION_TYPE_SELL && (sl != pos_sl || tp != pos_tp)){
                  if(!this.m_trade.PositionModify(ticket, sl, tp)) {
                     Print("[" + m_magic_number + "] - >>> ERRO MODIFICA POSICAO:" + GetLastError());
                  }
               }
               
               if(lote <= 0 && !all){
                  break;
               }
           }
         }
      }
      

      //+------------------------------------------------------------------+
      //| PrecoSano: rejeita quotes de feed corrompido (demo/pre-abertura) |
      //| Caso real 01/10/2026: bid=206330 ask=168820 (spread 37k pts) e   |
      //| ask=0 no XP-DEMO -> trailing calculou SL a 196670 com mercado a   |
      //| 187600. Sem este guard, o SL "gruda" em preco que nao existe.     |
      //+------------------------------------------------------------------+
      bool PrecoSano(string ativo = NULL, double spreadMaxPontos = 200) {
         if(ativo == NULL) ativo = this.m_nomeAtivo;
         double b = SymbolInfoDouble(ativo, SYMBOL_BID);
         double a = SymbolInfoDouble(ativo, SYMBOL_ASK);
         double p = SymbolInfoDouble(ativo, SYMBOL_POINT);
         if(b <= 0 || a <= 0)                 return false;
         if(b - a > 100)                      return false;  // inversao grande = lixo (micro-cruzamento <=25 pts e book real)
         if(p > 0 && (a - b) > spreadMaxPontos * p) return false;
         return true;
      }

      bool liquidez(int pips) {
         /*double spread = SymbolInfoDouble(this.m_nomeAtivo, SYMBOL_ASK) - SymbolInfoDouble(this.m_nomeAtivo, SYMBOL_BID);
         
         double t = this.ticket();
         double limite = pips*t;

         if(spread > limite) {
           Print("[" + m_magic_number + "] - Liquidez Baixa: Spread muito alto (", spread, " pips)");
           return false;
         }
         
         if(!liquidezVolume()){
            return false;
         }*/
         
         return true;
      }
      
      bool liquidezVolume() {
         if(this.m_volume_liquedez_periodo_media == 0 || this.m_volume_liquedez_percentual == 0) {
            return true;
         }
         
         long volumes[];
         ArraySetAsSeries(volumes, true);
         
         if(CopyTickVolume(this.m_nomeAtivo, this.m_intervalo_tempo_grafico, 1, this.m_volume_liquedez_periodo_media + 1, volumes) > 0) {
           double somaVolume = 0;
           for(int i = 1; i <= this.m_volume_liquedez_periodo_media; i++) {
               somaVolume += volumes[i];
           }
           
           double mediaVolume = somaVolume / this.m_volume_liquedez_periodo_media;
           long volumeAtual = volumes[0];
         
           if(volumeAtual < (mediaVolume * this.m_volume_liquedez_percentual)) {
               Print("[" + m_magic_number + "] - Liquidez Baixa: Volume de ticks insuficiente");
               return false;
           }
         }
         
         return true;
      }           
      
      bool hasOperationInCurrentCandle(MqlRates &candle){
         double count = 0;
         
         datetime time = candle.time;
         datetime start = time - (m_intervalo_tempo_grafico*60);    
         
         HistorySelect(start, time);
         long total = HistoryDealsTotal();
         
         for(int i = total - 1; i >= 0; i--){
            ulong ticket = HistoryDealGetTicket(i);
      
            string ativo = HistoryDealGetString(ticket, DEAL_SYMBOL);
            ulong magic = HistoryDealGetInteger(ticket, DEAL_MAGIC);
            ENUM_DEAL_ENTRY entry = (ENUM_DEAL_ENTRY)HistoryDealGetInteger(ticket, DEAL_ENTRY);
            datetime date = HistoryDealGetInteger(ticket, DEAL_TIME);
            
            MqlDateTime str;
            TimeToStruct(date, str);
            str.sec = 0;
            date = StructToTime(str);
            
            TimeToStruct(time, str);
            str.sec = 0;
            datetime now = StructToTime(str);
      
            if(ticket > 0){
               if(ativo == m_nomeAtivo && magic == m_magic_number && date == now && (entry == DEAL_ENTRY_OUT || entry == DEAL_ENTRY_IN)){
                  return true;
               }
            }
         }
         
         return false;
      }
      
      //+------------------------------------------------------------------+
      //| Função auxiliar para encontrar a 2ª sexta-feira do mês           |
      //+------------------------------------------------------------------+
      datetime ObterSegundaSexta(int ano, int mes)
      {
          MqlDateTime dt;
          dt.year = ano;
          dt.mon = mes;
          dt.day = 1;
          dt.hour = 0;
          dt.min = 0;
          dt.sec = 0;
      
          datetime t = StructToTime(dt);
          int sextasEncontradas = 0;
      
          // Loop para encontrar a segunda sexta-feira (day_of_week == 5)
          while(sextasEncontradas < 2)
          {
              TimeToStruct(t, dt);
              if(dt.day_of_week == 5) // 5 = Sexta-feira no MQL5
              {
                  sextasEncontradas++;
              }
              
              if(sextasEncontradas < 2)
                  t += 86400; // Adiciona 1 dia em segundos (24 * 60 * 60)
          }
          
          return t;
      }
      
      //+------------------------------------------------------------------+
      //| Vencimento do WIN. Fonte principal: a data REAL cadastrada pela   |
      //| corretora no contrato (SYMBOL_EXPIRATION_TIME), que ja considera  |
      //| feriados e qualquer mudanca de regra da B3. Reserva (quando a     |
      //| corretora nao informa, ex.: testador): regra B3 da quarta-feira   |
      //| mais proxima do dia 15 do mes de vencimento.                      |
      //+------------------------------------------------------------------+
      string CodigoContratoWIN(int ano, int mes)
      {
          string letra = "";
          switch(mes)
          {
              case 2:  letra = "G"; break;
              case 4:  letra = "J"; break;
              case 6:  letra = "M"; break;
              case 8:  letra = "Q"; break;
              case 10: letra = "V"; break;
              case 12: letra = "Z"; break;
          }
          return "WIN" + letra + IntegerToString(ano % 100, 2, '0');
      }

      datetime ObterVencimentoWIN(int ano, int mes)
      {
          //--- 1) data real do contrato na corretora
          string codigo = CodigoContratoWIN(ano, mes);
          bool custom = false;
          if(SymbolExist(codigo, custom))
          {
              long exp = 0;
              if(SymbolInfoInteger(codigo, SYMBOL_EXPIRATION_TIME, exp) && exp > 0)
                  return (datetime)(exp - exp % 86400);
          }

          //--- 2) reserva: quarta-feira mais proxima do dia 15
          MqlDateTime dt;
          dt.year = ano;
          dt.mon = mes;
          dt.day = 15;
          dt.hour = 0;
          dt.min = 0;
          dt.sec = 0;

          datetime dia15 = StructToTime(dt);
          TimeToStruct(dia15, dt);

          // day_of_week: 0=domingo ... 3=quarta ... 6=sabado. Desloca de -3 a +3 dias ate a quarta.
          int delta = ((3 - dt.day_of_week + 10) % 7) - 3;
          return dia15 + delta * 86400;
      }

      //--- volta N dias uteis (pula sabado e domingo)
      datetime VoltarDiasUteis(datetime data, int dias)
      {
          MqlDateTime dt;
          while(dias > 0)
          {
              data -= 86400;
              TimeToStruct(data, dt);
              if(dt.day_of_week != 0 && dt.day_of_week != 6) dias--;
          }
          return data;
      }

      //+------------------------------------------------------------------+
      //| Função para calcular o ativo WIN atual                           |
      //| Usa o contrato mais curto que ainda nao esta a menos de           |
      //| diasAntesVencimento dia(s) util(eis) do vencimento.               |
      //+------------------------------------------------------------------+
      string CalcularAtivoWIN(datetime dataRef = 0)
      {
          // Se não passar data, usa a hora atual do servidor
          if(dataRef == 0) dataRef = TimeCurrent();

          // troca para o proximo contrato pelo menos 1 dia util ANTES do vencimento
          const int diasAntesVencimento = 1;

          MqlDateTime dtRef;
          TimeToStruct(dataRef, dtRef);

          int ano = dtRef.year;
          int mes = (dtRef.mon % 2 == 0) ? dtRef.mon : dtRef.mon + 1;   // meses de vencimento sao pares
          if(mes > 12) { mes = 2; ano++; }

          // Normaliza data de referência para comparação (meia-noite)
          datetime dataComparacao = dataRef - (dataRef % 86400);

          for(int i = 0; i < 3; i++)
          {
              datetime limite = VoltarDiasUteis(ObterVencimentoWIN(ano, mes), diasAntesVencimento);
              if(dataComparacao < limite)
                  return CodigoContratoWIN(ano, mes);
              mes += 2;
              if(mes > 12) { mes = 2; ano++; }
          }
          return CodigoContratoWIN(ano, mes);
      }
      
      bool AtualizaAtivoWINGrafico(bool forca = false) {#include "./types.mqh"
#include "./painel.mqh"
#include <Trade/Trade.mqh>
#include <Trade/SymbolInfo.mqh>

class BaseBot: IBaseBot {
   protected:

      datetime             m_time;
      CSymbolInfo          m_simbolo;

      int                  m_indice_candle;
      
      bool                 m_calculaContratos;
      double               m_perda_maxima;
      double               m_perda_maxima_perc;
      double               m_maximoContratos;
      double               m_saldo_inicial;
      double               qtd_ganho;
      bool                 m_gravar_log;

   public: 

      ENUM_TIMEFRAMES         m_intervalo_tempo_grafico;

      Painel                  m_painel;      
      CTrade                  m_trade;
      
      ulong                   m_magic_number;
      string                  m_nomeAtivo;
      string                  m_nomeAtivo_original;
      double                  m_qtd_contratos_inicial;
      double                  m_qtd_contratos;
      int                     m_digitos_lotes;
      double                  m_to_currency;
      double                  m_sl;
      double                  m_tp;
      double                  m_sl_tp_factor;
      bool                    m_salva_contratos;
      
      double                  m_fator_contratos;
      int                     m_ganhos_consecutivos;
      int                     m_perdas_consecutivas;
      int                     m_ganhos_consecutivos_flag;
      double                  m_last_perda;
      double                  m_last_perda2;
      double                  m_last_perda_diff;
      
      double                  m_perc_perda_maxima;
      double                  m_perc_perda_maxima_retomada;
      bool                    m_backtest;
      
      bool                    m_cp;
      double                  m_cp_buy_deviation;
      double                  m_cp_sell_deviation;
      double                  m_cp_buy_perc;
      double                  m_cp_sell_perc;
      double                  m_cp_buy_perc_reg;
      double                  m_cp_sell_perc_reg;
      double                  m_cp_buy_tp;
      double                  m_cp_sell_tp;
      bool                    m_cp_day;
      datetime                m_cp_time;
      
      bool                    useNewsFilter;
      int                     minsBefore;
      int                     minsAfter;
      int                     minImportance;      
      
      bool                    m_isBacktest;
      double                  m_backtest_slippage_max;
      double                  m_backtest_slippage_min;
      bool                    m_backtest_slippage_rand;
      int                     m_backtest_a_cada_ordens;
      int                     m_backtest_perde_tantas_ordens;
      int                     m_backtest_perde_tantas_ordens_contador;
      int                     m_backtest_perde_tantas_ordens_contador2;
      bool                    m_backtest_a_cada;
      
      int                     m_ultima_perda_consecutiva;
      
      double                  m_volume_liquedez_periodo_media;
      double                  m_volume_liquedez_percentual;
      
      ~BaseBot(){
         m_painel.deInit();
      }
      
      BaseBot(
         string               _nomeAtivo,
         ENUM_TIMEFRAMES      _intervalo_tempo_grafico,
         ulong                _magic_number,
         double               _to_currency=1,
         double               _sl=0,
         double               _tp=0,
         int                  _ganhos_consecutivos = 2,
         int                  _perdas_consecutivas = 2,
         double               _fator_contratos = 0.02,
         int                  _fack_order = -1,
         bool                 _salva_contratos = false,
         double               _perc_perda_maxima = 0.2,
         double               _perc_perda_maxima_retomada = 0.03,         
         bool                 _backtest = true,
         bool                 _cp = false,
         double               _cp_buy_deviation = 10,
         double               _cp_sell_deviation = 10,
         double               _cp_buy_perc = 0.6,
         double               _cp_sell_perc = 0.6,
         double               _cp_buy_perc_reg = 0.05,
         double               _cp_sell_perc_reg = 0.05,
         double               _cp_buy_tp = -1,
         double               _cp_sell_tp = -1,
         bool                 _useNewsFilter = true,
         int                  _minsBefore = 5,
         int                  _minsAfter = 5,
         int                  _minImportance = CALENDAR_IMPORTANCE_HIGH
      ) {
         this.m_sl = _sl;
         this.m_tp = _tp;
         this.m_sl_tp_factor = this.m_sl>this.m_tp ? m_tp/this.m_sl : 1;
         this.m_nomeAtivo = _nomeAtivo;
         this.m_nomeAtivo_original = _nomeAtivo;
                  
         this.m_nomeAtivo = this.m_nomeAtivo != "" ? this.m_nomeAtivo : _Symbol;
         
         this.m_intervalo_tempo_grafico = _intervalo_tempo_grafico;
         this.m_magic_number = _magic_number;

         this.m_cp = _cp;         
         this.m_cp_buy_deviation = _cp_buy_deviation;
         this.m_cp_sell_deviation = _cp_sell_deviation;
         this.m_cp_buy_perc = _cp_buy_perc;
         this.m_cp_sell_perc = _cp_sell_perc;
         this.m_cp_buy_perc_reg = _cp_buy_perc_reg;
         this.m_cp_sell_perc_reg = _cp_sell_perc_reg;
         this.m_cp_buy_tp = _cp_buy_tp;
         this.m_cp_sell_tp = _cp_sell_tp;
         this.m_cp_day = false;
         
         this.useNewsFilter = _useNewsFilter;
         this.minsBefore = _minsBefore;
         this.minsAfter = _minsAfter;
         this.minImportance = _minImportance;
         
         this.m_ganhos_consecutivos_flag = 0;
         this.qtd_ganho = 1;
         this.m_last_perda = 0;
         this.m_last_perda2 = 0;
         this.m_last_perda_diff = 0;

         this.m_perc_perda_maxima = _perc_perda_maxima;
         this.m_perc_perda_maxima_retomada = _perc_perda_maxima_retomada;
         this.m_backtest = _backtest;
         
         //this.LoadStateJSON(); 

         this.m_to_currency = _to_currency;
         this.m_ganhos_consecutivos = _ganhos_consecutivos;
         this.m_perdas_consecutivas = _perdas_consecutivas;
         this.m_fator_contratos = _fator_contratos;
         this.m_salva_contratos = _salva_contratos;
         
         this.m_trade.SetTypeFilling(ORDER_FILLING_RETURN);
         this.m_trade.SetMarginMode();
         this.m_trade.SetAsyncMode(false);
         this.m_trade.SetExpertMagicNumber(_magic_number);
         
         this.m_isBacktest = false;
         this.m_backtest_slippage_rand = false;
         this.m_backtest_slippage_max = 50;
         this.m_backtest_slippage_min = 0;
         this.m_backtest_a_cada = false;
         
         this.m_ultima_perda_consecutiva = 0;
         
         if(ChartPeriod(0) != ENUM_TIMEFRAMES(m_intervalo_tempo_grafico))
           ChartSetSymbolPeriod(0, _Symbol, ENUM_TIMEFRAMES(m_intervalo_tempo_grafico));
           
         this.m_painel.init(&this, this.m_backtest);
      }

      void setLiquidez(double _volume_liquedez_periodo_media = 20, double _volume_liquedez_percentual = 0.1){
         m_volume_liquedez_periodo_media = _volume_liquedez_periodo_media;
         m_volume_liquedez_percentual = _volume_liquedez_percentual;
      }
      
      void setBacktest(bool _isBacktest = false, double _backtest_slippage_max = 50, double _backtest_slippage_min = 0, bool _backtest_slippage_rand = false, bool _backtest_a_cada = false, int _backtest_a_cada_ordens = 0, int _backtest_perde_tantas_ordens = 0){
         this.m_isBacktest = _isBacktest;
         this.m_backtest_slippage_max = _backtest_slippage_max;
         this.m_backtest_slippage_min = _backtest_slippage_min;
         this.m_backtest_slippage_rand = _backtest_slippage_rand;
         this.m_backtest_a_cada_ordens = _backtest_a_cada_ordens;
         this.m_backtest_a_cada = _backtest_a_cada;
         this.m_backtest_perde_tantas_ordens = _backtest_perde_tantas_ordens;
         this.m_backtest_perde_tantas_ordens_contador = 0;
         this.m_backtest_perde_tantas_ordens_contador2 = 0;
      }
      
      ulong gerarSeed()
      {
         ulong seed = this.m_magic_number;
         seed ^= (ulong)TimeCurrent() * 2654435761ULL;
         for(int i = 0; i < StringLen(this.m_nomeAtivo); i++)
            seed ^= ((ulong)StringGetCharacter(this.m_nomeAtivo, i)) << (i % 56);
         return seed;
      }      

      double slipPage() {
         if(!MQLInfoInteger(MQL_TESTER) || !this.m_isBacktest) {
            return 0;
         }
         ulong seed = this.gerarSeed();
         seed = seed * 6364136223846793005ULL + 1442695040888963407ULL;
         double ratio = this.m_backtest_slippage_rand ? ((double)MathRand() / 32767.0) : (double)(seed >> 11) / (double)(1ULL << 53);
         double slip =  this.m_backtest_slippage_min + (this.m_backtest_slippage_max - this.m_backtest_slippage_min) * ratio;
         return slip;
      }
      
      ulong magic_number()
      {
         return this.m_magic_number;
      }

      string nomeAtivo()
      {
         return this.m_nomeAtivo;
      }      
      
      bool salvaContratos() {
         return this.m_salva_contratos;
      }
   
      ENUM_TIMEFRAMES intervaloTempoGrafico(){
         return this.m_intervalo_tempo_grafico;
      }
      
      string retornaAtivo() {
         return this.m_nomeAtivo;
      }
      
      double saldoInicial() {
         return this.m_saldo_inicial;
      }
      
      void onTick(){
         this.m_time = TimeCurrent();
         
         if(this.m_nomeAtivo_original == "WIN") {
            this.AtualizaAtivoWINGrafico();
         }         
         
         if(ChartPeriod(0) != ENUM_TIMEFRAMES(this.m_intervalo_tempo_grafico))
           ChartSetSymbolPeriod(0, this.m_nomeAtivo, ENUM_TIMEFRAMES(this.m_intervalo_tempo_grafico));         
         
         MqlDateTime data;
         TimeToStruct(TimeCurrent(), data);
         
         if(data.min<10){
            data.min = 0;
         } else if(data.min<20){
            data.min = 10;
         } else if(data.min<30){
            data.min = 20;
         } else if(data.min<40){
            data.min = 30;
         } else if(data.min<50){
            data.min = 40;
         } else {
            data.min = 50;
         }
         
         data.sec = 0;
         datetime atual = StructToTime(data);         

         this.m_painel.tick(atual);
      }
      
      void onEndTick(bool force=false){
      }
      
      ulong retornaMagic(){
         return this.m_magic_number;
      }
      
      bool pulaOrdem(){
         if(!MQLInfoInteger(MQL_TESTER) || !this.m_isBacktest || this.m_backtest_a_cada_ordens == 0 || this.m_backtest_perde_tantas_ordens == 0 || !this.m_backtest_a_cada) return false;
         
         int last = this.m_backtest_perde_tantas_ordens_contador;
         this.m_backtest_perde_tantas_ordens_contador++;
         
         if(MathMod(this.m_backtest_perde_tantas_ordens_contador, this.m_backtest_a_cada_ordens) == 0) {
            if(this.m_backtest_perde_tantas_ordens_contador2 < this.m_backtest_perde_tantas_ordens && (MathRand()/32767) < 0.8) {
               this.m_backtest_perde_tantas_ordens_contador = last;
               this.m_backtest_perde_tantas_ordens_contador2++;
               if(this.m_backtest_perde_tantas_ordens_contador2 <= this.m_backtest_perde_tantas_ordens) {
                  if(this.m_backtest_perde_tantas_ordens_contador2 >= this.m_backtest_perde_tantas_ordens) {
                     this.m_backtest_perde_tantas_ordens_contador++;
                     this.m_backtest_perde_tantas_ordens_contador2 = 0;
                  }
                  return true;
               } else {
                  this.m_backtest_perde_tantas_ordens_contador2 = 0;
               }
            } else {
               this.m_backtest_perde_tantas_ordens_contador2 = 0;
            }
         }
         
         return false;
      }
      
      bool IsNewsTime()
      {
         if(MQLInfoInteger(MQL_TESTER)) return false;
      
         if(!useNewsFilter) return false;
         
         datetime time = TimeCurrent();
         
         datetime dtFrom = time - (minsAfter * 60);
         datetime dtTo   = time + (minsBefore * 60);         
         
         MqlCalendarValue values[];
         
         string countries[] = {"BR", "US"};
      
         for(int c = 0; c < ArraySize(countries); c++)
         {         
            if(CalendarValueHistory(values, dtFrom, dtTo, countries[c], NULL) > 0)
            {
               for(int i=0; i<ArraySize(values); i++)
               {
                  MqlCalendarEvent event;
                  // Obtemos a descrição do evento para checar a importância
                  if(CalendarEventById(values[i].event_id, event))
                  {
                     // Filtra por importância (3 touros = HIGH)
                     if(event.importance >= minImportance)
                     {
                        Print("[" + m_magic_number + "] - Filtro de Notícia Ativo: ", event.name, " às ", values[i].time);
                        return true; // Existe uma notícia importante no período
                     }
                  }
               }
            }
         }

         return false; // Caminho livre para operar
      }      
      
      void configuraContratos(double contratos){
         this.m_qtd_contratos_inicial = contratos;
         this.m_qtd_contratos = contratos;
      }

      int configuraInfoCalculoContratosPorPerdaMaxima (
         ENUM_CALCULA_CONTRATOS    _calculaContratos,
         double  _maximoContratos,
         double  _saldo_inicial,
         double  _perda_maxima,
         double  _perda_maxima_perc,
         const MqlRates &candle
      ){
         if(_calculaContratos == CALCULA_GRADUAL) {
            calculoContratosGradual (
               _calculaContratos,
               _maximoContratos,
               _saldo_inicial,
               _perda_maxima,
               _perda_maxima_perc,
               candle
            );
         } else if(_calculaContratos == CALCULA_FIXO){
            calculoContratosFixo (
               _calculaContratos,
               _maximoContratos,
               _saldo_inicial,
               _perda_maxima,
               _perda_maxima_perc,
               candle
            );
         }
         
         return this.m_qtd_contratos;
      }
      
      void calculoContratosGradual (
         ENUM_CALCULA_CONTRATOS    _calculaContratos,
         double  _maximoContratos,
         double  _saldo_inicial,
         double  _perda_maxima,
         double  _perda_maxima_perc,
         const MqlRates &candle
      ){
         int totalGanhosConsecutivo = this.m_painel.totalGanhosConsecutivo;
         int totalPerdasConsecutivo = this.m_painel.totalPerdasConsecutivo;
         
         double balance = this.m_painel.lucroTotal_historico + this.m_painel.lucroTotal + this.m_painel.prejuizoTotal_historico + this.m_painel.prejuizoTotal;
         double perda_maxima = this.m_perda_maxima*this.m_qtd_contratos;
                  
         this.m_calculaContratos = _calculaContratos;
         this.m_maximoContratos = _maximoContratos;
         this.m_saldo_inicial = _saldo_inicial;
         this.m_perda_maxima = _perda_maxima;
         this.m_perda_maxima_perc = _perda_maxima_perc;

         double livre = this.m_saldo_inicial + balance;

         if(totalPerdasConsecutivo == this.m_perdas_consecutivas) {
            
            this.qtd_ganho++;
            if(m_sl > 0 && m_sl*this.qtd_ganho>(balance/this.m_to_currency)*this.m_fator_contratos) {
               double qtd = MathRound(((balance/this.m_to_currency)*this.m_fator_contratos)/m_sl);
               qtd = qtd>0 ? qtd : 1;
               this.qtd_ganho = qtd;

               if(this.qtd_ganho > this.m_maximoContratos){
                  this.qtd_ganho = this.m_maximoContratos;
               }
            }
         }

         if(livre < this.m_saldo_inicial) {
            this.m_qtd_contratos = 1;
         }

         if(this.m_qtd_contratos > 1 && this.m_painel.max - balance > (livre>this.m_saldo_inicial?livre:this.m_saldo_inicial)*this.m_perc_perda_maxima && this.m_painel.max - balance > this.m_last_perda2) {
            if(this.m_last_perda == 0) {
               this.m_last_perda = MathAbs(this.m_painel.max - balance);
            }
            
            double diff = this.m_last_perda - MathAbs(this.m_painel.max - balance);
            double part = this.m_last_perda*this.m_perc_perda_maxima_retomada;

            if(diff > this.m_last_perda || diff >= part || (this.m_last_perda_diff != 0 && MathAbs(diff - this.m_last_perda_diff) > part)) {
               this.m_last_perda = 0;
               this.m_last_perda_diff = 0;
               this.m_last_perda2 = MathAbs(this.m_painel.max - balance);
            } else {
               this.m_qtd_contratos = 1;
               if(this.m_last_perda_diff == 0) {
                  this.m_last_perda_diff = diff;
               }
            }
         }

         if(this.m_qtd_contratos < this.m_qtd_contratos_inicial){
            this.m_qtd_contratos = this.m_qtd_contratos_inicial;
         }

         if(this.m_qtd_contratos > this.m_maximoContratos){
            this.m_qtd_contratos = this.m_maximoContratos;
         }
      }

      int numConsecutivasDisponiveis(bool soPosicao = false) {
         int count = 0;
         int total = PositionsTotal();
          
         for(int i = 0; i < total; i++){
            ulong ticket = PositionGetTicket(i);
          
            if(ticket > 0){
                  PositionSelectByTicket(ticket);
            
                  string ativo = PositionGetString(POSITION_SYMBOL);
                  ulong magic = PositionGetInteger(POSITION_MAGIC);
                  double lote = PositionGetDouble(POSITION_VOLUME);
                  
                  if(ativo == this.m_nomeAtivo && magic == this.m_magic_number && lote > 1){
                     count++;
                  }
              }
         }
         
         if(soPosicao) {
            total = OrdersTotal();
             
            for(int i = 0; i < total; i++){
               ulong ticket = OrderGetTicket(i);
             
               if(ticket > 0){
                     OrderSelect(ticket);
               
                     string ativo = OrderGetString(ORDER_SYMBOL);
                     ulong magic = OrderGetInteger(ORDER_MAGIC);
                     double lote = OrderGetDouble(ORDER_VOLUME_CURRENT);
                     
                     if(ativo == this.m_nomeAtivo && magic == this.m_magic_number && lote > 1){
                        count++;
                     }
                 }
            }
         }
         
         return this.m_ganhos_consecutivos - count;
      }

      void calculoContratosFixo (
         ENUM_CALCULA_CONTRATOS    _calculaContratos,
         double  _maximoContratos,
         double  _saldo_inicial,
         double  _perda_maxima,
         double  _perda_maxima_perc,
         const MqlRates &candle
      ){
         MqlDateTime data;
         TimeToStruct(TimeCurrent(), data);
         
         if(numConsecutivasDisponiveis(true) <= 0){
            cancelaTodasOrdens();
            return;
         }
      
         int qtd = numConsecutivasDisponiveis() <=0 ? 1 : this.m_qtd_contratos_inicial;
         
         int totalGanhosConsecutivo = this.m_painel.totalGanhosConsecutivoHistorico;
         int totalPerdasConsecutiva = this.m_painel.totalPerdasConsecutivoHistorico;

         if(totalPerdasConsecutiva > 0) {
            this.m_ultima_perda_consecutiva = totalPerdasConsecutiva;
         }

         double balance = this.m_painel.lucroTotal_historico + this.m_painel.lucroTotal + this.m_painel.prejuizoTotal_historico + this.m_painel.prejuizoTotal;
         double perda_maxima = this.m_perda_maxima*this.m_qtd_contratos;
                  
         this.m_calculaContratos = _calculaContratos;
         this.m_maximoContratos = _maximoContratos;
         this.m_saldo_inicial = _saldo_inicial;
         this.m_perda_maxima = _perda_maxima;
         this.m_perda_maxima_perc = _perda_maxima_perc;

         double livre = this.m_saldo_inicial + balance;

         if(livre < this.m_saldo_inicial) {
            qtd = 1;
         }

         if(this.m_qtd_contratos < 1){
            qtd = 1;
         }

         bool test1 = totalGanhosConsecutivo >= m_ganhos_consecutivos + (this.m_ultima_perda_consecutiva > 0 ? this.m_perdas_consecutivas : 0);
         bool test2 = this.m_ultima_perda_consecutiva > 0 && totalGanhosConsecutivo <= this.m_perdas_consecutivas;
         bool test3 = totalGanhosConsecutivo <= this.m_ultima_perda_consecutiva - 1;
         
         if(test1 || test2 || test3) {
            qtd = 1;
         }

         if(this.m_qtd_contratos > this.m_maximoContratos){
            qtd = this.m_maximoContratos;
         }
         
          this.m_qtd_contratos = qtd;
      }
      
      double numHistoricoPosicoes(){
         MqlDateTime data;
         TimeToStruct(TimeCurrent(), data);
         data.hour = 9;
         data.min = 0;
         data.sec = 0;
         datetime inicio_dia = StructToTime(data);
      
         data.hour = 18;
         data.min = 30;
         data.sec = 0;
         datetime fim_dia = StructToTime(data);
                        
         double volume = 0;
                        
         if(HistorySelect(inicio_dia, fim_dia)){
            int total = HistoryDealsTotal();
            
            for(int i = 0; i < total; i++)
            {
               ulong ticket = HistoryDealGetTicket(i);

               string ativo = HistoryDealGetString(ticket, DEAL_SYMBOL);
               double lote = HistoryDealGetDouble(ticket, DEAL_VOLUME);
               ulong magic = HistoryDealGetInteger(ticket, DEAL_MAGIC);
               ulong entry = HistoryDealGetInteger(ticket, DEAL_ENTRY);
               ulong tipo = HistoryDealGetInteger(ticket, DEAL_TYPE);
               
               if(entry != DEAL_ENTRY_IN && entry != DEAL_ENTRY_OUT){
                  continue;
               }

               if(magic == 0){
                  magic = m_painel.GetMagicNumberByDealTicket(ticket);
               }
               
               if(magic != 0 && ativo == this.m_nomeAtivo &&
                  magic == this.m_magic_number &&
                  (tipo == DEAL_TYPE_BUY || tipo == DEAL_TYPE_SELL)){
                  volume += lote;
               }
            }
         }
         
         return volume;
      }
      
      double numHistoricoPosicoesVenda(){
         double volume = 0;
         
         MqlDateTime data;
         TimeToStruct(TimeCurrent(), data);
         data.hour = 9;
         data.min = 0;
         data.sec = 0;
         datetime inicio_dia = StructToTime(data);
      
         data.hour = 18;
         data.min = 30;
         data.sec = 0;
         datetime fim_dia = StructToTime(data);
                        
         if(HistorySelect(inicio_dia, fim_dia)){
            int total = HistoryDealsTotal();
            
            for(int i = 0; i < total; i++)
            {
               ulong ticket = HistoryDealGetTicket(i);

               string ativo = HistoryDealGetString(ticket, DEAL_SYMBOL);
               double lote = HistoryDealGetDouble(ticket, DEAL_VOLUME);
               ulong magic = HistoryDealGetInteger(ticket, DEAL_MAGIC);
               ulong entry = HistoryDealGetInteger(ticket, DEAL_ENTRY);
               ulong tipo = HistoryDealGetInteger(ticket, DEAL_TYPE);
               
               if(entry != DEAL_ENTRY_IN && entry != DEAL_ENTRY_OUT){
                  continue;
               }

               if(magic == 0){
                  magic = m_painel.GetMagicNumberByDealTicket(ticket);
               }
               
               if(magic != 0 && ativo == this.m_nomeAtivo &&
                  magic == this.m_magic_number &&
                  (tipo == DEAL_TYPE_SELL)){
                  volume += lote;
               }
            }
         }
         
         return volume;
      }

      double numHistoricoPosicoesComprar(){
         double volume = 0;
         
         MqlDateTime data;
         TimeToStruct(TimeCurrent(), data);
         data.hour = 9;
         data.min = 0;
         data.sec = 0;
         datetime inicio_dia = StructToTime(data);
      
         data.hour = 18;
         data.min = 30;
         data.sec = 0;
         datetime fim_dia = StructToTime(data);
                        
         if(HistorySelect(inicio_dia, fim_dia)){
            int total = HistoryDealsTotal();
            
            for(int i = 0; i < total; i++)
            {
               ulong ticket = HistoryDealGetTicket(i);

               string ativo = HistoryDealGetString(ticket, DEAL_SYMBOL);
               double lote = HistoryDealGetDouble(ticket, DEAL_VOLUME);
               ulong magic = HistoryDealGetInteger(ticket, DEAL_MAGIC);
               ulong entry = HistoryDealGetInteger(ticket, DEAL_ENTRY);
               ulong tipo = HistoryDealGetInteger(ticket, DEAL_TYPE);
               
               if(entry != DEAL_ENTRY_IN && entry != DEAL_ENTRY_OUT){
                  continue;
               }

               if(magic == 0){
                  magic = m_painel.GetMagicNumberByDealTicket(ticket);
               }
               
               if(magic != 0 && ativo == this.m_nomeAtivo &&
                  magic == this.m_magic_number &&
                  (tipo == DEAL_TYPE_BUY)){
                  volume += lote;
               }
            }
         }
         
         return volume;
      } 
      
      double numOrdem(){
          double count = 0;
          int total = OrdersTotal();
          
          for(int i = total - 1; i >= 0; i--){
            ulong ticket = OrderGetTicket(i);
          
            if(ticket > 0){
                  OrderSelect(ticket);
            
                  string ativo = OrderGetString(ORDER_SYMBOL);
                  ulong magic = OrderGetInteger(ORDER_MAGIC);
                  double lote = OrderGetDouble(ORDER_VOLUME_CURRENT);
                  
                  if(ativo == this.m_nomeAtivo && magic == this.m_magic_number){
                     count += lote;
                  }
              }
          }
           
          return count;
      }

      
      double compra(string ativo = NULL) {
         if(ativo == NULL) ativo = this.m_nomeAtivo;
         return SymbolInfoDouble(ativo, SYMBOL_BID);
      }

      double venda(string ativo = NULL) {
         if(ativo == NULL) ativo = this.m_nomeAtivo;
         return SymbolInfoDouble(ativo, SYMBOL_ASK);
      }      
      
      double ticket(string ativo = NULL){
          if(ativo == NULL) ativo = this.m_nomeAtivo;
          
          double tickSize = SymbolInfoDouble(ativo, SYMBOL_TRADE_TICK_SIZE);
          
          if(tickSize <= 0)
          {
              Print("[" + m_magic_number + "] - Erro ao obter tick size para ", ativo);
              return 0;
          }
          
          return tickSize;
      }
      
      double obterDesvioMinimo(string ativo = NULL)
      {
          if(ativo == NULL) ativo = this.m_nomeAtivo;
          double nivelMinimo = (double)SymbolInfoInteger(ativo, SYMBOL_TRADE_STOPS_LEVEL);
          return nivelMinimo;
      }      
      
      bool atualizaSimbolo() {
         return this.m_simbolo.RefreshRates();
      }
      
      bool novoCandle(){
         int indice = Bars(this.m_nomeAtivo, this.m_intervalo_tempo_grafico);
         
         double max = -1;
         double spread = (SymbolInfoDouble(this.m_nomeAtivo, SYMBOL_ASK) - SymbolInfoDouble(this.m_nomeAtivo, SYMBOL_BID)) / _Point;
         if (spread > max && max > 0) {
            Print("[" + m_magic_number + "] - [NOVO CANDLE] - cancelado devido spread " + spread + " maior que " + max);
            return false;
         }
         
         datetime last_tick = (datetime)SymbolInfoInteger(this.m_nomeAtivo, SYMBOL_TIME);
         if (TimeCurrent() - last_tick > 10) {
             return false;
         }         
         
         if(this.m_indice_candle != indice){
            this.m_indice_candle = indice;
            return true;
         }
         
         return false;
      }
      
      
      bool verificaInputs(){
         return true;
      }
      
      double numPosicao(){
          double count = 0;
          int total = PositionsTotal();
          
          for(int i = total - 1; i >= 0; i--){
            ulong ticket = PositionGetTicket(i);
          
            if(ticket > 0){
                  PositionSelectByTicket(ticket);
            
                  string pos_ativo = PositionGetString(POSITION_SYMBOL);
                  ulong pos_magic = PositionGetInteger(POSITION_MAGIC);
                  double pos_lote = PositionGetDouble(POSITION_VOLUME);
                  
                  if(pos_ativo == this.m_nomeAtivo && pos_magic == this.m_magic_number){
                     count += pos_lote;
                  }
              }
          }
           
          return count;
      }      
      
      int temPosicao(){
         bool resultado = this.numPosicao() > 0;
         return resultado;
      }

      void fechaTodasPosicoes(const MqlRates &candle, ulong deviation = 0){
          int total = PositionsTotal();
          
          for(int i=0; i<total; i++){
               ulong ticket = PositionGetTicket(i);
               if(ticket > 0){
                  PositionSelectByTicket(ticket);
                  string pos_ativo = PositionGetString(POSITION_SYMBOL);
                  ulong pos_magic = PositionGetInteger(POSITION_MAGIC);
                  
                  if(pos_ativo == this.m_nomeAtivo && pos_magic == this.m_magic_number){
                     if(deviation != 0) {
                        this.m_trade.PositionClose(ticket, deviation);
                     } else {
                        this.m_trade.PositionClose(ticket);
                     }
                  }
              }
          }
      }
      
      void fechamentos(double &values[], int num = 2, int start = -1){
         this.fechamentos(this.m_intervalo_tempo_grafico, values, num, start);
      }
      
      void fechamentos(ENUM_TIMEFRAMES intervalo, double &values[], int num = 2, int start = -1){
         if(this.intervaloCorrente(intervalo)){
            CopyClose(this.m_nomeAtivo, intervalo, start!=-1?start:1, num, values);
            ArraySetAsSeries(values, true);
         } else if(!this.primeiroCandleDoDia()) {
            CopyClose(this.m_nomeAtivo, intervalo, start!=-1?start:0, num, values);
            ArraySetAsSeries(values, true);
         } else {
            ArrayResize(values, num);
            for(int i=0; i<num; i++){
               values[i] = 0;
            }
         }
      }

      void aberturas(double &values[], int num = 2, int start = -1){
         this.aberturas(this.m_intervalo_tempo_grafico, values, num, start);
      }
      
      void aberturas(ENUM_TIMEFRAMES intervalo, double &values[], int num = 2, int start = -1){
         if(this.intervaloCorrente(intervalo)){
            CopyOpen(this.m_nomeAtivo, intervalo, start!=-1?start:1, num, values);
            ArraySetAsSeries(values, true);
         } else if(!this.primeiroCandleDoDia()){
            CopyOpen(this.m_nomeAtivo, intervalo, start!=-1?start:0, num, values);
            ArraySetAsSeries(values, true);
         } else {
            ArrayResize(values, num);
            for(int i=0; i<num; i++){
               values[i] = 0;
            }
         }
      }
      
      bool intervaloCorrente(ENUM_TIMEFRAMES intervalo){
         int p1 = PeriodSeconds(this.m_intervalo_tempo_grafico);
         int p2 = PeriodSeconds(intervalo);
         bool e = p1 == p2;
         return e;
      }

      void baixas(double &values[], int num = 2, int start = -1){
         this.baixas(this.m_intervalo_tempo_grafico, values, num, start);
      }

      void baixas(ENUM_TIMEFRAMES intervalo, double &values[], int num = 2, int start = -1){
         if(this.intervaloCorrente(intervalo)){
            CopyLow(this.m_nomeAtivo, intervalo, start!=-1?start:1, num, values);
            ArraySetAsSeries(values, true);
         } else if(!this.primeiroCandleDoDia()){
            CopyLow(this.m_nomeAtivo, intervalo, start!=-1?start:0, num, values);
            ArraySetAsSeries(values, true);
         } else {
            ArrayResize(values, num);
            for(int i=0; i<num; i++){
               values[i] = 0;
            }
         }
      }

      void altas(double &values[], int num = 2, int start = -1){
         this.altas(this.m_intervalo_tempo_grafico, values, num, start);
      }
 
      void altas(ENUM_TIMEFRAMES intervalo, double &values[], int num = 2, int start = -1){
         if(this.intervaloCorrente(intervalo)){
            CopyHigh(this.m_nomeAtivo, intervalo, start!=-1?start:1, num, values);
            ArraySetAsSeries(values, true);
         } else if(!this.primeiroCandleDoDia()){
            CopyHigh(this.m_nomeAtivo, intervalo, start!=-1?start:0, num, values);
            ArraySetAsSeries(values, true);
         } else {
            ArrayResize(values, num);
            for(int i=0; i<num; i++){
               values[i] = 0;
            }
         }
      }
      
      double normaliza(double valor, bool ceil=false) {
         valor = NormalizeDouble(valor, _Digits);
         double ticket = this.ticket();
         double diff = NormalizeDouble(MathMod(valor, ticket), _Digits);
         if(!ceil) {
            if(diff < ticket) {
               valor = valor - diff;
            }         
         } else {
            if(diff > 0 && diff < ticket) {
               valor = valor + (ticket - diff);
            }
         }
         return NormalizeDouble(valor, _Digits);
      }
      
      void cancelaTodasOrdens(bool test=true){
          int total = OrdersTotal();
          for(int i=0; i<total; i++){
            ulong ticket = OrderGetTicket(i);
            if (OrderSelect(ticket)){
                long magic = OrderGetInteger(ORDER_MAGIC);
                string ativo = OrderGetString(ORDER_SYMBOL);
                
                if(this.m_magic_number == magic && this.m_nomeAtivo == ativo){
                   this.m_trade.OrderDelete(ticket);
                }                
            }
          }
      }
      
      void cancelaTodasOrdensCompra(double preco = 0){
          int total = OrdersTotal();
          for(int i=0; i<total; i++){
            ulong ticket = OrderGetTicket(i);
            if (OrderSelect(ticket)){
                long magic = OrderGetInteger(ORDER_MAGIC);
                string ativo = OrderGetString(ORDER_SYMBOL);
                ENUM_ORDER_TYPE tipo = (ENUM_ORDER_TYPE)OrderGetInteger(ORDER_TYPE);
                double ord_preco = OrderGetDouble(ORDER_PRICE_OPEN);
                
                if(preco != 0 && ord_preco == preco){
                  return;
                }
                
                if(this.m_magic_number == magic && this.m_nomeAtivo == ativo && (tipo == ORDER_TYPE_BUY || tipo == ORDER_TYPE_BUY_LIMIT || tipo == ORDER_TYPE_BUY_STOP || tipo == ORDER_TYPE_BUY_STOP_LIMIT)){
                   this.m_trade.OrderDelete(ticket);
                }
            }
          }
      }
      
      void cancelaTodasOrdensVenda(double preco = 0){
          int total = OrdersTotal();
          for(int i=0; i<total; i++){
            ulong ticket = OrderGetTicket(i);
            if (OrderSelect(ticket)){
                long magic = OrderGetInteger(ORDER_MAGIC);
                string ativo = OrderGetString(ORDER_SYMBOL);
                ENUM_ORDER_TYPE tipo = (ENUM_ORDER_TYPE)OrderGetInteger(ORDER_TYPE);
                double ord_preco = OrderGetDouble(ORDER_PRICE_OPEN);
                
                if(preco != 0 && ord_preco == preco){
                  return;
                }
                
                if(this.m_magic_number == magic && this.m_nomeAtivo == ativo && (tipo == ORDER_TYPE_SELL || tipo == ORDER_TYPE_SELL_LIMIT || tipo == ORDER_TYPE_SELL_STOP || tipo == ORDER_TYPE_SELL_STOP_LIMIT)){
                   this.m_trade.OrderDelete(ticket);
                }
            }
          }
      }
      
      bool primeiroCandleDoDia() {
         datetime tempos[];
         CopyTime(_Symbol, this.m_intervalo_tempo_grafico, 0, 2, tempos);
         
         ArraySetAsSeries(tempos, true);
         
         MqlDateTime estruturaAtual, estruturaAnterior;
         
         TimeToStruct(tempos[0], estruturaAtual);
         TimeToStruct(tempos[1], estruturaAnterior);
         
         if(
            estruturaAtual.day != estruturaAnterior.day || 
            estruturaAtual.mon != estruturaAnterior.mon || 
            estruturaAtual.year != estruturaAnterior.year
         ){
            return true;
         }
         
         return false;
      }
      
      double numPosicaoCompra(bool todos = false)
      {
          double vendas = 0;
          double compras = 0;
          int positions = PositionsTotal();
          for (int i = 0; i < positions; i++){
              if (PositionSelectByTicket(PositionGetTicket(i))){
                   long magic = PositionGetInteger(POSITION_MAGIC);
                   long positionType = PositionGetInteger(POSITION_TYPE);
                   double lote = PositionGetDouble(POSITION_VOLUME);
                   string ativo = PositionGetString(POSITION_SYMBOL);
                   
                   if (this.m_magic_number == magic && this.m_nomeAtivo == ativo){
                       if(positionType == POSITION_TYPE_BUY){
                           compras += lote;
                       }
                   }
              }
          }
          
          double resultado = compras;
          
          return resultado;
      }
      
      double numPosicaoVenda(bool todos = false)
      {
          double vendas = 0;
          double compras = 0;
          int positions = PositionsTotal();
          for (int i = 0; i < positions; i++){
              if (PositionSelectByTicket(PositionGetTicket(i))){
                   long magic = PositionGetInteger(POSITION_MAGIC);
                   long positionType = PositionGetInteger(POSITION_TYPE);
                   double lote = PositionGetDouble(POSITION_VOLUME);
                   string ativo = PositionGetString(POSITION_SYMBOL);
                   
                   if (this.m_magic_number == magic && this.m_nomeAtivo == ativo){
                       if(positionType == POSITION_TYPE_SELL){
                           vendas += lote;
                       }
                   }
              }
          }
          
          double resultado = vendas;
          
          return resultado;
      }
      
      double numOrdemVenda()
      {
          double resultado = 0;
          int ordens = OrdersTotal();
          for (int i = 0; i < ordens; i++){
              if (OrderSelect(OrderGetTicket(i))){
                   long magic = OrderGetInteger(ORDER_MAGIC);
                   long ordType = OrderGetInteger(ORDER_TYPE);
                   string ativo = OrderGetString(ORDER_SYMBOL);
                   double lote = OrderGetDouble(ORDER_VOLUME_CURRENT);
                   
                   if (this.m_magic_number == magic && this.m_nomeAtivo == ativo){
                       if(ordType == ORDER_TYPE_SELL || ordType == ORDER_TYPE_SELL_LIMIT || ordType == ORDER_TYPE_SELL_STOP || ordType == ORDER_TYPE_SELL_STOP_LIMIT){
                           resultado += lote;
                       }
                   }
              }
          }
          
          return resultado;
      }
      
      double numOrdemCompra()
      {
          double resultado = 0;
          int ordens = OrdersTotal();
          for (int i = 0; i < ordens; i++){
              if (OrderSelect(OrderGetTicket(i))){
                   long magic = OrderGetInteger(ORDER_MAGIC);
                   long ordType = OrderGetInteger(ORDER_TYPE);
                   string ativo = OrderGetString(ORDER_SYMBOL);
                   double lote = OrderGetDouble(ORDER_VOLUME_CURRENT);
                   
                   if (this.m_magic_number == magic && this.m_nomeAtivo == ativo){
                       if(ordType == ORDER_TYPE_BUY || ordType == ORDER_TYPE_BUY_LIMIT || ordType == ORDER_TYPE_BUY_STOP || ordType == ORDER_TYPE_BUY_STOP_LIMIT){
                           resultado += lote;
                       }
                   }
              }
          }
          
          return resultado;
      }      
      
      double precoCompra()
      {
          double price = 0;
          double vol = 0;
          int positions = PositionsTotal();
          for (int i = 0; i < positions; i++)
          {
              if (PositionSelectByTicket(PositionGetTicket(i)))
              {
                   long magic = PositionGetInteger(POSITION_MAGIC);
                   long positionType = PositionGetInteger(POSITION_TYPE);
                   string ativo = PositionGetString(POSITION_SYMBOL);
                   
                   if (positionType == POSITION_TYPE_BUY && magic == this.m_magic_number && this.m_nomeAtivo == ativo)
                   {
                        double v;
                        double p;
                        PositionGetDouble(POSITION_PRICE_OPEN, p);
                        PositionGetDouble(POSITION_VOLUME, v);
                       
                        if(v>0) {
                           price += p*v;
                           vol += v;
                        }
                   }
              }
          }
          
          return price;
      }
      
      double precoVenda()
      {
          double price = 0;
          double vol = 0;
          int positions = PositionsTotal();
          for (int i = 0; i < positions; i++)
          {
              if (PositionSelectByTicket(PositionGetTicket(i)))
              {
                   long magic = PositionGetInteger(POSITION_MAGIC);
                   long positionType = PositionGetInteger(POSITION_TYPE);
                   string ativo = PositionGetString(POSITION_SYMBOL);
                   
                   if (positionType == POSITION_TYPE_SELL && magic == this.m_magic_number && this.m_nomeAtivo == ativo)
                   {
                        double v;
                        double p;
                        PositionGetDouble(POSITION_PRICE_OPEN, p);
                        PositionGetDouble(POSITION_VOLUME, v);
                       
                        if(v>0) {
                           price += p*v;
                           vol += v;
                        }
                   }
              }
          }
          
          return price;
      }

      ulong novaCompra(double price, double lote, double sl = 0, double tp = 0, string descricao = "COMPRA"){
         if(!PrecoSano()) {
            Print("[" + m_magic_number + "] - [ERRO] - Feed corrompido (quote invalido); ordem nao enviada");
            return 0;
         }

         
         if(MathAbs(venda() - price) > 10000) {
            Print("[" + m_magic_number + "] - [ERRO] - Preco muito diferente de mercado");
            return 0;
         }
         
         if(pulaOrdem()) {
            return 0;
         }
         
         price = price != 0 ? normaliza(price) + normaliza(this.slipPage(), true) : 0;
         sl = sl != 0 ? normaliza(sl) - normaliza(this.slipPage(), true) : 0;
         tp = tp != 0 ? normaliza(tp) + normaliza(this.slipPage(), true) : 0;

         double atual = this.venda();
         
         if(price <= 0){
            return 0;
         }
         
         if(sl > 0 && sl >= atual) {
            return 0;
         }

         MqlTradeRequest requisicao;
         MqlTradeResult resposta;
         
         ZeroMemory(requisicao);
         ZeroMemory(resposta);
         
         requisicao.action = TRADE_ACTION_PENDING;
         requisicao.symbol = this.m_nomeAtivo;
         requisicao.volume = lote;
         requisicao.type = ORDER_TYPE_BUY_LIMIT;
         requisicao.sl = sl;
         requisicao.tp = tp;
         requisicao.price = price;

         requisicao.magic = this.m_magic_number;
         
         requisicao.comment = descricao;
         requisicao.type_time = ORDER_TIME_DAY;
         requisicao.type_filling = ORDER_FILLING_RETURN;
         requisicao.expiration = 0;
         
         if(!this.m_trade.OrderSend(requisicao, resposta))
         {
            int erro = GetLastError();
            Print("[" + m_magic_number + "] - Erro ao criar ordem: ", erro);
            Print("[" + m_magic_number + "] - Close: " + DoubleToString(iClose(m_nomeAtivo, m_intervalo_tempo_grafico, 1)) + ", Open: " + DoubleToString(iOpen(m_nomeAtivo, m_intervalo_tempo_grafico, 1)) + ", Low: " + DoubleToString(iLow(m_nomeAtivo, m_intervalo_tempo_grafico, 1)) + ", Higth: " + DoubleToString(iHigh(m_nomeAtivo, m_intervalo_tempo_grafico, 1)) + ", Bid: " + DoubleToString(this.compra()) + ", Ask: " + DoubleToString(this.venda()));
            return -1;
         } else {
            return 1;
         }
      }
      
      ulong novaVenda(double price, double lote, double sl = 0, double tp = 0, string descricao = "VENDA"){
         if(!PrecoSano()) {
            Print("[" + m_magic_number + "] - [ERRO] - Feed corrompido (quote invalido); ordem nao enviada");
            return 0;
         }

         
         if(MathAbs(compra() - price) > 10000) {
            Print("[" + m_magic_number + "] - [ERRO] - Preco muito diferente de mercado");
            return 0;
         }         
         
         if(pulaOrdem()) {
            return 0;
         }
         
         price = price != 0 ? normaliza(price) - normaliza(this.slipPage(), true) : 0;
         sl = sl != 0 ? normaliza(sl) + normaliza(this.slipPage(), true) : 0;
         tp = tp != 0 ? normaliza(tp) - normaliza(this.slipPage(), true) : 0;

         double atual = this.compra();

         if(price <= 0){
            return 0;
         }
         
         if(sl > 0 && sl <= atual) {
            return 0;
         }

         MqlTradeRequest requisicao;
         MqlTradeResult resposta;
         
         ZeroMemory(requisicao);
         ZeroMemory(resposta);
         
         requisicao.action = TRADE_ACTION_PENDING;
         requisicao.symbol = this.m_nomeAtivo;
         requisicao.volume = lote;
         requisicao.type = ORDER_TYPE_SELL_LIMIT;
         requisicao.sl = sl;
         requisicao.tp = tp;
         requisicao.price = price;
         
         requisicao.magic = this.m_magic_number;
         
         requisicao.comment = descricao;
         requisicao.type_time = ORDER_TIME_DAY;
         requisicao.type_filling = ORDER_FILLING_RETURN;
         requisicao.expiration = 0;
         
         if(!this.m_trade.OrderSend(requisicao, resposta))
         {
            int erro = GetLastError();
            Print("[" + m_magic_number + "] - Erro ao criar ordem: ", erro);
            Print("[" + m_magic_number + "] - Close: " + DoubleToString(iClose(m_nomeAtivo, m_intervalo_tempo_grafico, 1)) + ", Open: " + DoubleToString(iOpen(m_nomeAtivo, m_intervalo_tempo_grafico, 1)) + ", Low: " + DoubleToString(iLow(m_nomeAtivo, m_intervalo_tempo_grafico, 1)) + ", Higth: " + DoubleToString(iHigh(m_nomeAtivo, m_intervalo_tempo_grafico, 1)) + ", Bid: " + DoubleToString(this.compra()) + ", Ask: " + DoubleToString(this.venda()));
            return -1;
         } else {
            return 1;
         }
      }

      ulong novaCompraStop(double price, double lote, double sl = 0, double tp = 0, string descricao = "COMPRA"){
         if(!PrecoSano()) {
            Print("[" + m_magic_number + "] - [ERRO] - Feed corrompido (quote invalido); ordem nao enviada");
            return 0;
         }

         if(pulaOrdem()) {
            return 0;
         }
         
         price = price != 0 ? normaliza(price) + normaliza(this.slipPage(), true) : 0;
         sl = sl != 0 ? normaliza(sl) - normaliza(this.slipPage(), true) : 0;
         tp = tp != 0 ? normaliza(tp) + normaliza(this.slipPage(), true) : 0;

         double atual = this.venda();
         
         if(price <= 0){
            return 0;
         }
         
         if((sl > 0 && sl <= atual) || price <= atual) {
            return 0;
         }

         MqlTradeRequest requisicao;
         MqlTradeResult resposta;
         
         ZeroMemory(requisicao);
         ZeroMemory(resposta);
         
         requisicao.action = TRADE_ACTION_PENDING;
         requisicao.symbol = this.m_nomeAtivo;
         requisicao.volume = lote;
         requisicao.type = ORDER_TYPE_BUY_STOP;
         requisicao.sl = sl;
         requisicao.tp = tp;
         requisicao.price = price;

         requisicao.magic = this.m_magic_number;
         
         requisicao.comment = descricao;
         requisicao.type_time = ORDER_TIME_DAY;
         requisicao.type_filling = ORDER_FILLING_RETURN;
         requisicao.expiration = 0;
         
         if(!this.m_trade.OrderSend(requisicao, resposta))
         {
            int erro = GetLastError();
            Print("[" + m_magic_number + "] - Erro ao criar ordem: ", erro);
            Print("[" + m_magic_number + "] - Close: " + DoubleToString(iClose(m_nomeAtivo, m_intervalo_tempo_grafico, 1)) + ", Open: " + DoubleToString(iOpen(m_nomeAtivo, m_intervalo_tempo_grafico, 1)) + ", Low: " + DoubleToString(iLow(m_nomeAtivo, m_intervalo_tempo_grafico, 1)) + ", Higth: " + DoubleToString(iHigh(m_nomeAtivo, m_intervalo_tempo_grafico, 1)) + ", Bid: " + DoubleToString(this.compra()) + ", Ask: " + DoubleToString(this.venda()));
            return -1;
         } else {
            return 1;
         }
      }
      
      ulong novaVendaStop(double price, double lote, double sl = 0, double tp = 0, string descricao = "VENDA"){
         if(!PrecoSano()) {
            Print("[" + m_magic_number + "] - [ERRO] - Feed corrompido (quote invalido); ordem nao enviada");
            return 0;
         }

         if(pulaOrdem()) {
            return 0;
         }
         
         price = price != 0 ? normaliza(price) - normaliza(this.slipPage(), true) : 0;
         sl = sl != 0 ? normaliza(sl) + normaliza(this.slipPage(), true) : 0;
         tp = tp != 0 ? normaliza(tp) - normaliza(this.slipPage(), true) : 0;

         double atual = this.compra();

         if(price <= 0){
            return 0;
         }
         
         if((sl > 0 && sl >= atual) || price >= atual) {
            return 0;
         }

         MqlTradeRequest requisicao;
         MqlTradeResult resposta;
         
         ZeroMemory(requisicao);
         ZeroMemory(resposta);
         
         requisicao.action = TRADE_ACTION_PENDING;
         requisicao.symbol = this.m_nomeAtivo;
         requisicao.volume = lote;
         requisicao.type = ORDER_TYPE_SELL_STOP;
         requisicao.sl = sl;
         requisicao.tp = tp;
         requisicao.price = price;
         
         requisicao.magic = this.m_magic_number;
         
         requisicao.comment = descricao;
         requisicao.type_time = ORDER_TIME_DAY;
         requisicao.type_filling = ORDER_FILLING_RETURN;
         requisicao.expiration = 0;
         
         if(!this.m_trade.OrderSend(requisicao, resposta))
         {
            int erro = GetLastError();
            Print("[" + m_magic_number + "] - Erro ao criar ordem: ", erro);
            Print("[" + m_magic_number + "] - Close: " + DoubleToString(iClose(m_nomeAtivo, m_intervalo_tempo_grafico, 1)) + ", Open: " + DoubleToString(iOpen(m_nomeAtivo, m_intervalo_tempo_grafico, 1)) + ", Low: " + DoubleToString(iLow(m_nomeAtivo, m_intervalo_tempo_grafico, 1)) + ", Higth: " + DoubleToString(iHigh(m_nomeAtivo, m_intervalo_tempo_grafico, 1)) + ", Bid: " + DoubleToString(this.compra()) + ", Ask: " + DoubleToString(this.venda()));
            return -1;
         } else {
            return 1;
         }
      }
      
      void modificaPosicoesCompras(double lote, double sl = 0, double tp = 0) {
         sl = normaliza(sl);
         tp = normaliza(tp);
         
         double atual = this.compra();
         
         int total = PositionsTotal();
         
         bool all = lote == -1;

         for(int i = total - 1; i >= 0 && (lote > 0 || all); i--){
           ulong ticket = PositionGetTicket(i);

           if(ticket > 0){
               PositionSelectByTicket(ticket);
               
               string pos_ativo = PositionGetString(POSITION_SYMBOL);
               ulong pos_magic = PositionGetInteger(POSITION_MAGIC);
               double pos_vol = PositionGetDouble(POSITION_VOLUME);
               double pos_preco = PositionGetDouble(POSITION_PRICE_OPEN);
               double pos_sl = PositionGetDouble(POSITION_SL);
               double pos_tp = PositionGetDouble(POSITION_TP);
               ENUM_POSITION_TYPE type = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);

               if(pos_ativo != this.m_nomeAtivo) continue;
               if(pos_magic != this.m_magic_number) continue;

               if(lote == -1) {
                  lote = pos_vol;
               }
               
               lote -= pos_vol;

               if(sl > 0 && sl >= atual) {
                  this.m_trade.PositionClose(ticket, 15);
                  continue;
               }

               if(tp > 0 && tp <= atual) {
                  this.m_trade.PositionClose(ticket, 15);
                  continue;
               }
               
               if(pos_ativo == this.m_nomeAtivo && pos_magic == this.m_magic_number && type == POSITION_TYPE_BUY && (sl != pos_sl || tp != pos_tp)){
                  if(!this.m_trade.PositionModify(ticket, sl, tp)) {
                     Print("[" + m_magic_number + "] - >>> ERRO MODIFICA POSICAO");
                  }
               }
               
               if(lote <= 0 && !all){
                  break;
               }
           }
         }
      }
      
      void modificaPosicoesVendas(double lote, double sl = 0, double tp = 0) {
         sl = normaliza(sl);
         tp = normaliza(tp);
         
         double atual = this.venda();
         
         int total = PositionsTotal();
         
         bool all = lote == -1;
         
         for(int i = total - 1; i >= 0 && (lote > 0 || all); i--){
           ulong ticket = PositionGetTicket(i);

           if(ticket > 0){
               PositionSelectByTicket(ticket);
               
               string pos_ativo = PositionGetString(POSITION_SYMBOL);
               ulong pos_magic = PositionGetInteger(POSITION_MAGIC);
               double pos_vol = PositionGetDouble(POSITION_VOLUME);
               double pos_preco = PositionGetDouble(POSITION_PRICE_OPEN);
               double pos_sl = PositionGetDouble(POSITION_SL);
               double pos_tp = PositionGetDouble(POSITION_TP);
               ENUM_POSITION_TYPE type = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
               
               if(pos_ativo != this.m_nomeAtivo) continue;
               if(pos_magic != this.m_magic_number) continue;               

               if(lote == -1) {
                  lote = pos_vol;
               }
               
               lote -= pos_vol;

               if(sl > 0 && sl <= atual) {
                  this.m_trade.PositionClose(ticket, 15);
                  continue;
               }

               if(tp > 0 && tp >= atual) {
                  this.m_trade.PositionClose(ticket, 15);
                  continue;
               }
               
               if(pos_ativo == this.m_nomeAtivo && pos_magic == this.m_magic_number && type == POSITION_TYPE_SELL && (sl != pos_sl || tp != pos_tp)){
                  if(!this.m_trade.PositionModify(ticket, sl, tp)) {
                     Print("[" + m_magic_number + "] - >>> ERRO MODIFICA POSICAO:" + GetLastError());
                  }
               }
               
               if(lote <= 0 && !all){
                  break;
               }
           }
         }
      }
      

      //+------------------------------------------------------------------+
      //| PrecoSano: rejeita quotes de feed corrompido (demo/pre-abertura) |
      //| Caso real 01/10/2026: bid=206330 ask=168820 (spread 37k pts) e   |
      //| ask=0 no XP-DEMO -> trailing calculou SL a 196670 com mercado a   |
      //| 187600. Sem este guard, o SL "gruda" em preco que nao existe.     |
      //+------------------------------------------------------------------+
      bool PrecoSano(string ativo = NULL, double spreadMaxPontos = 200) {
         if(ativo == NULL) ativo = this.m_nomeAtivo;
         double b = SymbolInfoDouble(ativo, SYMBOL_BID);
         double a = SymbolInfoDouble(ativo, SYMBOL_ASK);
         double p = SymbolInfoDouble(ativo, SYMBOL_POINT);
         if(b <= 0 || a <= 0)                 return false;
         if(b - a > 100)                      return false;  // inversao grande = lixo (micro-cruzamento <=25 pts e book real)
         if(p > 0 && (a - b) > spreadMaxPontos * p) return false;
         return true;
      }

      bool liquidez(int pips) {
         /*double spread = SymbolInfoDouble(this.m_nomeAtivo, SYMBOL_ASK) - SymbolInfoDouble(this.m_nomeAtivo, SYMBOL_BID);
         
         double t = this.ticket();
         double limite = pips*t;

         if(spread > limite) {
           Print("[" + m_magic_number + "] - Liquidez Baixa: Spread muito alto (", spread, " pips)");
           return false;
         }
         
         if(!liquidezVolume()){
            return false;
         }*/
         
         return true;
      }
      
      bool liquidezVolume() {
         if(this.m_volume_liquedez_periodo_media == 0 || this.m_volume_liquedez_percentual == 0) {
            return true;
         }
         
         long volumes[];
         ArraySetAsSeries(volumes, true);
         
         if(CopyTickVolume(this.m_nomeAtivo, this.m_intervalo_tempo_grafico, 1, this.m_volume_liquedez_periodo_media + 1, volumes) > 0) {
           double somaVolume = 0;
           for(int i = 1; i <= this.m_volume_liquedez_periodo_media; i++) {
               somaVolume += volumes[i];
           }
           
           double mediaVolume = somaVolume / this.m_volume_liquedez_periodo_media;
           long volumeAtual = volumes[0];
         
           if(volumeAtual < (mediaVolume * this.m_volume_liquedez_percentual)) {
               Print("[" + m_magic_number + "] - Liquidez Baixa: Volume de ticks insuficiente");
               return false;
           }
         }
         
         return true;
      }           
      
      bool hasOperationInCurrentCandle(MqlRates &candle){
         double count = 0;
         
         datetime time = candle.time;
         datetime start = time - (m_intervalo_tempo_grafico*60);    
         
         HistorySelect(start, time);
         long total = HistoryDealsTotal();
         
         for(int i = total - 1; i >= 0; i--){
            ulong ticket = HistoryDealGetTicket(i);
      
            string ativo = HistoryDealGetString(ticket, DEAL_SYMBOL);
            ulong magic = HistoryDealGetInteger(ticket, DEAL_MAGIC);
            ENUM_DEAL_ENTRY entry = (ENUM_DEAL_ENTRY)HistoryDealGetInteger(ticket, DEAL_ENTRY);
            datetime date = HistoryDealGetInteger(ticket, DEAL_TIME);
            
            MqlDateTime str;
            TimeToStruct(date, str);
            str.sec = 0;
            date = StructToTime(str);
            
            TimeToStruct(time, str);
            str.sec = 0;
            datetime now = StructToTime(str);
      
            if(ticket > 0){
               if(ativo == m_nomeAtivo && magic == m_magic_number && date == now && (entry == DEAL_ENTRY_OUT || entry == DEAL_ENTRY_IN)){
                  return true;
               }
            }
         }
         
         return false;
      }
      
      //+------------------------------------------------------------------+
      //| Função auxiliar para encontrar a 2ª sexta-feira do mês           |
      //+------------------------------------------------------------------+
      datetime ObterSegundaSexta(int ano, int mes)
      {
          MqlDateTime dt;
          dt.year = ano;
          dt.mon = mes;
          dt.day = 1;
          dt.hour = 0;
          dt.min = 0;
          dt.sec = 0;
      
          datetime t = StructToTime(dt);
          int sextasEncontradas = 0;
      
          // Loop para encontrar a segunda sexta-feira (day_of_week == 5)
          while(sextasEncontradas < 2)
          {
              TimeToStruct(t, dt);
              if(dt.day_of_week == 5) // 5 = Sexta-feira no MQL5
              {
                  sextasEncontradas++;
              }
              
              if(sextasEncontradas < 2)
                  t += 86400; // Adiciona 1 dia em segundos (24 * 60 * 60)
          }
          
          return t;
      }
      
      //+------------------------------------------------------------------+
      //| Vencimento do WIN. Fonte principal: a data REAL cadastrada pela   |
      //| corretora no contrato (SYMBOL_EXPIRATION_TIME), que ja considera  |
      //| feriados e qualquer mudanca de regra da B3. Reserva (quando a     |
      //| corretora nao informa, ex.: testador): regra B3 da quarta-feira   |
      //| mais proxima do dia 15 do mes de vencimento.                      |
      //+------------------------------------------------------------------+
      string CodigoContratoWIN(int ano, int mes)
      {
          string letra = "";
          switch(mes)
          {
              case 2:  letra = "G"; break;
              case 4:  letra = "J"; break;
              case 6:  letra = "M"; break;
              case 8:  letra = "Q"; break;
              case 10: letra = "V"; break;
              case 12: letra = "Z"; break;
          }
          return "WIN" + letra + IntegerToString(ano % 100, 2, '0');
      }

      datetime ObterVencimentoWIN(int ano, int mes)
      {
          //--- 1) data real do contrato na corretora
          string codigo = CodigoContratoWIN(ano, mes);
          bool custom = false;
          if(SymbolExist(codigo, custom))
          {
              long exp = 0;
              if(SymbolInfoInteger(codigo, SYMBOL_EXPIRATION_TIME, exp) && exp > 0)
                  return (datetime)(exp - exp % 86400);
          }

          //--- 2) reserva: quarta-feira mais proxima do dia 15
          MqlDateTime dt;
          dt.year = ano;
          dt.mon = mes;
          dt.day = 15;
          dt.hour = 0;
          dt.min = 0;
          dt.sec = 0;

          datetime dia15 = StructToTime(dt);
          TimeToStruct(dia15, dt);

          // day_of_week: 0=domingo ... 3=quarta ... 6=sabado. Desloca de -3 a +3 dias ate a quarta.
          int delta = ((3 - dt.day_of_week + 10) % 7) - 3;
          return dia15 + delta * 86400;
      }

      //--- volta N dias uteis (pula sabado e domingo)
      datetime VoltarDiasUteis(datetime data, int dias)
      {
          MqlDateTime dt;
          while(dias > 0)
          {
              data -= 86400;
              TimeToStruct(data, dt);
              if(dt.day_of_week != 0 && dt.day_of_week != 6) dias--;
          }
          return data;
      }

      //+------------------------------------------------------------------+
      //| Função para calcular o ativo WIN atual                           |
      //| Usa o contrato mais curto que ainda nao esta a menos de           |
      //| diasAntesVencimento dia(s) util(eis) do vencimento.               |
      //+------------------------------------------------------------------+
      string CalcularAtivoWIN(datetime dataRef = 0)
      {
          // Se não passar data, usa a hora atual do servidor
          if(dataRef == 0) dataRef = TimeCurrent();

          // troca para o proximo contrato pelo menos 1 dia util ANTES do vencimento
          const int diasAntesVencimento = 1;

          MqlDateTime dtRef;
          TimeToStruct(dataRef, dtRef);

          int ano = dtRef.year;
          int mes = (dtRef.mon % 2 == 0) ? dtRef.mon : dtRef.mon + 1;   // meses de vencimento sao pares
          if(mes > 12) { mes = 2; ano++; }

          // Normaliza data de referência para comparação (meia-noite)
          datetime dataComparacao = dataRef - (dataRef % 86400);

          for(int i = 0; i < 3; i++)
          {
              datetime limite = VoltarDiasUteis(ObterVencimentoWIN(ano, mes), diasAntesVencimento);
              if(dataComparacao < limite)
                  return CodigoContratoWIN(ano, mes);
              mes += 2;
              if(mes > 12) { mes = 2; ano++; }
          }
          return CodigoContratoWIN(ano, mes);
      }
      
      bool AtualizaAtivoWINGrafico(bool forca = false) {
          MqlDateTime agora;
          TimeCurrent(agora);
      
          // depois do fechamento (18:20 em diante) ja prepara o contrato do PROXIMO pregao
          bool depoisDoFechamento = (agora.hour > 18 || (agora.hour == 18 && agora.min >= 20));

          if(depoisDoFechamento || forca) {
              string ativoCorreto = CalcularAtivoWIN(depoisDoFechamento ? TimeCurrent() + 86400 : TimeCurrent());
              string ativoAtual = _Symbol;
      
              if(ativoAtual != ativoCorreto || forca) {
                  Print("[" + m_magic_number + "] - Horário de troca atingido (18:00+). Alterando de ", ativoAtual, " para ", ativoCorreto);
                  
                  if(!SymbolSelect(ativoCorreto, true)) {
                      Print("[" + m_magic_number + "] - ERRO: Ativo ", ativoCorreto, " não encontrado no Market Watch. Adicione-o manualmente.");
                      this.m_nomeAtivo = _Symbol;
                      return false;
                  }                  
                  
                  if(!ChartSetSymbolPeriod(0, ativoCorreto, this.m_intervalo_tempo_grafico)) {
                        this.m_nomeAtivo = _Symbol;
                        Print("[" + m_magic_number + "] - Erro ao mudar ativo: ", GetLastError());
                        return false;
                  }
              }

              this.m_nomeAtivo = ativoCorreto;
              return true;
          }
          
          this.m_nomeAtivo = _Symbol;
          return false;
      }
};
          MqlDateTime agora;
          TimeCurrent(agora);
      
          // depois do fechamento (18:20 em diante) ja prepara o contrato do PROXIMO pregao
          bool depoisDoFechamento = (agora.hour > 18 || (agora.hour == 18 && agora.min >= 20));

          if(depoisDoFechamento || forca) {
              string ativoCorreto = CalcularAtivoWIN(depoisDoFechamento ? TimeCurrent() + 86400 : TimeCurrent());
              string ativoAtual = _Symbol;
      
              if(ativoAtual != ativoCorreto || forca) {
                  Print("[" + m_magic_number + "] - Horário de troca atingido (18:00+). Alterando de ", ativoAtual, " para ", ativoCorreto);
                  
                  if(!SymbolSelect(ativoCorreto, true)) {
                      Print("[" + m_magic_number + "] - ERRO: Ativo ", ativoCorreto, " não encontrado no Market Watch. Adicione-o manualmente.");
                      this.m_nomeAtivo = _Symbol;
                      return false;
                  }                  
                  
                  if(!ChartSetSymbolPeriod(0, ativoCorreto, this.m_intervalo_tempo_grafico)) {
                        this.m_nomeAtivo = _Symbol;
                        Print("[" + m_magic_number + "] - Erro ao mudar ativo: ", GetLastError());
                        return false;
                  }
              }

              this.m_nomeAtivo = ativoCorreto;
              return true;
          }
          
          this.m_nomeAtivo = _Symbol;
          return false;
      }
};