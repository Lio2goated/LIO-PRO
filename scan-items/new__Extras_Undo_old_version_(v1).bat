@echo off
title Lio Tweaks - undo the OLD version (v1)
cd /d "%~dp0"
fltmc >nul 2>&1
if %errorlevel% neq 0 (
  powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
  exit /b
)
echo Only needed if you ran the OLD Lio Tweaks 1-Apply file before. Undoing it now...
for %%P in (fps input network) do powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0LioTweaks-v1.ps1" -Pack %%P -Mode Undo
echo.
echo Done. Now open 'Lio Tweaks Optimizer.bat' in the main folder.
pause
