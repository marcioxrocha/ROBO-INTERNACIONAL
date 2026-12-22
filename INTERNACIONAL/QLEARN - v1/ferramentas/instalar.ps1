# QLEARN v1 - compila a DLL, copia para o MT5 (XM e copia portatil C:\tmp\xm2) e compila o EA.
# Uso: powershell -ExecutionPolicy Bypass -File "ferramentas\instalar.ps1"
# Caminhos a partir desta pasta: ...\MQL5\Experts\ROBOS\INTERNACIONAL\QLEARN - v1\ferramentas
param([switch]$SemCargo)

$ErrorActionPreference = 'Stop'
$pasta   = Split-Path $PSScriptRoot -Parent                       # ...\QLEARN - v1
$cerebro = Join-Path $pasta 'cerebro'
$mql5    = (Resolve-Path (Join-Path $PSScriptRoot '..\..\..\..\..')).Path   # MQL5 do XM
$dll     = Join-Path $cerebro 'target\release\qlearn_cerebro.dll'
$ea      = Join-Path $pasta 'estrategia\QLEARN.mq5'
$editor  = 'C:\Program Files\XM Global MT5\MetaEditor64.exe'
$xm2     = 'C:\tmp\xm2'
$libs    = @((Join-Path $mql5 'Libraries'), (Join-Path $xm2 'MQL5\Libraries'))
$destEa  = Join-Path $xm2 'MQL5\Experts\ROBOS\INTERNACIONAL'

Write-Host "QLEARN instalar"
Write-Host "  pasta   : $pasta"
Write-Host "  MQL5 XM : $mql5"
foreach ($l in $libs) { Write-Host "  DLL ->  : $l" }
Write-Host "  EA  ->  : $destEa\QLEARN - v1"
Write-Host "  editor  : $editor"

if ((Split-Path $mql5 -Leaf) -ne 'MQL5') { throw "pasta MQL5 nao encontrada a partir de $PSScriptRoot (deu $mql5)" }

# 1. DLL
if (-not $SemCargo) {
  Write-Host "`n== cargo build --release"
  & cargo build --release --manifest-path (Join-Path $cerebro 'Cargo.toml')
  if ($LASTEXITCODE -ne 0) { throw "cargo build falhou ($LASTEXITCODE)" }
}
if (-not (Test-Path $dll)) { throw "DLL nao encontrada: $dll" }

# 2. Copia da DLL (uma DLL carregada pelo terminal/testador nao pode ser sobrescrita)
Write-Host "`n== copia da DLL"
foreach ($l in $libs) {
  if (-not (Test-Path $l)) { Write-Warning "pasta nao existe, pulei: $l"; continue }
  try {
    Copy-Item $dll (Join-Path $l 'qlearn_cerebro.dll') -Force
    Write-Host "  ok: $l"
  } catch {
    Write-Warning "NAO copiou para $l (DLL em uso? feche o grafico/Testador que usa o QLEARN e rode de novo): $($_.Exception.Message)"
  }
}

# 3. Compila o EA, o exportador e o EA vazio (antes de copiar para o xm2, para os .ex5 novos irem junto)
foreach ($fonte in @($ea, (Join-Path $pasta 'ferramentas\QLEARN_exportar.mq5'), (Join-Path $pasta 'testes\QLEARN_vazio.mq5'))) {
  Write-Host "`n== compilacao de $(Split-Path $fonte -Leaf)"
  $log = [IO.Path]::ChangeExtension($fonte, '.log')
  if (Test-Path $log) { Remove-Item $log -Force }
  $p = Start-Process -FilePath $editor -ArgumentList "/compile:`"$fonte`"", "/inc:`"$mql5`"", '/log' -Wait -PassThru
  if (-not (Test-Path $log)) { throw "MetaEditor nao gerou o log ($log); saida $($p.ExitCode)" }
  $linhas = Get-Content $log -Encoding Unicode
  $linhas | Where-Object { $_ -match ' error | warning |: error|: warning' } | ForEach-Object { Write-Host "  $_" }
  $res = $linhas | Where-Object { $_ -match '^\s*Result:|result' } | Select-Object -Last 1
  Write-Host "  $res"
  Remove-Item $log -Force
  if ($res -notmatch '\b0 errors?\b') { throw "compilacao com erro: $fonte" }
  if ($res -notmatch '\b0 warnings?\b') { Write-Warning "compilacao com avisos: $fonte" }
}

# 4. Copia a pasta para a copia portatil (sem cerebro\target)
Write-Host "`n== copia para $destEa"
if (Test-Path $destEa) {
  $alvo = Join-Path $destEa 'QLEARN - v1'
  & robocopy $pasta $alvo /E /XD (Join-Path $cerebro 'target') /NFL /NDL /NJH /NJS /NP | Out-Null
  if ($LASTEXITCODE -ge 8) { Write-Warning "robocopy falhou ($LASTEXITCODE)" } else { Write-Host "  ok: $alvo" }
  $global:LASTEXITCODE = 0
} else {
  Write-Warning "copia portatil nao encontrada, pulei: $destEa"
}
Write-Host "`nQLEARN instalado."
