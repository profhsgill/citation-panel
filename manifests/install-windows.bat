@echo off
REM Installs the Citation Panel add-in for Word (current Windows user only; no admin rights needed).
REM Keep this file next to manifest-github.xml and "Start Citation Panel.docx".
set "DEST=%LOCALAPPDATA%\CitationPanel"
if not exist "%~dp0manifest-github.xml" (echo manifest-github.xml not found next to this file. & pause & exit /b 1)
mkdir "%DEST%" 2>nul
copy /y "%~dp0manifest-github.xml" "%DEST%\manifest.xml" >nul
reg add "HKCU\Software\Microsoft\Office\16.0\Wef\Developer" /v "7879c512-c04c-42d1-930d-3eda0af71b73" /t REG_SZ /d "%DEST%\manifest.xml" /f >nul
if errorlevel 1 (echo Could not register the add-in. & pause & exit /b 1)
echo.
echo Citation Panel installed. Word will now open a start-up document that switches it on.
echo After the panel appears, use References ^> Citations from now on.
copy /y "%~dp0Start Citation Panel.docx" "%TEMP%\Start Citation Panel.docx" >nul
start "" "%TEMP%\Start Citation Panel.docx"
pause
