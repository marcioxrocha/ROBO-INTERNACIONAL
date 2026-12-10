# Teste real com Jev e LLM (TradingAgents)

**Jeito mais fácil:** depois da Parte 1, rode `TESTE_IA.bat` (na pasta Q-BOT). Ele faz as Partes 2 e 3 sozinho para o período escrito no topo do arquivo (padrão: 06/04 a 06/07/2026, 3 meses) e abre uma tabela comparando as 4 versões. Para mudar o período, edite as linhas `set DESDE=` e `set ATE=` no Bloco de Notas, ou digite outras datas quando ele perguntar.

Objetivo: comparar, **no mesmo período**, quatro versões do robô e ver se a IA melhora o resultado:

| Versão | Decisor | Viés diário (LLM) |
| --- | --- | --- |
| A | regras | não |
| B | Jev | não |
| C | regras | sim |
| D | Jev | sim |

Tudo o que a IA responde fica em cache: repetir um teste no mesmo período não gasta nada.

## Parte 1 — preparar (uma vez)

1. Rode `jev-trader\1_instalar_rust.bat` e depois `jev-trader\2_compilar.bat`.
2. Crie a chave em openrouter.ai → **Keys** → *Create Key* e coloque uns US$ 10 de crédito.
3. No Prompt de Comando: `setx OPENROUTER_API_KEY "sk-or-..."`. Feche e abra o terminal.
4. Abra o terminal na pasta `jev-trader` e teste a Jev (custo menor que US$ 0,001):
   ```
   jev-trader.exe testar-jev
   ```
   Deve aparecer a resposta com `p_alta`, `p_baixa` e `conviccao`. Se der erro, me mande a mensagem.

## Parte 2 — Jev contra regras (3 meses)

5. **A — regras (grátis):**
   ```
   jev-trader.exe simular --desde 2026-04-01 --ate 2026-07-06
   ```
6. **B — Jev** (~4.800 chamadas, cerca de US$ 0,10, uns 30 minutos):
   ```
   jev-trader.exe simular --desde 2026-04-01 --ate 2026-07-06 --decisor jev --confirmar-custo
   ```

## Parte 3 — com o viés do TradingAgents (1 mês)

7. Rode `camada_lenta\instalar_camada_lenta.bat` (instala Python 3.12 e o TradingAgents; no fim faz um teste sem custo).
8. Rode `camada_lenta\gerar_vies_periodo.bat` com **2026-06-08** a **2026-07-03** (20 dias úteis). Ele mostra o custo estimado (~US$ 9 com os modelos atuais) e pede confirmação. Os arquivos vão para `jev-trader\dados\vies_historico\`.
9. **C — regras + viés** e **D — Jev + viés**, no mesmo mês:
   ```
   jev-trader.exe simular --desde 2026-06-08 --ate 2026-07-03
   jev-trader.exe simular --desde 2026-06-08 --ate 2026-07-03 --decisor jev --confirmar-custo
   ```
10. Para ter A e B **nesse mesmo mês**, renomeie a pasta `dados\vies_historico` (por exemplo, para `vies_historico_off`), rode os dois comandos do passo 9 de novo (já em cache, custo zero) e depois volte o nome.

## Parte 4 — como decidir

- Os relatórios ficam em `jev-trader\saida\relatorio_*.html`. Compare fator de lucro, retorno e queda máxima.
- **Vale continuar** se a Jev (B ou D) tiver fator de lucro **≥ 1,5** e claramente acima das regras (A) no mesmo período.
- 1 mês é pouco para concluir. Se a Jev for promissora, rode ela nos 5 anos (~US$ 1,50, algumas horas, com cache) e o walk-forward.
- Se a IA não melhorar, não vale pagar VPS nem o TradingAgents diário.

Quando terminar, me avise: eu leio os relatórios direto na pasta.
