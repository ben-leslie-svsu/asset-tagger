@echo off
rem Asset Tagging Station - 32-bit PowerShell.
rem Use this if Run.cmd reports that the b-PAC COM object could not be created:
rem that means only the 32-bit b-PAC SDK is registered on this machine.
set "HERE=%~dp0"
set "PS32=%SystemRoot%\SysWOW64\WindowsPowerShell\v1.0\powershell.exe"
if not exist "%PS32%" set "PS32=powershell.exe"
"%PS32%" -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "%HERE%Scan-And-Print.ps1"
rem No pause here: the console is hidden, so a key could never be pressed.
rem The station shows any start-up error in a message box itself.
