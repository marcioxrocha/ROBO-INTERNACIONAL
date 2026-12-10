@echo off
chcp 65001 >nul
cd /d "%~dp0"
echo === Instalando a camada lenta (TradingAgents da Tauric Research) ===
where uv >nul 2>nul
if errorlevel 1 (
  echo Instalando o uv (gerenciador de Python^)...
  winget install --id astral-sh.uv -e --accept-source-agreements --accept-package-agreements
  echo Feche e rode este script de novo para o PATH ser atualizado.
  pause
  exit /b 0
)
uv venv --python 3.12 .venv
if errorlevel 1 goto :erro
rem Versao fixa do TradingAgents (v0.5.1, commit 35543d0248bf).
rem Atencao: NAO use "pip install tradingagents": o pacote com esse nome no PyPI e outro.
uv pip install --python .venv\Scripts\python.exe https://github.com/TauricResearch/TradingAgents/archive/35543d0248bf89fcb92b17a15858ad0c0e940687.zip
if errorlevel 1 goto :erro
.venv\Scripts\python.exe gerar_vies.py --teste
echo.
echo Instalado. Defina a chave uma vez:  setx OPENROUTER_API_KEY sua_chave
echo Depois rode gerar_vies.bat (ou agendar_vies.bat para rodar todo dia util).
pause
exit /b 0
:erro
echo ERRO na instalacao.
pause
exit /b 1
