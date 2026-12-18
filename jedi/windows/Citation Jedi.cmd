@echo off
rem Starts Citation Jedi. Close its window to stop it.
start "" powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "%~dp0files\CitationJedi.ps1"
