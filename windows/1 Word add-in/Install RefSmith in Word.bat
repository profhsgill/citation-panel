@echo off
setlocal EnableDelayedExpansion
title RefSmith - install
REM ===================================================================
REM  Installs the RefSmith add-in for Microsoft Word (Windows).
REM  Keep this file in the same folder as manifest-github.xml.
REM  It: 1) copies the manifest to C:\RefSmith
REM      2) shares that folder as \\THIS-PC\RefSmith (Windows asks for permission once)
REM      3) tells Word to look in that shared folder for add-ins (a "trusted add-in catalog")
REM  Older installs (C:\CiteSmith, C:\CitationJedi, C:\CitationPanel) are cleaned up.
REM ===================================================================
set "SRC=%~dp0manifest-github.xml"
set "DIR=C:\RefSmith"
set "SHARE=RefSmith"
set "CATID={6a3c0d2e-8f41-4b7e-9c1a-2f5e7d9b4c11}"
set "CATROOT=HKCU\Software\Microsoft\Office\16.0\WEF\TrustedCatalogs"

if not exist "%SRC%" (
  echo manifest-github.xml was not found next to this file.
  echo Unzip the whole download first, then run "Install RefSmith in Word.bat" from that folder.
  pause & exit /b 1
)

echo Step 1 of 3: copying the add-in manifest to %DIR% ...
mkdir "%DIR%" 2>nul
copy /y "%SRC%" "%DIR%\manifest-github.xml" >nul || (echo Could not copy the manifest to %DIR%. & pause & exit /b 1)

echo Step 2 of 3: sharing the folder (click Yes if Windows asks for permission)...
set "CMDS="
REM earlier versions used other names: remove their shares
for %%S in (CiteSmith CitationJedi CitationPanel) do (
  net share %%S >nul 2>&1
  if not errorlevel 1 set "CMDS=!CMDS!net share %%S /delete /y & "
)
net share %SHARE% >nul 2>&1
if errorlevel 1 set "CMDS=!CMDS!net share %SHARE%=%DIR%"
if defined CMDS (
  powershell -NoProfile -ExecutionPolicy Bypass -Command "Start-Process -FilePath cmd.exe -ArgumentList '/c !CMDS!' -Verb RunAs -Wait -WindowStyle Hidden"
)
net share %SHARE% >nul 2>&1
if errorlevel 1 (
  echo.
  echo The folder could not be shared. Run this file again and click Yes when Windows asks.
  pause & exit /b 1
)
for %%D in (C:\CiteSmith C:\CitationJedi C:\CitationPanel) do if exist "%%D" rmdir /s /q "%%D" 2>nul

echo Step 3 of 3: telling Word about the folder...
reg add "%CATROOT%\%CATID%" /v Id /t REG_SZ /d "%CATID%" /f >nul
reg add "%CATROOT%\%CATID%" /v Url /t REG_SZ /d "\\%COMPUTERNAME%\%SHARE%" /f >nul
reg add "%CATROOT%\%CATID%" /v Flags /t REG_DWORD /d 1 /f >nul

REM remove the older test-style registration, if an earlier installer made one
reg delete "HKCU\Software\Microsoft\Office\16.0\Wef\Developer" /v "7879c512-c04c-42d1-930d-3eda0af71b73" /f >nul 2>&1

REM Word shows only one shared-folder catalog: list any other one so it can be removed.
set "OTHERS=0"
for /f "delims=" %%K in ('reg query "%CATROOT%" 2^>nul ^| findstr /i /b "HKEY"') do (
  echo %%K | findstr /i /c:"%CATID%" >nul
  if errorlevel 1 (
    for /f "tokens=2,*" %%A in ('reg query "%%K" /v Url 2^>nul ^| findstr /i "Url"') do (
      if "!OTHERS!"=="0" (
        echo.
        echo  NOTE: Word also has these add-in folders set up:
      )
      set "OTHERS=1"
      echo     %%B
    )
  )
)
if "%OTHERS%"=="1" (
  echo  Word shows only one of them. Remove the ones above in Word:
  echo    File ^> Options ^> Trust Center ^> Trust Center Settings ^> Trusted Add-in Catalogs
  echo    select the line, click Remove, then OK.
)

echo.
echo ===================================================================
echo  Done. One last step, only needed once:
echo    1. Close ALL Word windows, then open Word again.
echo    2. Home ^> Add-ins ^> Advanced...
echo    3. Click the SHARED FOLDER tab, choose RefSmith, click Add.
echo  From then on, use References ^> Citations.
echo ===================================================================
pause
