#include "./types.mqh"
#include <Arrays\ArrayObj.mqh>
#include <Trade/SymbolInfo.mqh>
#include "./../../INCLUDES/CDATA.mqh";

class Painel
{
private:

   datetime historico;

public:

     IBaseBot *bot;
     string infos[8];
     string ultimoHit;
     bool primeiroHit;
     int delta_x;
     int delta_y;
     int x_size;
     int line_size;
     int y_size;

     datetime m_last;
     double lucroTotal;
     double prejuizoTotal;     
     double lucroTotal_historico;
     double prejuizoTotal_historico;

     int totalGanhosConsecutivo;
     int totalPerdasConsecutivo;
     int totalGanhosConsecutivoHistorico;
     int totalPerdasConsecutivoHistorico;
          
     double operations;
     double operationsHistorico;     
     
     double contratos;
     double contratosHistorico;

     double max;
     double drowdownDia;
     double drowdownHistorico;
     double drowdown;
     double upperDia;
     double upperHistorico;
     double upper;
     
     bool m_backtest;

     bool init(IBaseBot *_bot, bool _backtest = false){
     
         this.m_backtest = _backtest;
     
         this.infos[0] = "MN";
         this.infos[1] = "Ativo";
         this.infos[2] = "--------------";
         this.infos[3] = "Ganhos";
         this.infos[4] = "Perdas";
         this.infos[5] = "Sal. Dia";
         this.infos[6] = "Saldo";
         this.infos[7] = "Contratos";      
                
         this.bot = _bot;
         this.delta_x = 20;
         this.delta_y = 20;
         this.x_size = 250;
         this.line_size = 15;
         this.y_size = (line_size*(ArraySize(infos)))+10;
         
         this.lucroTotal = 0;
         this.prejuizoTotal = 0;
         this.lucroTotal_historico = 0;
         this.prejuizoTotal_historico = 0;
         
         this.operations = 0;
         this.operationsHistorico = 0;
         
         this.contratos = 0;
         this.contratosHistorico = 0;

         this.historico = 0;
         
         this.max = 0;
         this.drowdownDia = 0;
         this.drowdownHistorico = 0;
         this.drowdown = 0;
         this.upperDia = 0;
         this.upperHistorico = 0;
         this.upper = 0;

         this.totalGanhosConsecutivo = 0;
         this.totalPerdasConsecutivo = 0;
         this.totalGanhosConsecutivoHistorico = 0;
         this.totalPerdasConsecutivoHistorico = 0;

         if(!m_backtest) {         
            this.criaPainel();
         }
         
         bool real = !MQLInfoInteger(MQL_TESTER);
         
         this.tick(!m_backtest || real ? 0 : TimeCurrent());
         
         m_last = 0;
         
         return true;
     }
     
