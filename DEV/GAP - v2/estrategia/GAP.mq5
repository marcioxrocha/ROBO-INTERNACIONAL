//+------------------------------------------------------------------+
//|                                                            GAP.mq5|
//|        Conversao literal de "ESTRATEGIA 1 - gap" (Nelogica Profit)|
//|                                                                  |
//|  Regras do original:                                              |
//|    - gap = |opend(0) - closed(1)|  (abertura do dia x fechamento  |
//|      do dia anterior, no diario)                                  |
//|    - 4 entradas por gap, com janelas de horario na manha          |
//|    - grade: entrada + reforco 160 abaixo, TP/SL sobre o preco     |
//|      medio da posicao                                             |
//|    - fecha tudo as 11:57                                          |
//|                                                                  |
//|  ATENCAO: os offsets (250, 550, 320, ...) sao "pontos" do WIN e   |
//|  sao comparados DIRETO contra a diferenca de precos do simbolo,   |
//|  exatamente como nos ports anteriores desta estrategia. O OnInit  |
//|  imprime digits/point do simbolo para conferencia.                |
//+------------------------------------------------------------------+
#property copyright "ROBOS"
#property version   "02.2026.10.03"
#property strict

#include <Trade/Trade.mqh>

//=============================================================================
input group "--- Dados do bot ---"
//=============================================================================
input ENUM_TIMEFRAMES  intervalo_tempo_grafico = PERIOD_M2;
input double           qtd                      = 1;      // contratos por ordem
input ulong            magic_number             = 16024;

//=============================================================================
input group "--- Indicadores ---"
//=============================================================================
input int    media1       = 37;   // media(37, close)
input int    media2       = 80;   // media(80, close)
input int    rsi_periodo1 = 13;   // rsi(13,0)
input int    rsi_periodo2 = 9;    // rsi(9,0)
input double rsi_nivel1   = 58;   // entrada 1: rsi(13) > 58
input double rsi_nivel2   = 41;   // entrada 2: rsi(13) < 41
input double rsi_nivel3   = 66;   // entrada 4: rsi(9)  > 66

//=============================================================================
input group "--- Limiares de gap (pontos) ---"
//=============================================================================
input double entrada1_valor1 = 250;   // abs(gap) > 250
input double entrada1_valor2 = 550;   // abs(gap) < 550
input double entrada2_valor  = 550;   // abs(gap) > 550
input double entrada3_valor  = 310;   // abs(gap) < 310
input double entrada4_valor  = 325;   // abs(gap) > 325

//=============================================================================
input group "--- Offsets de entrada (pontos) ---"
//=============================================================================
input double entrada1 = 60;    // venda 1 (barra de baixa): close + 60
input double entrada2 = 30;    // venda 2 (barra de alta): close + 30
input double entrada3 = 30;    // compra 1:                 close - 30
input double entrada4 = 60;    // compra 2 (barra de baixa): close - 60
input double entrada5 = 20;    // compra 3 (barra de alta):  close - 20
input double entrada6 = 40;    // venda 3 (barra de baixa):  close + 40
input double entrada7 = 20;    // venda 4 (barra de alta):   close + 20
input double entrada8 = 160;   // reforco da compra:         media - 160

//=============================================================================
input group "--- Offsets de saida (pontos) ---"
//=============================================================================
input double saida1 = 320;   // TP com 1 contrato comprado
input double saida2 = 280;   // SL com 2 contratos comprados
input double saida3 = 320;   // TP com 2 contratos comprados
input double saida4 = 770;   // SL com 1 contrato vendido
input double saida5 = 320;   // TP com 1 contrato vendido

//=============================================================================
input group "--- Horarios (HHMM, hora do servidor) ---"
//=============================================================================
input int termino_entrada1 = 920;    // time < 0920
input int termino_entrada2 = 1030;   // time < 1030
input int termino_entrada3 = 1030;   // time < 1030
input int termino_entrada4 = 930;    // time < 0930
input int termino          = 1157;   // time > 1157 -> closeposition

//=============================================================================
//--- estado interno
//=============================================================================
CTrade   trade;
int      hMedia1 = INVALID_HANDLE;
int      hMedia2 = INVALID_HANDLE;
int      hRsi13  = INVALID_HANDLE;
int      hRsi9   = INVALID_HANDLE;

//--- o "n" do script Profit: zerado no novo dia, 1 apos a gerencia agir.
//--- Enquanto for diferente de 0, nenhuma entrada nova e permitida
//--- (um ciclo por dia). Este guard existe no original e tinha sido
//--- perdido nos ports anteriores.
int      n = 0;

