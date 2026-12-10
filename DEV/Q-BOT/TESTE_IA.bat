@echo off
chcp 65001 >nul
cd /d "%~dp0"
setlocal
rem ================================================================
rem   TESTE COM IA: compara 4 versoes do robo no MESMO periodo
rem     A = regras      B = Jev
rem     C = regras + TradingAgents      D = Jev + TradingAgents
rem
rem   PERIODO DO TESTE: altere as duas linhas abaixo (AAAA-MM-DD)
rem ================================================================
set DESDE=2026-07-07
set ATE=2026-09-24
rem Quantos dias o TradingAgents processa ao mesmo tempo
set PARALELO=3
rem ================================================================

echo Periodo do teste: %DESDE% a %ATE%  (Enter mantem)
set /p X=Data inicial [%DESDE%]: 
if not "%X%"=="" set DESDE=%X%
set X=
set /p X=Data final   [%ATE%]: 
if not "%X%"=="" set ATE=%X%

if not exist jev-trader\jev-trader.exe (
  echo Falta compilar: rode jev-trader\2_compilar.bat
  goto :fim
)
if "%OPENROUTER_API_KEY%"=="" (
  echo Falta a chave: setx OPENROUTER_API_KEY sua_chave  e abra um terminal novo.
  goto :fim
)
if not exist camada_lenta\.venv\Scripts\python.exe (
  echo Falta instalar o TradingAgents: rode camada_lenta\instalar_camada_lenta.bat
  goto :fim
)

set COMP=saida\comparacao_%DESDE%_a_%ATE%.csv
cd jev-trader
if exist "%COMP%" del "%COMP%"
set BASE=jev-trader.exe simular --desde %DESDE% --ate %ATE% --rodadas 500 --comparacao %COMP%

echo.
echo === 0/4 Testando a conexao com a Jev ===
jev-trader.exe testar-jev >nul
if errorlevel 1 (
  echo A Jev nao respondeu. Rode "jev-trader.exe testar-jev" para ver o erro.
  goto :volta
)

echo.
echo === 1/4 A: regras (gratis) ===
%BASE% --sem-vies --rotulo "A regras"
if errorlevel 1 goto :volta

echo.
echo === 2/4 B: Jev (custo pequeno; o que ja estiver no cache sai de graca) ===
%BASE% --sem-vies --decisor jev --confirmar-custo --rotulo "B Jev"
if errorlevel 1 goto :volta

echo.
echo === 3/4 TradingAgents: vies de cada dia do periodo (usa cache) ===
cd ..\camada_lenta
set PYTHONUTF8=1
.venv\Scripts\python.exe gerar_vies.py --de %DESDE% --ate %ATE% --paralelo %PARALELO%
if errorlevel 1 goto :volta2
cd ..\jev-trader

echo.
echo === 4/4 C e D: com o vies do TradingAgents ===
%BASE% --rotulo "C regras + TradingAgents"
%BASE% --decisor jev --confirmar-custo --rotulo "D Jev + TradingAgents"

echo.
echo ================== COMPARACAO ==================
type "%COMP%"
echo.
echo Tabela salva em jev-trader\%COMP% (abre no Excel). Relatorios em jev-trader\saida\
start "" "%COMP%"
goto :volta

:volta2
cd ..\jev-trader
:volta
cd ..
:fim
pause
