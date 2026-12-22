# QLEARN v1 — treino estável (mínimo de visitas e várias sementes) — desenho

Data: 22/12/2026. Aprovado pelo usuário ("pode executar"). Base: branch `qlearn-mes-a-mes`.

## Por quê
O teste mês a mês mostrou que o treino é instável: uma barra a mais muda a mesma estratégia de 0,32 para 1,34
trade/dia. A revisão achou três causas (não é bug): um único fluxo de sorteios no treino, exploração que nunca
para (piso de 5%) e, com limiar negativo, entrada em situações nunca vistas no treino (valor 0 > limiar).
Antes de comparar janelas ou cenários de novo, o treino precisa ficar estável e o ruído precisa ser medido.

## Metas
1. **Mínimo de visitas** (`min_visitas`, campo novo da `Config`, índice 69, fora do hash, padrão 0 = como hoje):
   na decisão sem exploração, comprar/vender só se a célula `N[sem posição][estado][ação]` da tabela que decide
   tiver pelo menos `min_visitas`; senão manter. Vale para EA e treinador (está no cérebro). Exploração no
   treino não muda (precisa explorar para visitar). Input MQL5 `InpMinVisitas` (inteiro ≥ 0).
2. **Várias sementes**:
   - Treinar a mesma tabela K vezes com sementes `semente + i` (i = 0..K−1) sobre os mesmos dados.
   - **Tabela média**: combinar as K tabelas célula a célula, `Q = Σ Nᵢ·Qᵢ / Σ Nᵢ` (0 se Σ Nᵢ = 0), `N = Σ Nᵢ`.
     Essa é a tabela usada para decidir.
   - **Medir o ruído** (`qlearn ruido`): para cada cenário, avaliar cada semente separada e a tabela média no
     período de avaliação, sem e com custo; mostrar média, desvio, mínimo e máximo de PF e trades/dia das
     sementes, e o resultado da tabela média.
   - `--sementes K` e `--min-visitas` também em `treinar`, `varrer` e `mensal` (um só caminho de treino).
3. **Refazer as medições** e relatar em `relatorios/estabilidade.md`:
   - ruído com 10 sementes, 5 cenários, `min_visitas` 0 e 30, treino 2021–2024 sem spread, avaliação 2025–2026;
   - teste mês a mês com 5 sementes e `min_visitas` 30 (janelas 3, 6, 12, peso, fixa), comparado ao anterior.

## Não-metas
Mudar regimes, estados, recompensa ou o spread (etapa 2). Mudar ε/α. Exploração na conta real (continua 0).

## Anti-metas
Escolher a semente "boa" (a média é o que vale); misturar tabelas de configurações diferentes (hash).

## Decisões
- Arquivos `.bin`/`.qpack` não mudam de formato; a tabela média é gravada como uma tabela normal (episódios =
  soma; RNG = semente base).
- `treinar --sementes K` grava a tabela média numa chave nova; se o arquivo backtest já existir, recusa (exit 1)
  salvo `--substituir` (o antigo vai para `.bak`).
- `#config=` aceita 67, 69 ou 70 valores (campos que faltam no padrão).
- Aprendizado de produção (magic 20261222) não é tocado; testes no Testador usam magic 20261309.