datetime m_ultimaBarra = 0;

//+------------------------------------------------------------------+
//| Inicializacao                                                     |
//+------------------------------------------------------------------+
int OnInit()
  {
   trade.SetExpertMagicNumber(magic_number);

   hMedia1 = iMA(_Symbol, intervalo_tempo_grafico, media1, 0, MODE_SMA, PRICE_CLOSE);
   hMedia2 = iMA(_Symbol, intervalo_tempo_grafico, media2, 0, MODE_SMA, PRICE_CLOSE);
   hRsi13  = iRSI(_Symbol, intervalo_tempo_grafico, rsi_periodo1, PRICE_CLOSE);
   hRsi9   = iRSI(_Symbol, intervalo_tempo_grafico, rsi_periodo2, PRICE_CLOSE);

   if(hMedia1 == INVALID_HANDLE || hMedia2 == INVALID_HANDLE ||
      hRsi13  == INVALID_HANDLE || hRsi9   == INVALID_HANDLE)
     {
      Print("GAP: erro ao criar indicadores. Erro=", GetLastError());
      return(INIT_FAILED);
     }

   //--- o MT5 testa com comissao zero: a comissao real do WIN (R$0,51 por
   //--- contrato) precisa ser descontada fora, na leitura do resultado.
   PrintFormat("GAP v2 | %s | TF=%s | digits=%d point=%.5f tick=%.5f spread=%d",
               _Symbol,
               EnumToString(intervalo_tempo_grafico),
               (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS),
               SymbolInfoDouble(_Symbol, SYMBOL_POINT),
               SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE),
               (int)SymbolInfoInteger(_Symbol, SYMBOL_SPREAD));

   return(INIT_SUCCEEDED);
  }

//+------------------------------------------------------------------+
//| Finalizacao                                                       |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
  {
   if(hMedia1 != INVALID_HANDLE) IndicatorRelease(hMedia1);
   if(hMedia2 != INVALID_HANDLE) IndicatorRelease(hMedia2);
   if(hRsi13  != INVALID_HANDLE) IndicatorRelease(hRsi13);
   if(hRsi9   != INVALID_HANDLE) IndicatorRelease(hRsi9);
  }

