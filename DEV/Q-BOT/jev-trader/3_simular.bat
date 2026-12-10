@echo off
chcp 65001 >nul
cd /d "%~dp0"
if not exist jev-trader.exe (
  echo Rode 2_compilar.bat primeiro.
  pause
  exit /b 1
)
set HIST=dados\historico_WIN.csv
if exist "%HIST%" goto :simular
echo Nao achei %HIST%.
echo  - Para dados reais: rode o EA JevBridge em modo "Exportar" e depois copiar_historico.bat
echo  - Ou use 4_simular_ticks.bat com um arquivo de ticks exportado do MT5
echo.
set /p SINT=Gerar dados SINTETICOS so para testar o sistema? (s/n): 
if /i not "%SINT%"=="s" exit /b 0
jev-trader.exe gerar-sintetico --anos 5.5
set HIST=dados\historico_SINTETICO.csv
:simular
jev-trader.exe simular --historico "%HIST%" --interativo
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
