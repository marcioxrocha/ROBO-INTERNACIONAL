@echo off
chcp 65001 >nul
cd /d "%~dp0"
set SRC=%APPDATA%\MetaQuotes\Terminal\Common\Files\jevbridge
set ARQ=
for /f "delims=" %%f in ('dir /b /o-d "%SRC%\historico_*.csv" 2^>nul') do (
  set ARQ=%%f
  goto :achou
)
echo Nenhum historico_*.csv em %SRC%
echo Rode o EA JevBridge com Modo = "Exportar" primeiro.
pause
exit /b 1
:achou
if not exist dados mkdir dados
copy /y "%SRC%\%ARQ%" dados\historico_WIN.csv >nul
echo Copiado %ARQ% para dados\historico_WIN.csv
if exist "%SRC%\calendario_historico.csv" (
  copy /y "%SRC%\calendario_historico.csv" dados\calendario_historico.csv >nul
  echo Copiado calendario_historico.csv para dados\
)
pause