//+------------------------------------------------------------------+
//| Tick                                                              |
//+------------------------------------------------------------------+
void OnTick()
  {
   //--- o script Profit re-avalia a cada barra; aqui tambem.
   if(!NovoCandle())
      return;

   int hora = HoraAtual();

   //--- se (date > date[1]) entao n := 0;
   if(PrimeiroCandleDoDia())
      n = 0;

   //--- se (time > 1157) entao closeposition;
   if(hora > termino)
     {
      CancelaPendentes();
      FechaTodasPosicoes();
      return;
     }

   //--- Modelo do Profit: o script reenvia suas ordens a cada barra e o
   //--- motor substitui as anteriores. O conjunto de pendentes desta barra
   //--- e exatamente o que o script pediria agora - por isso limpa antes.
   //--- Sem isso, uma ordem cujo alvo acompanha close[0] se acumularia a
   //--- cada barra (1060 na barra 1, 1070 na barra 2, ...).
   CancelaPendentes();

   //--- medias e RSI (ultima barra fechada, como nos ports anteriores)
   double m    = ValorIndicador(hMedia1);
   double m2   = ValorIndicador(hMedia2);
   double rsi13 = ValorIndicador(hRsi13);
   double rsi9  = ValorIndicador(hRsi9);

   //--- series do diario
   double opend[], closed[], lowd[], highd[];
   if(!SerieD1(opend, closed, lowd, highd))
      return;

   //--- series do grafico (ultima barra fechada)
   double close[], open[];
   if(!SerieGrafico(close, open))
      return;

   double gap = MathAbs(opend[0] - closed[1]);

   //------------------------------------------------------------------------
   //--- ENTRADAS  (todas exigem hasposition = false  E  n = 0)
   //------------------------------------------------------------------------

   //--- Entrada 1: gap de alta entre 250 e 550, lowd(0) > closed(1),
   //---            close > media(37), rsi(13) > 58  -> VENDA
   if(gap > entrada1_valor1 && hora < termino_entrada1 &&
      gap < entrada1_valor2 &&
      opend[0] > closed[1] && lowd[0] > closed[1] &&
      close[0] > m && !TemPosicao() && n == 0 && rsi13 > rsi_nivel1)
     {
      if(close[0] < open[0])
         ColocaLimite(false, close[0] + entrada1, "GAP VENDA1");
      else
         if(close[0] > open[0])
            ColocaLimite(false, close[0] + entrada2, "GAP VENDA2");
     }

   //--- Entrada 2: gap de alta maior que 550, lowd(0) > closed(1),
   //---            close > media(37), rsi(13) < 41  -> COMPRA
   if(gap > entrada2_valor && hora < termino_entrada2 &&
      opend[0] > closed[1] && lowd[0] > closed[1] &&
      close[0] > m && !TemPosicao() && n == 0 && rsi13 < rsi_nivel2)
     {
      ColocaLimite(true, close[0] - entrada3, "GAP COMPRA1");
     }

   //--- Entrada 3: gap de baixa menor que 310, highd(0) < closed(1),
   //---            close < media(80)  (sem filtro de RSI)  -> COMPRA
   if(gap < entrada3_valor && hora < termino_entrada3 &&
      opend[0] < closed[1] && highd[0] < closed[1] &&
      close[0] < m2 && !TemPosicao() && n == 0)
     {
      if(close[0] < open[0])
         ColocaLimite(true, close[0] - entrada4, "GAP COMPRA2");
      else
         if(close[0] > open[0])
            ColocaLimite(true, close[0] - entrada5, "GAP COMPRA3");
     }

   //--- Entrada 4: gap de baixa maior que 325, highd(0) < closed(1),
   //---            close < media(80), rsi(9) > 66  -> VENDA
   if(gap > entrada4_valor && hora < termino_entrada4 &&
      opend[0] < closed[1] && highd[0] < closed[1] &&
      close[0] < m2 && !TemPosicao() && n == 0 && rsi9 > rsi_nivel3)
     {
      if(close[0] < open[0])
         ColocaLimite(false, close[0] + entrada6, "GAP VENDA3");
      else
         if(close[0] > open[0])
            ColocaLimite(false, close[0] + entrada7, "GAP VENDA4");
     }

   //------------------------------------------------------------------------
   //--- GERENCIA DA POSICAO  (preco medio, como buyprice/sellprice)
   //------------------------------------------------------------------------

   double volCompra = VolumePosicoes(POSITION_TYPE_BUY);
   double volVenda  = VolumePosicoes(POSITION_TYPE_SELL);

   //--- se (isbought = true) e (buyposition = qtd):
   //---    buylimit(buyprice - 160); selltocoverlimit(buyprice + 320)
   if(volCompra == qtd && qtd > 0)
     {
      double media = PrecoMedio(POSITION_TYPE_BUY);

      ColocaLimite(true, media - entrada8, "GAP REFORCO");

      //--- so TP, sem stop: igual ao original
      ModificaPosicoes(POSITION_TYPE_BUY, 0, media + saida1);

      n = 1;
     }

   //--- se (isbought = true) e (buyposition = 2*qtd):
   //---    selltocoverstop(buyprice - 280); selltocoverlimit(buyprice + 320)
   if(volCompra == 2 * qtd && qtd > 0)
     {
      double media = PrecoMedio(POSITION_TYPE_BUY);

      ModificaPosicoes(POSITION_TYPE_BUY, media - saida2, media + saida3);

      n = 1;
     }

   //--- se (issold = true) e (sellposition = qtd):
   //---    buytocoverstop(sellprice + 770); buytocoverlimit(sellprice - 320)
   if(volVenda == qtd && qtd > 0)
     {
      double media = PrecoMedio(POSITION_TYPE_SELL);

      ModificaPosicoes(POSITION_TYPE_SELL, media + saida4, media - saida5);

      n = 1;
     }
  }

//+------------------------------------------------------------------+
//| Nova barra no timeframe do grafico?                               |
//+------------------------------------------------------------------+
bool NovoCandle()
  {
   datetime t = (datetime)SeriesInfoInteger(_Symbol, intervalo_tempo_grafico, SERIES_LASTBAR_DATE);

   if(t == 0 || t == m_ultimaBarra)
      return false;

   m_ultimaBarra = t;
   return true;
  }

//+------------------------------------------------------------------+
//| Hora atual no formato HHMM (hora do servidor)                     |
//+------------------------------------------------------------------+
int HoraAtual()
  {
   MqlDateTime d;
   TimeToStruct(TimeCurrent(), d);
   return d.hour * 100 + d.min;
  }

//+------------------------------------------------------------------+
//| Primeira barra do dia? (equivalente a "date > date[1]")           |
//+------------------------------------------------------------------+
bool PrimeiroCandleDoDia()
  {
   datetime t[];
   if(CopyTime(_Symbol, intervalo_tempo_grafico, 0, 2, t) < 2)
      return false;

   ArraySetAsSeries(t, true);

   MqlDateTime atual, anterior;
   TimeToStruct(t[0], atual);
   TimeToStruct(t[1], anterior);

   return(atual.day  != anterior.day  ||
          atual.mon  != anterior.mon  ||
          atual.year != anterior.year);
  }

