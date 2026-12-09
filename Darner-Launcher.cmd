@echo off
rem Double click: the Darner launcher window (scripts\launcher.ps1, docs\launcher.md). It looks at this PC
rem (graphics card, memory, screen, drives, files), picks the settings that fit and starts darner.exe play.
rem ASCII, CRLF. No path inside ( ): a folder like "Darner-fix-main (1)" closed the window at once.
rem   Darner-Launcher.cmd                   the window (language of Windows)
rem   Darner-Launcher.cmd -Language fr      the window in French (en, fr)
rem   Darner-Launcher.cmd -Check            the PC, the settings, the packs and the command, as text
goto start
rem An update rewrites this file while an older copy waits for PowerShell: that copy reads on
rem at byte 793 (copies of 2026-12-04/05), the exit below. Keep it there.
rem ---------------------
exit /b 0
:start
setlocal DisableDelayedExpansion
set "PS1=%~dp0scripts\launcher.ps1"
set "PSH=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if not exist "%PSH%" set "PSH=powershell"
set "LAUNCHER_HIDE_CONSOLE=1"
echo.%* | findstr /i /c:"-Check" >nul && set "LAUNCHER_HIDE_CONSOLE=0"
if not exist "%PS1%" goto missing
rem One line: an update that rewrites this file while the window is open cannot change what runs after it.
"%PSH%" -STA -NoProfile -ExecutionPolicy Bypass -File "%PS1%" %* & if errorlevel 1 (echo. & echo The launcher stopped on the error above. / Le launcher s'est arrete sur l'erreur ci-dessus. & pause & exit /b 1) else if "%LAUNCHER_HIDE_CONSOLE%"=="0" (echo. & pause & exit /b 0) else exit /b 0
:missing
setlocal EnableDelayedExpansion
echo Not found / Introuvable : !PS1!
echo.
echo Extract the whole ZIP first (right click on it, Extract All), then start Darner-Launcher.cmd from the extracted folder.
echo Extrayez d'abord tout le ZIP (clic droit dessus, Extraire tout), puis lancez Darner-Launcher.cmd depuis le dossier extrait.
echo.
pause
exit /b 1
