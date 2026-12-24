@echo off
setlocal
cd /d "%~dp0"
%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Mod\Setup.ps1" -Uninstall
set "result=%errorlevel%"
pause
exit /b %result%
