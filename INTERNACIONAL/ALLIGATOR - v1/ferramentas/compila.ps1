# ALLIGATOR v1 - compila o robo. Uso: powershell -ExecutionPolicy Bypass -File ferramentas\compila.ps1
$ea   = Join-Path (Split-Path $PSScriptRoot -Parent) 'estrategia\ALLIGATOR.mq5'
$mql5 = (Resolve-Path (Join-Path $PSScriptRoot '..\..\..\..\..')).Path
$log  = [IO.Path]::ChangeExtension($ea, '.log')
Start-Process 'C:\Program Files\XM Global MT5\MetaEditor64.exe' -ArgumentList "/compile:`"$ea`"", "/inc:`"$mql5`"", '/log' -Wait
Get-Content $log -Encoding Unicode | Where-Object { $_ -match 'error|warning' }
Remove-Item $log
