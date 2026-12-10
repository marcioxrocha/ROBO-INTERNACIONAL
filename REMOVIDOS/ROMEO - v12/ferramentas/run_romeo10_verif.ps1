# Verificacao ROMEO v10 (binario e set da propria VERIFICADOS)
# O set e copiado de novo antes de CADA rodada: o terminal pode sobrescrever o
# arquivo de inputs com os da rodada anterior.
$ErrorActionPreference = 'Continue'
$R = 'C:\Users\marci\AppData\Roaming\MetaQuotes\Terminal\D0E8209F77C8CF37AD8BF550E51FF075\MQL5\Experts\ROBOS'
$T = 'C:\Users\marci\AppData\Roaming\MetaQuotes\Terminal\D0E8209F77C8CF37AD8BF550E51FF075\MQL5\Profiles\Tester'
$g = 'c:\tmp\mt5mcp\run_generic.ps1'
$shots = "$T\robos_wf\reports\verif\shots"
$ex5 = "$R\VERIFICADOS\ROMEO - v10\estrategia\ROMEO.ex5"
$src = "$R\VERIFICADOS\ROMEO - v10\configs\1\config.set"
$s = 'ROMEO_v10_VERIFICADO.set'
$ate = '2026-10-17'
function Set-Fresh { Copy-Item $src "$T\robos_wf\$s" -Force; Copy-Item $src "$T\$s" -Force }

Set-Fresh; & $g -Runs "ROMEO10_WINSR_RT|$ex5|$s|2026-06-18|$ate" -Out verif -Symbol 'WIN$R' -Model 'real ticks' -ShotDir $shots
Set-Fresh; & $g -Runs "ROMEO10_WINSR_OHLC|$ex5|$s|2026-06-18|$ate" -Out verif -Symbol 'WIN$R'
Set-Fresh; & $g -Runs "ROMEO10_WIN_OHLC_JS|$ex5|$s|2026-06-18|$ate" -Out verif
Set-Fresh; & $g -Runs "ROMEO10_WIN_OHLC_5A|$ex5|$s|2021-10-11|$ate" -Out verif -ShotDir $shots
# controle: mesmo set com o bloqueio pos-rolagem desligado
& $g -Runs "ROMEO10_SEMBLOQ_WINSR_RT|$ex5|ROMEO_v10_SEMBLOQ.set|2026-06-18|$ate" -Out verif -Symbol 'WIN$R' -Model 'real ticks'
& $g -Runs "ROMEO10_SEMBLOQ_WIN_OHLC_5A|$ex5|ROMEO_v10_SEMBLOQ.set|2021-10-11|$ate" -Out verif
Write-Output "ROMEO10 VERIFICACAO COMPLETA"
