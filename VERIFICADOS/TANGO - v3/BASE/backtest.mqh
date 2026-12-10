//+------------------------------------------------------------------+
//|                                                    CBacktest.mqh |
//+------------------------------------------------------------------+
#include <Arrays\ArrayDouble.mqh>
#include <Arrays\ArrayObj.mqh>
#include <Arrays\ArrayInt.mqh>
#include "./types.mqh"

//+------------------------------------------------------------------+
//| Classe tradeOperation: réplica exata da classe Python            |
//+------------------------------------------------------------------+
class tradeOperation : public CObject
{
public:
   long              id;
   ENUM_ORDER_TYPE   type;
   double            volume;
   double            price;
   double            sl;
   double            tp;
   datetime          time;
   string            symbol;
   double            profit;
   double            total;
   ENUM_TYPE_ORDER   order;
};

//+------------------------------------------------------------------+
//| Classe backtest: réplica exata da classe Python                  |
//+------------------------------------------------------------------+
class CBacktest
{
private:   
   datetime          __day;
   double            __toCurrency;
   long              m_id_counter; // Única variável interna para controle
   int               __last_index_profit;

   //--- Métodos privados com nomes idênticos ao Python
   void              __executeOrders(const MqlRates &candle, double buy, double sell);
   void              __executeOrder(CArrayInt &operationRemove, int index, tradeOperation &operation, datetime time);
   void              __executeClosePositions(const MqlRates &candle, double buy, double sell);
   void              __executePosition(CArrayInt &operationRemove, int index, tradeOperation &request, double price, datetime t, tradeOperation &operationProfit);
   double            normaliza(double valor);
   double            ticket(string ativo = NULL);

   int               m_prejuizo_indice;

public:
   CArrayObj*        __orders;
   CArrayObj*        __positions;
   
   double            __balance;
   double            __up;
   double            __operationFlag;
   
   string            m_nomeAtivo;
   int               __graph_period;
   int               __fake_order;
   double            currentProfit;
                     CBacktest(double toCurrency = 1.0, double balance = 1000);
                    ~CBacktest();
   void              CancelAllOrders();
   void              CancelAllBuyOrders();
   void              CancelAllSellOrders();
   void              CloseAllPositions(datetime time, double buy, double sell);
   double            m_prejuizo;
   double            drowdown;
   double            upper;
   int               consecutives_loss;
   int               consecutives_gains;
   int               loss;
   int               gains;

   void              config(string nomeAtivo, int fake_order, int graph_period = 1, double toCurrency = 1.0, double balance = 1000);
   double            Positions();
   double            BuyPosition();
   double            SellPosition();
   void              Reset(double toCurrency = 1.0, double balance = 1000);
   //--- Métodos públicos
   void              onTick(const MqlRates &candle, double buy, double sell);
   //--- Métodos para interagir com o backtester (a serem criados)
   void              ModifyPositions(datetime time, ENUM_ORDER_TYPE type, double volume, double sl=0, double tp=0);
   tradeOperation    OrderSend(datetime time, ENUM_ORDER_TYPE type, ENUM_TYPE_ORDER order_type, double volume, double price=0, double sl=0, double tp=0);
};

//--- Implementação dos Métodos ---

void CBacktest::config(string nomeAtivo, int fake_order, int graph_period = 1, double toCurrency = 1.0, double balance = 1000){
   currentProfit = balance;
   __fake_order = fake_order;
   m_nomeAtivo = nomeAtivo;
   
   __balance = balance;
   __up = -999999999999;   
   __operationFlag = -999999999999;
   
   __toCurrency = toCurrency;
   __graph_period = graph_period;
}

CBacktest::CBacktest(double toCurrency = 1.0, double balance = 1000)
{
   __orders = new CArrayObj();
   __positions = new CArrayObj();
   
   __toCurrency = 1;
   __graph_period = 1;
   drowdown = 0;
   upper = 0;

   __balance = balance;
   __up = -999999999999;
   __operationFlag = -999999999999;
   
   // Garante que os objetos sejam deletados ao serem removidos das listas
   __orders.FreeMode(true);
   __positions.FreeMode(true);
   
   currentProfit = balance;

   __last_index_profit = 0;
   m_prejuizo_indice = -1;
   
   consecutives_loss = 0;
   consecutives_gains = 0;
   loss = 0;
   gains = 0;   
   
   datetime time = TimeCurrent();
   
   MqlDateTime str;
   TimeToStruct(time, str);
   str.hour = 0;
   str.min = 0;
   str.sec = 0;
   datetime today = StructToTime(str);
   
   __day = today;

   __toCurrency = toCurrency;
   m_id_counter = 0;
}

