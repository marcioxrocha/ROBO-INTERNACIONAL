# OTELO v1: resultado dos testes

**Conclusão: o robô executa as regras corretamente e respeitou o teto de US$50 por dia, mas a estratégia perdeu dinheiro em todos os anos testados. Não está pronta para conta real.**

Testador do MetaTrader no XM (conta demo), cesta completa nas duas sessões, alavancagem 1:100, spread do histórico. Nenhum parâmetro foi otimizado. A única variação testada foi a espera após a abertura: 5 min (roteiro, `configs/1`, padrão) e 30 min (`configs/2`).

| Período e dados | Depósito | Espera | Operações | Acerto | Fator de lucro | Resultado | Pior dia |
|---|---|---|---|---|---|---|---|
| jan/2022 a 10/dez/2026, candles M1 | US$5.000 | 5 min | 411 | 41% | 0,74 | −US$2.513 | −US$49,92 |
| jan/2022 a 10/dez/2026, candles M1 | US$5.000 | 30 min | 367 | 39% | 0,70 | −US$2.647 | −US$49,92 |
| jan a 10/dez/2026, ticks 100% reais | US$5.000 | 5 min | 122 | 43% | 0,74 | −US$748 | −US$49,52 |
| jan a 10/dez/2026, ticks 100% reais | US$5.000 | 30 min | 107 | 43% | 0,81 | −US$479 | −US$49,51 |
| 15/out a 10/dez/2026, ticks 100% reais | US$1.000 | 5 min | 27 | 44% | 0,88 | −US$72 | −US$49,53 |
| 15/out a 10/dez/2026, ticks 100% reais | US$1.000 | 30 min | 26 | 54% | 1,38 | +US$176 | −US$49,53 |
| jan a 10/dez/2026, ticks 100% reais | **US$50** | 5 min | 9 | 11% | 0,01 | −US$49 (conta zerada) | −US$26,00 |

A penúltima linha mostra como um período curto engana: os mesmos parâmetros perdem no ano e nos cinco anos.

## O que os números dizem

- **O problema está na entrada.** Só 157 das 411 operações (38%) chegaram à parcial, que fica a 1R ou pouco mais. Mexer em alvo ou trailing dificilmente resolve.
- **A perda de cinco anos dificilmente é azar:** média de −US$6,11 por operação (t = −2,8).
- **A espera de 30 min não faz diferença consistente:** pior em cinco anos, melhor em 2026.

Por ativo e direção, espera de 5 min, 2022 a 2026:

| Ativo | Compra | Venda |
|---|---|---|
| US100 | +US$421 (38 op.) | −US$659 (41 op.) |
| JP225 | −US$570 (44 op.) | +US$345 (58 op.) |
| GOLD | −US$316 (31 op.) | +US$42 (46 op.) |
| BTCUSD | −US$632 (58 op.) | −US$411 (40 op.) |
| USDJPY | −US$502 (32 op.) | −US$230 (23 op.) |

Compra de US100 combina com a pesquisa, mas são 38 operações (t = 1,4): é uma hipótese para testar com dados novos, não um resultado. Ficar só com as células positivas seria escolher pelo passado.

## Só compra em US100 (`configs/3`)

**A hipótese não passou no teste com dados inéditos.** Ela nasceu da tabela acima (2022 a 2026), então esse período não serve para confirmá-la. O critério foi fixado antes de rodar: a média por operação nos anos anteriores teria de ser positiva.

| Período (candles M1, depósito de US$5.000) | Operações | Acerto | Fator de lucro | Resultado | Média por operação |
|---|---|---|---|---|---|
| **2018 a 2021, inédito** | 25 | 36% | 0,58 | **−US$290** | −US$11,58 (t = −1,3) |
| 2022 a 10/dez/2026, origem da hipótese | 44 | 52% | 1,40 | +US$341 | +US$7,74 (t = 1,0) |
| Os dois juntos | 69 | 46% | 1,03 | +US$51 | +US$0,74 (t = 0,1) |

- Somando tudo, o resultado é indistinguível de zero. Com 25 operações também não dá para afirmar que a regra perde: só que falta apoio para ela.
- A pesquisa citada fala de mudança no Nasdaq a partir de 2020, mas 2020 (−US$89) e 2021 (−US$19) também foram negativos.
- **A demo não resolve a dúvida em prazo útil:** são cerca de 8 operações por ano. Mesmo se a média de 2022 a 2026 fosse real, seriam precisas perto de 170 operações, uns 20 anos, para separá-la da sorte.
- 2016 e 2017 não foram testados: o Testador passa de 20 GB de memória e não termina. O XM quase não tem candles de 1 minuto do US100 antes do fim de 2016, e testes em 2017 carregam esse trecho. A relação é provável, não confirmada.

## Conta de US$50

O desafio dos vídeos não é viável nesta corretora com estas regras. O robô recusou 565 sinais porque a margem ou o risco não permitiam um lote divisível. GOLD e US100 nunca operaram: o lote mínimo divisível pede cerca de US$75 e US$53 de margem. As 9 operações que saíram zeraram a conta em abril.

## Verificações do robô

| Item | Resultado |
|---|---|
| Compilação | 0 erros, 0 avisos |
| Testes automáticos (sinal, fuso, divisão do lote) | 37 de 37 |
| Erros de ordem nos backtests | 0 |
| Circuit breaker | Forçado com lote dobrado numa cópia: 16 disparos, 0 entradas depois da trava no mesmo dia |
| Recuperação após reinício | Simulada, refazendo a posição pelo histórico a cada evento: mesmas 26 entradas e 14 parciais, US$0,09 de diferença |

**Não testado:** execução ao vivo (latência, requote, queda de conexão), conta do tipo netting e gap maior que a reserva. No teste forçado do breaker, o pior dia foi −US$56,10: o fechamento é a mercado e não garante o valor exato.

**Ao repetir os testes:** carregue sempre o `config.set`. Sem ele, o Testador reaproveita os parâmetros da última execução. O diário mostra a espera usada na linha "OTELO v1 iniciado".
