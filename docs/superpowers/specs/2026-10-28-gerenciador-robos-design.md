# Gerenciador de robôs — design

Data: 28/10/2026. Autor do pedido: usuário (dono dos robôs). Situação: aprovado em 28/10/2026.

## 1. Intenção

Hoje o usuário escolhe na mão, olhando notícia e estatística, quais robôs ligar em cada dia (ex.: 28/10, dia de Fed, dois dias após o choque eleitoral de 26/10). Ele quer um programa Python que:

- gere a informação necessária (backtest + resultado real da conta demo) sobre como cada robô se sai em cada **tipo de dia**;
- junte isso com informação da internet (números de mercado, calendário, notícias lidas por IA DeepSeek);
- **decida sozinho** quais robôs ficam ligados no dia, com botão para reavaliar e botão para parar tudo;
- ligue/desligue os robôs sem tirá-los do gráfico, trocando informação com eles **só por arquivo**;
- nunca deixe a soma das perdas máximas do dia dos robôs ligados passar de **55% do capital** (para não levar stop da corretora), verificando isso o tempo todo;
- funcione na conta demo e, depois, na conta real (PROD), que não tem acesso à demo nem ao WIN@R.

Sucesso = em um dia comum o usuário não precisa mexer em nada; num dia atípico o programa liga os robôs que a estatística favorece para aquele tipo de dia e deixa de fora os que historicamente perdem nele; e a conta nunca fica exposta a mais de 55% do capital.

## 2. Objetivos, não-objetivos, anti-objetivos

Objetivos
- Decisão diária automática por robô (ligado/desligado), reavaliada em horários fixos, em torno de eventos e sob demanda.
- Limite de risco (regra B) e número máximo de robôs ligados, verificados continuamente.
- Pacote de estatística gerado no LAB, exportável e importável na PROD.
- Registro de cada decisão para medir depois se a IA ajuda.

Não-objetivos
- Não altera estratégia, parâmetros ou lotes dos robôs (regra do usuário: não mexer em contratos/set). Únicas mudanças nos robôs: a trava de entrada por arquivo e o stop diário (seção 5).
- Não reotimiza robôs.
- Não anexa/desanexa EA fisicamente do gráfico.

Anti-objetivos (seria fracasso mesmo "funcionando")
- A IA ligar um robô que a estatística não sustenta (o teste JEV de 01/10/2026 mostrou IA decidindo direto com PF 1,07 contra 1,98 das regras).
- Robô operando sem o Python saber (arquivo velho, Python caído) e estourando o limite de 55%.
- Pacote baseado em resultado inválido (tick real em símbolo errado, binário velho em cache).
- Travar o MT5 de produção ou derrubar robôs durante o pregão.

## 3. Decisões do usuário (como ele decidiu)

