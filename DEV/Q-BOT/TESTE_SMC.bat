@echo off
chcp 65001 >nul
cd /d "%~dp0jev-trader"
rem ================================================================
rem  TESTE SMC: walk-forward de 5 anos (otimiza em faixas de 12 meses,
rem  testa nos 3 meses seguintes) comparando SMC puro x SMC + Jev.
rem  A Jev so e consultada quando aparece um setup (centavos no total).
rem ================================================================
if not exist jev-trader.exe (
  echo Falta compilar: rode jev-trader\2_compilar.bat
  pause
  exit /b 1
)
if "%OPENROUTER_API_KEY%"=="" (
  echo Sem chave do OpenRouter: rodando so o SMC puro.
  jev-trader.exe smc --walkforward
) else (
  jev-trader.exe smc --walkforward --jev --confirmar-custo
)
echo.
echo Relatorios em jev-trader\saida\smc_walkforward_*.html
for /f "delims=" %%f in ('dir /b /o-d saida\smc_walkforward_*.html') do (
  start "" "saida\%%f"
  goto :fim
)
:fim
pause
