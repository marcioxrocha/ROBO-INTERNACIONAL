# QUEN v32: lote por estado de Markov (desenho)

Data: 27/10/2026. Status: aguardando aprovação do usuário.

## Intenção

O usuário quer versões dos robôs que aproveitem probabilidade de Markov e variem contratos, sempre com um teto de contratos parametrizável. O critério dele, em ordem de peso:

1. **Drawdown em reais não pode subir.**
2. **Fator de lucro tem que subir.**
3. Lucro: pode cair um pouco se os dois primeiros melhorarem.

Ele aceitou que o robô **fique de fora do dia** nos estados ruins (0 contratos).

## Evidência que motivou o desenho

Testes offline de 27/10 (scripts `markov.py` e `markov_lote.py` no scratchpad da sessão), com WIN$ OHLC 5 anos e custo de R$0,51 por contrato:

- A direção do WIN de um dia para o outro não tem memória (qui² 1,4). A volatilidade também não tem memória significativa no diário (qui² 5,6 < 9,49). Markov puro sobre o mercado diário não prevê nada.
- O que funcionou foi condicionar o **robô** ao estado de ontem. O QUEN v23 rende consistentemente menos depois de um dia calmo, tanto no treino (2021Q4–2023) quanto no teste (2024–2026).
- Simulação, escalando cada trade pelo lote:

| QUEN v23, teste 2024–26 | Lucro | Fator de lucro | Drawdown |
|---|---|---|---|
| Original 1-1-1 | 15.283 | 1,42 | 937 |
| **0-1-1 (fora após calmo)** | 14.249 | **1,55** | **618** |
| 0-1-2 | 19.032 | 1,54 | 1.142 |

  O treino mostra a mesma coisa: 0-1-1 dá fator de lucro 1,42 → 1,56 e drawdown 708 → 567.
- Os outros robôs (CCI v24, TANGO v3, DELTA tendência) mudaram de padrão entre o treino e o teste, então ficam fora. O DELTA reversão é negativo em todos os estados.

## Objetivos

- Criar o **QUEN v32**, um clone do QUEN v23 VERIFICADOS com um módulo de estado de Markov que define o lote do dia.
- Padrão **0-1-1**: não opera no dia seguinte a um dia calmo e opera normalmente no resto.
- Ter um teto de contratos parametrizável, além do `maximoContratos` que já existe.
- Ter regressão exata: com o módulo desligado, o v32 dá o mesmo resultado que o v23.

## Fora do escopo

- Aplicar a regra a CCI, DELTA, TANGO ou outros QUENs nesta etapa. Se o v32 passar, cada um vira um projeto separado.
- Estados intradiários (sequência de barras M5 e afins). Ficam para um eventual próximo passo.
- Otimizar limiares ou multiplicadores. Eles ficam fixos.
- Mexer no OnTester da casa (ver memória ontester-da-casa).

## Anti-objetivos (o que faria isto fracassar mesmo funcionando)

- Lucro maior **com** drawdown em reais maior. O usuário escolheu drawdown e fator de lucro.
- Limiares ou multiplicadores ajustados olhando o período de teste.
- O v32 se comportar diferente do v23 nos dias em que opera, por qualquer motivo além do lote.
- Estado calculado com dado do dia corrente (lookahead).

## Restrições

- Padrão de pastas: `DEV\QUEN - v32\{configs\1\config.set, estrategia\QUEN.mq5 + .ex5}`. O v23 não é alterado.
- Magic **16032** (livre, conferido).
- Horários continuam como `ENUM_TIMES` (memória horarios-enum-times).
- Capital de referência: R$2.600. Custo: R$0,51 por contrato, descontado na análise.
- Tick real só no **WIN@R** (desde 18/06/2026). Período longo = WIN$ "m1 ohlc". Conferir o campo `symbol` do JSON do tester.
- Cache de binário do terminal: um caminho novo de ex5 pode exigir reiniciar o terminal. Provar com um log que só existe no binário novo.

## Como funciona (decidido com o usuário)

**Estado de ontem**, calculado uma vez por dia, antes do primeiro sinal:

