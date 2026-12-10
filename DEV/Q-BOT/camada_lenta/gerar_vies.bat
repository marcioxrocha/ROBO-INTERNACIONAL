@echo off
chcp 65001 >nul
cd /d "%~dp0"
set PYTHONUTF8=1
if not exist relatorios mkdir relatorios
if not exist .venv\Scripts\python.exe (
  echo Rode instalar_camada_lenta.bat primeiro.
  if /i not "%1"=="--auto" pause
  exit /b 1
)
if "%OPENROUTER_API_KEY%"=="" (
  echo Defina a chave: setx OPENROUTER_API_KEY sua_chave  e abra um terminal novo.
  if /i not "%1"=="--auto" pause
  exit /b 1
)
if /i "%1"=="--auto" (
  .venv\Scripts\python.exe gerar_vies.py >> relatorios\agendado.log 2>&1
  exit /b
)
.venv\Scripts\python.exe gerar_vies.py %*
pause