1. O programa roda sozinho; a tela tem **Atualizar decisão** e **Parar tudo**.
2. **Parar tudo** = impedir novas entradas. Não zera posições abertas.
3. Robôs ficam sempre anexados; cada um ganha uma checagem de arquivo de controle. As novas versões ficam na pasta **GERENCIAVEIS**.
4. Limite de risco = **regra B**: soma das perdas máximas possíveis no dia dos robôs ligados ≤ 55% do capital.
5. Robôs gerenciados = os da pasta **HOMOLOG**: CCI v24, DELTA v23, DELTA v24, QUEN v34, ROMEO v13, TANGO v3. (O magic do DELTA v23 já foi corrigido pelo usuário.)
6. Robôs sem stop diário ganham **stop diário de R$ 250**; o erro do stop do ROMEO (só contava operações fechadas) deve ser corrigido.
7. Ao bater o stop diário (contando resultado aberto) o robô **zera a posição** e para no dia.
8. Deve usar IA, **DeepSeek**, com tamanho de contexto ajustável para caber toda a informação.
9. Consultas à IA também em torno de eventos americanos da tarde/manhã (Fed, payroll, CPI), não só pré-abertura.
10. **Híbrido**: a IA classifica o dia; a regra escolhe os robôs pela estatística; a IA pode **vetar** um robô escolhido, mas **nunca ligar** um que a regra deixou de fora.
11. A estatística deve se basear **principalmente em WIN@R (tick real) e na conta demo**; WIN$ (5 anos, OHLC) pode ser usado como reserva para tipos de dia raros.
12. Dois papéis: **LAB** (esta máquina, tem WIN@R e demo) gera e exporta o pacote; **PROD** importa. Importar/exportar tem de ser fácil e visível.
13. Tela: **painel único** (aprovado o modelo "v2" do companion visual: `.superpowers/brainstorm/171-1793215537/content/tela-principal-v2.html`).
14. Troca de informação entre robôs e Python apenas por sistema de arquivos.
15. **O gerenciador não pode exigir dados recentes para funcionar corretamente.** Pacote antigo, internet fora, IA fora ou dado de mercado faltando nunca impedem a decisão: ele decide com o que tiver e mostra na tela o que está velho ou faltando (princípio "degrada, não trava" — seção 9.1).

## 4. Visão geral da arquitetura

```
             LAB (esta máquina)                                 PROD (conta real)
 ┌───────────────────────────────────────┐          ┌──────────────────────────────────┐
 │ Python gerenciador (papel=LAB)        │  pacote  │ Python gerenciador (papel=PROD)  │
 │  - gera pacote: backtests WIN@R/WIN$  │ ───────► │  - importa pacote                │
 │    via MCP do MT5 + deals da demo     │          │  - decide o dia (regra + IA)     │
 │    via pacote MetaTrader5             │ ◄─────── │  - monitora risco                │
 │  - decide/monitora a própria conta    │  diário  │                                  │
 └──────────────┬────────────────────────┘          └───────────────┬──────────────────┘
                │ arquivos (Common\Files\GERENCIADOR\<login>\)       │
 ┌──────────────┴───────────────┐                    ┌──────────────┴───────────────┐
 │ MT5: robôs GERENCIAVEIS      │                    │ MT5: robôs GERENCIAVEIS      │
 │  + serviço exportador        │                    │  + serviço exportador        │
 └──────────────────────────────┘                    └──────────────────────────────┘
```

- Um único programa Python com `papel = LAB | PROD` no arquivo de configuração. No papel LAB ele também faz tudo que a PROD faz (decide e monitora a conta onde está).
- O Python faz o papel de "app ponte" da regra da casa (robôs nunca acessam rede; quem fala com a internet é o app, robôs só trocam arquivos). O usuário pediu Python, então o app é Python, não Rust.
- Fatos verificados em 28/10 nesta máquina: o terminal está logado na demo `XPMT5-DEMO` (login 516479991), conta **hedging** (`margin_mode=2`), e `MetaTrader5` (pacote Python 5.0.5328, instalado no site do usuário — não usar `python -I`) lê `history_deals_get` com magic por negócio (27–28/10: magics 4023, 4024, 4025, 16023, 16029, 16030, 16031, 16033). Hedging = cada robô tem a própria posição; P/L por magic é bem definido.

## 5. Robôs em GERENCIAVEIS

### 5.1 Estrutura
- `ROBOS/GERENCIAVEIS/<ROBÔ - vXX>/` copiado da HOMOLOG, mais cópias próprias de `BASE/` e `INCLUDES/` em `GERENCIAVEIS/` (o QUEN v34 inclui `../../BASE`, que passará a resolver para `GERENCIAVEIS/BASE`). HOMOLOG fica intocada.
- Um include compartilhado novo, `GERENCIAVEIS/INCLUDES/gerenciavel.mqh`, com toda a lógica abaixo. Cada robô recebe só as chamadas (hook antes de enviar qualquer ordem de entrada, hook no OnTick/OnTimer para o stop e o status).
- Magic, set e parâmetros iguais aos da HOMOLOG. **Decisão minha:** manter o mesmo magic, para que o histórico da demo continue valendo como estatística; consequência: nunca rodar a versão HOMOLOG e a GERENCIAVEIS do mesmo robô na mesma conta (o Python alerta se encontrar negócios do magic sem status file correspondente).
- Horários continuam como `ENUM_TIMES` + `retornaData()` (regra da casa). OnTester composto da casa não é alterado.

