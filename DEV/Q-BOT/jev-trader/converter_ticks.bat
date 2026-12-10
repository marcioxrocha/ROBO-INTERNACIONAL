@echo off
chcp 65001 >nul
cd /d "%~dp0"
rem Converte ticks do MT5 em candles de 1 min (dados\historico_WIN.csv)
set PY=python
if exist "..\camada_lenta\.venv\Scripts\python.exe" set PY=..\camada_lenta\.venv\Scripts\python.exe
where %PY% >nul 2>nul || if not exist "%PY%" (
  echo Python nao encontrado. Instale em python.org ou rode camada_lenta\instalar_camada_lenta.bat
  pause
  exit /b 1
)
set ARQ=%~1
if "%ARQ%"=="" set ARQ=dados\WIN.csv
%PY% converter_ticks.py "%ARQ%" --saida dados\historico_WIN.csv
pause
