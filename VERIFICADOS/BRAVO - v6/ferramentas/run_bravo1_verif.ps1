# Verificacao BRAVO v1 (binario e set da propria VERIFICADOS)
# O set e copiado de novo antes de CADA rodada: o terminal sobrescreve o arquivo
# de inputs com os da rodada anterior (ver RETRATACAO no git).
$ErrorActionPreference = 'Continue'
$R = 'C:\Users\marci\AppData\Roaming\MetaQuotes\Terminal\D0E8209F77C8CF37AD8BF550E51FF075\MQL5\Experts\ROBOS'
$T = 'C:\Users\marci\AppData\Roaming\MetaQuotes\Terminal\D0E8209F77C8CF37AD8BF550E51FF075\MQL5\Profiles\Tester'
$g = 'c:\tmp\mt5mcp\run_generic.ps1'
$shots = "$T\robos_wf\reports\verif\shots"
$ex5 = "$R\VERIFICADOS\BRAVO - v1\estrategia\BRAVO.ex5"
$src = "$R\VERIFICADOS\BRAVO - v1\configs\1\config.set"
$s = 'BRAVO_v1_VERIFICADO.set'
$ate = '2026-10-17'
function Set-Fresh { Copy-Item $src "$T\robos_wf\$s" -Force; Copy-Item $src "$T\$s" -Force }

Set-Fresh; & $g -Runs "BRAVO1_WINSR_RT|$ex5|$s|2026-06-18|$ate" -Out verif -Symbol 'WIN$R' -Model 'real ticks' -ShotDir $shots
Set-Fresh; & $g -Runs "BRAVO1_WINSR_OHLC|$ex5|$s|2026-06-18|$ate" -Out verif -Symbol 'WIN$R'
Set-Fresh; & $g -Runs "BRAVO1_WIN_OHLC_JS|$ex5|$s|2026-06-18|$ate" -Out verif
Set-Fresh; & $g -Runs "BRAVO1_WIN_OHLC_5A|$ex5|$s|2021-10-11|$ate" -Out verif -ShotDir $shots
Write-Output "BRAVO1 VERIFICACAO COMPLETA"
