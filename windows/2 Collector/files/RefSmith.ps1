﻿# RefSmith for Windows
# While this window is open, it watches your Downloads folder. When a citation file arrives
# (.nbib, .ris, .bib, .enw, EndNote .xml, PubMed .txt) it asks which citation library to add it to
# (or adds it to the current library without asking, if you turn that on), then moves the file
# into a "Citation records" folder next to that library.
# Close the window to stop. Nothing runs in the background after that.
# Uses only what comes with Windows: PowerShell 5.1, Windows Forms and the built-in browser engine
# (to run the Citation Panel's own file reader, parsers.js + refsmith-core.js).

# Sharp text on scaled screens (125%, 150%, 200%...): tell Windows this program draws at the
# screen's scale, so Windows does not stretch (blur) its windows. Must come before any window.
try {
  Add-Type -Namespace RefSmith -Name Dpi -MemberDefinition @'
[System.Runtime.InteropServices.DllImport("shcore.dll")] public static extern int SetProcessDpiAwareness(int value);
[System.Runtime.InteropServices.DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
'@
  try { [void][RefSmith.Dpi]::SetProcessDpiAwareness(1) } catch { [void][RefSmith.Dpi]::SetProcessDPIAware() }
} catch { }

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

# Window layout is written for 100% scaling; Pt and Sz grow it to the screen's scaling.
$Scale = 1.0
try { $g = [System.Drawing.Graphics]::FromHwnd([IntPtr]::Zero); $Scale = $g.DpiX / 96.0; $g.Dispose() } catch { }
function Pt([int]$x, [int]$y) { New-Object System.Drawing.Point([int]($x * $Scale), [int]($y * $Scale)) }
function Sz([int]$w, [int]$h) { New-Object System.Drawing.Size([int]($w * $Scale), [int]($h * $Scale)) }

$ErrorActionPreference = 'Stop'
$Here = Split-Path -Parent $MyInvocation.MyCommand.Path
$AppName = 'RefSmith'
$RecordsFolderName = 'Citation records'
$Extensions = @('.nbib', '.ris', '.bib', '.enw', '.xml', '.txt')
$Navy = [System.Drawing.Color]::FromArgb(18, 32, 56)
$Muted = [System.Drawing.Color]::FromArgb(91, 104, 125)

function Show-Error([string]$msg) {
  [void][System.Windows.Forms.MessageBox]::Show($msg, $AppName, 'OK', 'Error')
}

# ---------------------------------------------------------------- one copy only
$createdNew = $false
$Mutex = New-Object System.Threading.Mutex($true, 'Local\RefSmithWindow', [ref]$createdNew)
if (-not $createdNew) {
  [void][System.Windows.Forms.MessageBox]::Show("$AppName is already open. Look for its window on the taskbar, or its icon next to the clock.", $AppName)
  return
}

# ---------------------------------------------------------------- settings
$SettingsDir = Join-Path $env:APPDATA 'RefSmith'
$SettingsFile = Join-Path $SettingsDir 'settings.json'
$LogFile = Join-Path $SettingsDir 'activity.log'
# keep the recent libraries from before the rename (earlier names: CiteSmith, Citation Jedi)
$OldSettings = @('CiteSmith', 'CitationJedi') | ForEach-Object { Join-Path (Join-Path $env:APPDATA $_) 'settings.json' } |
  Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
if (-not (Test-Path -LiteralPath $SettingsFile) -and $OldSettings) {
  try { New-Item -ItemType Directory -Path $SettingsDir -Force | Out-Null; Copy-Item -LiteralPath $OldSettings -Destination $SettingsFile } catch { }
}
$Settings = [pscustomobject]@{ recent = @(); watch = ''; auto = $false }
try {
  if (Test-Path -LiteralPath $SettingsFile) {
    $s = Get-Content -LiteralPath $SettingsFile -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($s.recent) { $Settings.recent = @($s.recent) }
    if ($s.watch) { $Settings.watch = [string]$s.watch }
    if ($s.auto) { $Settings.auto = [bool]$s.auto }
  }
} catch { }

function Save-Settings {
  try {
    if (-not (Test-Path -LiteralPath $SettingsDir)) { New-Item -ItemType Directory -Path $SettingsDir -Force | Out-Null }
    $json = $Settings | ConvertTo-Json -Depth 4
    [IO.File]::WriteAllText($SettingsFile, $json, (New-Object System.Text.UTF8Encoding($false)))
  } catch { }
}

function Get-RecentLibraries {
  @($Settings.recent | Where-Object { $_ -and (Test-Path -LiteralPath $_) })
}

function Set-RecentLibrary([string]$path) {
  $list = @($path) + @(Get-RecentLibraries | Where-Object { $_ -ne $path })
  $Settings.recent = @($list | Select-Object -First 8)
  Save-Settings
}

# ---------------------------------------------------------------- folder to watch
function Get-DownloadsFolder {
  try {
    $p = (New-Object -ComObject Shell.Application).Namespace('shell:Downloads').Self.Path
    if ($p -and (Test-Path -LiteralPath $p)) { return $p }
  } catch { }
  return (Join-Path $env:USERPROFILE 'Downloads')
}
$WatchFolder = if ($Settings.watch -and (Test-Path -LiteralPath $Settings.watch)) { $Settings.watch } else { Get-DownloadsFolder }

# ---------------------------------------------------------------- file reader (Citation Panel's parsers.js)
# The reader runs in Windows' built-in browser engine. This setting asks for its modern mode
# (IE11) for PowerShell; it affects nothing else.
try {
  $fe = 'HKCU:\Software\Microsoft\Internet Explorer\Main\FeatureControl\FEATURE_BROWSER_EMULATION'
  if (-not (Test-Path $fe)) { New-Item -Path $fe -Force | Out-Null }
  $exe = [IO.Path]::GetFileName([Diagnostics.Process]::GetCurrentProcess().MainModule.FileName)
  Set-ItemProperty -Path $fe -Name $exe -Value 11001 -Type DWord
} catch { }

$Script:ReaderReady = $false
$Reader = New-Object System.Windows.Forms.WebBrowser
$Reader.ScriptErrorsSuppressed = $true
$Reader.Size = New-Object System.Drawing.Size(1, 1)        # must exist on screen to start; 1 pixel, out of sight
$Reader.Location = New-Object System.Drawing.Point(-10, -10)
$Reader.TabStop = $false
$Reader.Add_DocumentCompleted({ $Script:ReaderReady = $true })
try {
  $js = [IO.File]::ReadAllText((Join-Path $Here 'parsers.js')) + "`n" + [IO.File]::ReadAllText((Join-Path $Here 'refsmith-core.js'))
} catch {
  Show-Error "Some of RefSmith's files are missing (parsers.js, refsmith-core.js). Unzip the whole folder again."
  return
}
$ReaderPage = "<!DOCTYPE html><html><head><meta http-equiv=""X-UA-Compatible"" content=""IE=edge""><meta charset=""utf-8""><script>" + $js + "</script></head><body></body></html>"

function Invoke-Reader([string]$fn, [object[]]$params) {
  $r = $Reader.Document.InvokeScript($fn, $params)
  if ($null -eq $r) { throw "The file reader did not answer ($fn)." }
  return [string]$r
}

# ---------------------------------------------------------------- small helpers
$Utf8NoBom = New-Object System.Text.UTF8Encoding($false)

function Read-TextFile([string]$path) {
  $bytes = [IO.File]::ReadAllBytes($path)
  $text = [Text.Encoding]::UTF8.GetString($bytes)
  if ($text.Length -gt 0 -and $text[0] -eq [char]0xFEFF) { $text = $text.Substring(1) }
  if ($text.Contains([char]0xFFFD)) { $text = [Text.Encoding]::Default.GetString($bytes) }   # older files in Windows encoding
  return $text
}

function Get-LibraryName([string]$path) {
  $n = [IO.Path]::GetFileNameWithoutExtension($path)
  return ($n -replace '\s*-\s*citation library$', '')
}

function Move-ToRecords([string]$file, [string]$libraryPath) {
  $dir = Join-Path (Split-Path -Parent $libraryPath) $RecordsFolderName
  if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
  $name = [IO.Path]::GetFileNameWithoutExtension($file); $ext = [IO.Path]::GetExtension($file)
  $target = Join-Path $dir ($name + $ext); $i = 2
  while (Test-Path -LiteralPath $target) { $target = Join-Path $dir ("$name ($i)$ext"); $i++ }
  Move-Item -LiteralPath $file -Destination $target
  return $target
}

function Write-Library([string]$path, [string]$text) {
  $tmp = $path + '.saving'
  [IO.File]::WriteAllText($tmp, $text, $Utf8NoBom)
  if (Test-Path -LiteralPath $path) {
    try { [IO.File]::Replace($tmp, $path, $null) }
    catch { [IO.File]::Copy($tmp, $path, $true); Remove-Item -LiteralPath $tmp -Force }
  } else { [IO.File]::Move($tmp, $path) }
}

function New-Label([string]$text, $pt, $size) {
  $l = New-Object System.Windows.Forms.Label
  $l.Text = $text; $l.Location = $pt
  if ($size) { $l.Size = $size; $l.AutoEllipsis = $true } else { $l.AutoSize = $true }
  return $l
}

function New-Button([string]$text, $pt, [int]$w) {
  $b = New-Object System.Windows.Forms.Button
  $b.Text = $text; $b.Location = $pt; $b.Size = (Sz $w 28)
  return $b
}

# ---------------------------------------------------------------- choosing or making a library
# Both return the library's path, or $null if cancelled.
function Choose-ExistingLibrary($owner) {
  $o = New-Object System.Windows.Forms.OpenFileDialog
  $o.Title = 'Choose a citation library'; $o.Filter = 'Citation library (*.json)|*.json'
  if ($o.ShowDialog($owner) -ne 'OK') { return $null }
  $txt = Read-TextFile $o.FileName
  if ([int](Invoke-Reader 'rsCount' @($txt)) -lt 0) {
    [void][System.Windows.Forms.MessageBox]::Show($owner, 'That file is not a citation library. Choose a library file, or create a new library.', $AppName)
    return $null
  }
  Add-Log ('Library: "' + (Get-LibraryName $o.FileName) + '"')
  return $o.FileName
}

function Create-NewLibrary($owner) {
  $s = New-Object System.Windows.Forms.SaveFileDialog
  $s.Title = 'Create a new citation library: choose its folder and name'
  $s.Filter = 'Citation library (*.json)|*.json'
  $s.FileName = 'My project - citation library.json'
  $s.InitialDirectory = [Environment]::GetFolderPath('MyDocuments')
  $s.OverwritePrompt = $true
  if ($s.ShowDialog($owner) -ne 'OK') { return $null }
  $name = Get-LibraryName $s.FileName
  Write-Library $s.FileName (Invoke-Reader 'rsNewLibrary' @($name))
  Add-Log ('Created library "' + $name + '" in ' + (Split-Path -Parent $s.FileName))
  return $s.FileName
}

$ChooseOther = 'Choose another library...'
$CreateNew = 'Create a new library...'

# ---------------------------------------------------------------- main window
# Colours and look of the RefSmith panel in Word: navy header with a gold line, white cards.
function Rgb([int]$r, [int]$g, [int]$b) { [System.Drawing.Color]::FromArgb($r, $g, $b) }
$Gold = Rgb 229 190 89; $Page = Rgb 244 246 250; $Line = Rgb 215 223 236; $Ink = Rgb 15 23 42
$Font = New-Object System.Drawing.Font('Segoe UI', 9)
$Bold = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Bold)
$Small = New-Object System.Drawing.Font('Segoe UI', 8.25)
$Form = New-Object System.Windows.Forms.Form
$Form.Text = $AppName
$Form.AutoScaleMode = 'None'     # sizes are already scaled by Pt/Sz
$Form.Font = $Font; $Form.BackColor = $Page; $Form.ForeColor = $Ink
$Form.ClientSize = (Sz 520 600)
$Form.MinimumSize = (Sz 480 560)
$Form.StartPosition = 'CenterScreen'
$IconPath = Join-Path $Here 'refsmith.ico'
try { $Form.Icon = New-Object System.Drawing.Icon($IconPath, (Sz 32 32)) } catch { }
$Form.Controls.Add($Reader)

