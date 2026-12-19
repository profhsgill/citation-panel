@echo off
rem Starts CiteSmith. Close its window to stop it.
start "" powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "%~dp0files\CiteSmith.ps1"
