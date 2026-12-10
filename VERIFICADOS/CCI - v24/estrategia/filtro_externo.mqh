//+------------------------------------------------------------------+
//| filtro_externo.mqh - v24                                          |
//| Filtro de entrada por ARQUIVO (ponte com app externo, ex.: Rust   |
//| + JEV). O EA nunca acessa rede: so le/grava em Common\Files.       |
//|                                                                   |
//| Modo 1 (gravar): registra TODO sinal puro de mercado com o         |
//|   retrato do mercado (features) e o resultado de cada posicao.     |
//| Modo 2 (aplicar): le arquivo de decisoes (chave;decisao) e veta    |
//|   os sinais com decisao 0. Chave ausente = permite e conta falta.  |
//|                                                                   |
//| Chave do sinal = tempo do candle fechado * 10 + lado (1 C, 2 V).   |
//| Features usam somente candles FECHADOS (sem olhar o futuro).       |
//+------------------------------------------------------------------+

#define FX_PASTA "cci24\\"

int      fx_hSinais  = INVALID_HANDLE;
int      fx_hResult  = INVALID_HANDLE;
int      fx_atrHandle = INVALID_HANDLE;

long     fx_decKeys[];
int      fx_decVals[];
int      fx_faltas   = 0;
int      fx_vetos    = 0;
int      fx_aprovados = 0;

//--- ordem -> chave do sinal; posicao -> chave do sinal
ulong    fx_ordTicket[];
long     fx_ordKey[];
ulong    fx_posId[];
long     fx_posKey[];
long     fx_cicloKey = 0;   // chave do ciclo com posicao aberta (para ordens de reforco)

int      fx_modo = 0;       // modo efetivo (input ou arquivo de controle no tester)

//+------------------------------------------------------------------+
//| No Strategy Tester o terminal as vezes manda a lista de inputs     |
//| ANTIGA do EA (cache) e descarta inputs novos do .set. Por isso, SO |
//| no tester, "cci24\controle.txt" (modo;tag;arquivo_decisoes)        |
//| sobrepoe os inputs. Ao vivo o arquivo e ignorado.                  |
//+------------------------------------------------------------------+
void FX_LeControle(int &modo, string &tag, string &arqDecisoes) {
   if(!MQLInfoInteger(MQL_TESTER)) return;
   int h = FileOpen(FX_PASTA + "controle.txt", FILE_READ | FILE_CSV | FILE_ANSI | FILE_COMMON, ';');
   if(h == INVALID_HANDLE) return;
   string m = FileReadString(h);
   string t = FileReadString(h);
   string d = FileReadString(h);
   FileClose(h);
   if(m == "") return;
   modo = (int)StringToInteger(m);
   if(t != "") tag = t;
   if(d != "") arqDecisoes = d;
   PrintFormat("[FX] controle.txt: modo=%d tag=%s decisoes=%s", modo, tag, arqDecisoes);
}

//+------------------------------------------------------------------+
bool FX_Init(int modo, string tag, string arqDecisoes, string simbolo, ENUM_TIMEFRAMES tf) {
   FX_LeControle(modo, tag, arqDecisoes);
   fx_modo = modo;
   if(modo <= 0) return true;

   fx_atrHandle = iATR(simbolo, tf, 14);
   if(fx_atrHandle == INVALID_HANDLE) { Print("[FX] erro ATR"); return false; }

   fx_hSinais = FileOpen(FX_PASTA + "sinais_" + tag + ".csv", FILE_WRITE | FILE_CSV | FILE_ANSI | FILE_COMMON, ';');
   fx_hResult = FileOpen(FX_PASTA + "resultados_" + tag + ".csv", FILE_WRITE | FILE_CSV | FILE_ANSI | FILE_COMMON, ';');
   if(fx_hSinais == INVALID_HANDLE || fx_hResult == INVALID_HANDLE) {
      Print("[FX] erro abrindo arquivos em Common\\Files\\" + FX_PASTA + ": ", GetLastError());
      return false;
   }
   FileWrite(fx_hSinais, "chave", "bar_time", "lado", "operavel", "decisao",
             "min_dia", "dow", "atr", "dist_sma", "incl_sma", "cci0", "mcci0", "cci1", "rsi",
             "ret_dia", "range_dia", "pos_dia", "dist_vwap", "gap", "ret_ontem", "range_ontem", "range_med10");
   FileWrite(fx_hResult, "chave", "pos_id", "lucro", "saida_time", "motivo");

   if(modo == 2 && !FX_CarregaDecisoes(arqDecisoes)) return false;

   PrintFormat("[FX] modo=%d tag=%s decisoes=%d (Common\\Files\\%s)", modo, tag, ArraySize(fx_decKeys), FX_PASTA);
   return true;
}