function New-Btn([string]$text, $pt, [int]$w, [bool]$gold) {
  $b = New-Object System.Windows.Forms.Button
  $b.Text = $text; $b.Location = $pt; $b.Size = (Sz $w 28)
  $b.FlatStyle = 'Flat'; $b.FlatAppearance.BorderColor = $Line; $b.Cursor = 'Hand'
  if ($gold) { $b.BackColor = $Gold; $b.ForeColor = $Navy; $b.FlatAppearance.BorderColor = $Gold; $b.Font = $Bold
    $b.FlatAppearance.MouseOverBackColor = Rgb 236 201 111; $b.FlatAppearance.MouseDownBackColor = Rgb 217 173 69 }
  else { $b.BackColor = [System.Drawing.Color]::White; $b.ForeColor = $Ink
    $b.FlatAppearance.MouseOverBackColor = Rgb 238 241 246; $b.FlatAppearance.MouseDownBackColor = Rgb 226 232 240 }
  return $b
}
function New-Card([int]$y, [int]$h) {
  $p = New-Object System.Windows.Forms.Panel
  $p.Location = (Pt 12 $y); $p.Size = (Sz 496 $h); $p.BackColor = [System.Drawing.Color]::White
  $p.Anchor = 'Top, Left, Right'
  $p.Add_Paint({ param($s, $e)
    $pen = New-Object System.Drawing.Pen($Line); $e.Graphics.DrawRectangle($pen, 0, 0, $s.Width - 1, $s.Height - 1); $pen.Dispose()
    if ($s.Tag -eq 'accent') { $br = New-Object System.Drawing.SolidBrush($Gold); $e.Graphics.FillRectangle($br, 0, 0, [int](3 * $Scale), $s.Height); $br.Dispose() }
  })
  $Form.Controls.Add($p)
  return $p
}
function New-Step([string]$text, $card, [int]$h) {
  $l = New-Label $text (Pt 10 8) (Sz 476 $h)
  $l.Font = $Small; $l.ForeColor = $Muted; $l.AutoEllipsis = $false
  $card.Controls.Add($l)
  return $l
}

