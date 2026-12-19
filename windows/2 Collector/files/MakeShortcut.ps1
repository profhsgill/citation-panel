# Puts a "CiteSmith" shortcut, with its icon, on the desktop.
$files = Split-Path -Parent $MyInvocation.MyCommand.Path
$desktop = [Environment]::GetFolderPath('Desktop')
$link = Join-Path $desktop 'CiteSmith.lnk'
Remove-Item -LiteralPath (Join-Path $desktop 'Citation Jedi.lnk') -ErrorAction SilentlyContinue   # earlier name
$s = (New-Object -ComObject WScript.Shell).CreateShortcut($link)
$s.TargetPath = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$s.Arguments = '-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "' + (Join-Path $files 'CiteSmith.ps1') + '"'
$s.WorkingDirectory = $files
$s.IconLocation = (Join-Path $files 'citesmith.ico') + ',0'
$s.Description = 'Collect downloaded citation files into a library'
$s.WindowStyle = 7
$s.Save()
Write-Host 'A "CiteSmith" shortcut is now on your desktop.'
Write-Host 'If you move the CiteSmith folder later, run this again.'
