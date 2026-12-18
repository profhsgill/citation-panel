@echo off
rem Puts a "Citation Jedi" shortcut (with its icon) on your desktop.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0files\MakeShortcut.ps1"
pause
