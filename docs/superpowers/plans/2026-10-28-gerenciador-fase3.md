# Gerenciador de robôs — Fase 3 (internet + DeepSeek + eventos) — Plano de implementação

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans. Steps use checkbox (`- [ ]`) syntax.

**Goal:** Trazer números de mercado e notícias da internet, consultar o DeepSeek em horários definidos para classificar o dia (probabilidades das classes ex-post) e vetar robôs, e bloquear entradas em volta de eventos fortes — tudo com cache permanente e degradando para a regra quando algo falha.

**Architecture:** Módulos novos em `gerente/`: `internet.py` (cotações Yahoo + RSS, stdlib), `ia.py` (contexto com teto, chamada DeepSeek compatível com OpenAI, validação da resposta), `agenda.py` (quando consultar e janelas de evento, puro). O `Gerente` passa a usar a última resposta da IA (cache) no score e nos vetos a cada ciclo; a IA só é chamada pela agenda ou pelo botão.

**Tech Stack:** Python 3.13 stdlib (urllib, xml.etree), pytest. API DeepSeek `https://api.deepseek.com/chat/completions` (formato OpenAI, `response_format: json_object`), chave em `GERENTE_CHAVE_EXTERNA` (nome fixo; por decisão do usuário não cita o provedor nem IA).

**Spec:** `docs/superpowers/specs/2026-10-28-gerenciador-robos-design.md` seções 8, 8.3, 8.4, 9 (passos 2, 5 e 6), 9.1 e 12.

## Global Constraints

- IA nunca liga robô: só classifica e veta (spec decisão 10). Veto vale para robôs em **Auto**; robô em **Ligado** forçado é escolha do usuário e não é vetado (decisão minha, registrar na spec).
- Score com IA: classes ex-post (QUEDA_CONTINUA, ALTA_CONTINUA, LATERAL) entram com peso = probabilidade da IA (× 0,5 se amostra fraca); classes ex-ante continuam com peso 1.
- Agenda: 08:40, 09:05, 15 min antes e 15 min depois de cada evento forte do dia (horário do calendário do MT5), botão Atualizar; nenhuma consulta depois do término configurado (`fim_consultas = "17:00"`); teto diário `ia_teto_diario = 10`.
- Bloqueio de evento: de 15 min antes a 15 min depois de cada evento forte, robôs com `bloqueio_evento = true` (padrão) ficam bloqueados para entradas novas (motivo "janela de evento").
- Modelo: `deepseek_modelo` (padrão `deepseek-chat`) editável na tela, salvo em `pasta_dados/config_ia.json`, vale na próxima consulta; contexto máximo `ia_max_tokens_contexto` (padrão 60000, estimado como caracteres/3,5); corte por prioridade (spec 8.3): instruções > classes e números > evento > estatística resumida > lista da regra > notícias (das mais recentes para as mais antigas).
- Fontes da internet em config: `cotacoes = ["ES=F", "EWZ", "USDBRL=X", "^VIX", "DX-Y.NYB", "^TNX"]`, `feeds_rss = [...]` (InfoMoney, Investing BR, CNBC), notícias das últimas 18 h.
- Cache permanente (spec 9.1): cotações, notícias e resposta da IA; falha = última disponível com idade na tela. Resposta inválida da IA: repete 1 vez; depois segue com o cache.
- Commits ao fim de cada tarefa verde (autorizado). Push só quando pedir.

## Review Focus

1. Sem chave / API fora / teto atingido → decisão continua pela regra com a última classificação do cache; tela diz "IA: usando resposta de HH:MM". (Task 4)
2. Resposta da IA com magic que não existe ou tentando "ligar" → ignorado; só vetos de robôs Auto valem. (Task 2)
3. Evento às 15:00 → das 14:45 às 15:15 robôs com bloqueio ficam sem entradas, mesmo com a IA fora. (Task 3)
4. Contexto maior que o teto → corta notícias antigas primeiro, nunca as instruções e os números. (Task 2)
5. Yahoo/RSS fora ou bloqueado → usa cache, sem travar o ciclo (chamadas de rede fora do lock, com timeout). (Task 1)

### Task 1: `internet.py` — cotações e notícias (cache)
### Task 2: `ia.py` — contexto, chamada, validação (puro + http injetável)
### Task 3: `agenda.py` — consultas devidas e janelas de evento (puro)
### Task 4: integração no `Gerente` (score com probabilidades, vetos, bloqueio de evento, consultas fora do lock), API (`POST /api/ia/modelo`), painel (quadro da IA, contador, próximo evento, campo do modelo)
### Task 5: verificação real (sem chave: degrada; com chave: uma consulta real) e commit
