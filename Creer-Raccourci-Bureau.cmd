@echo off
rem Cree le raccourci Bureau "Launcher GTA VI" vers CE nouveau launcher Liquid Glass
rem et signale si un ancien raccourci Darner existe encore sur le Bureau.
setlocal DisableDelayedExpansion
set "DARNER_LNK_ROOT=%~dp0"
set "PSH=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if not exist "%PSH%" set "PSH=powershell"
"%PSH%" -NoProfile -ExecutionPolicy Bypass -Command "$root=$env:DARNER_LNK_ROOT.TrimEnd('\'); $desk=[Environment]::GetFolderPath('Desktop'); $sh=New-Object -ComObject WScript.Shell; $lnk=Join-Path $desk 'Launcher GTA VI.lnk'; $sc=$sh.CreateShortcut($lnk); $exe=Join-Path $root 'Launcher-GTA-VI.exe'; $hasExe=Test-Path -LiteralPath $exe; $sc.TargetPath=if ($hasExe) { $exe } else { Join-Path $root 'Launcher-GTA-VI.cmd' }; $sc.WorkingDirectory=$root; $ico=Join-Path $root 'apps\darner\darner.ico'; if ($hasExe) { $sc.IconLocation=($exe + ',0') } elseif (Test-Path -LiteralPath $ico) { $sc.IconLocation=$ico }; $sc.Description='Launcher GTA VI (Edition Liquid Glass HD)'; $sc.Save(); Write-Host ('OK : Raccourci cree sur le Bureau -> ' + $lnk) -ForegroundColor Green; $old=@(Get-ChildItem -LiteralPath $desk -Filter '*.lnk' -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne 'Launcher GTA VI.lnk' -and $_.Name -match 'Darner|GTA' }); foreach ($o in $old) { try { $t=$sh.CreateShortcut($o.FullName).TargetPath; if ($t -and $t -notlike ($root + '\*')) { Write-Host ('ATTENTION : Ancien raccourci detecte sur le Bureau : ' + $o.Name + ' -> ' + $t) -ForegroundColor Yellow; Write-Host 'Supprimez cet ancien raccourci pour ne plus lancer l''ancienne interface.' -ForegroundColor Yellow } } catch {} }"
echo.
pause
exit /b 0
