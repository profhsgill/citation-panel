@echo off
setlocal
title Citation Panel - uninstall
REM Removes everything install-windows.bat set up.
set "SHARE=CitationPanel"
set "CATKEY=HKCU\Software\Microsoft\Office\16.0\WEF\TrustedCatalogs\{6a3c0d2e-8f41-4b7e-9c1a-2f5e7d9b4c11}"

echo Removing the catalog from Word...
reg delete "%CATKEY%" /f >nul 2>&1
reg delete "HKCU\Software\Microsoft\Office\16.0\Wef\Developer" /v "7879c512-c04c-42d1-930d-3eda0af71b73" /f >nul 2>&1

echo Removing the shared folder (click Yes if Windows asks for permission)...
net share %SHARE% >nul 2>&1
if not errorlevel 1 (
  powershell -NoProfile -ExecutionPolicy Bypass -Command "Start-Process -FilePath net.exe -ArgumentList 'share %SHARE% /delete /y' -Verb RunAs -Wait -WindowStyle Hidden"
)
rmdir /s /q "C:\CitationPanel" 2>nul
rmdir /s /q "%LOCALAPPDATA%\CitationPanel" 2>nul

echo.
echo Citation Panel removed. Close ALL Word windows and reopen Word.
echo Your documents keep their citations as they are; they just cannot be updated without the panel.
pause