//+------------------------------------------------------------------+
void FX_Deinit(int modo) {
   if(modo <= 0) return;
   PrintFormat("[FX] FIM modo=%d aprovados=%d vetados=%d FALTAS=%d", modo, fx_aprovados, fx_vetos, fx_faltas);
   if(fx_hSinais != INVALID_HANDLE) FileClose(fx_hSinais);
   if(fx_hResult != INVALID_HANDLE) FileClose(fx_hResult);
   if(fx_atrHandle != INVALID_HANDLE) IndicatorRelease(fx_atrHandle);
}

//+------------------------------------------------------------------+
//| Decisoes: arquivo "chave;decisao" (cabecalho opcional), ORDENADO   |
//| por chave crescente (quem gera e o app externo). Busca binaria.    |
//+------------------------------------------------------------------+
bool FX_CarregaDecisoes(string arq) {
   int h = FileOpen(FX_PASTA + arq, FILE_READ | FILE_CSV | FILE_ANSI | FILE_COMMON, ';');
   if(h == INVALID_HANDLE) { Print("[FX] decisoes nao encontradas: Common\\Files\\" + FX_PASTA + arq); return false; }
   int n = 0;
   while(!FileIsEnding(h)) {
      string a = FileReadString(h);
      string b = FileReadString(h);
      if(a == "" || a == "chave") continue;
      ArrayResize(fx_decKeys, n + 1, 8192); ArrayResize(fx_decVals, n + 1, 8192);
      fx_decKeys[n] = StringToInteger(a); fx_decVals[n] = (int)StringToInteger(b);
      if(n > 0 && fx_decKeys[n] <= fx_decKeys[n - 1]) {
         PrintFormat("[FX] decisoes fora de ordem/duplicadas na linha %d (chave %I64d)", n + 1, fx_decKeys[n]);
         FileClose(h);
         return false;
      }
      n++;
   }
   FileClose(h);
   return n > 0;
}

//--- -1 = sem decisao
int FX_BuscaDecisao(long chave) {
   int lo = 0, hi = ArraySize(fx_decKeys) - 1;
   while(lo <= hi) {
      int mid = (lo + hi) / 2;
      if(fx_decKeys[mid] == chave) return fx_decVals[mid];
      if(fx_decKeys[mid] < chave) lo = mid + 1; else hi = mid - 1;
   }
   return -1;
}