     void criaPainel() {
          // Limpeza garantida antes da criação
          ObjectDelete(0, "Background");
          ObjectDelete(0, "Símbolo");
          ObjectDelete(0, "SímboloValor");
     
          // Background
          if(!ObjectCreate(0, "Background", OBJ_RECTANGLE_LABEL, 0, 0, 0)) {
              // Se falhar porque já existe, apenas avisamos e continuamos
              if(GetLastError() != 5004) return;
          }
         
         ObjectSetInteger(0, "Background", OBJPROP_CORNER, CORNER_LEFT_LOWER);
         ObjectSetInteger(0, "Background", OBJPROP_XDISTANCE, delta_x);
         ObjectSetInteger(0, "Background", OBJPROP_YDISTANCE, y_size + delta_y);
         ObjectSetInteger(0, "Background", OBJPROP_XSIZE, x_size);
         ObjectSetInteger(0, "Background", OBJPROP_YSIZE, y_size);
         
         ObjectSetInteger(0, "Background", OBJPROP_BGCOLOR, clrLightSteelBlue);
         ObjectSetInteger(0, "Background", OBJPROP_BORDER_TYPE, BORDER_SUNKEN);
         ObjectSetInteger(0, "Background", OBJPROP_BORDER_COLOR, clrBlack);
         ObjectSetInteger(0, "Background", OBJPROP_ZORDER,1);
         
         // Criar campos
         for(int i=0; i<ArraySize(infos); i++){
            ObjectDelete(0, infos[i]); // Deleta antes de criar para evitar erro
            if(!ObjectCreate(0, infos[i], OBJ_LABEL, 0, 0, 0))
              return;
               
            ObjectSetInteger(0, infos[i], OBJPROP_ANCHOR, ANCHOR_LEFT_UPPER);
            ObjectSetInteger(0, infos[i], OBJPROP_CORNER, CORNER_LEFT_LOWER);
            ObjectSetInteger(0, infos[i], OBJPROP_XDISTANCE, delta_x + 5);
            ObjectSetInteger(0, infos[i], OBJPROP_YDISTANCE, delta_y - 5 + y_size - i*line_size);
            
            ObjectSetInteger(0, infos[i], OBJPROP_COLOR, clrBlack);
            ObjectSetInteger(0, infos[i], OBJPROP_FONTSIZE, 8);
            ObjectSetString(0, infos[i], OBJPROP_TEXT, infos[i]);
         }
           
         for(int i=0; i<ArraySize(infos); i++){
            string name = infos[i] + "Valor";
            ObjectDelete(0, name); // Deleta antes de criar
            if(!ObjectCreate(0, name, OBJ_LABEL, 0, 0, 0))
               return;
               
            ObjectSetInteger(0, name, OBJPROP_ANCHOR, ANCHOR_RIGHT_UPPER);
            ObjectSetInteger(0, name, OBJPROP_CORNER, CORNER_LEFT_LOWER);
            ObjectSetInteger(0, name, OBJPROP_XDISTANCE, delta_x + x_size - 5);
            ObjectSetInteger(0, name, OBJPROP_YDISTANCE, delta_y - 5 + y_size - i*line_size);
            
            ObjectSetInteger(0, name, OBJPROP_COLOR, clrBlack);
            ObjectSetInteger(0, name, OBJPROP_FONTSIZE, 8);
            ObjectSetString(0, name, OBJPROP_TEXT, "-");
         }
         
         ChartRedraw();     
      }
      
