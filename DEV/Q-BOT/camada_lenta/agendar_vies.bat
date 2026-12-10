@echo off
chcp 65001 >nul
rem Agenda a camada lenta para 08:40, de segunda a sexta (Agendador de Tarefas do Windows).
set /p HORA=Horario (HH:MM) [08:40]: 
if "%HORA%"=="" set HORA=08:40
schtasks /create /f /tn "QBOT gerar vies" /sc weekly /d MON,TUE,WED,THU,FRI /st %HORA% /tr "\"%~dp0gerar_vies.bat\" --auto"
if errorlevel 1 (
  echo Nao consegui agendar. Tente executar como administrador.
) else (
  echo Agendado: todo dia util as %HORA%. Para remover: schtasks /delete /tn "QBOT gerar vies" /f
)
pause
