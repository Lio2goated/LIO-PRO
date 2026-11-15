@echo off
title Lio Tweaks Optimizer
cd /d "%~dp0"
if not exist "%~dp0app\LioApp.ps1" (
  echo.
  echo Please EXTRACT the zip first: right-click the zip ^> Extract All,
  echo then open the extracted folder and double-click this file again.
  echo.
  pause
  exit /b 1
)
rem Admin check: fltmc only works as administrator (works even when 'net session' is broken)
fltmc >nul 2>&1
if %errorlevel% neq 0 (
  echo Asking Windows for permission to optimize your PC... click Yes.
  powershell -NoProfile -Command "try { Start-Process -FilePath '%~f0' -Verb RunAs -ErrorAction Stop; exit 0 } catch { exit 1 }"
  if errorlevel 1 (
    echo.
    echo Lio Tweaks needs administrator permission to change Windows settings.
    echo Run this file again and click Yes. On a family or school PC, ask the
    echo person with the administrator password to type it in - Lio Tweaks
    echo will still optimize YOUR account.
    echo.
    pause
  )
  exit /b
)
echo Opening Lio Tweaks Optimizer... (this window hides itself)
powershell -NoProfile -STA -ExecutionPolicy Bypass -File "%~dp0app\LioApp.ps1" %*
if %errorlevel% neq 0 (
  echo.
  echo Lio Tweaks could not start ^(error %errorlevel%^). If your antivirus blocked it,
  echo allow it and try again, or send a screenshot of this window to Lio Tweaks support.
  echo.
  pause
)
exit /b
