@echo off
REM Removes the Citation Panel add-in for Word.
reg delete "HKCU\Software\Microsoft\Office\16.0\Wef\Developer" /v "7879c512-c04c-42d1-930d-3eda0af71b73" /f >nul 2>&1
rmdir /s /q "%LOCALAPPDATA%\CitationPanel" 2>nul
echo Citation Panel removed. Restart Word.
pause