void CBacktest::Reset(double toCurrency = 1.0, double balance = 1000)
{
   for(int i = 0; i < __orders.Total(); i++)
   {
      tradeOperation *item = __orders.At(i);
      __orders.Detach(i);
      delete item;
      item = NULL;
   }

   __orders.Clear();
   delete __orders;
   __orders = NULL;

   for(int i = 0; i < __positions.Total(); i++)
   {
      tradeOperation *item = __orders.At(i);
      __positions.Detach(i);
      delete item;
      item = NULL;
   }

   __positions.Clear();
   delete __positions;
   __positions = NULL;

   __orders = new CArrayObj();
   __positions = new CArrayObj();
   
   // Garante que os objetos sejam deletados ao serem removidos das listas
   __orders.FreeMode(true);
   __positions.FreeMode(true);
   drowdown = 0;
   upper = 0;
   
   currentProfit = balance;

   __balance = balance;
   __up = -999999999999;
   __operationFlag = -999999999999;
   
   __last_index_profit = 0;
   m_prejuizo_indice = -1;

   consecutives_loss = 0;
   consecutives_gains = 0;
   loss = 0;
   gains = 0;
   
   datetime time = TimeCurrent();
   
   MqlDateTime str;
   TimeToStruct(time, str);
   str.hour = 0;
   str.min = 0;
   str.sec = 0;
   datetime today = StructToTime(str);
   
   __day = today;

   __toCurrency = toCurrency;
   m_id_counter = 0;
}

CBacktest::~CBacktest()
{
   if(CheckPointer(__orders) == POINTER_DYNAMIC)
      delete __orders;
   if(CheckPointer(__positions) == POINTER_DYNAMIC)
      delete __positions;
      
   __orders = NULL;
   __positions = NULL;
}

void CBacktest::onTick(const MqlRates &candle, double buy, double sell)
{
   __executeOrders(candle, buy, sell);
   __executeClosePositions(candle, buy, sell);
}

void CBacktest::__executeOrders(const MqlRates &candle, double buy, double sell)
{
   CArrayInt* operationRemove = new CArrayInt();
   tradeOperation* profit = new tradeOperation();
   profit.price = 0;
   
   datetime time = candle.time;
   double high_price = candle.high;
   double low_price = candle.low;
   double price_open = candle.open;
   double price_close = candle.close;

   if((candle.open == candle.close) || (candle.high == candle.low)){
      operationRemove.Clear();
      delete operationRemove;
      operationRemove = NULL;
      delete profit;
      profit = NULL;
      return;
   }

   for(int i = 0; i < __orders.Total(); i++)
   {
      tradeOperation *operation = __orders.At(i);
      
      if(operation == NULL) {
         if(i==0){
            __orders.Clear();
         }
         break;
      }

      if(__fake_order == 0) {
      
         if(normaliza(operation.price) != operation.price) {
            operationRemove.Add(i);
         } else if(operation.order == ORDER_LIMIT) {
            if(operation.type == ORDER_TYPE_BUY ? operation.price >= sell : operation.price <= buy) {
               __executeOrder(operationRemove, i, operation, time);
            }
         } else if(operation.order == ORDER_CLOSE) {
            __executeOrder(operationRemove, i, operation, time);
         }      
      
      }
   }
   
   for(int i = 0; i < operationRemove.Total(); i++)
   {
      int index = operationRemove.At(i);
      if(index < 0) {
         break;
      }
      tradeOperation* item = __orders.At(index);
      __orders.Detach(index);
      delete item;
      item = NULL;
   }
   operationRemove.Clear();
   delete operationRemove;
   operationRemove = NULL;   

   if(profit.price != 0)
   {
      if(profit.price>0){
         gains++;
         consecutives_gains++;
         consecutives_loss = 0;
         upper += (profit.price * __toCurrency);
      } else if (profit.price<0){
         loss++;
         consecutives_gains = 0;
         consecutives_loss++;
         drowdown -= (profit.price * __toCurrency);
      }   
      
      __balance += profit.price * __toCurrency;
      __up = __balance > __up ? __balance : __up;
   }
   
   delete profit;
   profit = NULL;
}

