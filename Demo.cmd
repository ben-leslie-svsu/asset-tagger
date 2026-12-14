@echo off
rem Asset Tagging Station on made-up demo records (demo\data). Nothing prints,
rem and the real records and settings are not touched. Each start resets the demo.
set "HERE=%~dp0"
powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "%HERE%tools\Start-Demo.ps1"
rem No pause here: the console is hidden, so a key could never be pressed.
rem The demo shows any start-up error in a message box itself.
