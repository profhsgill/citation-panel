# Puts a "RefSmith" shortcut, with its icon, on the desktop.
$files = Split-Path -Parent $MyInvocation.MyCommand.Path
$desktop = [Environment]::GetFolderPath('Desktop')
$link = Join-Path $desktop 'RefSmith.lnk'
foreach ($old in 'CiteSmith.lnk', 'Citation Jedi.lnk') { Remove-Item -LiteralPath (Join-Path $desktop $old) -ErrorAction SilentlyContinue }   # earlier names
$s = (New-Object -ComObject WScript.Shell).CreateShortcut($link)
$s.TargetPath = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$s.Arguments = '-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "' + (Join-Path $files 'RefSmith.ps1') + '"'
$s.WorkingDirectory = $files
$s.IconLocation = (Join-Path $files 'refsmith.ico') + ',0'
$s.Description = 'Collect downloaded citation files into a library'
$s.WindowStyle = 7
$s.Save()
Write-Host 'A "RefSmith" shortcut is now on your desktop.'
Write-Host 'If you move the RefSmith folder later, run this again.'
