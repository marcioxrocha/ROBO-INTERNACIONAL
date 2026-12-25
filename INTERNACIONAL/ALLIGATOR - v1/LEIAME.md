# ALLIGATOR v1

Robô do vídeo [GeekOnDaily, Williams Alligator em BTCUSD M1](https://www.youtube.com/watch?v=QvjkNusQsSk).

| Regra | Vídeo | Robô |
|---|---|---|
| Indicador | 21/13/8, deslocamentos 8/5/3 | igual (média suavizada do preço mediano) |
| Entrada | preço cruza a azul e a verde cruza a vermelha "ao mesmo tempo" | os dois cruzamentos em até 5 barras, com barra fechada |
| Onde o cruzamento é lido | na ponta das linhas, à direita do candle | igual, por interpretação dos quadros (não conferida com os dados daquele dia); ou em cima do candle, por parâmetro |
| Saída | explica "preço cruza a verde"; ao vivo segura até as linhas cruzarem | padrão: linhas cruzarem; a outra é opção |
| Take profit | suporte/resistência no olho | topo/fundo de 60 barras; se perto demais ou já superado, 3 ATR |
| Stop loss | **não usa** | 2 ATR (acrescentado) |
| Reentrada na rejeição da verde | citada | opcional, desligada |
| Lote | 1,25 fixo com US$ 3,8 mil | 1% de risco (ou lote fixo) |

- `ferramentas/compila.ps1`: compila. `ferramentas/gera_configs.py`: refaz os `.set`/`.ini`.
- `ferramentas/roda.ps1`: backtest em ticks reais no XM padrão (fechado).
- `ferramentas/simula.py`: simulação aproximada em Python com o XM aberto.

## Simulação de 24/12/2026 (Python; o Testador ainda não rodou)

Regras padrão, spread da barra, sem comissão nem derrapagem. PF = fator de lucro.

| Ativo | Tempo | Período | Operações | PF | PF sem spread |
|---|---|---|---|---|---|
| BTCUSD | M1 | nov-dez/2026 | 2686 | 0,39 | 0,87 |
| BTCUSD | M5 | jan-dez/2026 | 4207 | 0,54 | 0,97 |
| BTCUSD | M15 | fev/2024-dez/2026 | 3971 | 0,72 | 1,02 |
| BTCUSD | H1 | 2021-2026 | 1922 | 0,79 | 0,98 |
| GOLD | M1 | set-dez/2026 | 3987 | 0,76 | 1,02 |
| GOLD | M5 | ago/2025-dez/2026 | 3962 | 0,87 | 0,97 |
| GOLD | M15 | out/2022-dez/2026 | 3834 | 0,87 | 0,96 |
| GOLD | H1 | 2001-2026 | 3125 | 0,97 | 1,05 |

As 4 variações de entrada/saída testadas em cada linha também perderam (melhor: PF 0,98).
