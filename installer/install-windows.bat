@echo off
setlocal
title Citation Panel - install
REM ===================================================================
REM  Installs the Citation Panel add-in for Microsoft Word (Windows).
REM  Keep this file in the same folder as manifest-github.xml.
REM  It: 1) copies the manifest to C:\CitationPanel\catalog
REM      2) shares that folder (Windows asks for permission once)
REM      3) adds the folder to Word as a trusted add-in catalog
REM ===================================================================
set "SRC=%~dp0manifest-github.xml"
set "DIR=C:\CitationPanel\catalog"
set "SHARE=CitationPanel"
set "CATKEY=HKCU\Software\Microsoft\Office\16.0\WEF\TrustedCatalogs\{6a3c0d2e-8f41-4b7e-9c1a-2f5e7d9b4c11}"

if not exist "%SRC%" (
  echo manifest-github.xml was not found next to this file.
  echo Unzip the whole download first, then run install-windows.bat from that folder.
  pause & exit /b 1
)

echo Step 1 of 3: copying the add-in manifest...
mkdir "%DIR%" 2>nul
copy /y "%SRC%" "%DIR%\manifest-github.xml" >nul || (echo Could not copy the manifest to %DIR%. & pause & exit /b 1)

echo Step 2 of 3: sharing the folder (click Yes if Windows asks for permission)...
net share %SHARE% >nul 2>&1
if errorlevel 1 (
  powershell -NoProfile -ExecutionPolicy Bypass -Command "Start-Process -FilePath net.exe -ArgumentList 'share %SHARE%=%DIR%' -Verb RunAs -Wait -WindowStyle Hidden"
)
net share %SHARE% >nul 2>&1
if errorlevel 1 (
  echo.
  echo The folder could not be shared. Run this file again and click Yes when Windows asks.
  pause & exit /b 1
)

echo Step 3 of 3: adding the catalog to Word...
reg add "%CATKEY%" /v Id /t REG_SZ /d "{6a3c0d2e-8f41-4b7e-9c1a-2f5e7d9b4c11}" /f >nul
reg add "%CATKEY%" /v Url /t REG_SZ /d "\\%COMPUTERNAME%\%SHARE%" /f >nul
reg add "%CATKEY%" /v Flags /t REG_DWORD /d 1 /f >nul

REM remove the older test-style registration, if an earlier installer made one
reg delete "HKCU\Software\Microsoft\Office\16.0\Wef\Developer" /v "7879c512-c04c-42d1-930d-3eda0af71b73" /f >nul 2>&1

echo.
echo ===================================================================
echo  Done. One last step, only needed once:
echo    1. Close ALL Word windows, then open Word again.
echo    2. Home ^> Add-ins ^> Advanced...
echo    3. Click the SHARED FOLDER tab, choose Citation Panel, click Add.
echo  From then on, use References ^> Citations.
echo ===================================================================
pause
