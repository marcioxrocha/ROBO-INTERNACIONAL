//+------------------------------------------------------------------+
//| markov.mqh - estado de volatilidade de ontem -> lote do dia       |
//| razao = range(ontem) / mediana(range dos 'janela' dias anteriores)|
//| range(d) = (high - low) / close(d-1). < limCalmo = CALMO,         |
//| > limVolatil = VOLATIL, resto = NORMAL.                           |
//+------------------------------------------------------------------+
#ifndef MARKOV_MQH
#define MARKOV_MQH

enum ENUM_MARKOV_ESTADO { MK_SEM_DADOS = -1, MK_CALMO = 0, MK_NORMAL = 1, MK_VOLATIL = 2 };

//--- range relativo da barra; -1 se a barra ou o fechamento de referencia forem invalidos
double MarkovRange(const MqlRates &b, double closeRef) {
   if(closeRef <= 0 || b.close <= 0 || b.low <= 0 || b.high < b.low) return -1;
   return (b.high - b.low) / closeRef;
}

//--- d1 em ordem cronologica, ultimo elemento = ONTEM (fechado). <0 => dados insuficientes/invalidos
double MarkovRazao(const MqlRates &d1[], int janela) {
   int n = ArraySize(d1);
   if(janela < 1 || n < janela + 2) return -1;
   double ontem = MarkovRange(d1[n - 1], d1[n - 2].close);
   if(ontem < 0) return -1;

   double v[];
   int k = 0;
   ArrayResize(v, janela);
   for(int i = n - 1 - janela; i <= n - 2; i++) {
      double rg = MarkovRange(d1[i], d1[i - 1].close);
      if(rg >= 0) v[k++] = rg;
   }
   if(k < janela / 2) return -1;
   ArrayResize(v, k);
   ArraySort(v);
   double med = (k % 2 == 1) ? v[k / 2] : (v[k / 2 - 1] + v[k / 2]) / 2.0;
   if(med <= 0) return -1;
   return ontem / med;
}

ENUM_MARKOV_ESTADO MarkovClassifica(double razao, double limCalmo, double limVolatil) {
   if(razao < 0) return MK_SEM_DADOS;
   if(razao < limCalmo) return MK_CALMO;
   if(razao > limVolatil) return MK_VOLATIL;
   return MK_NORMAL;
}

//--- SEM_DADOS usa o multiplicador do NORMAL; resultado em [0, teto]
int MarkovLote(int base, ENUM_MARKOV_ESTADO e, int multCalmo, int multNormal, int multVolatil, int teto) {
   int mult = e == MK_CALMO ? multCalmo : (e == MK_VOLATIL ? multVolatil : multNormal);
   return (int)MathMax(0, MathMin(base * mult, teto));
}

string MarkovNome(ENUM_MARKOV_ESTADO e) {
   switch(e) {
      case MK_CALMO:   return "CALMO";
      case MK_NORMAL:  return "NORMAL";
      case MK_VOLATIL: return "VOLATIL";
   }
   return "SEM_DADOS";
}

#endif
