# ALLIGATOR v1 - backtest no XM padrao, que precisa estar FECHADO (o MT5 so le /config ao abrir).
# Uso: powershell -ExecutionPolicy Bypass -File ferramentas\roda.ps1 -Ativo BTCUSD -Lista M1,M5,M15,H1
param([string]$Ativo = 'BTCUSD', [string[]]$Lista = @('M1', 'M5', 'M15', 'H1'), [int]$Minutos = 60)
$exe = 'C:\Program Files\XM Global MT5\terminal64.exe'
$agentes = Join-Path $env:APPDATA 'MetaQuotes\Tester\BB16F565FAAA6B23A20C26C49416FF05\Agent-*\logs\*.log'
$cfg = 'C:\tmp\alligator_cfg'
function Test-Rodando { [bool](Get-Process terminal64 -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $exe }) }
if (Test-Rodando) { throw 'O XM esta aberto: feche-o e rode de novo.' }
[void](New-Item -ItemType Directory -Force $cfg)
foreach ($n in ($Lista -split ',')) {
  Copy-Item (Join-Path (Split-Path $PSScriptRoot -Parent) "configs\$Ativo\$n.ini") "$cfg\$n.ini" -Force -ErrorAction Stop
  $antes = @{}; Get-ChildItem $agentes -ErrorAction SilentlyContinue | ForEach-Object { $antes[$_.FullName] = $_.Length }
  $lim = (Get-Date).AddMinutes($Minutos)
  $p = Start-Process $exe -ArgumentList "/config:$cfg\$n.ini" -PassThru
  [void]$p.WaitForExit($Minutos * 60000)
  while ((Test-Rodando) -and (Get-Date) -lt $lim) { Start-Sleep 2 }
  Write-Host "== $Ativo $n"
  foreach ($f in Get-ChildItem $agentes) {
    $ini = [long]$antes[$f.FullName]; if ($f.Length -le $ini) { continue }
    $fs = [IO.File]::Open($f.FullName, 'Open', 'Read', 'ReadWrite')
    [void]$fs.Seek($ini, 'Begin'); $b = New-Object byte[] ($f.Length - $ini); $q = $fs.Read($b, 0, $b.Length); $fs.Close()
    [Text.Encoding]::Unicode.GetString($b, 0, $q) -split "`r?`n" | Where-Object { $_ -match 'final balance|passed in|parametro invalido|initialization failed' }
  }
}
Write-Host 'Relatorios: alligator_<ativo>_<tempo>.htm na pasta de dados do XM.'