//+------------------------------------------------------------------+
//| Ultimo valor fechado de um indicador (buffer 0, indice 1)         |
//+------------------------------------------------------------------+
double ValorIndicador(int handle)
  {
   double buf[];
   if(CopyBuffer(handle, 0, 1, 1, buf) < 1)
      return 0.0;

   return buf[0];
  }

//+------------------------------------------------------------------+
//| Series diarias: hoje em [0], ontem em [1]                         |
//+------------------------------------------------------------------+
bool SerieD1(double &opend[], double &closed[], double &lowd[], double &highd[])
  {
   if(CopyOpen (_Symbol, PERIOD_D1, 0, 2, opend)  < 2) return false;
   if(CopyClose(_Symbol, PERIOD_D1, 0, 2, closed) < 2) return false;
   if(CopyLow  (_Symbol, PERIOD_D1, 0, 2, lowd)   < 2) return false;
   if(CopyHigh (_Symbol, PERIOD_D1, 0, 2, highd)  < 2) return false;

   ArraySetAsSeries(opend,  true);
   ArraySetAsSeries(closed, true);
   ArraySetAsSeries(lowd,   true);
   ArraySetAsSeries(highd,  true);

   return true;
  }

//+------------------------------------------------------------------+
//| Series do grafico: ultima barra FECHADA em [0]                    |
//+------------------------------------------------------------------+
bool SerieGrafico(double &close[], double &open[])
  {
   if(CopyClose(_Symbol, intervalo_tempo_grafico, 1, 2, close) < 2) return false;
   if(CopyOpen (_Symbol, intervalo_tempo_grafico, 1, 2, open)  < 2) return false;

   ArraySetAsSeries(close, true);
   ArraySetAsSeries(open,  true);

   return true;
  }

//+------------------------------------------------------------------+
//| Normaliza preco para o tick do simbolo                            |
//+------------------------------------------------------------------+
double Normaliza(double preco)
  {
   if(preco <= 0)
      return 0.0;

   double tick = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   if(tick > 0)
      preco = MathRound(preco / tick) * tick;

   return NormalizeDouble(preco, (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS));
  }

//+------------------------------------------------------------------+
//| Monta o filtro padrao "e nosso?"                                  |
//+------------------------------------------------------------------+
bool EhNosso()
  {
   if(PositionGetString(POSITION_SYMBOL) != _Symbol)
      return false;
   if(PositionGetInteger(POSITION_MAGIC) != (long)magic_number)
      return false;
   return true;
  }

//+------------------------------------------------------------------+
//| Volume aberto de um lado                                          |
//+------------------------------------------------------------------+
double VolumePosicoes(ENUM_POSITION_TYPE tipo)
  {
   double vol = 0;

   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong tk = PositionGetTicket(i);
      if(tk == 0 || !PositionSelectByTicket(tk))
         continue;
      if(!EhNosso())
         continue;
      if((ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) != tipo)
         continue;

      vol += PositionGetDouble(POSITION_VOLUME);
     }

   return vol;
  }

//+------------------------------------------------------------------+
//| Ha alguma posicao nossa?  (hasposition)                           |
//+------------------------------------------------------------------+
bool TemPosicao()
  {
   return(VolumePosicoes(POSITION_TYPE_BUY) > 0 ||
          VolumePosicoes(POSITION_TYPE_SELL) > 0);
  }

//+------------------------------------------------------------------+
//| Preco medio ponderado de um lado (buyprice / sellprice)           |
//+------------------------------------------------------------------+
double PrecoMedio(ENUM_POSITION_TYPE tipo)
  {
   double soma = 0, vol = 0;

   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong tk = PositionGetTicket(i);
      if(tk == 0 || !PositionSelectByTicket(tk))
         continue;
      if(!EhNosso())
         continue;
      if((ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) != tipo)
         continue;

      double p = PositionGetDouble(POSITION_PRICE_OPEN);
      double v = PositionGetDouble(POSITION_VOLUME);

      soma += p * v;
      vol  += v;
     }

   return(vol > 0 ? soma / vol : 0.0);
  }