# -- header
$Head = New-Object System.Windows.Forms.Panel
$Head.Location = (Pt 0 0); $Head.Size = (Sz 520 56); $Head.BackColor = $Navy; $Head.Anchor = 'Top, Left, Right'
$Form.Controls.Add($Head)
$GoldLine = New-Object System.Windows.Forms.Panel
$GoldLine.Location = (Pt 0 56); $GoldLine.Size = (Sz 520 2); $GoldLine.BackColor = $Gold; $GoldLine.Anchor = 'Top, Left, Right'
$Form.Controls.Add($GoldLine)
$Logo = New-Object System.Windows.Forms.PictureBox
$Logo.Location = (Pt 12 10); $Logo.Size = (Sz 36 36); $Logo.SizeMode = 'Zoom'
try { $Logo.Image = (New-Object System.Drawing.Icon($IconPath, (Sz 48 48))).ToBitmap() } catch { }
$Head.Controls.Add($Logo)
$lblTitle = New-Label 'RefSmith' (Pt 56 9) $null
$lblTitle.Font = New-Object System.Drawing.Font('Segoe UI', 12, [System.Drawing.FontStyle]::Bold); $lblTitle.ForeColor = [System.Drawing.Color]::White
$Head.Controls.Add($lblTitle)
$lblSub = New-Label 'Citation collector' (Pt 57 31) $null
$lblSub.Font = $Small; $lblSub.ForeColor = Rgb 219 234 254
$Head.Controls.Add($lblSub)
$Pill = New-Label 'Monitoring' (Pt 400 17) (Sz 104 22)
$Pill.TextAlign = 'MiddleCenter'; $Pill.Font = $Bold; $Pill.Anchor = 'Top, Right'; $Pill.AutoEllipsis = $false
$Head.Controls.Add($Pill)
function Set-Pill([bool]$paused) {
  if ($paused) { $Pill.Text = 'Paused'; $Pill.BackColor = Rgb 255 251 235; $Pill.ForeColor = Rgb 180 83 9 }
  else { $Pill.Text = 'Monitoring'; $Pill.BackColor = Rgb 204 251 241; $Pill.ForeColor = Rgb 15 118 110 }
  $path = New-Object System.Drawing.Drawing2D.GraphicsPath
  $w = $Pill.Width; $h = $Pill.Height; $d = $h
  $path.AddArc(0, 0, $d, $d, 90, 180); $path.AddArc($w - $d - 1, 0, $d, $d, 270, 180); $path.CloseFigure()
  $Pill.Region = New-Object System.Drawing.Region($path)
}

