# QLEARN v1 - paridade treinador x Testador (§7.3).
# Compara as linhas QLDEC do Testador (EA com InpLogDetalhado=true) com o --log-decisoes do
# `qlearn avaliar`, casando por tempo (abertura da barra em que a decisao foi tomada).
# Uso:
#   powershell -ExecutionPolicy Bypass -File ferramentas\compara_decisoes.ps1 `
#     -Testador C:\tmp\qlearn_val\ql_paridade.log -Treinador C:\tmp\qlearn_val\dec_treinador.csv
# -Testador: um ou mais logs (o despejo do roda_xm2.ps1 -Despejo, ou logs do agente em
#   Tester\Agent-*\logs; UTF-16 ou UTF-8). Se um tempo aparece mais de uma vez, vale a ultima.
# Formato das duas fontes: tempo;lado;estado;acao;exploracao
# -Ate yyyy-MM-dd: compara so as barras antes dessa data (ex.: antes de a conta do Testador zerar).
param([Parameter(Mandatory)][string[]]$Testador, [Parameter(Mandatory)][string]$Treinador, [int]$Mostrar = 20, [string]$Ate = '')

$ErrorActionPreference = 'Stop'
$nomesAcao = @('manter', 'comprar', 'vender', 'fechar')
$nomesLado = @('sem posicao', 'comprado', 'vendido')

function Hora([long]$t) { [DateTimeOffset]::FromUnixTimeSeconds($t).UtcDateTime.ToString('yyyy-MM-dd HH:mm') }

# --- Testador
$tes = @{}
foreach ($arq in $Testador) {
  foreach ($l in [IO.File]::ReadLines((Resolve-Path $arq).Path)) {
    if ($l -match 'QLDEC (\d+);(\d+);(\d+);(\d+);(\d+)') {
      $tes[[long]$Matches[1]] = [int[]]@($Matches[2], $Matches[3], $Matches[4], $Matches[5])
    }
  }
}

# --- treinador
$tre = @{}
foreach ($l in [IO.File]::ReadLines((Resolve-Path $Treinador).Path)) {
  if ($l -match '^(\d+);(\d+);(\d+);(\d+);(\d+)\s*$') {
    $tre[[long]$Matches[1]] = [int[]]@($Matches[2], $Matches[3], $Matches[4], $Matches[5])
  }
}

$limite = [long]::MaxValue
if ($Ate) {
  $d = [DateTime]::ParseExact($Ate, 'yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture)
  $limite = ([DateTimeOffset](New-Object DateTime($d.Year, $d.Month, $d.Day, 0, 0, 0, [DateTimeKind]::Utc))).ToUnixTimeSeconds()
  "comparando so barras antes de $Ate"
}
$comuns = @($tes.Keys | Where-Object { $_ -lt $limite -and $tre.ContainsKey($_) } | Sort-Object)
$igualAcao = 0; $igualEstado = 0; $mesmoLado = 0; $igualAcaoMesmoLado = 0; $igualEstadoMesmoLado = 0
$div = New-Object System.Collections.Generic.List[string]
foreach ($t in $comuns) {
  $a = $tes[$t]; $b = $tre[$t]
  if ($a[2] -eq $b[2]) { $igualAcao++ }
  if ($a[1] -eq $b[1]) { $igualEstado++ }
  if ($a[0] -eq $b[0]) {
    $mesmoLado++
    if ($a[2] -eq $b[2]) { $igualAcaoMesmoLado++ }
    if ($a[1] -eq $b[1]) { $igualEstadoMesmoLado++ }
  }
  if ($a[2] -ne $b[2] -and $div.Count -lt $Mostrar) {
    $div.Add(('{0} ({1})  Testador: {2}, estado {3}, {4}   |   treinador: {5}, estado {6}, {7}' -f
      (Hora $t), $t, $nomesLado[$a[0]], $a[1], $nomesAcao[$a[2]], $nomesLado[$b[0]], $b[1], $nomesAcao[$b[2]]))
  }
}

function Pct($n, $d) { if ($d -gt 0) { '{0:N2}%' -f (100.0 * $n / $d) } else { '-' } }
$n = $comuns.Count
"decisoes no Testador : $($tes.Count)"
"decisoes no treinador: $($tre.Count)"
"so no Testador       : $(@($tes.Keys | Where-Object { -not $tre.ContainsKey($_) }).Count)"
"so no treinador      : $(@($tre.Keys | Where-Object { -not $tes.ContainsKey($_) }).Count)"
"barras em comum      : $n"
"mesma acao           : $igualAcao ($(Pct $igualAcao $n))"
"mesmo estado         : $igualEstado ($(Pct $igualEstado $n))"
"mesmo lado (posicao) : $mesmoLado ($(Pct $mesmoLado $n))"
"  mesma acao, so barras com o mesmo lado  : $igualAcaoMesmoLado de $mesmoLado ($(Pct $igualAcaoMesmoLado $mesmoLado))"
"  mesmo estado, so barras com o mesmo lado: $igualEstadoMesmoLado de $mesmoLado ($(Pct $igualEstadoMesmoLado $mesmoLado))"
if ($div.Count -gt 0) {
  ""
  "primeiras $($div.Count) divergencias de acao:"
  $div | ForEach-Object { "  $_" }
}
