# QLEARN v1 - roda configs do Testador no terminal XM padrao (C:\Program Files\XM Global MT5) ou, com
# -Terminal xm2, na copia portatil C:\tmp\xm2. O XM padrao precisa estar FECHADO: o MT5 so le o /config
# ao abrir, e o .ini fecha o terminal no fim (ShutdownTerminal=1).
# Uso: powershell -ExecutionPolicy Bypass -File "ferramentas\roda_xm2.ps1" -Lista ql_aprender,ql_avaliar
# Cada nome e um configs\<Ativo>\<nome>.ini deste robo (Ativo padrao GOLD, o ouro; -Ativo BTCUSD para o bitcoin);
# e copiado para C:\tmp\qlearn_cfg\ (xm2: C:\tmp\xm2\cfg\) e rodado com
# terminal64.exe /config:<ini> (xm2: /portable /config:<ini>). Espera o terminal (e o relancamento do LiveUpdate) terminar
# e mostra as linhas novas dos logs (agentes, Testador e terminal) que interessam.
# -Despejo <pasta>: grava TODAS as linhas novas do agente de cada run em <pasta>\<nome>.log (UTF-8),
# por exemplo para o compara_decisoes.ps1 ler as QLDEC so deste run.
# Runs longos (APRENDER de anos, ticks reais): uma config por chamada e -Minutos maior.
param([string[]]$Lista, [string]$Saida = 'C:\tmp\qlearn_cfg\resultado_qlearn.txt', [int]$Minutos = 40, [string]$Despejo = '',
      [string]$Ativo = 'GOLD', [ValidateSet('XM', 'xm2')][string]$Terminal = 'XM')

if ($Terminal -eq 'xm2') {
  $raiz   = 'C:\tmp\xm2'
  $exe    = Join-Path $raiz 'terminal64.exe'
  $agentes = "$raiz\Tester"
  $pastaCfg = "$raiz\cfg"
  $argsBase = @('/portable')
} else {
  $raiz   = Join-Path $env:APPDATA 'MetaQuotes\Terminal\BB16F565FAAA6B23A20C26C49416FF05'
  $exe    = 'C:\Program Files\XM Global MT5\terminal64.exe'
  $agentes = Join-Path $env:APPDATA 'MetaQuotes\Tester\BB16F565FAAA6B23A20C26C49416FF05'
  $pastaCfg = 'C:\tmp\qlearn_cfg'
  $argsBase = @()
}
$configs = Join-Path (Split-Path $PSScriptRoot -Parent) "configs\$Ativo"
$logs    = @("$agentes\Agent-*\logs\*.log", "$raiz\Tester\logs\*.log", "$raiz\logs\*.log")
$filtro  = 'QLEARN|QLDEC|passed in|final balance|initialization failed|parameters|incorrect|OnInit|non-zero|forced to stop|cannot load|DLL|optimization|pass '

function Get-Tamanhos {
  $t = @{}
  Get-ChildItem $logs -ErrorAction SilentlyContinue | ForEach-Object { $t[$_.FullName] = $_.Length }
  $t
}

# logs do MT5 sao UTF-16 LE; le so o que cresceu desde $antes
function Read-Novo($antes) {
  $linhas = @()
  foreach ($f in Get-ChildItem $logs -ErrorAction SilentlyContinue) {
    $ini = if ($antes.ContainsKey($f.FullName)) { $antes[$f.FullName] } else { 0 }
    if ($f.Length -le $ini) { continue }
    $fs = [IO.File]::Open($f.FullName, 'Open', 'Read', 'ReadWrite')
    try {
      [void]$fs.Seek($ini, 'Begin')
      $buf = New-Object byte[] ($f.Length - $ini)
      $n = $fs.Read($buf, 0, $buf.Length)
      $linhas += ([Text.Encoding]::Unicode.GetString($buf, 0, $n) -split "`r?`n")
    } finally { $fs.Close() }
  }
  $linhas
}

function Test-Rodando {
  [bool](Get-Process terminal64 -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $exe })
}

# com -File a lista chega como um texto so ("a,b"): separa aqui
$Lista = @($Lista | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })

if (-not (Test-Path $exe)) { throw "terminal nao encontrado: $exe" }
if (Test-Rodando) { throw "o terminal $exe ja esta aberto: feche-o (o MT5 so le o /config ao abrir) e rode de novo" }
if (-not (Test-Path $pastaCfg)) { [void](New-Item -ItemType Directory -Path $pastaCfg) }

foreach ($cfg in $Lista) {
  $origem = Join-Path $configs "$cfg.ini"
  if (-not (Test-Path $origem)) { Write-Warning "config nao encontrada: $origem"; continue }
  $destino = Join-Path $pastaCfg "$cfg.ini"
  # ASCII com CRLF, como os outros .ini da copia portatil
  (Get-Content $origem) | Set-Content $destino -Encoding Ascii

  $antes = Get-Tamanhos; $ini = Get-Date
  $p = Start-Process -FilePath $exe -ArgumentList ($argsBase + "/config:$destino") -PassThru
  [void]$p.WaitForExit($Minutos * 60000)
  $lim = (Get-Date).AddMinutes($Minutos)
  while ((Test-Rodando) -and (Get-Date) -lt $lim) { Start-Sleep -Seconds 2 }
  Start-Sleep -Seconds 2

  $cab = "== $cfg | $([math]::Round(((Get-Date) - $ini).TotalMinutes, 1)) min"
  $novas  = Read-Novo $antes
  # o log do Testador (Tester\logs) repete as linhas do agente com 'Core NN': conta so as do agente
  $agente = @($novas | Where-Object { $_ -notmatch "`tCore \d+`t" })
  if ($Despejo) {
    if (-not (Test-Path $Despejo)) { [void](New-Item -ItemType Directory -Path $Despejo) }
    [IO.File]::WriteAllLines((Join-Path $Despejo "$cfg.log"), [string[]]$agente)
  }
  $trades = @($agente | Where-Object { $_ -match 'QLEARN trade' })
  $dec    = @($agente | Where-Object { $_ -match 'QLDEC ' })
  # uma linha por trade: mostra a contagem e as 3 primeiras; o resto (init, erros, saldo) inteiro
  $sel = @("($($trades.Count) linhas 'QLEARN trade', $($dec.Count) linhas QLDEC; 3 primeiras trades:)") +
         @($trades | Select-Object -First 3) +
         @($novas | Where-Object { $_ -match $filtro -and $_ -notmatch 'QLEARN trade|QLDEC ' } | Select-Object -First 80)
  $sel = $sel | ForEach-Object { '  ' + ($_ -replace '^\S+\s+\d+\s+\S+\s+', '') }
  $cab | Add-Content $Saida
  $sel | Add-Content $Saida
  Write-Host $cab
  $sel | ForEach-Object { Write-Host $_ }
}