# -- 1: folder
$Card1 = New-Card 70 92
[void](New-Step '1  -  Folder to monitor for citation files (typically your browser''s download folder)' $Card1 16)
$lblFolder = New-Label $WatchFolder (Pt 10 28) (Sz 476 18)
$lblFolder.Font = $Bold
$Card1.Controls.Add($lblFolder)
$btnFolder = New-Btn 'Change folder...' (Pt 10 54) 120 $false
$Card1.Controls.Add($btnFolder)

# -- 2: library
$Card2 = New-Card 170 104
[void](New-Step '2  -  Library to collect into' $Card2 16)
$lblLibName = New-Label '' (Pt 10 28) (Sz 476 18)
$lblLibName.Font = $Bold
$Card2.Controls.Add($lblLibName)
$lblLibInfo = New-Label '' (Pt 10 46) (Sz 476 18)
$lblLibInfo.ForeColor = $Muted
$Card2.Controls.Add($lblLibInfo)
$lblNoLib = New-Label 'No library yet. Make one for your project, or open one you already have.' (Pt 10 28) (Sz 476 34)
$lblNoLib.ForeColor = $Muted; $lblNoLib.AutoEllipsis = $false
$Card2.Controls.Add($lblNoLib)
$btnNewLib = New-Btn 'New library...' (Pt 10 68) 112 $true
$btnOpenLib = New-Btn 'Open library...' (Pt 128 68) 112 $false
$btnList = New-Btn 'Show references...' (Pt 10 68) 130 $false
$btnSwitch = New-Btn ('Switch ' + [char]0x25BE) (Pt 146 68) 86 $false
$btnNewLib2 = New-Btn 'New...' (Pt 238 68) 70 $false
foreach ($b in $btnNewLib, $btnOpenLib, $btnList, $btnSwitch, $btnNewLib2) { $Card2.Controls.Add($b) }

# -- 3: when a file arrives
$Card3 = New-Card 282 74
[void](New-Step '3  -  When a citation file arrives' $Card3 16)
$rbAsk = New-Object System.Windows.Forms.RadioButton
$rbAsk.Text = 'Ask me which library'; $rbAsk.Location = (Pt 10 26); $rbAsk.AutoSize = $true
$rbAuto = New-Object System.Windows.Forms.RadioButton
$rbAuto.Location = (Pt 10 48); $rbAuto.AutoSize = $true
$Card3.Controls.Add($rbAsk); $Card3.Controls.Add($rbAuto)
if ($Settings.auto) { $rbAuto.Checked = $true } else { $rbAsk.Checked = $true }

# -- activity
$Card4 = New-Card 364 160
$Card4.Anchor = 'Top, Bottom, Left, Right'
[void](New-Step 'Activity' $Card4 16)
$lnkLog = New-Object System.Windows.Forms.LinkLabel
$lnkLog.Text = 'Full log'; $lnkLog.AutoSize = $true; $lnkLog.Font = $Small
$lnkLog.Location = (Pt 440 8); $lnkLog.Anchor = 'Top, Right'; $lnkLog.LinkColor = Rgb 29 50 87
$Card4.Controls.Add($lnkLog); $lnkLog.BringToFront()
$Log = New-Object System.Windows.Forms.ListBox
$Log.Location = (Pt 10 28); $Log.Size = (Sz 476 124); $Log.BorderStyle = 'None'
$Log.Anchor = 'Top, Bottom, Left, Right'; $Log.HorizontalScrollbar = $true; $Log.IntegralHeight = $false
$Card4.Controls.Add($Log)

# -- bottom bar and status line
$Foot = New-Object System.Windows.Forms.Panel
$Foot.Dock = 'Bottom'; $Foot.Height = [int](46 * $Scale); $Foot.BackColor = [System.Drawing.Color]::White
$Foot.Add_Paint({ param($s, $e) $pen = New-Object System.Drawing.Pen($Line); $e.Graphics.DrawLine($pen, 0, 0, $s.Width, 0); $pen.Dispose() })
$Status = New-Object System.Windows.Forms.Label
$Status.Dock = 'Bottom'; $Status.Height = [int](24 * $Scale); $Status.BackColor = $Navy; $Status.ForeColor = Rgb 248 250 252
$Status.Font = $Small; $Status.TextAlign = 'MiddleLeft'; $Status.Padding = New-Object System.Windows.Forms.Padding([int](12 * $Scale), 0, 0, 0)
$Form.Controls.Add($Foot); $Form.Controls.Add($Status)
$btnAddFiles = New-Btn 'Add existing files...' (Pt 12 9) 140 $false
$btnPause = New-Btn 'Pause' (Pt 158 9) 80 $false
$btnClose = New-Btn 'Close' (Pt 418 9) 90 $false
$btnClose.Anchor = 'Top, Right'
$btnClose.Add_Click({ $Form.Close() })
foreach ($b in $btnAddFiles, $btnPause, $btnClose) { $Foot.Controls.Add($b) }
$tip = New-Object System.Windows.Forms.ToolTip
$tip.SetToolTip($btnAddFiles, 'Add citation files that are already on your computer, for example ones downloaded before RefSmith was started')
$tip.SetToolTip($btnPause, 'Stop noticing new downloads for now')
$tip.SetToolTip($btnClose, 'Stop monitoring and close RefSmith')
$tip.SetToolTip($btnSwitch, 'Collect into another library')

# -- icon next to the clock: shows notices, and brings the window back
$Tray = New-Object System.Windows.Forms.NotifyIcon
try { $Tray.Icon = New-Object System.Drawing.Icon($IconPath, [System.Windows.Forms.SystemInformation]::SmallIconSize) } catch { $Tray.Icon = [System.Drawing.SystemIcons]::Application }
$Tray.Text = 'RefSmith - monitoring for citation files'
$TrayMenu = New-Object System.Windows.Forms.ContextMenuStrip
$miShow = $TrayMenu.Items.Add('Show RefSmith')
$miPause = $TrayMenu.Items.Add('Pause')
[void]$TrayMenu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))
$miClose = $TrayMenu.Items.Add('Close RefSmith')
$Tray.ContextMenuStrip = $TrayMenu