      bool primeiroCandleDoDia() {
         datetime tempos[];
         CopyTime(_Symbol, this.bot.intervaloTempoGrafico(), 0, 2, tempos);
         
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
     
      void AtualizaEstatisticas()
      {
         CArrayObj* deals = new CArrayObj();
      
         if(this.m_last != historico) {
            this.drowdownHistorico += this.drowdownDia;
            this.upperHistorico += this.upperDia;
            this.lucroTotal_historico += lucroTotal;
            this.prejuizoTotal_historico += prejuizoTotal;
            this.contratosHistorico += contratos;
            this.totalGanhosConsecutivoHistorico += this.totalGanhosConsecutivo;
            this.totalPerdasConsecutivoHistorico += this.totalPerdasConsecutivo;
            this.operationsHistorico += this.operations;
            this.historico = this.m_last;
         }
         
         this.totalGanhosConsecutivo = 0;
         this.totalPerdasConsecutivo = 0;
         this.drowdownDia = 0;
         this.upperDia = 0;
         this.lucroTotal = 0;
         this.prejuizoTotal = 0;
         this.contratos = 0;
         this.operations = 0;
      
         string ativo = bot.retornaAtivo();
         
         MqlDateTime data;
         TimeToStruct(TimeCurrent(), data);
         
         data.hour = 0;
         data.min = 0;
         data.sec = 0;
         
         datetime hoje = StructToTime(data);
      
         if(m_last == 0) {
            m_last = hoje;
         }
      
         if (!HistorySelect(this.m_last, TimeCurrent())) {
            return;
         }

         int total = HistoryDealsTotal();
         
         for(int i = 0; i < total; i++) {
            ulong ticket = HistoryDealGetTicket(i);
            
            ENUM_DEAL_ENTRY entry = (ENUM_DEAL_ENTRY)HistoryDealGetInteger(ticket, DEAL_ENTRY);
            string ativo = HistoryDealGetString(ticket, DEAL_SYMBOL);
            ENUM_DEAL_TYPE type = (ENUM_DEAL_TYPE)HistoryDealGetInteger(ticket, DEAL_TYPE);
            datetime data = HistoryDealGetInteger(ticket, DEAL_TIME);
            double preco = HistoryDealGetDouble(ticket, DEAL_PRICE);
            ulong posId = (ulong)HistoryDealGetInteger(ticket, DEAL_POSITION_ID);
            ulong mn = (ulong)HistoryDealGetInteger(ticket, DEAL_MAGIC);         
         
            if(entry == DEAL_ENTRY_IN) {
               continue;
            }
         
            if(bot.nomeAtivo() != ativo || bot.magic_number() != mn){
               continue;
            }
            
            CNegocios *h = new CNegocios();
            h.data = data;
            h.posicao_id = posId;
            h.preco = preco;
            deals.Add(h);
         }
         
         
         if (!HistorySelect(this.m_last, TimeCurrent())) {
            return;
         }

         total = HistoryDealsTotal();
         
         for(int i = 0; i < total; i++) {            
            ulong ticket = HistoryDealGetTicket(i);
            
            ENUM_DEAL_ENTRY entry = (ENUM_DEAL_ENTRY)HistoryDealGetInteger(ticket, DEAL_ENTRY);
            string ativo = HistoryDealGetString(ticket, DEAL_SYMBOL);
            ENUM_DEAL_TYPE type = (ENUM_DEAL_TYPE)HistoryDealGetInteger(ticket, DEAL_TYPE);
            double lucro = HistoryDealGetDouble(ticket, DEAL_PROFIT);
            datetime data = HistoryDealGetInteger(ticket, DEAL_TIME);
            double volume = HistoryDealGetDouble(ticket, DEAL_VOLUME);
            double preco = HistoryDealGetDouble(ticket, DEAL_PRICE);
            ulong posId = (ulong)HistoryDealGetInteger(ticket, DEAL_POSITION_ID);
            ulong mn = (ulong)HistoryDealGetInteger(ticket, DEAL_MAGIC);
            
            if(entry != DEAL_ENTRY_OUT) {
               continue;
            }            
            
            ulong magic = (ulong)HistoryDealGetInteger(ticket, DEAL_MAGIC);
            
            if(magic == 0){
               magic = GetMagicNumberByDealTicket(ticket);
            }
            
            if(bot.nomeAtivo() != ativo || bot.magic_number() != mn){
               continue;
            }

            if(lucro == 0){
               continue;
            }
            
            this.operations++;

            datetime d = 0;
      
            if(lucro > 0)
            {
               this.upperDia += lucro;

               this.lucroTotal += lucro;

               if(this.m_last < data) {
                  this.totalGanhosConsecutivo++;
                  this.totalPerdasConsecutivoHistorico = 0;

                  int t = deals.Total();
                  for(int i=0; i<t; i++) {
                     CNegocios *n = deals.At(i);
                     if(n != NULL && n.posicao_id == posId) {
                        d = n.data;
                        this.m_last = d;
                        break;
                     }
                  }
                  
                  this.totalPerdasConsecutivo = 0;
               }
               
            } else if(lucro < 0) {

               this.drowdownDia += lucro;

               this.prejuizoTotal += lucro;

               if(this.m_last < data) {
                  this.totalPerdasConsecutivo++;
                  this.totalGanhosConsecutivoHistorico = 0;

                  int t = deals.Total();
                  for(int i=0; i<t; i++) {
                     CNegocios *n = deals.At(i);
                     if(n != NULL && n.posicao_id == posId) {
                        d = n.data;
                        this.m_last = d;
                        break;
                     }
                  }
                
                  this.totalGanhosConsecutivo = 0;
               }
            }
            
            this.contratos += volume;
         }
         
         double balance = this.lucroTotal + this.lucroTotal_historico + this.prejuizoTotal + this.prejuizoTotal_historico;
         this.max = this.max > balance ? this.max : balance;
         this.drowdown = this.drowdownDia + this.drowdownHistorico;
         this.upper = this.upperDia + this.upperHistorico;
         
         if(CheckPointer(deals) == POINTER_DYNAMIC) {
            int total = deals.Total();
            
            for(int i=0; i<total; i++) {
               deals.Delete(i);
               if(deals.Total() == 0) {
                  deals.Clear();
               }
            }          
          
            delete deals;
            deals = NULL;
         }         
      }      
     
      ulong GetMagicNumberByDealTicket(ulong deal_ticket) {
         ulong order_ticket = HistoryDealGetInteger(deal_ticket, DEAL_ORDER);
         if(order_ticket > 0)
         {
            if(HistoryOrderSelect(order_ticket))
            {
               return HistoryOrderGetInteger(order_ticket, ORDER_MAGIC);
            }
         }
         return 0;
     }          
     
     void deInit(){
         for(int i=0; i<ArraySize(infos); i++)
           ObjectDelete(0, infos[i]);
         for(int i=0; i<ArraySize(infos); i++)
           ObjectDelete(0, infos[i]+"Valor");
           
        ObjectDelete(0, "Símbolo");
        ObjectDelete(0, "SímboloValor");
     }
     
     void tick(datetime atual){
         if(CheckPointer(this.bot) == POINTER_INVALID) return;     
     
         this.AtualizaEstatisticas();

         if(m_backtest) {
            return;
         }
         
         ObjectDelete(0, "Símbolo");
         ObjectDelete(0, "SímboloValor");         
         
         ObjectSetInteger(0, infos[0] + "Valor", OBJPROP_COLOR, clrBlue);
         ObjectSetString(0, infos[0] + "Valor", OBJPROP_TEXT, this.bot.retornaMagic());

         ObjectSetInteger(0, infos[1] + "Valor", OBJPROP_COLOR, clrBlack);
         ObjectSetString(0, infos[1] + "Valor", OBJPROP_TEXT, this.bot.retornaAtivo());

         ObjectSetInteger(0, infos[2] + "Valor", OBJPROP_COLOR, clrBlack);
         ObjectSetString(0, infos[2] + "Valor", OBJPROP_TEXT, "------");

         ObjectSetInteger(0, infos[3] + "Valor", OBJPROP_COLOR, (this.lucroTotal_historico + this.lucroTotal == 0 ? clrBlack : this.lucroTotal_historico + this.lucroTotal > 0 ? clrGreen : clrRed));
         ObjectSetString(0, infos[3] + "Valor", OBJPROP_TEXT, StringFormat("R$ %.2f", this.lucroTotal_historico + this.lucroTotal));

         ObjectSetInteger(0, infos[4] + "Valor", OBJPROP_COLOR, this.prejuizoTotal_historico + this.prejuizoTotal == 0 ? clrBlack : this.prejuizoTotal_historico + this.prejuizoTotal > 0 ? clrGreen : clrRed);
         ObjectSetString(0, infos[4] + "Valor", OBJPROP_TEXT, StringFormat("R$ %.2f", this.prejuizoTotal_historico + this.prejuizoTotal));

         ObjectSetInteger(0, infos[5] + "Valor", OBJPROP_COLOR, this.lucroTotal + this.prejuizoTotal == 0 ? clrBlack : this.lucroTotal + this.prejuizoTotal > 0 ? clrGreen : clrRed);
         ObjectSetString(0, infos[5] + "Valor", OBJPROP_TEXT, StringFormat("R$ %.2f", this.lucroTotal + this.prejuizoTotal));

         ObjectSetInteger(0, infos[6] + "Valor", OBJPROP_COLOR, (this.lucroTotal + this.lucroTotal_historico + this.prejuizoTotal + this.prejuizoTotal_historico == 0 ? clrBlack : this.lucroTotal + this.lucroTotal_historico + this.prejuizoTotal + this.prejuizoTotal_historico > 0 ? clrGreen : clrRed));
         ObjectSetString(0, infos[6] + "Valor", OBJPROP_TEXT, StringFormat("R$ %.2f", this.lucroTotal + this.lucroTotal_historico + this.prejuizoTotal + this.prejuizoTotal_historico));

         ObjectSetInteger(0, infos[7] + "Valor", OBJPROP_COLOR, clrBlack);
         ObjectSetString(0, infos[7] + "Valor", OBJPROP_TEXT, StringFormat("%.0f", this.contratos + this.contratosHistorico));
     }
};