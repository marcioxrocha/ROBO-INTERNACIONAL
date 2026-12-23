# QLEARN v2 — dois tempos gráficos (H1 + M1) no ouro — desenho

Data: 2026-12-23.

## Por que

O usuário quer o QLEARN com dois tempos gráficos, "como no método JUST de Paulinho Lima": o tempo longo dá o contexto e o curto dá o momento de entrar. No OTELO v2 (o JUST da casa), o sinal vem do gráfico curto e a tendência vem da EMA no H1. Aqui o tempo curto é **M1** e o longo é **H1**. O ativo continua o ouro (GOLD, XM), com conta de US$300.

Escolha do usuário (23/12/2026), **opção 1**: o H1 entra **no estado** da tabela. O estado vira o regime do H1 × a faixa de RSI do M1, ainda 100 estados. O QLEARN aprende sozinho quando o contexto do H1 favorece entrar; o H1 não é um filtro fixo.

## Metas

- Um robô QLEARN que decide a cada barra M1 nova, com o estado formado pelo regime da última barra H1 fechada e pela faixa de RSI da última barra M1 fechada.
- O mesmo caminho de antes: exportar o histórico, treinar mês a mês fora do MT5 (`qlearn mensal`) e conferir no Testador mês a mês com US$300.

## Não metas

- Mudar o QLEARN v1 ou o aprendizado de produção do BTC (magic 20261222, M15).
- Filtros fixos de tendência (opção 2) ou o regime do M1 no estado (opção 3).
- Trailing stop no treinador. O trailing do v1 vem junto no EA, desligado.

## Antimetas

- Olhar o futuro: usar uma barra H1 ou M1 que ainda não fechou no momento da decisão.
- Misturar tabelas M15 com tabelas H1+M1.
- Chamar de vencedor um cenário que só ganha no período em que foi escolhido. A lição do ouro M15 foi exatamente essa.

## Abordagens consideradas

1. **H1 no estado (escolhida):** regime do H1 × RSI do M1.
2. **H1 como filtro fixo:** o QLEARN só no M1, comprando só com o H1 em alta e vendendo só com o H1 em baixa. É mais simples, mas o filtro não aprende.
3. **Regime do H1 × regime do M1**, sem RSI.

## O que foi decidido

### Onde fica (decisão minha)

- Uma pasta nova `INTERNACIONAL/QLEARN - v2/`, copiada do v1 (`BASE/`, `cerebro/`, `estrategia/`, `ferramentas/`, `configs/GOLD/`), porque o v1 sustenta o aprendizado de produção do BTC e não pode mudar de formato. Segue a convenção da casa de versionar por robô (`NOME - vN`).
- Magic padrão `20261224`, com a chave `GOLD_M1_20261224`.
- DLL com nome próprio (`qlearn2_cerebro.dll`), para não substituir a do v1 nos terminais.

### Estado e observação

- A observação (`Obs`) mantém os mesmos campos; só muda a origem:
  - `ema_rapida`, `ema_lenta`, `adx`, `atr`, `natr_media`, `bb_sup` e `bb_inf` vêm da **última barra H1 fechada** no momento da decisão;
  - `rsi` vem da **última barra M1 fechada**;
  - `fechamento` é o fechamento da última barra M1 fechada (o preço atual), comparado com a EMA lenta e as bandas do H1;
  - `natr_media` é a média de `ATR/fechamento*100` nas últimas `janela_vol` barras **H1**.
- Regime e estado usam as mesmas fórmulas do v1 (`regime::regime`, `regime::estado`): 10 regimes × 10 faixas de RSI = 100 estados, 3 tabelas (sem posição, comprado, vendido).
- `VERSAO_CODIFICACAO` passa para 2, então tabelas do v1 não abrem no v2 (o hash muda).
- **Sem olhar o futuro:** a decisão na abertura da barra M1 de tempo `t` usa a H1 com `tempo + 3600 <= t` e a M1 com `tempo + 60 <= t`.

### Execução