function Show-Main {
  if ($Form.WindowState -eq 'Minimized') { $Form.WindowState = 'Normal' }
  $Form.Activate(); $Form.BringToFront()
}
$Tray.Add_MouseDoubleClick({ Show-Main })
$Tray.Add_BalloonTipClicked({ Show-Main })
$miShow.Add_Click({ Show-Main })
$miClose.Add_Click({ $Form.Close() })

function Show-Notice([string]$title, [string]$msg) {
  try { $Tray.ShowBalloonTip(5000, $title, $msg, [System.Windows.Forms.ToolTipIcon]::Info) } catch { }
}

# ---------------------------------------------------------------- activity log (window + file)
function Add-Log([string]$msg) {
  $Log.Items.Insert(0, ((Get-Date).ToString('HH:mm') + '  ' + $msg))
  while ($Log.Items.Count -gt 300) { $Log.Items.RemoveAt($Log.Items.Count - 1) }
  try {
    if (-not (Test-Path -LiteralPath $SettingsDir)) { New-Item -ItemType Directory -Path $SettingsDir -Force | Out-Null }
    if ((Test-Path -LiteralPath $LogFile) -and (Get-Item -LiteralPath $LogFile).Length -gt 1MB) {
      Move-Item -LiteralPath $LogFile -Destination ($LogFile -replace '\.log$', '.old.log') -Force
    }
    [IO.File]::AppendAllText($LogFile, (Get-Date).ToString('yyyy-MM-dd HH:mm:ss') + '  ' + $msg + "`r`n", $Utf8NoBom)
  } catch { }
}
$lnkLog.Add_LinkClicked({
  if (Test-Path -LiteralPath $LogFile) { Start-Process notepad.exe -ArgumentList ('"' + $LogFile + '"') }
  else { [void][System.Windows.Forms.MessageBox]::Show($Form, 'Nothing has been logged yet.', $AppName) }
})

# ---------------------------------------------------------------- what the window shows
$Script:Paused = $false
function Update-Status {
  $folder = Split-Path -Leaf $WatchFolder
  $recent = @(Get-RecentLibraries)
  $Status.Text = if ($Script:Paused) { 'Paused  -  new downloads are left alone' }
    elseif (-not $recent.Count) { "Monitoring $folder  -  choose a library to start collecting" }
    elseif ($rbAuto.Checked) { "Monitoring $folder  -  adds to " + (Get-LibraryName $recent[0]) }
    else { "Monitoring $folder  -  asks before adding" }
  $Tray.Text = if ($Script:Paused) { 'RefSmith - paused' } else { 'RefSmith - monitoring for citation files' }
}

function Fill-LibraryBox {
  $recent = @(Get-RecentLibraries)
  $has = $recent.Count -gt 0
  foreach ($c in $lblLibName, $lblLibInfo, $btnList, $btnSwitch, $btnNewLib2) { $c.Visible = $has }
  foreach ($c in $lblNoLib, $btnNewLib, $btnOpenLib) { $c.Visible = -not $has }
  $Card2.Tag = if ($has) { '' } else { 'accent' }; $Card2.Invalidate()
  if ($has) {
    $name = Get-LibraryName $recent[0]
    $lblLibName.Text = $name
    $n = -1; try { $n = [int](Invoke-Reader 'rsCount' @((Read-TextFile $recent[0]))) } catch { }
    $count = if ($n -ge 0) { "$n reference" + $(if ($n -eq 1) { '' } else { 's' }) + '  -  ' } else { '' }
    $lblLibInfo.Text = $count + (Split-Path -Parent $recent[0])
    $rbAuto.Text = "Add it to $name without asking"
  } else { $rbAuto.Text = 'Add it to the library without asking' }
  Update-Status
}

function Use-Library($path) { if ($path) { Set-RecentLibrary $path }; Fill-LibraryBox }
$btnNewLib.Add_Click({ Use-Library (Create-NewLibrary $Form) })
$btnNewLib2.Add_Click({ Use-Library (Create-NewLibrary $Form) })
$btnOpenLib.Add_Click({ Use-Library (Choose-ExistingLibrary $Form) })
$btnSwitch.Add_Click({
  $m = New-Object System.Windows.Forms.ContextMenuStrip
  $recent = @(Get-RecentLibraries)
  for ($i = 0; $i -lt $recent.Count; $i++) {
    $mi = $m.Items.Add((Get-LibraryName $recent[$i]))
    $mi.Tag = $recent[$i]; $mi.ToolTipText = Split-Path -Parent $recent[$i]
    if ($i -eq 0) { $mi.Checked = $true }
    $mi.Add_Click({ param($s, $e) if ($s.Tag -ne @(Get-RecentLibraries)[0]) { Add-Log ('Library: "' + (Get-LibraryName $s.Tag) + '"') }; Use-Library ([string]$s.Tag) })
  }
  [void]$m.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))
  $mo = $m.Items.Add('Open another library...')
  $mo.Add_Click({ Use-Library (Choose-ExistingLibrary $Form) })
  $m.Show($btnSwitch, (New-Object System.Drawing.Point(0, $btnSwitch.Height)))
})

$rbAuto.Add_CheckedChanged({
  $Settings.auto = $rbAuto.Checked; Save-Settings
  Add-Log $(if ($rbAuto.Checked) { 'New citation files are now added without asking.' } else { 'RefSmith will ask before adding.' })
  Update-Status
})

