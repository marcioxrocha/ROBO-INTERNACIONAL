# Gerenciador de robôs — Fase 4 (diário e medição dos vetos) — Plano de implementação

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans. Steps use checkbox (`- [ ]`) syntax.

**Goal:** Registrar cada decisão do dia num diário (o que a regra queria, o que a análise vetou, o estado final de cada robô e o resultado real), levar o diário da PROD para o LAB e medir, no LAB, quanto cada veto da análise salvou ou custou.

**Architecture:** `gerente/diario.py` (puro: registro em JSONL só quando algo muda, fechamento do dia, zip de exportação/importação) e `gerente/medicao.py` (puro: cruza vetos do diário com o resultado que o robô teria tido no dia, a partir dos relatórios de backtest do WIN@R tick real; resumo acumulado). Integração no `Gerente` (registro no ciclo) e na tela (exportar/importar diário; bloco "Vetos medidos" no LAB).

**Spec:** seção 11 da spec (`docs/superpowers/specs/2026-10-28-gerenciador-robos-design.md`), fase 4 da seção 14.

## Global Constraints

- Diário em `pasta_dados/diario/AAAA-MM-DD.jsonl`, uma linha por mudança de decisão (não a cada 2 s): horário, motivo (ciclo/manual/agenda/evento), classes, resumo da análise (hora, probabilidades, vetos, modelo), por robô {modo, score, efetivo, motivo, pl_dia}. Última linha do dia = fechamento com P/L líquido por magic (R$0,51 por contrato por lado não entra aqui: P/L como a conta reporta).
- Diário nunca guarda a chave nem cabeçalhos de API.
- Exportar diário: `diario_<papel>_<login>_AAAAMMDD_HHMM.zip` com todos os dias; importar no LAB em `pasta_dados/diarios_importados/<papel>_<login>/` (idempotente: reimportar substitui o mesmo dia).
- Medição: para cada (dia, magic) vetado, resultado que o robô teria = P/L líquido do dia no relatório WIN@R tick real (mesmo xlsx do pacote, sem os dias de book podre); dia sem dado = "sem medida" (nunca zero). Veto "salvou" quando o resultado teria sido negativo.
- Mesma proteção da tela (X-Gerente, Host local) em todas as rotas novas.
- Commits ao fim de cada tarefa verde. Push só quando pedir.

## Review Focus

1. Gerenciador reiniciado no meio do dia → diário continua no mesmo arquivo, sem duplicar o fechamento.
2. Diário importado duas vezes → não duplica vetos na medição.
3. Veto num dia sem relatório WIN@R → aparece como "sem medida", não entra no total.
4. Diário corrompido (linha quebrada) → a linha é pulada, o resto vale.
5. Zip de diário inválido → erro claro, nada é apagado.

### Task 1: `diario.py` — registro, fechamento, exportar/importar (puro)
### Task 2: `medicao.py` — vetos × resultado do dia, resumo (puro)
### Task 3: integração no `Gerente`, API (`GET /api/diario/exportar`, `POST /api/diario/importar`, `GET /api/vetos`) e painel
### Task 4: verificação real e commit