### 5.2 Trava de entrada (controle)
- Arquivo por robô: `Common\Files\GERENCIADOR\<login>\ctl_<magic>.txt` (escrita atômica: grava `.tmp` e renomeia). Conteúdo mínimo: `data=AAAA-MM-DD`, `estado=LIGADO|DESLIGADO`, `motivo=...`, `seq=<n>`, `ts=<epoch>`.
- Arquivo global `STOP` na mesma pasta = Parar tudo.
- Arquivo `heartbeat.txt` gravado pelo Python a cada poucos segundos.
- **Falha fechada (ao vivo):** sem arquivo, `data` diferente de hoje, `estado=DESLIGADO`, `STOP` presente ou heartbeat com mais de 10 min → o robô não abre entrada nova. Posições abertas continuam sendo geridas normalmente (SL/TP/trailing/fechamento do dia).
- **No Strategy Tester (`MQL_TESTER`)** a trava é ignorada (sempre ligado) para que os backtests do pacote funcionem; o stop diário vale.
- Ordens pendentes (decisão do usuário, 28/10): ao passar para desligado (inclusive Parar tudo e bloqueio de evento), o robô **cancela as pendentes do seu magic** e mantém as posições abertas. Enquanto desligado, não envia pendente nova.

### 5.3 Stop diário com resultado aberto
- Perda do dia por magic = P/L realizado do dia (deals do magic) + P/L aberto das posições do magic.
- Ao atingir o limite: cancela pendentes do magic, zera as posições do magic e bloqueia novas entradas até o fim do dia (decisão 7).
- Limite por robô: CCI v24 **R$500** (decisão do usuário em 28/10, após a regressão mostrar que R$100 contando o aberto custava R$1.795 em 2026; o stop próprio do CCI, R$100 só realizado, continua no set), QUEN v34 R$130, ROMEO v13 R$109 e R$250 para DELTA v23, DELTA v24 e TANGO v3. Input novo `InpStopDiarioGerente` com esses valores no set de cada um.
- **Decisão minha:** o stop com resultado aberto vale para os 6 robôs, não só para os 3 sem stop e o ROMEO. Motivo: o stop original do QUEN também conta só o realizado (pior dia real −R$523 com stop de R$290); sem isso a conta dos 55% fica subestimada. O stop original de cada robô continua existindo; o novo é uma camada a mais.

### 5.4 Status (robô → Python)
- `status_<magic>.json` a cada ~10 s (e em cada evento de ordem): nome do programa, `#property version`, magic efetivo, stop diário efetivo, P/L realizado do dia, P/L aberto, nº de posições, nº de pendentes, estado da trava visto pelo robô, se bateu o stop, horário de término do dia do robô (para o Python saber até quando consultar a IA).
- O Python compara com o cadastro de robôs (versão, magic, stop esperados). Divergência → robô marcado como "inválido": não conta como ligável e aparece em vermelho. Motivo: em 20/10 o DELTA v23 rodou na demo com inputs padrão em vez do set.

### 5.4b Conta pelo MCP do MetaTrader (pedido do usuário, 28/10)
O Python também lê a conta (demo e produção) pelo servidor MCP nativo do MT5 (`get_trading_account_info`, `get_trading_open_positions`, `get_trading_history_orders` com deals; todos trazem `magic_number`). Ordem das fontes: MCP → `conta.json` do exportador → último valor do cache. O cliente MCP do gerenciador só chama ferramentas de leitura (lista fixa); nunca as ferramentas `trade_*`. Token por variável de ambiente (`MT5_MCP_TOKEN`), nunca no arquivo de configuração. Na fase 2 o calendário e os candles diários também podem vir do MCP (`economic_calendar_list_values`, `get_chart_history`), com o exportador como reserva.

