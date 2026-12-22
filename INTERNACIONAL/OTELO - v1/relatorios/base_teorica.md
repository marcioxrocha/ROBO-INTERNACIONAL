# OTELO v1: base teórica

Pesquisa de 13/12/2026. A coluna "Leitura" diz até onde cada fonte foi lida, para você saber o peso de cada afirmação.

## O que sustenta a tese

| Regra do robô | Evidência | Leitura |
|---|---|---|
| Reversão após movimento curto e extremo | [Rif e Utz (2021)](https://ideas.repec.org/a/eee/quaeco/v81y2021icp123-133.html): em ações do Nasdaq-100, 31% da queda de um minuto extremo volta no minuto seguinte, mais nas ações mais líquidas | Resumo |
| Horizonte de minutos, pivôs em M1 | [Baule, Schlie e Zhou (2025)](https://www.fernuni-hagen.de/igas/docs/cesa_wp_14.pdf): em ações dos EUA, a reversão é mais forte em torno de 15 minutos | Trechos do texto |
| Extremos anteriores como região de virada | [Osler (2003)](https://www.newyorkfed.org/medialibrary/media/research/staff_reports/sr125.pdf): no câmbio, ordens de realização de lucro se concentram em números redondos e tendem a reverter o movimento | Resumo e trechos |
| Exigir fechar de volta antes de entrar | [Osler (2002)](https://www.newyorkfed.org/research/staff_reports/sr150): stops se concentram logo além desses níveis e, acionados, *aceleram* o movimento. Entrar no furo, sem esperar a volta, é operar contra a cascata | Resumo de busca |

## O que vai contra a tese

1. **Logo após a abertura, retornos muito curtos continuam.** Baule et al. encontram continuação na primeira meia hora, mas só em horizontes de até 60 segundos. Testei esperar 30 minutos em vez dos 5 do roteiro e não ajudou (ver `backtest.md`). O padrão segue o roteiro; a espera de 30 min está em `configs/2`.
2. **No Nasdaq, desde 2020, romper para cima tende a continuar.** O estudo de 16 anos citado no roteiro é o de [Chuk (2026), resumido pelo Harbourfront](https://harbourfronts.com/intraday-breakout-trading-changing-market-regimes/). Ele mostra lucro em *comprar* o rompimento da primeira meia hora (US$129 por operação após 2020, nada antes). É evidência contra a **venda** em US100. O próprio resumo avisa que o teste é só dentro da amostra. Para desligar as vendas: `InpOperaVenda=false`.
3. **O custo come vantagens pequenas.** [Uma replicação em cinco índices](https://www.mql5.com/en/blogs/post/776235) achou +0,13R bruto no Nasdaq e +0,002R líquido. [Outra, registrada antes do teste](https://www.quantconnect.com/forum/discussion/21814/opening-range-breakout-on-nasdaq-100-futures-pre-registered-replicated-with-real-orders-failed-out-of-sample/), falhou fora da amostra. Por isso o robô recusa entradas em que o spread passa de 10% do stop.
4. **Stop não cria vantagem.** [Kaminski e Lo (2014)](https://ideas.repec.org/p/hhs/sifrwp/0063.html) mostram que, sem tendência nos preços, a regra de stop reduz o retorno esperado. Aqui ele existe para limitar a perda em US$50, não para melhorar o resultado. É um argumento para stop largo com lote pequeno (folga de 1 ATR do M5 além do extremo).

## O que não encontrei

- Nenhum estudo que confirme que **"80% dos rompimentos falham"**. O robô não usa esse número.
- Nenhuma evidência robusta de que **parcial + stop na entrada** aumente o lucro médio. O que achei são opiniões, nos dois sentidos. A regra foi mantida porque é o centro do método e reduz a oscilação.
- Nenhum estudo do padrão completo (pernas encurtando + falso rompimento + Dow), nem em ouro, Bitcoin ou Nikkei. A evidência acima cobre peças isoladas, quase toda em ações e câmbio.
- As fontes da Trading Strategy Guides, AlgoStorm, Tradewink e TradersPost citadas no roteiro são material educativo. Não foram usadas como evidência.

## Cuidado com otimização

Quanto mais combinações de parâmetros você testa, maior a chance de a melhor ser sorte ([Bailey et al.](https://papers.ssrn.com/abstract=2326253)). Os resultados em `backtest.md` usam só duas configurações, escolhidas antes de rodar.