double CBacktest::normaliza(double valor) {
   valor = NormalizeDouble(valor, _Digits);
   double ticket = this.ticket();
   double diff = NormalizeDouble(MathMod(valor, ticket), _Digits);
   if(diff < ticket) {
      valor = valor - diff;
   }
   return NormalizeDouble(valor, _Digits);
}

double CBacktest::ticket(string ativo = NULL){
    if(ativo == NULL) ativo = this.m_nomeAtivo;
    
    double tickSize = SymbolInfoDouble(ativo, SYMBOL_TRADE_TICK_SIZE);
    
    if(tickSize <= 0)
    {
        Print("Erro ao obter tick size para ", ativo);
        return 0;
    }
    
    return tickSize;
}

void CBacktest::__executeOrder(CArrayInt &operationRemove, int index, tradeOperation &operation, datetime time)
{

   tradeOperation *cpy = new tradeOperation();
   cpy.price = operation.price;
   cpy.time = time;
   cpy.sl = operation.sl;
   cpy.tp = operation.tp;
   cpy.volume = operation.volume;
   
   operationRemove.Add(index);

   cpy.type = operation.type == ORDER_TYPE_BUY ? ORDER_TYPE_SELL : ORDER_TYPE_BUY;
   __positions.Add(cpy);
}

void CBacktest::__executeClosePositions(const MqlRates &candle, double buy, double sell)
{
   CArrayInt* operationRemove = new CArrayInt();
   tradeOperation* profit = new tradeOperation();
   profit.price = 0;
   
   datetime time = candle.time;
   double high_price = candle.high;
   double low_price = candle.low;
   double open_price = candle.open;
   
   if((candle.open == candle.close) || (candle.high == candle.low)){
      operationRemove.Clear();
      delete operationRemove;
      operationRemove = NULL;
      delete profit;
      profit = NULL;
      return;
   }

   for(int i = 0; i < __positions.Total(); i++)
   {
      tradeOperation *operation = __positions.At(i);

      if(operation == NULL) {
         if(i==0){
            __positions.Clear();
         }         
         break;
      }

      if(operation.time<=time)
      {
         if(operation.sl > 0)
         {
            if(normaliza(operation.sl) != operation.sl) {
               operationRemove.Add(i);
            } else if(operation.type == ORDER_TYPE_BUY && operation.sl <= sell) {
               __executePosition(operationRemove, i, operation, operation.sl, time, profit);
               continue;
            } else if(operation.type == ORDER_TYPE_SELL && operation.sl >= buy) {
               __executePosition(operationRemove, i, operation, operation.sl, time, profit);
               continue;
            }
         }
         
         if(operation.tp > 0)
         {
            if(normaliza(operation.tp) != operation.tp) {
               operationRemove.Add(i);
            } else if(operation.type == ORDER_TYPE_BUY && operation.tp >= sell) {
               __executePosition(operationRemove, i, operation, operation.tp, time, profit);
               continue;
            } else if(operation.type == ORDER_TYPE_SELL && operation.tp <= buy) {
               __executePosition(operationRemove, i, operation, operation.tp, time, profit);
               continue;
            }
         }
      }
   }
   
   for(int i = 0; i < operationRemove.Total(); i++)
   {
      int index = operationRemove.At(i);
      if(index < 0) {
         break;
      }
      tradeOperation *item = __positions.At(index);
      __positions.Detach(index);
      delete item;
      item = NULL;
   }
   operationRemove.Clear();
   delete operationRemove;
   operationRemove = NULL;

   if(profit.price != 0)
   {
      if(profit.price>0){
         gains++;
         consecutives_gains++;
         consecutives_loss = 0;
         upper += (profit.price * __toCurrency);
      } else if (profit.price<0){
         loss++;
         consecutives_gains = 0;
         consecutives_loss++;
         drowdown -= (profit.price * __toCurrency);
      }   
      
      __balance += profit.price * __toCurrency;
      __up = __balance > __up ? __balance : __up;      
   }
   
   delete profit;
}

