# Sensibilidade do deslocamento da limitada (InpBuy/InpSell) - binario da VERIFICADOS
# Sets BRAVO_v1_OFF<n>.set = config.set da VERIFICADOS + InpBuy/InpSell = n (gerados antes)
$ErrorActionPreference = 'Continue'
$R = 'C:\Users\marci\AppData\Roaming\MetaQuotes\Terminal\D0E8209F77C8CF37AD8BF550E51FF075\MQL5\Experts\ROBOS'
$g = 'c:\tmp\mt5mcp\run_generic.ps1'
$ex5 = "$R\VERIFICADOS\BRAVO - v1\estrategia\BRAVO.ex5"
foreach ($o in 0, 15, 30, 45, 60) {
  & $g -Runs "BRAVO1_OFF${o}_WIN_OHLC_5A|$ex5|BRAVO_v1_OFF$o.set|2021-10-11|2026-10-17" -Out bravo_off
  & $g -Runs "BRAVO1_OFF${o}_WINSR_RT|$ex5|BRAVO_v1_OFF$o.set|2026-06-18|2026-10-17" -Out bravo_off -Symbol 'WIN$R' -Model 'real ticks'
}
Write-Output "BRAVO1 OFFSET COMPLETO"
