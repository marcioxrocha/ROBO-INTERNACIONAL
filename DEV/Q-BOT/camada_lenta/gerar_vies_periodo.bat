@echo off
chcp 65001 >nul
cd /d "%~dp0"
set PYTHONUTF8=1
if not exist .venv\Scripts\python.exe (
  echo Rode instalar_camada_lenta.bat primeiro.
  pause
  exit /b 1
)
echo Gera o vies do TradingAgents para cada dia util de um periodo passado (para o backtest).
set /p DE=Data inicial (AAAA-MM-DD): 
set /p ATE=Data final (AAAA-MM-DD): 
set /p PAR=Quantos dias ao mesmo tempo (1-6) [4]: 
if "%PAR%"=="" set PAR=4
.venv\Scripts\python.exe gerar_vies.py --de %DE% --ate %ATE% --paralelo %PAR%
pause
