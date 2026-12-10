@echo off
chcp 65001 >nul
echo === Instalando Rust (toolchain MSVC, padrao do Windows) ===
where rustup >nul 2>nul
if errorlevel 1 (
  winget install --id Rustlang.Rustup -e --accept-source-agreements --accept-package-agreements
  echo Feche esta janela e rode este script de novo para o PATH ser atualizado.
  pause
  exit /b 0
)
echo.
echo === Ferramentas de compilacao C++ da Microsoft (Build Tools, uns minutos) ===
winget install --id Microsoft.VisualStudio.2022.BuildTools -e --accept-source-agreements --accept-package-agreements --override "--passive --wait --add Microsoft.VisualStudio.Workload.VCTools --includeRecommended"
echo.
rustup toolchain install stable-x86_64-pc-windows-msvc
rustup default stable-x86_64-pc-windows-msvc
rustc --version
echo.
echo Pronto. Agora rode 2_compilar.bat
pause
