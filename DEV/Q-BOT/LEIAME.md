# Q-BOT · jev-trader (WIN + Jev + MetaTrader 5 por arquivos)

Robô para o mini índice (WIN) em três camadas, no modelo da mesa multiagente da [Tauric Research](https://github.com/TauricResearch/TradingAgents):

1. **Camada lenta (1x por dia, antes da abertura):** o TradingAgents roda analistas de mercado, notícias e sentimento, um debate touro × urso, trader, time de risco e gestor de portfólio. A nota final vira o viés do dia em `jev-trader\dados\vies.json`.
2. **Camada rápida (a cada candle):** o motor em Rust decide com regras locais ou com a IA Jev, levando em conta o viés e as teses do dia.
3. **Execução:** o EA no MetaTrader 5 executa a posição-alvo e aplica vetos de segurança. Motor e EA conversam por arquivos numa pasta compartilhada.

Use **conta demo** até ter resultado consistente.

```
Q-BOT\
├─ JevBridge.mq5            EA: publica o mercado, executa a posição-alvo, vetos de backup, exporta histórico
├─ LEIAME.md                este arquivo
├─ camada_lenta\            TradingAgents (Tauric Research) → viés diário
│  ├─ config_vies.toml      ativo (WIN, contrato automático), analistas, modelos, rodadas de debate
│  ├─ gerar_vies.py         roda a mesa de agentes e grava vies.json + relatório do dia
│  ├─ instalar_camada_lenta.bat   instala Python 3.12 (uv) + TradingAgents v0.5.1
│  ├─ gerar_vies.bat        roda agora
│  └─ agendar_vies.bat      agenda para todo dia útil (ex.: 08:40)
└─ jev-trader\              motor em Rust
   ├─ config.toml           capital, risco %, perda diária, horários, decisor
   ├─ 1_instalar_rust.bat   instala o Rust (toolchain GNU, sem Visual Studio)
   ├─ 2_compilar.bat        gera jev-trader.exe
   ├─ 3_simular.bat         backtest + cenários 6m/1a/5a (pergunta capital, risco, perda diária)
   ├─ 4_simular_ticks.bat   o mesmo, a partir de um CSV de TICKS do MT5
   ├─ 5_live.bat            modo ao vivo com o EA
   ├─ copiar_historico.bat  traz o histórico exportado pelo EA para dados\
   ├─ STOP_ligar.bat / STOP_desligar.bat   kill switch
   ├─ testar_ponte_sem_mt5.bat             testa a ponte com um EA simulado
   ├─ dados\                histórico, cache da Jev, diário do live, vies.json
   ├─ saida\                relatórios HTML e CSVs das simulações
   └─ src\                  código-fonte
```

## 1. Instalação (uma vez)

1. **Rust:** rode `jev-trader\1_instalar_rust.bat` (usa o winget). Se pedir, feche e rode de novo.
2. **Compilar o motor:** `jev-trader\2_compilar.bat` → cria `jev-trader.exe`. A compilação vai para `%LOCALAPPDATA%\jev-trader\target`, fora da pasta do MT5.
3. **Compilar o EA:** abra `JevBridge.mq5` no MetaEditor e aperte **F7**. Se aparecer erro, me mande a mensagem.
4. **MetaTrader:** conta demo de corretora B3, *Ferramentas → Opções → Expert Advisors → Permitir negociação algorítmica*, botão **Algo Trading** ligado. Em *Opções → Gráficos*, ponha **Máx. barras no gráfico = Ilimitado** (para exportar anos de M1).

### Chave de IA (só para Jev e TradingAgents)

O decisor `regras` não usa IA nem chave. A Jev e o TradingAgents usam **a mesma chave do OpenRouter**:

1. openrouter.ai → login → **Keys** → *Create Key*; coloque créditos.
2. No Prompt de Comando: `setx OPENROUTER_API_KEY "sk-or-..."` e abra um terminal novo.
3. Teste: `jev-trader.exe testar-jev`.

Nunca coloque a chave no `config.toml`. Opcional: `FRED_API_KEY` (grátis) para dados macro no TradingAgents.

### Camada lenta (TradingAgents)

1. `camada_lenta\instalar_camada_lenta.bat` (instala o `uv`, Python 3.12 e o TradingAgents; no fim roda um teste sem custo).
2. `camada_lenta\gerar_vies.bat` antes da abertura, ou `agendar_vies.bat` para rodar sozinho todo dia útil.
3. Leia o relatório completo do dia em `camada_lenta\relatorios\vies_AAAA-MM-DD.md`.

Mapeamento da nota: Buy → alta forte · Overweight → alta · Hold → neutro · Underweight → baixa · Sell → baixa forte. O motor ignora um `vies.json` de outro dia. Sem viés, ele opera como neutro.

Como o viés entra na decisão: no decisor `regras`, um sinal a favor do viés ganha alinhamento 0,90, contra o viés 0,30 (abaixo do mínimo de 0,70, então não opera) e neutro 0,75. Na Jev, o viés, o resumo e as teses touro/urso vão no `state` da pergunta.

A análise usa o **WIN** de verdade. O código do contrato muda a cada 2 meses (WIN + letra do mês + ano: G fev, J abr, M jun, Q ago, V out, Z dez; vence na quarta-feira mais próxima do dia 15, ou no próximo dia útil se for feriado). O `fonte_win.py` calcula o contrato vigente em cada data (ex.: 06/07/2026 → WINQ26; 24/09/2026 → WINV26) e rola `dias_rolagem` dias antes do vencimento. Os preços e indicadores diários vêm do histórico M1 do MT5 (`jev-trader/dados/historico_WIN.csv`, resumido em `WIN_diario.csv`), sempre só com pregões **anteriores** à data analisada. Se o histórico não cobrir a data, usa o Ibovespa à vista (^BVSP) do Yahoo como aproximação. As notícias são buscadas como Ibovespa/BOVA11. Teste: `python fonte_win.py 2026-07-06`. Custo: cada rodada faz dezenas de chamadas de LLM; os modelos em `config_vies.toml` definem o preço.

### Calendário econômico do MetaTrader

O MQL5 não dá acesso ao texto da aba *Notícias* do terminal, mas dá acesso ao **Calendário Econômico** (funções `Calendar*`), com horário, importância e valores previsto, anterior e realizado. O EA exporta os eventos dos países em `InpCalendarioPaises` (padrão `BR,US`), e eles são usados em três lugares:

- **Bloqueio automático:** sem novas entradas de `evento_min_antes` (10) a `evento_min_depois` (15) minutos em volta de eventos com importância ≥ `evento_importancia_min` (3 = alta). Substitui a configuração manual de `janelas_bloqueadas`.
- **Jev:** recebe os eventos da próxima hora no `state`.
- **Camada lenta:** o `vies.json` ganha a agenda do dia (`agenda_dia`).

No backtest, o bloqueio vale se existir `dados\calendario_historico.csv`: rode o EA em modo Exportar e depois `copiar_historico.bat`.

## 2. Escolher capital, risco e perda diária

Em `config.toml`, seção `[conta]`:

| Parâmetro | Exemplo | Efeito |
| --- | --- | --- |
| `capital_inicial` | `10000.0` | R$ usados para dimensionar as operações |
| `risco_por_trade_pct` | `1.0` | perda máxima de cada trade (até o stop) = 1% do capital |
| `perda_diaria_max_pct` | `3.0` | opcional: para o dia ao perder 3% do capital do início do dia |
| `perda_diaria_max_brl` | `300.0` | opcional: o mesmo em R$ (se usar os dois, vale o menor) |

Para desligar o limite diário, comente as duas linhas com `#`.

**Como o tamanho é calculado:** risco de 1 contrato = stop em pontos × R$ 0,20 + custos + derrapagem. Contratos = piso(capital × risco% ÷ risco de 1 contrato), limitado pelo que ainda resta do limite diário, pela margem e por `max_contratos`. Se não couber 1 contrato, **não opera**.

Exemplo: capital R$ 10.000, risco 1% (R$ 100), stop de 150 pts → risco por contrato R$ 33 → 3 contratos.

Na simulação você também pode passar tudo na linha de comando, sem editar o arquivo:

```
jev-trader.exe simular --capital 25000 --risco 0.5 --perda-diaria 2 --periodos 6m,1a,5a
jev-trader.exe simular --interativo          (pergunta um por um)
```

## 3. Simular 6 meses, 1 ano e 5 anos

O relatório (`saida\relatorio_*.html`) traz duas coisas:

1. **Backtest no histórico** — o mesmo pipeline do live, candle a candle, com custos, derrapagem, stop antes do alvo quando os dois cabem no mesmo candle, zeragem no fim do dia. Também roda recortes separados dos **últimos 6 meses, 1 ano e 5 anos**, se houver dados.
2. **Cenários futuros (Monte Carlo)** — sorteia dias de pregão do backtest e recalcula o tamanho de cada operação com o capital do cenário. Mostra a faixa de capital em **6 meses, 1 ano e 5 anos**, a chance de terminar no prejuízo, a queda máxima e a chance de o robô parar por capital baixo.

### Fontes de dados aceitas

- **Candles exportados pelo EA:** no gráfico do WIN, anexe o JevBridge com *Modo = Exportar* (escolha dias e tempo gráfico). Depois rode `copiar_historico.bat` e `3_simular.bat`.
- **Ticks exportados do MT5** (*Símbolos → Ticks → Exportar*), nos dois formatos:
  ```
  <DATE>      <TIME>        <BID>     <ASK>     <LAST>  <VOLUME> <FLAGS>
  2026.06.18  08:55:00.326  170945                               2
  2026.07.03  08:56:00.047  192775.0  157730.0  0.0     0
  ```
  Separador TAB, `;` ou `,`; campos vazios ou `0.0` = "não mudou"; aceita UTF-8 ou UTF-16. Use `4_simular_ticks.bat` ou:
  ```
  jev-trader.exe simular --historico C:\caminho\WIN_ticks.csv --preco-tick last
  jev-trader.exe simular --historico C:\pasta\com\varios\arquivos\
  jev-trader.exe converter-ticks C:\caminho\WIN_ticks.csv --saida dados\historico_WIN.csv
  ```
  `--preco-tick`: `last` (negócios, recomendado), `bid` ou `mid`. Ticks antes das 09:00 (leilão) e de book cruzado são descartados. `--timeframe 5` monta candles de 5 min.
- **Sintético** (`gerar-sintetico`): só para testar o sistema. Não diz nada sobre lucro.

### Simular com a Jev

`decisor = "jev"` no backtest chama a API a cada candle. O programa mostra o custo estimado e só roda com `--confirmar-custo`. As respostas ficam em `dados\jev_cache.jsonl`; repetir o mesmo período depois é grátis (`--apenas-cache`).

### Otimizar com validação fora da amostra

`6_otimizar.bat` (ou `jev-trader.exe otimizar --historico dados\historico_WIN.csv`) testa 216 combinações: 3 famílias de regras (tendência, reversão, rompimento), candles de 1 e 5 min, stop, alvo, convicção e probabilidade mínimas. A escolha usa só os primeiros 67% dos pregões (**treino**); os últimos 33% (**validação**) servem para conferir. A tabela completa vai para `saida\otimizacao_*.csv`.

Resultado com os ticks reais de 18/06 a 17/09/2026 (65 pregões):

| Família | Treino (R médio/trade) | Validação (R médio/trade) | Leitura |
| --- | --- | --- | --- |
| Rompimento M1 | +0,06 (melhor no treino) | −0,12 | ajuste de curva: não usar |
| Tendência M1 | −0,12 | −0,12 | perde |
| Reversão M1/M5 | −0,03 / −0,06 | −0,02 / −0,14 | perde |
| **Tendência M5** | −0,02 (empate) | **+0,31** (36 de 36 variações positivas) | promissora, depende de mercado com tendência |

O `config.toml` passou a usar tendência em M5 (stop 1,0×ATR, alvo 2,5×, convicção ≥ 5, prob. ≥ 0,60), a variante melhor no treino dentro dessa família. No período inteiro ela fez +23% com queda máxima de 11%, mas perdeu em julho (mercado lateral) e ganhou forte em setembro. **São só 65 pregões:** as projeções de 1 e 5 anos do Monte Carlo repetem esse trimestre e não são confiáveis. Próximo passo: rodar em demo por algumas semanas (com `jev_sombra` para medir a Jev ao lado) e reotimizar com mais meses de ticks.

## 4. Rodar ao vivo (demo)

1. Gráfico do **WIN em M5** (de preferência a série contínua `WIN$N` ou `WIN$`; o EA manda as ordens no contrato vigente, ex. WINV26, e rola sozinho perto do vencimento; para fixar um contrato, preencha *Contrato a operar*) (o mesmo `timeframe_min` do config; hoje 5), anexe o **JevBridge** com *Modo = Operar*.
2. Antes da abertura, rode `camada_lenta\gerar_vies.bat` (ou deixe agendado) para gerar o viés do dia.
3. Rode `5_live.bat`. O painel do EA mostra posição, resultado do dia e se o motor está ativo.
4. Para parar tudo: `STOP_ligar.bat` (o EA zera e ignora sinais até o próximo pregão).

Para usar a Jev: crie a chave no OpenRouter, rode `setx OPENROUTER_API_KEY sua_chave`, abra um terminal novo e mude `decisor` para `"jev_sombra"` (regras decidem, Jev é só registrada no diário) ou `"jev"`.

Tudo o que o motor faz fica em `dados\diario_live.csv`.

## 5. Protocolo da ponte

Pasta: `%APPDATA%\MetaQuotes\Terminal\Common\Files\jevbridge\`

| Arquivo | Quem escreve | Conteúdo |
| --- | --- | --- |
| `market.json` | EA | candles fechados, bid/ask, posição, patrimônio, resultado do dia |
| `signal.csv` | motor | `id;bar_time;contratos;sl_pts;tp_pts` — posição-alvo com sinal (+comprado, −vendido, 0 zerado) |
| `ack.csv` | EA | `id;OK/FAIL/REJECT;detalhe` |
| `heartbeat.txt` | motor | hora da última volta; se ficar velho, o EA não abre posição |
| `STOP` | você | kill switch |
| `calendario.json` | EA | eventos econômicos de hoje + 3 dias (a cada 30 min) |
| `calendario_historico.csv` | EA (modo Exportar) | eventos passados, para o backtest |

## 6. Camadas de segurança

| Veto | Motor Rust | EA |
| --- | --- | --- |
| Risco por trade e tamanho | sim | teto `InpMaxContratos` |
| Perda diária | `perda_diaria_max_*` | `InpPerdaDiariaMaxBRL` (backup, em R$) |
| Horário | entradas 09:15–17:30, zera 17:50 | zera a partir de `InpHoraZerar` (17:55) |
| Eventos econômicos | sem entradas perto de eventos fortes (calendário do MT5) | — |
| Stop obrigatório | sempre | rejeita sinal sem stop |
| Sinal atrasado / duplicado | — | rejeita `bar_time` antigo e `id` repetido |
| Motor travado | — | heartbeat antigo = não abre posição; stop/alvo continuam no servidor |
| Capital baixo | para abaixo de 50% do inicial | — |

## 7. Limitações conhecidas

- O decisor `regras` é uma **base de comparação**, não uma estratégia validada. Nos dados sintéticos ele perde dinheiro, como esperado num passeio aleatório com custos.
- O EA foi escrito para contas **netting** (B3) e ainda **não foi compilado no MetaEditor** desta máquina. Compile com F7 e teste na demo.
- A camada lenta foi validada até a montagem do grafo de agentes e com o modo `--teste`; a primeira rodada real (com a sua chave) é o teste final. Se algum analista falhar por falta de dados do ticker, tire-o da lista `analistas`.
- A API da Jev está em versão *alpha*; se o formato mudar, ajuste `src/decisor.rs` (`corpo` e `parse`).
- Confira horários de pregão, margem e custos da sua corretora e ajuste o `config.toml`.
- Material técnico para estudo. Não é recomendação de investimento.