- `range(D-1) / mediana(range(D-21 .. D-2))`, usando barras **D1 fechadas** do ativo do gráfico. O range é (máxima − mínima) dividido pelo fechamento do dia anterior. É a mesma definição do teste offline: a mediana usa os 20 dias **antes** de ontem.
- `< 0,8` = **CALMO**. `> 1,3` = **VOLÁTIL**. O resto = **NORMAL**.
- Se não houver dias suficientes, o estado é NORMAL e isso aparece no log.

**Lote do dia** = `min(qtd × multiplicador_do_estado, InpMarkovMaxContratos)`. Se der 0, nenhuma ordem nova é enviada no dia. Posições já abertas continuam sendo geridas normalmente.

**Inputs novos**, num grupo "Markov":

| Input | Padrão |
|---|---|
| `InpMarkovAtivo` | true (false = idêntico ao v23) |
| `InpMultCalmo` | 0 |
| `InpMultNormal` | 1 |
| `InpMultVolatil` | 1 |
| `InpMarkovMaxContratos` | 2 |
| `InpLimiarCalmo` | 0.8 |
| `InpLimiarVolatil` | 1.3 |
| `InpJanelaDias` | 20 |

**Log diário:** `[16032] - [MARKOV] ontem=CALMO (0,72) -> lote 0 (fora hoje)`.

## Aprovação (decidida com o usuário)

1. **Regressão:** `InpMarkovAtivo=false` deve reproduzir o v23 VERIFICADOS exatamente (mesmos trades e mesmo lucro) no WIN$ OHLC 5 anos.
2. **Regra 0-1-1** no WIN$ OHLC, treino 2021Q4–2023 e teste 2024–2026 separados. Passa se, **nos dois períodos**, o drawdown em reais não subir e o fator de lucro subir em relação ao v23, já com o custo descontado.
3. **WIN@R tick real** (18/06–26/10/2026): conferir que a regra não piora o drawdown nem o fator de lucro.
4. **Multiplicador 2 no dia volátil** (0-1-2) é testado só como informação. Fica desligado no set oficial, a menos que o drawdown não suba.
5. **Entrega:** PDF por robô no padrão VERIFICADOS (memória relatorios-em-pdf).

## Decisões minhas (o usuário pode trocar)

- A base é o QUEN v23 e não v29/v30/v31, porque o efeito foi mais limpo nele nos dois períodos.
- Os limiares 0,8 / 1,3 e a janela de 20 dias foram o primeiro chute. Não foram otimizados e continuam fixos.
- O padrão de `InpMarkovMaxContratos` é 2, para um teto conservador com R$2.600.
- O estado usa barras D1 da **série contínua** (input `InpSimboloEstado = "WIN$"`) e não do contrato do gráfico. Logo depois da rolagem, o D1 do contrato novo traz os dias em que ele era o vencimento de trás, com pouca liquidez, e isso distorceria a mediana. Se o símbolo não existir, o robô usa o do gráfico e avisa no log. É a mesma série do teste offline.
- O estado é calculado no primeiro tick de cada dia novo (pela data do servidor) e fica fixo até o fim do dia.
- Multiplicador acima de 1 multiplica todas as entradas do dia. A memória do QUEN v26 registra que o setup 2 fica inválido com lote > 1. Por isso o 0-1-2 é só informativo e o set oficial mantém 0-1-1. Se o 0-1-2 for promovido um dia, esse ponto precisa de teste próprio.

## Fica para o construtor

- Onde exatamente o lote é aplicado no QUEN. O v23 passa `qtd` para a BASE e tem `calculaContratos`, que está desligado no set. O ponto é aquele onde a ordem recebe o volume.
- Onde fica a "parada do dia": um bloqueio de sinais novos que precisa liberar a gestão e o trailing de posições abertas.
- Se a BASE vem copiada para dentro do robô ou pelo `../../BASE` do DEV. Hoje as duas são idênticas à `VERIFICADOS\BASE`.
- Os scripts de backtest e análise, reaproveitando `c:\tmp\mt5mcp\run_generic.ps1` e o parser de deals.