//+------------------------------------------------------------------+
//| Registra o sinal e devolve se a entrada e permitida.               |
//| operavel = o robo realmente entraria (sem posicao etc).            |
//+------------------------------------------------------------------+
bool FX_Sinal(int modo, string simbolo, ENUM_TIMEFRAMES tf, datetime barTime, int lado, bool operavel,
              double closeBar, double sma0, double sma2, double cci0, double mcci0, double cci1, double rsi) {
   if(modo <= 0) return true;

   long chave = (long)barTime * 10 + lado;
   int decisao = -1;
   bool permite = true;
   if(modo == 2) {
      decisao = FX_BuscaDecisao(chave);
      if(decisao < 0) fx_faltas++;
      permite = (decisao != 0);
      if(operavel) { if(permite) fx_aprovados++; else fx_vetos++; }
   }

   //--- features (somente candles fechados)
   MqlDateTime st; TimeToStruct(barTime, st);
   double atr[]; double atrV = 0;
   if(CopyBuffer(fx_atrHandle, 0, 1, 1, atr) == 1) atrV = atr[0];

   datetime diaIni = barTime - (barTime % 86400);
   datetime fimBar = barTime + PeriodSeconds(tf) - 1;
   MqlRates m1[];
   double dOpen = 0, dHigh = 0, dLow = 0, vwap = 0;
   int n1 = CopyRates(simbolo, PERIOD_M1, diaIni, fimBar, m1);
   if(n1 > 0) {
      dOpen = m1[0].open; dHigh = m1[0].high; dLow = m1[0].low;
      double pv = 0, vv = 0;
      for(int i = 0; i < n1; i++) {
         dHigh = MathMax(dHigh, m1[i].high); dLow = MathMin(dLow, m1[i].low);
         double tp = (m1[i].high + m1[i].low + m1[i].close) / 3.0;
         double v = (double)m1[i].tick_volume;
         pv += tp * v; vv += v;
      }
      vwap = vv > 0 ? pv / vv : closeBar;
   }
   MqlRates d1[];
   double gap = 0, retOntem = 0, rangeOntem = 0, rangeMed = 0;
   int nd = CopyRates(simbolo, PERIOD_D1, 1, 10, d1);   // shift 1..10 = dias anteriores
   if(nd > 0) {
      ArraySetAsSeries(d1, true);
      gap = dOpen - d1[0].close;
      retOntem = d1[0].close - d1[0].open;
      rangeOntem = d1[0].high - d1[0].low;
      for(int i = 0; i < nd; i++) rangeMed += d1[i].high - d1[i].low;
      rangeMed /= nd;
   }
   double rangeDia = dHigh - dLow;
   double posDia = rangeDia > 0 ? (closeBar - dLow) / rangeDia : 0.5;

   FileWrite(fx_hSinais, IntegerToString(chave), TimeToString(barTime, TIME_DATE | TIME_MINUTES), lado, (int)operavel, decisao,
             st.hour * 60 + st.min, st.day_of_week,
             DoubleToString(atrV, 1), DoubleToString(closeBar - sma0, 1), DoubleToString(sma0 - sma2, 1),
             DoubleToString(cci0, 2), DoubleToString(mcci0, 2), DoubleToString(cci1, 2), DoubleToString(rsi, 2),
             DoubleToString(closeBar - dOpen, 1), DoubleToString(rangeDia, 1), DoubleToString(posDia, 3),
             DoubleToString(closeBar - vwap, 1), DoubleToString(gap, 1), DoubleToString(retOntem, 1),
             DoubleToString(rangeOntem, 1), DoubleToString(rangeMed, 1));
   return permite;
}

//+------------------------------------------------------------------+
//| Mapeamentos ordem/posicao -> chave                                 |
//+------------------------------------------------------------------+
void FX_MapeiaOrdem(int modo, ulong ticket, long chave) {
   if(modo <= 0 || ticket == 0 || chave == 0) return;
   int n = ArraySize(fx_ordTicket);
   ArrayResize(fx_ordTicket, n + 1, 1024); ArrayResize(fx_ordKey, n + 1, 1024);
   fx_ordTicket[n] = ticket; fx_ordKey[n] = chave;
}

long FX_ChaveDaOrdem(ulong ticket) {
   for(int i = ArraySize(fx_ordTicket) - 1; i >= 0; i--) if(fx_ordTicket[i] == ticket) return fx_ordKey[i];
   return 0;
}

long FX_ChaveDaPosicao(ulong posId) {
   for(int i = ArraySize(fx_posId) - 1; i >= 0; i--) if(fx_posId[i] == posId) return fx_posKey[i];
   return 0;
}

//--- chamado em cada deal do robo (ja filtrado por magic/ativo)
void FX_Deal(int modo, ulong deal) {
   if(modo <= 0) return;
   long entrada = HistoryDealGetInteger(deal, DEAL_ENTRY);
   ulong posId = (ulong)HistoryDealGetInteger(deal, DEAL_POSITION_ID);
   if(entrada == DEAL_ENTRY_IN) {
      long chave = FX_ChaveDaOrdem((ulong)HistoryDealGetInteger(deal, DEAL_ORDER));
      int n = ArraySize(fx_posId);
      ArrayResize(fx_posId, n + 1, 1024); ArrayResize(fx_posKey, n + 1, 1024);
      fx_posId[n] = posId; fx_posKey[n] = chave;          // chave 0 = orfa
      if(chave != 0) fx_cicloKey = chave;
   } else if(entrada == DEAL_ENTRY_OUT || entrada == DEAL_ENTRY_OUT_BY) {
      double lucro = HistoryDealGetDouble(deal, DEAL_PROFIT) + HistoryDealGetDouble(deal, DEAL_COMMISSION) + HistoryDealGetDouble(deal, DEAL_SWAP);
      FileWrite(fx_hResult, IntegerToString(FX_ChaveDaPosicao(posId)), (long)posId, DoubleToString(lucro, 2),
                TimeToString((datetime)HistoryDealGetInteger(deal, DEAL_TIME), TIME_DATE | TIME_SECONDS),
                HistoryDealGetString(deal, DEAL_COMMENT));
   }
}
