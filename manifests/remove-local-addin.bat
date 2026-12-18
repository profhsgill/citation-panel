@echo off
REM Removes the LOCAL test version ("Citation Panel (LOCAL)") from Word for the current Windows user.
REM The published "Citation Panel" is not touched.
set "ID=dd73c334-1aa6-4530-b07b-24fd7b380f9c"
reg delete "HKCU\Software\Microsoft\Office\16.0\Wef\Developer" /v "%ID%" /f >nul 2>&1
reg delete "HKCU\Software\Microsoft\Office\16.0\Wef\Developer\%ID%" /f >nul 2>&1
echo.
echo Citation Panel (LOCAL) has been unregistered.
echo If it still appears under Home ^> Add-ins ^> SHARED FOLDER, move manifest-local.xml
echo out of the shared folder you added in the Trust Center.
echo Close ALL Word windows and reopen Word.
pause
