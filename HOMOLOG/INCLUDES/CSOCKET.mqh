// +------------------------------------------------------------------+
// |                                                     CSOCKET.mqh  |
// | Envia dados de posições abertas via socket TCP (JSON)            |
// +------------------------------------------------------------------+

class CSocket
{
private:
   string   m_ip;
   uint     m_port;
   uint     m_intervalo_ms;   // intervalo mínimo entre envios (ms)
   ulong    m_ultimo_envio;   // timestamp do último envio (GetTickCount64)

   // Converte double para string com ponto decimal (não vírgula)
   string DoubleParaString(double val, int digits = 2)
   {
      string s = StringFormat("%.*f", digits, val);
      StringReplace(s, ",", ".");
      return s;
   }

   // Calcula distância em moeda entre dois preços
   // Usa SYMBOL_TRADE_TICK_VALUE e SYMBOL_TRADE_TICK_SIZE para converter pontos → R$
   double DistanciaEmMoeda(const string symbol, double preco_ref, double preco_alvo, double volume)
   {
      if(preco_alvo <= 0.0) return 0.0;

      double tick_value = SymbolInfoDouble(symbol, SYMBOL_TRADE_TICK_VALUE);
      double tick_size  = SymbolInfoDouble(symbol, SYMBOL_TRADE_TICK_SIZE);

      if(tick_size <= 0.0) return 0.0;

      double valor_por_ponto = tick_value / tick_size;
      return MathAbs(preco_alvo - preco_ref) * valor_por_ponto * volume;
   }

public:
   // ip:          endereço do servidor socket (default: 127.0.0.1)
   // port:        porta TCP (default: 9090)
   // intervalo_ms: intervalo mínimo entre envios em ms (default: 1000 = 1s por tick)
   CSocket(string ip = "127.0.0.1", uint port = 9090, uint intervalo_ms = 1000)
   {
      m_ip           = ip;
      m_port         = port;
      m_intervalo_ms = intervalo_ms;
      m_ultimo_envio = 0;
   }

   // Envia array JSON com as posições abertas.
   // magic_number == 0 → envia TODAS as posições (sem filtro).
   // magic_number != 0 → filtra pelo magic informado.
   // Retorna true se enviou com sucesso, false se não havia posições ou houve erro.
   // Chamar do OnTick() – o throttle interno evita envios excessivos.
   bool EnviarPosicoesAbertas(ulong magic_number = 0)
   {
      // Throttle: respeita o intervalo mínimo entre envios
      ulong agora = GetTickCount64();
      if(agora - m_ultimo_envio < (ulong)m_intervalo_ms)
         return false;

      int total = PositionsTotal();
      
      // Monta JSON array
      string json    = "[";
      bool   primeiro = true;

      for(int i = 0; i < total; i++)
      {
         ulong ticket = PositionGetTicket(i);
         if(!PositionSelectByTicket(ticket))
            continue;
         // Filtra por magic apenas se informado (magic_number != 0)
         if(magic_number != 0 && (ulong)PositionGetInteger(POSITION_MAGIC) != magic_number)
            continue;

         ulong mn        = PositionGetInteger(POSITION_MAGIC);
         string symbol   = PositionGetString(POSITION_SYMBOL);
         double volume   = PositionGetDouble(POSITION_VOLUME);
         double lucro    = PositionGetDouble(POSITION_PROFIT);
         double tp       = PositionGetDouble(POSITION_TP);
         double sl       = PositionGetDouble(POSITION_SL);
         ENUM_POSITION_TYPE tipo = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);

         // Preço atual relevante para calcular distância
         double preco_atual = (tipo == POSITION_TYPE_BUY)
            ? SymbolInfoDouble(symbol, SYMBOL_BID)
            : SymbolInfoDouble(symbol, SYMBOL_ASK);

         double dist_tp = DistanciaEmMoeda(symbol, preco_atual, tp, volume);
         double dist_sl = DistanciaEmMoeda(symbol, preco_atual, sl, volume);

         if(!primeiro) json += ",";
         primeiro = false;

         json += StringFormat(
            "{"
               "\"robo\":%llu,"
               "\"ticket\":%llu,"
               "\"ativo\":\"%s\","
               "\"contratos\":%g,"
               "\"lucro\":%s,"
               "\"distancia tp\":%s,"
               "\"distancia sl\":%s"
            "}",
            mn,
            ticket,
            symbol,
            volume,
            DoubleParaString(lucro, 2),
            DoubleParaString(dist_tp, 2),
            DoubleParaString(dist_sl, 2)
         );
      }

      json += "]";

      // ── Envio via socket TCP ──
      ulong sock = SocketCreate();
      if(sock == INVALID_HANDLE)
      {
         PrintFormat("CSocket: erro ao criar socket (%d)", GetLastError());
         return false;
      }

      if(!SocketConnect(sock, m_ip, m_port, 3000))
      {
         //PrintFormat("CSocket: não conectou em %s:%u (%d)", m_ip, m_port, GetLastError());
         SocketClose(sock);
         return false;
      }

      uchar buffer[];
      int   len = StringToCharArray(json, buffer, 0, StringLen(json), CP_UTF8);

      if(SocketSend(sock, buffer, len) < 0)
         PrintFormat("CSocket: erro ao enviar (%d)", GetLastError());

      SocketClose(sock);

      m_ultimo_envio = agora;
      return true;
   }

   // Permite alterar IP/porta em runtime (ex: no OnInit após ler inputs)
   void Configurar(string ip, uint port, uint intervalo_ms = 1000)
   {
      m_ip           = ip;
      m_port         = port;
      m_intervalo_ms = intervalo_ms;
   }
};