function Set-Paused([bool]$p) {
  $Script:Paused = $p
  $btnPause.Text = if ($p) { 'Resume' } else { 'Pause' }
  $miPause.Text = $btnPause.Text
  Set-Pill $p
  if ($p) { Add-Log 'Paused. New downloads are left alone.' }
  else { Mark-ExistingAsSeen; Add-Log 'Monitoring again (files downloaded while paused are left alone).' }
  Update-Status
}
$btnPause.Add_Click({ Set-Paused (-not $Script:Paused) })
$miPause.Add_Click({ Set-Paused (-not $Script:Paused) })
Set-Pill $false

# ---------------------------------------------------------------- the library's references (search, delete)
function Show-LibraryList {
  $recent = @(Get-RecentLibraries)
  if (-not $recent.Count) { return }
  $path = $recent[0]
  $d = New-Object System.Windows.Forms.Form
  $d.Text = 'RefSmith - ' + (Get-LibraryName $path); $d.Font = $Font; $d.AutoScaleMode = 'None'
  $d.StartPosition = 'CenterParent'; $d.ClientSize = (Sz 760 480); $d.MinimumSize = (Sz 520 320)
  $d.ShowInTaskbar = $false; $d.MinimizeBox = $false
  if ($Form.Icon) { $d.Icon = $Form.Icon }

  $d.Controls.Add((New-Label 'Search:' (Pt 12 16) $null))
  $q = New-Object System.Windows.Forms.TextBox
  $q.Location = (Pt 64 12); $q.Size = (Sz 360 24); $q.Anchor = 'Top, Left, Right'
  $d.Controls.Add($q)
  $cnt = New-Label '' (Pt 436 16) (Sz 312 18)
  $cnt.ForeColor = $Muted; $cnt.Anchor = 'Top, Right'; $cnt.TextAlign = 'TopRight'
  $d.Controls.Add($cnt)

  $lv = New-Object System.Windows.Forms.ListView
  $lv.View = 'Details'; $lv.FullRowSelect = $true; $lv.MultiSelect = $true; $lv.HideSelection = $false
  $lv.Location = (Pt 12 44); $lv.Size = (Sz 736 386); $lv.Anchor = 'Top, Bottom, Left, Right'
  [void]$lv.Columns.Add('Year', [int](52 * $Scale))
  [void]$lv.Columns.Add('First author', [int](130 * $Scale))
  [void]$lv.Columns.Add('Title', [int](380 * $Scale))
  [void]$lv.Columns.Add('Journal', [int](150 * $Scale))
  $d.Controls.Add($lv)

  $del = New-Button 'Delete selected' (Pt 12 442) 120
  $del.Anchor = 'Bottom, Left'; $del.ForeColor = [System.Drawing.Color]::FromArgb(185, 28, 28); $del.Enabled = $false
  $d.Controls.Add($del)
  $close = New-Button 'Close' (Pt 658 442) 90
  $close.Anchor = 'Bottom, Right'; $close.DialogResult = 'Cancel'
  $d.Controls.Add($close); $d.CancelButton = $close

  $Script:ListRows = @()
  $load = {
    $Script:ListRows = @()
    try { $Script:ListRows = @(Invoke-Reader 'rsList' @((Read-TextFile $path)) | ConvertFrom-Json) } catch { }
  }
  $show = {
    $needle = $q.Text.Trim().ToLower()
    $lv.BeginUpdate(); $lv.Items.Clear()
    $shown = 0
    foreach ($r in $Script:ListRows) {
      if ($needle -and -not (($r.title + ' ' + $r.author + ' ' + $r.journal + ' ' + $r.year).ToLower().Contains($needle))) { continue }
      $it = New-Object System.Windows.Forms.ListViewItem([string]$r.year)
      [void]$it.SubItems.Add([string]$r.author); [void]$it.SubItems.Add([string]$r.title); [void]$it.SubItems.Add([string]$r.journal)
      $it.Tag = [string]$r.id
      [void]$lv.Items.Add($it); $shown++
    }
    $lv.EndUpdate()
    $total = $Script:ListRows.Count
    $cnt.Text = if ($needle) { "$shown of $total shown" } else { "$total reference" + $(if ($total -eq 1) { '' } else { 's' }) }
    $del.Enabled = $false
  }
  & $load; & $show
  $q.Add_TextChanged({ & $show })
  $lv.Add_SelectedIndexChanged({
    $n = $lv.SelectedItems.Count
    $del.Enabled = $n -gt 0
    $del.Text = if ($n -gt 1) { "Delete $n selected" } else { 'Delete selected' }
  })
  $doDelete = {
    $ids = @($lv.SelectedItems | ForEach-Object { [string]$_.Tag })
    if (-not $ids.Count) { return }
    $what = if ($ids.Count -eq 1) { '"' + $lv.SelectedItems[0].SubItems[2].Text + '"' } else { "these $($ids.Count) references" }
    $a = [System.Windows.Forms.MessageBox]::Show($d, "Delete $what from the library `"$(Get-LibraryName $path)`"?`r`n`r`nThis can't be undone. Documents that already cite them keep their copy.", $AppName, 'YesNo', 'Warning', 'Button2')
    if ($a -ne 'Yes') { return }
    try {
      $r = Invoke-Reader 'rsDelete' @((Read-TextFile $path), (ConvertTo-Json -InputObject $ids -Compress)) | ConvertFrom-Json
      Write-Library $path ([string]$r.library)
      Add-Log ("Deleted $($r.removed) reference" + $(if ($r.removed -eq 1) { '' } else { 's' }) + ' from "' + (Get-LibraryName $path) + '"')
      & $load; & $show
    } catch { [void][System.Windows.Forms.MessageBox]::Show($d, 'Could not delete: ' + $_.Exception.Message, $AppName) }
  }
  $del.Add_Click($doDelete)
  $lv.Add_KeyDown({ param($s, $e) if ($e.KeyCode -eq 'Delete') { & $doDelete } })
  $d.Add_Shown({ $q.Focus() })
  [void]$d.ShowDialog($Form)
  $d.Dispose()
  Fill-LibraryBox
}
$btnList.Add_Click({ Show-LibraryList })

# ---------------------------------------------------------------- the question window
# Returns the library path to add to, or $null for "Don't add".
function Ask-Library($fileName, $labels, [int]$count) {
  $d = New-Object System.Windows.Forms.Form
  $d.Text = $AppName; $d.Font = $Font; $d.AutoScaleMode = 'None'
  $d.FormBorderStyle = 'FixedDialog'; $d.MaximizeBox = $false; $d.MinimizeBox = $false
  $d.StartPosition = 'CenterScreen'; $d.TopMost = $true; $d.ShowInTaskbar = $true
  $d.ClientSize = (Sz 470 272)
  if ($Form.Icon) { $d.Icon = $Form.Icon }

  $q = New-Object System.Windows.Forms.Label
  $q.Text = 'Add this to a citation library?'
  $q.Font = New-Object System.Drawing.Font('Segoe UI', 11)
  $q.Location = (Pt 14 12); $q.AutoSize = $true
  $d.Controls.Add($q)

  $shown = @($labels | Select-Object -First 3)
  $text = ($shown | ForEach-Object { '- ' + $_ }) -join "`r`n"
  if ($count -gt $shown.Count) { $text += "`r`n  and " + ($count - $shown.Count) + ' more' }
  $t = New-Object System.Windows.Forms.TextBox
  $t.Multiline = $true; $t.ReadOnly = $true; $t.TabStop = $false; $t.ScrollBars = 'Vertical'; $t.WordWrap = $true
  $t.Text = $text; $t.BackColor = [System.Drawing.SystemColors]::Window
  $t.Location = (Pt 14 42); $t.Size = (Sz 442 76)
  $d.Controls.Add($t)

  $f = New-Label ('File: ' + $fileName) (Pt 14 124) (Sz 442 18)
  $f.ForeColor = [System.Drawing.Color]::DimGray
  $d.Controls.Add($f)

  $d.Controls.Add((New-Label 'Library:' (Pt 14 157) $null))
  $c = New-Object System.Windows.Forms.ComboBox
  $c.DropDownStyle = 'DropDownList'
  $c.Location = (Pt 70 153); $c.Size = (Sz 386 24)
  $recent = @(Get-RecentLibraries)
  foreach ($p in $recent) { [void]$c.Items.Add((Get-LibraryName $p)) }
  [void]$c.Items.Add($ChooseOther); [void]$c.Items.Add($CreateNew)
  $d.Controls.Add($c)

  $where = New-Label '' (Pt 70 182) (Sz 386 36)
  $where.ForeColor = [System.Drawing.Color]::DimGray
  $d.Controls.Add($where)
  $c.Add_SelectedIndexChanged({
    $i = $c.SelectedIndex
    $where.Text = if ($i -lt $recent.Count) { 'Folder: ' + (Split-Path -Parent $recent[$i]) }
                  elseif ($c.SelectedItem -eq $ChooseOther) { 'You will pick an existing library file.' }
                  else { 'You will choose a folder and a name for the new library.' }
  })
  $c.SelectedIndex = if ($recent.Count) { 0 } else { $c.Items.Count - 1 }

  $ok = New-Object System.Windows.Forms.Button
  $ok.Text = 'Add'; $ok.Size = (Sz 90 30)
  $ok.Location = (Pt 270 228)
  $d.Controls.Add($ok); $d.AcceptButton = $ok

  $no = New-Object System.Windows.Forms.Button
  $no.Text = "Don't add"; $no.Size = (Sz 90 30)
  $no.Location = (Pt 366 228); $no.DialogResult = 'Cancel'
  $d.Controls.Add($no); $d.CancelButton = $no

  $Script:Chosen = $null
  $ok.Add_Click({
    $i = $c.SelectedIndex
    if ($i -lt $recent.Count) { $Script:Chosen = $recent[$i] }
    elseif ($c.SelectedItem -eq $ChooseOther) { $Script:Chosen = Choose-ExistingLibrary $d; if (-not $Script:Chosen) { return } }
    else { $Script:Chosen = Create-NewLibrary $d; if (-not $Script:Chosen) { return } }
    $d.DialogResult = 'OK'; $d.Close()
  })
  $d.Add_Shown({ $d.Activate(); $d.BringToFront(); $t.SelectionStart = 0; $t.SelectionLength = 0; $d.ActiveControl = $ok })
  [System.Media.SystemSounds]::Asterisk.Play()
  Show-Notice 'RefSmith: new citation file' ($(if (@($labels).Count) { @($labels)[0] } else { $fileName }))
  [void]$d.ShowDialog($Form)
  $d.Dispose()
  return $Script:Chosen
}

# ---------------------------------------------------------------- handling one file
$Seen = @{}       # files already handled or declined while this window is open
$Script:Busy = $false

function Handle-File([string]$path, [bool]$manual) {
  $name = Split-Path -Leaf $path
  $text = Read-TextFile $path
  $p = Invoke-Reader 'rsParse' @($text) | ConvertFrom-Json
  if ($p.count -lt 1) {
    if ($manual -or $name -match '\.(nbib|ris|bib|enw)$') { Add-Log ("Not a citation file I can read: " + $name) }
    return
  }
  $recent = @(Get-RecentLibraries)
  $asked = $true
  if ($rbAuto.Checked -and $recent.Count) { $lib = $recent[0]; $asked = $false }
  else {
    $lib = Ask-Library $name @($p.labels) ([int]$p.count)
    if (-not $lib) { Add-Log ("Not added: " + $name); return }
  }

  $libText = Read-TextFile $lib
  $r = Invoke-Reader 'rsAddParsed' @($libText) | ConvertFrom-Json
  Write-Library $lib (Invoke-Reader 'rsLastLibrary' @())
  Set-RecentLibrary $lib
  $libName = Get-LibraryName $lib
  foreach ($x in @($r.labelsAdded)) { Add-Log ('Added to "' + $libName + '": ' + $x) }
  foreach ($x in @($r.labelsAlready)) { Add-Log ('Already in "' + $libName + '", not added again: ' + $x) }
  try { [void](Move-ToRecords $path $lib); Add-Log ('Moved ' + $name + ' to ' + $RecordsFolderName) }
  catch { Add-Log ('Added, but could not move ' + $name + ': ' + $_.Exception.Message) }
  Fill-LibraryBox
  if (-not $asked) {
    $first = @($r.labelsAdded + $r.labelsAlready)[0]
    $head = if ([int]$r.added -gt 0) { "Added to `"$libName`"" } else { "Already in `"$libName`"" }
    Show-Notice ('RefSmith: ' + $head) ([string]$first)
  }
}