### 5.5 Serviço exportador (MQL5 Service)
- Um Service MQL5 em `GERENCIAVEIS/` (decisão minha: o pacote Python `MetaTrader5` não dá acesso ao calendário econômico; o serviço fornece tudo por arquivo, igual em LAB e PROD) grava em `Common\Files\GERENCIADOR\<login>\`:
  - `conta.json`: saldo, patrimônio, margem, posições e deals do dia por magic;
  - `calendario.json`: eventos do dia e do dia seguinte (BRL e USD, importância alta/média) com horário local;
  - `d1.json`: últimas ~30 barras D1 do WIN e do WDO (contrato vigente; para os tipos de dia).

### 5.6 Regressão obrigatória
- Para cada robô: backtest WIN$ OHLC 5a e WIN@R tick real com `InpStopDiarioGerente` desligado (valor enorme) deve dar **exatamente** os mesmos trades e P/L da versão HOMOLOG. Depois roda com o stop ligado para medir o efeito.

## 6. Tipos de dia (classes)

Toda classe precisa ser calculável no histórico, para ter estatística. Classes calculadas pelo Python (determinísticas, sem IA):

| Classe | Regra | Quando se sabe |
|---|---|---|
| CHOQUE_D1 | ontem WIN ≤ −2% e WDO ≥ +1%, ou \|ret WIN\| ≥ 3%, ou range ≥ 4% | antes da abertura |
| CHOQUE_D2 | anteontem foi choque | antes da abertura |
| EVENTO | evento de alto impacto (Fed, Copom, payroll, CPI, IPCA) hoje | antes da abertura |
| CALMO / NORMAL / VOLATIL | range(ontem) / mediana(range 20 dias anteriores) < 0,8 / entre / > 1,3 (mesmo critério do QUEN v32) | antes da abertura |
| GAP_BAIXA / GAP_ALTA / SEM_GAP | abertura das 09:00 vs fechamento anterior ≤ −1% / ≥ +1% | 09:05 |

Classes só conhecidas no fechamento, que entram **apenas** como probabilidade dada pela IA: QUEDA_CONTINUA (fechou ≤ −2%), ALTA_CONTINUA (≥ +2%), LATERAL. No histórico elas são rotuladas pelo fechamento real, para ter estatística.

Os limiares acima são os usados nas análises de 26–27/10; ficam no arquivo de configuração.

## 7. Pacote de estatística (LAB)

### 7.1 Conteúdo
Para cada robô × classe: nº de dias, média líquida por dia, % de dias negativos, pior dia, soma; separado por fonte (demo, WIN@R tick real, WIN$ OHLC). Líquido = desconto de **R$0,51 por contrato por lado** (o tester roda com comissão zero). Mais: período de cada fonte, versão/magic/stop/hash do set e tamanho do `.ex5` de cada robô, data de geração.

### 7.2 Combinação das fontes
- Peso: demo > WIN@R > WIN$. Decisão minha de partida: estatística da classe = média ponderada por nº de dias com pesos demo 3, WIN@R 2, WIN$ 1.
- WIN$ só entra numa classe quando demo + WIN@R somarem menos de 10 dias nela; a célula é marcada "amostra fraca" e o score dela é reduzido (seção 9).
- Classe sem estatística para um robô: usa a média geral do robô (todos os dias) para aquela classe, marcada "amostra fraca". Robô sem estatística nenhuma: ver seção 9.1.

### 7.3 Geração
- Botão **Gerar pacote** (e opcional agendado, ex.: sábado). Roda assíncrono, sem travar a tela; barra de progresso.
- Demo: `MetaTrader5.history_deals_get` desde o início do magic na demo, só deals dos magics cadastrados.
- Backtests via servidor MCP do MT5 desta máquina (helper existente `c:\tmp\mt5mcp\mcp_call.ps1`; fluxo `tester_prepare_config` → `tester_run_backtest` → `tester_wait` → `tester_get_report`), usando os `.ex5` de **GERENCIAVEIS** com stop ligado:
  - WIN@R `real ticks` de 18/06/2026 até ontem;
  - WIN$ `m1 ohlc` últimos 5 anos.
- Armadilhas que o código tem de tratar (conhecidas da casa):
  - conferir `symbol` no JSON do relatório: tem de ser `WIN@R` (pedir símbolo errado cai em silêncio para WIN$); nunca `real ticks` em WIN$;
  - o terminal guarda em cache o `.ex5` do primeiro acesso: comparar `size` de `get_expert_advisor_parameters` com o arquivo no disco; se diferente, avisar que é preciso reiniciar o terminal e não gerar o pacote com aquele robô;
  - config e inputs do tester precisam estar sob `MQL5\Profiles\Tester`;
  - quotes do WIN@R antes de 09:00 são lixo e há janelas de book podre conhecidas (todo dia 18:20–18:30 e datas específicas, ver memória `winr-janelas-book-podre`): trades com fill nesses horários são descartados da estatística;
  - backtests rodam no terminal de uso do usuário: nunca mexer no Strategy Tester durante uma geração; uma geração por vez.
- Incremental: só refaz o backtest de um robô se o `.ex5`, o set ou o período mudaram.

### 7.4 Exportar / importar
- Exportar gera um arquivo único `pacote_AAAAMMDD_HHMM.zip` (JSON dentro), com botão visível no bloco "📦 Pacote" (LAB).
- Importar (PROD e LAB) valida só o formato do arquivo. A **idade do pacote nunca bloqueia nada**: um pacote de semanas atrás continua sendo usado normalmente; a tela apenas mostra a data (informativo, sem alarme).
- Se a versão do robô no pacote for diferente da que está rodando (ex.: o `.ex5` foi recompilado depois), a estatística antiga continua valendo e a tela mostra um aviso amarelo "estatística de versão anterior". Não desliga o robô por isso.
- O pacote importado fica guardado; importar um novo substitui o anterior. Sem nenhum pacote importado, vale a seção 9.1.
- No sentido inverso, a PROD exporta `diario_prod_AAAAMMDD.zip` (decisões, vetos, resultado real por magic) para o LAB importar e medir os vetos (seção 11).

## 8. Internet e IA

### 8.1 Dados de mercado (sem IA)
Fontes gratuitas sem chave (decisão minha; ex.: Yahoo Finance): futuro S&P (ES=F), EWZ, USD/BRL, DXY, VIX, Treasuries 10a. Coletados antes de cada consulta. Calendário vem do `calendario.json` (seção 5.5).

### 8.2 Notícias
Lista configurável de feeds RSS (pt-BR e EUA, mercado/macroeconomia). O builder escolhe a lista inicial. Notícias das últimas ~18 h.

### 8.3 DeepSeek
- Chave em variável de ambiente `GERENTE_CHAVE_EXTERNA` (nome fixo; por decisão do usuário não cita o provedor nem IA) (nunca no arquivo de configuração). Modelo, URL e **tamanho máximo de contexto** são parâmetros.
- **Nome do modelo editável pelo usuário (pedido de 28/10):** texto livre (`deepseek_modelo` no `config.toml`, padrão `deepseek-chat`) e também um campo de texto na tela, ao lado do contador de consultas, com botão Salvar. O valor salvo pela tela fica persistido em `pasta_dados` e vale a partir da próxima consulta, sem reiniciar o programa; o diário registra o modelo usado em cada consulta. O programa não valida o nome contra uma lista: se a API recusar, a consulta falha, a tela mostra o erro e vale a seção 9.1 (usa a última classificação do cache).
- Montagem do contexto por prioridade; se não couber, corta-se de baixo para cima: (1) instruções e formato de saída, (2) classes já calculadas e números de mercado, (3) evento atual/resultado do evento, (4) tabela resumida da estatística dos robôs, (5) lista de robôs escolhida pela regra, (6) notícias, das mais recentes/relevantes para as menos.
- Saída obrigatória em JSON: probabilidades de QUEDA_CONTINUA / ALTA_CONTINUA / LATERAL (somam 1), sinalização de surpresa no evento, justificativa curta (≤ 3 frases), e lista de vetos `{magic, motivo}`. Resposta inválida → repete uma vez; se falhar de novo, segue sem IA (só regra) e mostra o aviso.
- Uma consulta faz classificação **e** veto (a lista da regra é calculada com as probabilidades da consulta anterior; se for a primeira do dia, a regra roda com probabilidades neutras e a IA veta sobre essa lista). Decisão minha para gastar uma chamada por momento em vez de duas.

### 8.4 Agenda de consultas
- 08:40 (pré-abertura) e 09:05 (gap real).
- Para cada evento de alto impacto dentro da janela de operação de algum robô: 15 min antes (decide bloqueio) e 15 min depois (lê o resultado e reclassifica).
- Botão Atualizar decisão = consulta manual.
- Nenhuma consulta depois do término do último robô ligado. Teto diário configurável, padrão 10.

## 8.5 Choque no pregão e liberação de vetos (decisão do usuário, 28/10)
- **Movimento brusco:** a cada minuto o gerenciador mede quanto WIN e WDO andaram nos últimos `choque_janela_min` (15) minutos (barras de 5 min pelo MCP). Passou de `choque_win_pct` (1,0%) ou `choque_wdo_pct` (0,7%) → consulta extra fora da agenda, no máximo uma a cada `choque_intervalo_min` (30) minutos, contando no teto diário. Essa consulta **só pode vetar mais**: liberar veto automaticamente foi descartado (entrar no meio do dia depois de choque é o pior regime dos robôs; notícia é a entrada mais fácil de enganar; custo assimétrico).
- **Liberar vetos:** só por decisão do usuário — botão "Liberar vetos de hoje" (limpa os vetos do dia e refaz a decisão, mesmo depois do congelamento; consulta seguinte pode vetar de novo) ou modo Ligado no robô.

## 9. Regra de decisão

1. Classes determinísticas do momento (seção 6) + probabilidades da IA.
2. Score de cada robô = soma, sobre as classes ativas, de peso × média líquida/dia do robô na classe; peso = 1 para classe determinística ativa, = probabilidade para classe vinda da IA; células "amostra fraca" com peso × 0,5 (decisão minha de partida, configurável). O builder pode usar média ponderada em vez de soma, desde que seja a mesma fórmula na tela e no diário.
3. Candidatos = robôs válidos (status confere, pacote confere) com score > 0, ordenados por score.
4. Liga em ordem enquanto: nº de ligados < `max_robos` (padrão 4) e soma dos stops diários dos ligados ≤ 55% × capital.
5. Aplica os vetos da IA (só remove).
6. Evento: de 15 min antes a 15 min depois de um evento de alto impacto, todos os robôs ficam bloqueados para entrada nova (decisão minha de partida; configurável por robô). Base: em dia de Fed, os fechamentos do DELTA entre 14:30 e 17h tiveram média −R$153.
7. Grava os `ctl_<magic>.txt` e uma linha no diário.

Capital = parâmetro (`capital`, hoje R$2.600). Não usa o saldo da conta demo (R$ 890 mil) para a regra dos 55%.

### 9.0 Modo de cada robô (fase 2, decisão do executor em 28/10)
Cada robô tem um modo escolhido na tela: **Auto** (padrão: a regra decide pelo score do pacote nas classes do dia), **Ligado** (forçado: entra primeiro na fila, ainda sujeito ao máximo de robôs e aos 55%) ou **Desligado** (forçado). O corte por risco durante o pregão nunca muda o modo salvo. A decisão é recalculada a cada ciclo, mas **depois de `congelar_auto_apos` (09:05) o Auto só desliga**: quem ficou fora não entra no meio do pregão (a estatística é de dia inteiro); a primeira decisão do dia, o botão Atualizar e a troca manual de modo refazem a lista (revisão da fase 2, 28/10); as classes do dia são relidas a cada minuto (MCP → `d1.json`/`calendario.json` do exportador → cache) e na hora no botão Atualizar. Sem pacote, robôs em Auto ficam desligados.

### 9.1 Degrada, não trava

Nenhuma entrada da decisão é obrigatória para o gerenciador funcionar.

**Cache permanente (decisão do usuário, 28/10):** toda informação obtida com sucesso (pacote, números de mercado, notícias, resposta da IA, `calendario.json`, `d1.json`) é gravada em disco com a data/hora em que foi obtida e **nunca expira**. Quando a fonte falha, usa-se **a última informação disponível** do cache, mostrando na tela a idade dela. O cache sobrevive a reinício do programa e da máquina.

| Falta / dado velho | Comportamento |
|---|---|
| Pacote antigo | Usa normalmente; mostra a data. |
| Nenhum pacote importado (cache vazio) | Robô entra como "sem estatística": não é ligado pela regra automática, mas o usuário pode ligá-lo manualmente na tela (respeitando máximo de robôs e 55%). Mostra "sem pacote". |
| Versão do robô ≠ versão do pacote | Usa a estatística antiga; aviso amarelo. |
| Internet / números de mercado fora | Usa os últimos números do cache, com a idade na tela. |
| DeepSeek fora, sem chave ou teto diário atingido | Usa a última classificação e os últimos vetos da IA do cache (mostrando de quando são). Só sem nenhuma resposta no cache decide pela regra com probabilidades neutras e sem vetos. |
| `d1.json` ou `calendario.json` ausente | Usa a última versão do cache. Só com cache vazio as classes dependentes ficam "desconhecidas" (não pesam) e não há bloqueio de evento automático. |
| Notícias fora | Usa as últimas notícias do cache. |

O que continua sempre obrigatório, porque é segurança e não informação: o limite de 55%, o máximo de robôs, o stop diário nos robôs e a falha fechada da trava (seção 5.2). Esses usam apenas dados locais da conta (`conta.json` e status files), não dependem do pacote nem da internet.

### 9.2 Perda máxima do dia de cada robô vem dos dados (decisão do usuário, 28/10)
A "perda máxima do dia" que entra na regra dos 55% é **calculada dos dados gerados**, não do set nem de estimativa: o pior dia líquido (R$0,51 por contrato por lado) entre todas as fontes disponíveis — conta demo (pelo MCP), WIN@R tick real e WIN$ OHLC. Gravada em `pasta_dados/risco_robos.json` (`python -m gerente.risco_dados`), lida a cada ciclo; na fase 2 passa a fazer parte do pacote. Sem esse arquivo (ou sem o robô nele), usa o número do cadastro e a tela avisa ("risco sem dados gerados"). O stop do gerenciador dentro do robô ficou desligado por decisão do usuário (ele vai ajustar os stops nos setups), então a regra dos 55% controla quais robôs podem abrir entradas; ela não zera posições já abertas.

## 10. Monitor contínuo (durante o pregão)

A cada poucos segundos, lendo `conta.json` e os status files:
- Orçamento usado = perda realizada do dia de **todos** os robôs (inclusive os já desligados ou stopados) + soma dos stops diários remanescentes dos robôs ligados (stop − perda já sofrida pelo robô hoje).
- Se o orçamento usado passar de 55% × capital: desliga, do menor score para o maior, até voltar a caber.
- Robô que bateu o stop diário: marcado como parado no dia e não volta.
- Alarmes visíveis na tela: robô sem status (EA fora do ar), status com versão/magic/stop diferente, negócio de magic sem robô GERENCIAVEIS (instância duplicada ou versão HOMOLOG rodando junto), heartbeat do serviço exportador parado.

## 11. Diário e medição da IA

- Uma linha JSON por decisão: horário, motivo (agenda/evento/manual/monitor), classes, números de mercado, resposta crua da IA, lista da regra, vetos, estado final por robô.
- No fim do dia: P/L líquido real por magic.
- Robôs vetados não operam, então o efeito do veto é medido no LAB: ao importar o diário da PROD (ou usar o próprio), o LAB roda o robô vetado em WIN@R tick real naquele dia e registra "veto salvou R$ X / custou R$ X". A tela do LAB mostra o acumulado.

## 12. Tela (painel único v2) e operação

- Python serve uma página local (`localhost`) e abre o navegador; decisão minha: interface web local, porque o modelo aprovado é HTML e funciona igual nas duas máquinas.
- Conteúdo aprovado: cabeçalho com data/hora, **Atualizar decisão**, **Parar tudo** (cria/remove o arquivo `STOP`; o botão vira "Retomar"); bloco **📦 Pacote** em destaque (PROD: idade e conferência + Importar; LAB: Gerar pacote com progresso + Exportar + Importar); barra de risco (usado × 55% do capital) e robôs ligados × máximo; quadro do dia (classes, probabilidades e justificativa da IA, próximo evento e janela de bloqueio); tabela de robôs (regra, IA, estado, stop, P/L do dia); linha do tempo das decisões e contador de consultas à IA; campo de texto com o nome do modelo DeepSeek (editável, botão Salvar).
- Inicia com o Windows (Agendador de Tarefas) antes das 08:40. Configuração em `config.toml`: papel, capital, `risco_max_pct=0.55`, `max_robos=4`, stops, horários de consulta, teto de consultas, janela de evento (±15 min), modelo/URL/contexto da IA, feeds RSS, cadastro dos robôs.
- Código Python em `ROBOS/ferramentas/gerenciador/` (decisão minha).

## 13. Perguntas respondidas (28/10)

1. Pendentes de robô desligado / Parar tudo: cancelar as pendentes do robô, manter posições (seção 5.2).
2. Ordem de construção: as 4 fases da seção 14, aprovadas.

## 14. Fases (aprovadas)

1. **Base segura, sem IA:** robôs em GERENCIAVEIS (trava, stop com resultado aberto, status) + serviço exportador + Python com tela, liga/desliga manual por robô, Parar tudo, máximo de robôs, limite de 55% e monitor. Já útil sozinho.
2. **Pacote:** geração no LAB (demo + WIN@R + WIN$), exportar/importar, classes determinísticas e regra de decisão automática.
3. **Internet e IA:** números de mercado, notícias, DeepSeek (classificação + veto), agenda de consultas e bloqueio de evento.
4. **Diário e medição:** diário PROD→LAB e medição dos vetos.

## 15. Deixado para o builder

- Ponto exato de inserção dos hooks em cada robô (cada um envia ordens de um jeito; os baseados na BASE podem centralizar em `GERENCIAVEIS/BASE`).
- Formato interno dos JSON, biblioteca web do Python, lista inicial de feeds RSS, tratamento de fuso/horário de verão dos EUA (usar o horário do calendário do MT5).
- Compilação: sempre pelo PowerShell (`metaeditor64.exe /compile:`; Git Bash corrompe o argumento) e com o MetaEditor fechado; após recompilar, o terminal precisa ser reiniciado para o tester enxergar o binário novo.
