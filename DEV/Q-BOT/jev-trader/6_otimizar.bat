@echo off
chcp 65001 >nul
cd /d "%~dp0"
if not exist jev-trader.exe (
  echo Rode 2_compilar.bat primeiro.
  pause
  exit /b 1
)
set HIST=dados\historico_WIN.csv
if not exist "%HIST%" (
  echo Nao achei %HIST%. Rode converter_ticks.bat ou copiar_historico.bat antes.
  pause
  exit /b 1
)
jev-trader.exe otimizar --historico "%HIST%"
pause