function Safe-Handle([string]$path, [bool]$manual) {
  try { Handle-File $path $manual }
  catch { Add-Log ('Problem with ' + (Split-Path -Leaf $path) + ': ' + $_.Exception.Message) }
}

function Test-Finished([string]$path) {
  try { $fs = [IO.File]::Open($path, 'Open', 'Read', 'None'); $fs.Close(); return $true } catch { return $false }
}

function Get-CandidateFiles {
  if (-not (Test-Path -LiteralPath $WatchFolder)) { return @() }
  @(Get-ChildItem -LiteralPath $WatchFolder -File -ErrorAction SilentlyContinue |
    Where-Object { $Extensions -contains $_.Extension.ToLower() })
}

function Mark-ExistingAsSeen {
  $Seen.Clear()
  foreach ($f in Get-CandidateFiles) { $Seen[$f.FullName] = $true }
}

$Timer = New-Object System.Windows.Forms.Timer
$Timer.Interval = 500
$Script:ReaderChecked = $false
$Script:WaitTicks = 0
$Timer.Add_Tick({
  if (-not $Script:ReaderReady) {
    $Script:WaitTicks++
    if ($Script:WaitTicks -eq 30) { Add-Log 'The file reader has not started yet. If this stays, close and start RefSmith again.' }
    return
  }
  if (-not $Script:ReaderChecked) {
    $Script:ReaderChecked = $true
    $ok = 'failed'; try { $ok = Invoke-Reader 'rsSelfTest' @() } catch { }
    if ($ok -ne 'ok') { Add-Log 'The file reader is not working on this computer. Please tell whoever gave you RefSmith.'; $Timer.Stop(); return }
    Fill-LibraryBox
    Add-Log 'Ready.'
  }
  if ($Script:Busy -or $Script:Paused) { return }
  $Script:Busy = $true
  try {
    foreach ($f in Get-CandidateFiles) {
      $k = $f.FullName
      if ($Seen.ContainsKey($k)) { continue }
      # finished = has content and no other program (the browser) is still writing it
      if ($f.Length -eq 0 -or -not (Test-Finished $k)) { continue }
      $Seen[$k] = $true
      Safe-Handle $k $false
    }
  } catch { Add-Log ('Problem: ' + $_.Exception.Message) }
  finally { $Script:Busy = $false }
})