void CBacktest::__executePosition(CArrayInt &operationRemove, int index, tradeOperation &request, double price, datetime t, tradeOperation &operationProfit)
{
   for(int i = __positions.Total() - 1; i >= 0; i--)
   {
      tradeOperation *position = __positions.At(i);
      
      if(position == NULL) {
         operationRemove.Add(index);
         break;
      }
      
      if(position.volume <= request.volume)
      {
         double pDiff = (request.type == ORDER_TYPE_BUY) ? (request.price - price) * position.volume : (price - request.price) * position.volume;
         operationProfit.price += pDiff;
         request.volume -= position.volume;
         operationRemove.Add(index);
      }
      else
      {
         double pDiff = (request.type == ORDER_TYPE_BUY) ? (request.price - price) * position.volume : (price - request.price) * position.volume;
         operationProfit.price += pDiff;
         position.volume -= request.volume;
         request.volume = 0;
         operationRemove.Add(index);
      }
   }
}

// Interface pública para seu EA usar
tradeOperation CBacktest::OrderSend(datetime time, ENUM_ORDER_TYPE type, ENUM_TYPE_ORDER order_type, double volume, double price=0, double sl=0, double tp=0)
{
   tradeOperation *order = new tradeOperation();
   order.id = ++m_id_counter;
   order.type = type;
   order.volume = volume;
   order.price = price;
   order.sl = sl;
   order.tp = tp;
   order.order = order_type;
   order.time = time;
   
   __orders.Add(order);
   return order;
}

void CBacktest::ModifyPositions(datetime time, ENUM_ORDER_TYPE type, double volume, double sl=0, double tp=0){

   double v = 0;
   
   for(int i=0; i < this.__positions.Total(); i++){
      tradeOperation *operation = this.__positions.At(i);
      if(operation != NULL){
         if(operation.type == type) {
            v += operation.volume;
            operation.sl = sl;
            operation.tp = tp;
            operation.time = time;
         } 
         
         if(v>=volume){
            break;
         }
      } else {
         break;
      }
   }

}

void CBacktest::CancelAllOrders(){
   this.__orders.Clear();
}

void CBacktest::CancelAllBuyOrders(){
   for(int i=0; i<this.__orders.Total(); i++){
      tradeOperation *operation = this.__orders.At(i);
      if(operation != NULL) {
         if(operation.type == ORDER_TYPE_BUY) {
            this.__orders.Detach(i);
         }      
      } else {
         break;
      }
   }
}

void CBacktest::CancelAllSellOrders(){
   for(int i=0; i<this.__orders.Total(); i++){
      tradeOperation *operation = this.__orders.At(i);
      if(operation != NULL) {
         if(operation.type == ORDER_TYPE_SELL) {
            this.__orders.Detach(i);
         }      
      } else {
         break;
      }
   }
}

double CBacktest::Positions(){
   double volume = 0;
   
   for(int i=0; i<this.__positions.Total(); i++){
      tradeOperation *operation = this.__positions.At(i);
      if(operation != NULL) {
         volume += operation.volume;      
      } else {
         break;
      }      
   }
   
   return volume;
}

double CBacktest::BuyPosition(){
   double volume = 0;
   
   for(int i=0; i<this.__positions.Total(); i++){
      tradeOperation *operation = this.__positions.At(i);
      if(operation != NULL) {
         if(operation.type == ORDER_TYPE_BUY){
            volume += operation.volume;
         }
      } else {
         break;
      }
   }
   
   return volume;
}

double CBacktest::SellPosition(){
   double volume = 0;
   
   for(int i=0; i<this.__positions.Total(); i++){
      tradeOperation *operation = this.__positions.At(i);
      if(operation != NULL) {
         if(operation.type == ORDER_TYPE_SELL){
            volume += operation.volume;
         }
      } else {
         break;
      }
   }
   
   return volume;
}

void CBacktest::CloseAllPositions(datetime time, double buy, double sell){
   double vbuy = BuyPosition();
   double vsell = SellPosition();
   
   if(vbuy > 0){
      this.OrderSend(time, ORDER_TYPE_BUY, ORDER_CLOSE, vbuy, sell, sell, sell);   
   }
   
   if(vsell > 0){
      this.OrderSend(time, ORDER_TYPE_SELL, ORDER_CLOSE, vsell, buy, buy, buy);   
   }
}