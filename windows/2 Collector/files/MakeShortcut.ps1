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
# The Word panel's "PDF" link (refsmith:open?...): opened by OpenPdf.ps1, for this Windows user only (no administrator rights)
$cls = 'HKCU:\Software\Classes\refsmith'
New-Item -Path $cls -Force | Out-Null
Set-ItemProperty -Path $cls -Name '(Default)' -Value 'URL:RefSmith'
Set-ItemProperty -Path $cls -Name 'URL Protocol' -Value ''
New-Item -Path ($cls + '\DefaultIcon') -Force | Out-Null
Set-ItemProperty -Path ($cls + '\DefaultIcon') -Name '(Default)' -Value ((Join-Path $files 'refsmith.ico') + ',0')
New-Item -Path ($cls + '\shell\open\command') -Force | Out-Null
Set-ItemProperty -Path ($cls + '\shell\open\command') -Name '(Default)' -Value ('"' + $s.TargetPath + '" -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "' + (Join-Path $files 'OpenPdf.ps1') + '" "%1"')
Write-Host 'A "RefSmith" shortcut is now on your desktop.'
Write-Host 'The PDF links in the Word panel now open PDFs with RefSmith on this PC.'
Write-Host 'If you move the RefSmith folder later, run this again.'
