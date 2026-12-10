@echo off
chcp 65001 >nul
cd /d "%~dp0"
rem Compila fora da pasta do MetaTrader para nao encher o MQL5 de arquivos
set CARGO_TARGET_DIR=%LOCALAPPDATA%\jev-trader\target
echo === Compilando jev-trader (a primeira vez demora alguns minutos) ===
cargo build --release
if errorlevel 1 (
  echo ERRO na compilacao.
  pause
  exit /b 1
)
copy /y "%CARGO_TARGET_DIR%\release\jev-trader.exe" "%~dp0jev-trader.exe" >nul
echo.
echo OK: jev-trader.exe criado nesta pasta.
jev-trader.exe --version
pause
