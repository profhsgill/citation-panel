@echo off
REM Installs the Citation Panel add-in for Word (current Windows user only; no admin rights needed).
REM Keep this file next to manifest-github.xml.
set "DEST=%LOCALAPPDATA%\CitationPanel"
if not exist "%~dp0manifest-github.xml" (echo manifest-github.xml not found next to this file. & pause & exit /b 1)
mkdir "%DEST%" 2>nul
copy /y "%~dp0manifest-github.xml" "%DEST%\manifest.xml" >nul
reg add "HKCU\Software\Microsoft\Office\16.0\Wef\Developer" /v "7879c512-c04c-42d1-930d-3eda0af71b73" /t REG_SZ /d "%DEST%\manifest.xml" /f >nul
if errorlevel 1 (echo Could not register the add-in. & pause & exit /b 1)
echo.
echo Citation Panel installed.
echo Close ALL Word windows, reopen Word, then look under Home ^> Add-ins.
pause
