@echo off
rem Asset Tagging Station - 64-bit PowerShell.
rem If printing fails with a b-PAC COM error, use Run-32bit.cmd instead.
set "HERE=%~dp0"
powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "%HERE%Scan-And-Print.ps1"
rem No pause here: the console is hidden, so a key could never be pressed.
rem The station shows any start-up error in a message box itself.
