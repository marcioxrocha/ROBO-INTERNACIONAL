# Registra o gerenciador de robos no Agendador de Tarefas (inicia no logon do usuario).
# Uso: powershell -ExecutionPolicy Bypass -File instalar_tarefa.ps1 -Config "C:\caminho\config.toml"
param(
    [Parameter(Mandatory = $true)][string]$Config
)

$pasta = Split-Path -Parent $MyInvocation.MyCommand.Path
$cfg = (Resolve-Path $Config).Path
$pythonw = (Get-Command pythonw.exe -ErrorAction Stop).Source

$acao = New-ScheduledTaskAction -Execute $pythonw -Argument "-m gerente --config `"$cfg`"" -WorkingDirectory $pasta
$gatilho = New-ScheduledTaskTrigger -AtLogOn -User $env:USERNAME
$ajustes = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero)

Register-ScheduledTask -TaskName "GerenciadorRobos" -Action $acao -Trigger $gatilho -Settings $ajustes -Force | Out-Null
Write-Output "Tarefa GerenciadorRobos registrada: $pythonw -m gerente --config $cfg"
