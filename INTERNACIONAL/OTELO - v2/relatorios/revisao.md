# OTELO v2: revisão antes do primeiro teste (18/12/2026)

**Estado: o robô, o script de testes e o EA de testes compilam sem erros nem avisos. Nada rodou ainda: nem os testes, nem backtest.** Os testes e os backtests estão prontos em `C:\tmp\cmpo2\*.ini` e `roda_otelo2.ps1` e precisam do terminal XM fechado.

## Corrigido na revisão

- **O trailing não funcionava sem parcial.** Ele estava dentro do bloco da parcial. Agora é o trailing do runner, por barras, depois da P2.
- **Ordem recusada era reenviada a cada tick** no toque direto. Saída com falha também. Era a armadilha dos logs de GB. Agora há uma tentativa por barra e por ponta nas entradas e uma pausa de 2 a 60 s nas saídas.
- **A trava diária era por gráfico**: com 3 ativos, a perda do dia podia chegar a 9%. Agora ela soma todos os ativos com o mesmo magic (`InpTravaGlobal`).
- **O contador de recusas só contava o primeiro motivo de cada barra.** Agora conta cada motivo.
- **A janela "00:00-24:00" ficava vazia.** Corrigido, com teste.
- **Faltava a checagem de conexão** do item 1 do roteiro. Agora o `OnTimer` avisa quando a conexão cai e quando volta.
- **Netting foi removido**: a conta é sempre hedging (decisão do usuário) e o robô recusa iniciar em netting.
- **Números errados no cabeçalho** (spread do BTC, alvo do modo de 80%) e **janelas fora do roteiro**: Londres voltou para 04:00-05:00.
- **Spread máximo padrão subiu de 15% para 25%.** Numa leitura de 18/12, o spread do XM já era cerca de 15% de um stop de 0,20% no EURUSD e no GOLD, exatamente no limite antigo.
- **`InpUsePartialClose=false` agora desliga a máquina de estados inteira**, como diz o roteiro.

## Módulo de ciclo (roteiro de parciais e gira-gira)

Entrada mais até 2 escalonamentos com o mesmo lote, stop e alvo. Depois vêm P1 com stop no preço médio efetivo, P2 com trava de lucro, até 2 reentradas no reteste da entrada e o runner com trailing por barras.

Toda adição de volume passa por uma regra só: o realizado mais a perda de todas as posições no stop comum não pode passar do risco do ciclo. No giro, esse resultado tem de ficar ≥ 0, porque o giro é financiado pelo lucro já realizado.

**Atenção:** com os padrões do roteiro (P1 em 50% de um alvo de 0,40%, fechando 50%), o preço médio efetivo cai exatamente no stop original de 0,20%. Na P1 o stop "não sobe". O que muda é que o ciclo deixa de poder perder.

## Quantos sinais o roteiro gera (2026, M15 do XM, antes de EMA, Z-Score e volume)

| Ativo | Banda | Dias | Toque na banda (qualquer hora) | Toque nas janelas | Up/Down Bar na zona, na janela |
|---|---|---|---|---|---|
| EURUSD | 1% | 240 | 3 compra, 6 venda | 0 compra, 1 venda | 0 compra, 1 venda |
| GOLD | 1% | 249 | 124 / 112 | 94 / 85 | 69 / 75 |
| BTCUSD | 2% | 352 | 129 / 89 | 61 / 50 | 44 / 38 |

O EURUSD quase não se afasta 1% do fechamento anterior: o backtest dele sai inconclusivo por construção. Não ajustar a banda no mesmo período para "consertar" isso.

## Risco real com o teto do roteiro

O teto sqrt(patrimônio/10.000) × 0,1 vale para o volume total do ciclo. Com US$ 10 mil e stop de 0,20%, a 1ª entrada arrisca ~0,03% (BTC), ~0,07% (EURUSD) e ~0,24% (GOLD) do saldo. O ciclo cheio arrisca no máximo ~0,1%, ~0,2% e ~0,7%, não 1%. A trava de 3% ao dia fica praticamente inalcançável.

## Não verificado

- Testes das funções puras: escritos, nunca rodaram.
- Sessões e fim de semana, ciclo (parciais, BE, giro, runner), trava diária e âncora: só o backtest exercita.
- No backtest, conferir antes do lucro:
  - Os inputs foram aplicados (log do agente; o BTC tem de mostrar `InpBandPercent=2`).
  - Nenhuma posição de GOLD ou EURUSD aberta antes do fechamento de sexta segue aberta depois da abertura de segunda. Com `InpMaxTradeHours=12`, o contador `fim de semana` pode ficar em 0 sem erro. No BTC ele tem de ser exatamente 0.
  - P1, P2 e BE > 0 em algum ativo.
  - Quantas recusas foram por spread.
- Execução: `C:\tmp\cmpo2\roda_otelo2.ps1` não fecha o XM. Se ele estiver aberto, o script para. As linhas-chave de cada execução vão para `C:\tmp\cmpo2\resumo.txt`.
