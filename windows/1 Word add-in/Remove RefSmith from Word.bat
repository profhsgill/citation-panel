@echo off
setlocal EnableDelayedExpansion
title RefSmith - uninstall
REM Removes everything "Install RefSmith in Word.bat" set up (also an older C:\CitationPanel install).
set "CATKEY=HKCU\Software\Microsoft\Office\16.0\WEF\TrustedCatalogs\{6a3c0d2e-8f41-4b7e-9c1a-2f5e7d9b4c11}"

echo Removing the add-in folder from Word...
reg delete "%CATKEY%" /f >nul 2>&1
reg delete "HKCU\Software\Microsoft\Office\16.0\Wef\Developer" /v "7879c512-c04c-42d1-930d-3eda0af71b73" /f >nul 2>&1

echo Removing the shared folder (click Yes if Windows asks for permission)...
set "CMDS="
for %%S in (RefSmith CiteSmith CitationJedi CitationPanel) do (
  net share %%S >nul 2>&1
  if not errorlevel 1 set "CMDS=!CMDS!net share %%S /delete /y & "
)
if defined CMDS (
  powershell -NoProfile -ExecutionPolicy Bypass -Command "Start-Process -FilePath cmd.exe -ArgumentList '/c !CMDS! echo.' -Verb RunAs -Wait -WindowStyle Hidden"
)
rmdir /s /q "C:\RefSmith" 2>nul
rmdir /s /q "C:\CiteSmith" 2>nul
rmdir /s /q "C:\CitationJedi" 2>nul
rmdir /s /q "C:\CitationPanel" 2>nul

echo.
echo RefSmith removed from Word. Close ALL Word windows and reopen Word.
echo Your documents keep their citations as they are; they just cannot be updated without the panel.
echo (The RefSmith collector and your citation libraries are not touched.)
pause
