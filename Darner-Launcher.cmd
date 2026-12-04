@echo off
rem Double click: the Darner launcher window (scripts\launcher.ps1, docs\launcher.md). It looks at this PC
rem (graphics card, memory, screen, drives, files), picks the settings that fit and starts darner.exe play.
rem ASCII only.
rem   Darner-Launcher.cmd                   the window (language of Windows)
rem   Darner-Launcher.cmd -Language fr      the window in French (en, fr)
rem   Darner-Launcher.cmd -Check            the PC, the settings, the packs and the command, as text
setlocal
set "PS1=%~dp0scripts\launcher.ps1"
if not exist "%PS1%" (
  echo Not found: %PS1%
  pause
  exit /b 1
)
set "LAUNCHER_HIDE_CONSOLE=1"
echo.%* | findstr /i /c:"-Check" >nul && set "LAUNCHER_HIDE_CONSOLE=0"
powershell -STA -NoProfile -ExecutionPolicy Bypass -File "%PS1%" %*
if errorlevel 1 (
  echo.
  pause
  exit /b 1
)
if "%LAUNCHER_HIDE_CONSOLE%"=="0" (
  echo.
  pause
)
