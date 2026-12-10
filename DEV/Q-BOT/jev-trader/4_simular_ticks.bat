@echo off
chcp 65001 >nul
cd /d "%~dp0"
if not exist jev-trader.exe (
  echo Rode 2_compilar.bat primeiro.
  pause
  exit /b 1
)
echo Arquivo de ticks do MT5 (Date Time Bid Ask Last Volume [Flags]) ou uma PASTA com varios.
echo Dica: arraste o arquivo para esta janela e aperte Enter.
set /p TICKS=Caminho: 
set TICKS=%TICKS:"=%
if not exist "%TICKS%" (
  echo Nao achei: %TICKS%
  pause
  exit /b 1
)
set /p PRECO=Preco dos ticks: last (negocios), bid ou mid [last]: 
if "%PRECO%"=="" set PRECO=last
set /p SALVAR=Salvar os candles em dados\historico_WIN.csv para as proximas simulacoes? (s/n) [s]: 
if /i not "%SALVAR%"=="n" jev-trader.exe converter-ticks "%TICKS%" --saida dados\historico_WIN.csv --preco-tick %PRECO%
jev-trader.exe simular --historico "%TICKS%" --preco-tick %PRECO% --interativo
if errorlevel 1 (
  pause
  exit /b 1
)
for /f "delims=" %%f in ('dir /b /o-d saida\relatorio_*.html') do (
  start "" "saida\%%f"
  goto :fim
)
:fim
pause
