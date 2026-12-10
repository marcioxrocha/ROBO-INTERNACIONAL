@echo off
chcp 65001 >nul
cd /d "%~dp0"
rem Testa a ponte por arquivos sem o MetaTrader: um EA simulado le um CSV
rem e o motor responde. Usa a pasta de teste "teste_ponte".
if not exist jev-trader.exe (
  echo Rode 2_compilar.bat primeiro.
  pause
  exit /b 1
)
if not exist dados\historico_SINTETICO.csv jev-trader.exe gerar-sintetico --anos 0.1
start "motor (teste)" cmd /k jev-trader.exe --ponte teste_ponte live
timeout /t 2 >nul
jev-trader.exe --ponte teste_ponte ea-simulado --historico dados\historico_SINTETICO.csv --pregoes 1 --ms-por-candle 300
echo.
echo Teste terminado. Veja teste_ponte\ack.csv e a janela do motor (pode fechar).
pause