$btnAddFiles.Add_Click({
  $o = New-Object System.Windows.Forms.OpenFileDialog
  $o.Title = 'Choose citation files to add'; $o.Multiselect = $true
  $o.Filter = 'Citation files|*.nbib;*.ris;*.bib;*.enw;*.xml;*.txt|All files|*.*'
  $o.InitialDirectory = $WatchFolder
  if ($o.ShowDialog($Form) -ne 'OK') { return }
  if (-not $Script:ReaderChecked) { [void][System.Windows.Forms.MessageBox]::Show($Form, 'RefSmith is still starting. Try again in a moment.', $AppName); return }
  $Script:Busy = $true
  try { foreach ($p in $o.FileNames) { $Seen[$p] = $true; Safe-Handle $p $true } } finally { $Script:Busy = $false }
})

$btnFolder.Add_Click({
  $b = New-Object System.Windows.Forms.FolderBrowserDialog
  $b.Description = 'Choose the folder your browser saves downloads to'
  $b.SelectedPath = $WatchFolder
  if ($b.ShowDialog($Form) -ne 'OK') { return }
  $Script:WatchFolder = $b.SelectedPath; $lblFolder.Text = $b.SelectedPath
  $Settings.watch = $b.SelectedPath; Save-Settings
  Mark-ExistingAsSeen
  Add-Log ('Now monitoring ' + $b.SelectedPath); Update-Status
})

$Form.Add_Load({ $Reader.DocumentText = $ReaderPage })
$Form.Add_Shown({
  $Tray.Visible = $true; Set-Pill $false; Fill-LibraryBox
  Mark-ExistingAsSeen
  $rl = @(Get-RecentLibraries)
  Add-Log ('Started. ' + $(if ($rl.Count) { 'Library: "' + (Get-LibraryName $rl[0]) + '".' } else { 'You will be asked which library to use.' }))
  $Timer.Start()
})
$Form.Add_FormClosed({
  $Timer.Stop()
  try { $Tray.Visible = $false; $Tray.Dispose() } catch { }
  try { $Mutex.ReleaseMutex() } catch { }
})

try { [void]$Form.ShowDialog() }
catch { Show-Error ("RefSmith stopped because of a problem:`r`n" + $_.Exception.Message) }
finally { try { $Tray.Visible = $false; $Tray.Dispose() } catch { } }
