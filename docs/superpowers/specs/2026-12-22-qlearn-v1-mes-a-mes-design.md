# QLEARN v1 — teste mês a mês (peso maior para o recente) — desenho

Data: 22/12/2026. Complementa `2026-12-22-qlearn-v1-frequencia-design.md`.

## Intenção (usuário, 22/12/2026)
"Deve se dar muito mais atenção para os fatos mais recentes do que os antigos." Hoje a tabela é treinada uma
vez com 2021–2024 (50 passadas, todos os anos com o mesmo peso) e congelada; o PF do aprendizado quase não
previu o da avaliação (correlação 0,05–0,20). O usuário aprovou montar o **teste mês a mês** para verificar se
treinar com o passado recente melhora o resultado fora da amostra.

## Meta
Para cada mês de 2025-01 a 2026-12 (o de dez/2026 até 18/12), treinar uma tabela **só com os meses anteriores**
e conferi-la **no mês seguinte, que ela não viu**. Comparar, sem e com custo:
- janela móvel de **3, 6 e 12 meses**;
- **peso que cai com a idade** sobre todo o histórico disponível antes do mês (meia-vida de 6 meses);
- **tabela fixa** (treinada uma vez em 2021–2024, como hoje) — a referência.

## Cenários
Os 4 vencedores de faixa da varredura de frequência e o cenário kSL 0,8 / kTP 3,0 / teto 2 (o que se sustentou
melhor fora da amostra sem custo) — 5 cenários, cada um com seu kSL/kTP/limiar/teto.

## Métricas (por janela × cenário × custo)
Trades, trades/dia, PF, soma de R, acerto, maior sequência de perdas e **% de meses positivos**; mais a tabela
mês a mês (PF e trades por mês) para ver se melhora com o tempo.

## Decisões
- Treino sem spread (como na etapa 1), avaliação sem e com custo.
- Cada mês treina uma tabela **nova** (sem herdar a do mês anterior) — o teste mede a janela, não o acúmulo.
- Peso por idade: o passo de aprendizado usa `α·w`, com `w = 0,5^(idade_em_meses / meia_vida)` contada até o
  início do mês avaliado. Só no treinador (a EA não muda).
- Dados: os CSVs já exportados (`dados\aprender` 2021–2024 e `dados\avaliar` 2025–2026) são lidos juntos
  como um só histórico.
- Épocas por treino: 20 [decisão de projeto: janelas curtas têm poucos dados; 50 passadas decorariam].
- Nada muda na EA nem no aprendizado de produção.

## Não-metas
Mudar a EA para retreinar sozinha; escolher automaticamente a melhor janela para produção (isso vem depois,
se o teste mostrar vantagem).

## Anti-metas
Usar o mês avaliado no treino daquele mês; comparar janelas com cenários escolhidos olhando 2025–2026.
(Os 5 cenários vêm da varredura, escolhidos em 2021–2024, exceto o 0,8/3,0, que é uma pista citada como tal.)