//+------------------------------------------------------------------+
//| Ja existe uma pendente igual (mesmo lado, preco e volume)?        |
//|                                                                   |
//| O script Profit re-emite as ordens a cada barra e a plataforma o  |
//| substitui. No MT5, reenviar a cada barra empilharia duplicatas,   |
//| entao o envio e idempotente: se ja existe, nao manda de novo.     |
//+------------------------------------------------------------------+
bool JaExisteLimite(bool compra, double preco)
  {
   ENUM_ORDER_TYPE alvo = compra ? ORDER_TYPE_BUY_LIMIT : ORDER_TYPE_SELL_LIMIT;

   for(int i = OrdersTotal() - 1; i >= 0; i--)
     {
      ulong tk = OrderGetTicket(i);
      if(tk == 0 || !OrderSelect(tk))
         continue;

      if(OrderGetString(ORDER_SYMBOL) != _Symbol)
         continue;
      if(OrderGetInteger(ORDER_MAGIC) != (long)magic_number)
         continue;
      if((ENUM_ORDER_TYPE)OrderGetInteger(ORDER_TYPE) != alvo)
         continue;

      double p = OrderGetDouble(ORDER_PRICE_OPEN);
      double v = OrderGetDouble(ORDER_VOLUME_INITIAL);

      if(MathAbs(p - preco) <= SymbolInfoDouble(_Symbol, SYMBOL_POINT) && v == qtd)
         return true;
     }

   return false;
  }

//+------------------------------------------------------------------+
//| Coloca ordem limite (idempotente - nao duplica)                   |
//+------------------------------------------------------------------+
bool ColocaLimite(bool compra, double preco, string comentario)
  {
   preco = Normaliza(preco);

   if(preco <= 0)
      return false;

   if(JaExisteLimite(compra, preco))
      return true;

   bool ok;

   if(compra)
      ok = trade.BuyLimit(qtd, preco, _Symbol, 0, 0, ORDER_TIME_DAY, 0, comentario);
   else
      ok = trade.SellLimit(qtd, preco, _Symbol, 0, 0, ORDER_TIME_DAY, 0, comentario);

   if(!ok)
      PrintFormat("GAP: falha ao colocar limite %s em %s. retcode=%d (%s)",
                  compra ? "COMPRA" : "VENDA",
                  DoubleToString(preco, (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS)),
                  trade.ResultRetcode(), trade.ResultRetcodeDescription());

   return ok;
  }

//+------------------------------------------------------------------+
//| Ajusta SL/TP das posicoes de um lado (0 = nao mexe no campo)      |
//+------------------------------------------------------------------+
void ModificaPosicoes(ENUM_POSITION_TYPE tipo, double sl, double tp)
  {
   double nsl = Normaliza(sl);
   double ntp = Normaliza(tp);

   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong tk = PositionGetTicket(i);
      if(tk == 0 || !PositionSelectByTicket(tk))
         continue;
      if(!EhNosso())
         continue;
      if((ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE) != tipo)
         continue;

      double slAtual = PositionGetDouble(POSITION_SL);
      double tpAtual = PositionGetDouble(POSITION_TP);

      if(slAtual == nsl && tpAtual == ntp)
         continue;

      if(!trade.PositionModify(tk, nsl, ntp))
         PrintFormat("GAP: falha ao modificar posicao %I64u (sl=%s tp=%s). retcode=%d (%s)",
                     tk,
                     DoubleToString(nsl, (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS)),
                     DoubleToString(ntp, (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS)),
                     trade.ResultRetcode(), trade.ResultRetcodeDescription());
     }
  }

//+------------------------------------------------------------------+
//| Cancela todas as ordens pendentes nossas                          |
//+------------------------------------------------------------------+
void CancelaPendentes()
  {
   for(int i = OrdersTotal() - 1; i >= 0; i--)
     {
      ulong tk = OrderGetTicket(i);
      if(tk == 0 || !OrderSelect(tk))
         continue;
      if(OrderGetString(ORDER_SYMBOL) != _Symbol)
         continue;
      if(OrderGetInteger(ORDER_MAGIC) != (long)magic_number)
         continue;

      trade.OrderDelete(tk);
     }
  }

//+------------------------------------------------------------------+
//| Fecha todas as posicoes nossas  (closeposition)                   |
//+------------------------------------------------------------------+
void FechaTodasPosicoes()
  {
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong tk = PositionGetTicket(i);
      if(tk == 0 || !PositionSelectByTicket(tk))
         continue;
      if(!EhNosso())
         continue;

      if(!trade.PositionClose(tk))
         PrintFormat("GAP: falha ao fechar posicao %I64u. retcode=%d (%s)",
                     tk, trade.ResultRetcode(), trade.ResultRetcodeDescription());
     }
  }
//+------------------------------------------------------------------+
