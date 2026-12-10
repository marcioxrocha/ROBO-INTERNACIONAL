# Controle de serie: WIN$N (serie sem ajuste, a mesma da otimizacao de 18/10), set da VERIFICADOS
$ErrorActionPreference = 'Continue'
$R = 'C:\Users\marci\AppData\Roaming\MetaQuotes\Terminal\D0E8209F77C8CF37AD8BF550E51FF075\MQL5\Experts\ROBOS'
$T = 'C:\Users\marci\AppData\Roaming\MetaQuotes\Terminal\D0E8209F77C8CF37AD8BF550E51FF075\MQL5\Profiles\Tester'
$g = 'c:\tmp\mt5mcp\run_generic.ps1'
$ex5 = "$R\VERIFICADOS\ROMEO - v10\estrategia\ROMEO.ex5"
$src = "$R\VERIFICADOS\ROMEO - v10\configs\1\config.set"
$s = 'ROMEO_v10_VERIFICADO.set'
function Set-Fresh { Copy-Item $src "$T\robos_wf\$s" -Force; Copy-Item $src "$T\$s" -Force }
Set-Fresh; & $g -Runs "ROMEO10_WINN_OHLC_JS|$ex5|$s|2026-06-18|2026-10-17" -Out verif -Symbol 'WIN$N'
Set-Fresh; & $g -Runs "ROMEO10_WINN_OHLC_5A|$ex5|$s|2021-10-11|2026-10-17" -Out verif -Symbol 'WIN$N'
Write-Output "ROMEO10 WINN COMPLETO"
