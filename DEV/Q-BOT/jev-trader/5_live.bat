@echo off
chcp 65001 >nul
cd /d "%~dp0"
if not exist jev-trader.exe (
  echo Rode 2_compilar.bat primeiro.
  pause
  exit /b 1
)
echo ============================================================
echo  MODO AO VIVO - confira que o MT5 esta numa CONTA DEMO
echo  e que o EA JevBridge esta no grafico do WIN (modo Operar).
echo  Parametros: config.toml   Kill switch: STOP_ligar.bat
echo ============================================================
if "%OPENROUTER_API_KEY%"=="" (
  echo Obs.: para decisor = "jev" ou "jev_sombra" defina a chave uma vez com
  echo       setx OPENROUTER_API_KEY sua_chave   e abra um novo terminal.
)
jev-trader.exe live
pause
