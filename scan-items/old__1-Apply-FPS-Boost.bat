@echo off
title Lio Tweaks - FPS Boost Pack - Apply
cd /d "%~dp0"
rem Ask Windows for administrator permission if we don't have it yet
net session >nul 2>&1
if %errorlevel% neq 0 (
  echo Asking Windows for permission to make changes...
  powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
  exit /b
)
if not exist "%~dp0scripts\LioTweaks.ps1" (
  echo.
  echo Please EXTRACT the zip first: right-click the zip ^> Extract All, then run this file from the extracted folder.
  echo.
  pause
  exit /b
)
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\LioTweaks.ps1" -Pack fps -Mode Apply
echo.
pause