- Decide uma vez por barra M1 nova, com o EA no gráfico M1. Os indicadores do H1 são lidos com `PERIOD_H1`.
- SL = `k_sl × mult_regime × ATR do H1`; TP = `k_tp × mult_regime × ATR do H1` (decisão minha). Um stop pelo ATR do M1 ficaria perto do spread, e o ATR do H1 com k menor dá um stop de tamanho controlável. Para não estourar o teto de risco na conta de US$300, os padrões vão para `k_sl = 0,3` e `k_tp = 0,6`.
- Limiar de entrada, teto de trades por dia, mínimo de visitas, teto de risco do lote mínimo, pausa e trailing ficam como no v1. Padrão do teto de risco: 6% (pedido do usuário para o ouro).

### Dados e treino

- O exportador roda no gráfico M1. Para cada barra M1, grava os mesmos campos do `_barras.csv` do v1, com os indicadores do H1 e o RSI do M1 como descrito acima. O `_m1.csv` é a própria série M1.
- O simulador do treinador não muda de lógica: ele decide por barra do `_barras.csv` e procura a saída nas M1 de `[t(k), t(k+1))`, que agora é a própria barra.
- Treino mês a mês (`qlearn mensal`):
  - janela de 6 meses;
  - média de 5 sementes;
  - **spread no treino**;
  - meses avaliados de 2023-01 a 2026-12.
- Cenários, cerca de 24 (o custo por época é cerca de 15 vezes o do M15):
  - k_sl ∈ {0,2; 0,3; 0,5};
  - k_tp/k_sl ∈ {1,5; 2; 3};
  - limiar ∈ {−0,025; 0};
  - teto diário ∈ {2; 5}.

### Protocolo (fixado antes de rodar)

- **Escolha:** o cenário é escolhido fora do MT5 nos meses de 2025-01 a 2026-12 (prioridade ao recente), pelo maior fator de lucro com custo entre os que fazem ao menos 0,3 trade por dia.
- **Prova:** o mesmo cenário em 2023-01 a 2024-12, fora do MT5 e no Testador mês a mês, com US$300 encadeado e OHLC M1.
- **Passa** se tiver fator de lucro ≥ 1,10 com custo **nos dois períodos** no Testador.

### Decisões minhas depois da revisão

- **Indicadores e limites do regime** iguais aos do v1 (EMA 20/50, ADX 14, ATR 14, BB 20/2, janela de volatilidade 100, limites de ADX e de volatilidade), agora medidos em barras H1. O exportador mede quanto cada regime aparece; regime com menos de 1% das barras vai para o relatório, sem recalibrar.
- **Grade completa: 3 × 3 × 2 × 2 = 36 cenários.** Se o treino mês a mês passar de cerca de 2 horas, sai o teto diário 5, ficando 18 cenários, e o relatório registra isso.
- **Multiplicadores de SL/TP por regime** iguais aos do v1. O relatório mostra quantas entradas cada regime teve recusadas por stop dentro do spread ou do stops level.
- **"Trades por dia"** é contado como no `qlearn mensal`: dias com barras, sem fins de semana.
- **Fator de lucro com custo:** na escolha, o do `qlearn mensal` (em R, com spread). Na prova, o do Testador, em dinheiro, com US$300 e o teto de risco valendo.
- **Histórico:** o exportador começa em 2022-06-01, para aquecer o H1 e a janela de 6 meses antes de 2023-01. Dezembro/2026 entra até o último dado (cerca de 18/12).
- **Trailing:** cópia direta do v1, em pontos, desligado.

## Restrições

- Não alterar o QLEARN v1, a DLL do v1, nem o aprendizado de produção do BTC.
- Não mexer nas configurações do terminal principal do usuário. O Testador roda na cópia `C:\tmp\xm2`; `.ini` de otimização com todo input escrito `v||v||0||v||N`; `Deposit=300.00`.
- Commits só dos caminhos do trabalho, sem `git add -A`.
- Ao citar parâmetros para o usuário, usar o rótulo que aparece no Testador.

## Fica para quem constrói

- Como ler o H1 no EA e no exportador (handles `PERIOD_H1` e cópia na barra certa) e como testar a regra de não olhar o futuro.
- Ajustes de desempenho no treinador se o treino mês a mês passar de cerca de 2 horas. Por exemplo, menos épocas, com o valor anotado no relatório.
- Nomes de arquivos de config/preset em `QLEARN - v2/configs/GOLD/`.
- O relatório final em `QLEARN - v2/relatorios/dois_tempos.md`.
