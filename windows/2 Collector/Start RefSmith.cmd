@echo off
rem Starts RefSmith. Close its window to stop it.
start "" powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "%~dp0files\RefSmith.ps1"
