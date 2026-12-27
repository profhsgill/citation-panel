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
$Font = New-Object System.Drawing.Font('Segoe UI', 9)
$Bold = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Bold)
$Form = New-Object System.Windows.Forms.Form
$Form.Text = $AppName
$Form.AutoScaleMode = 'None'     # sizes are already scaled by Pt/Sz
$Form.Font = $Font
$Form.ClientSize = (Sz 540 470)
$Form.MinimumSize = (Sz 460 420)
$Form.StartPosition = 'CenterScreen'
$IconPath = Join-Path $Here 'refsmith.ico'
try { $Form.Icon = New-Object System.Drawing.Icon($IconPath, (Sz 32 32)) } catch { }
$Form.Controls.Add($Reader)

# -- watching
$Form.Controls.Add((New-Label 'Watching for downloaded citation files in:' (Pt 12 12) $null))
$lblFolder = New-Label $WatchFolder (Pt 12 31) (Sz 440 18)
$lblFolder.Anchor = 'Top, Left, Right'; $lblFolder.Font = $Bold
$Form.Controls.Add($lblFolder)
$lnkFolder = New-Object System.Windows.Forms.LinkLabel
$lnkFolder.Text = 'Change...'; $lnkFolder.AutoSize = $true
$lnkFolder.Location = (Pt 470 31); $lnkFolder.Anchor = 'Top, Right'
$Form.Controls.Add($lnkFolder)

# -- library
$Form.Controls.Add((New-Label 'Library:' (Pt 12 66) $null))
$cboLib = New-Object System.Windows.Forms.ComboBox
$cboLib.DropDownStyle = 'DropDownList'
$cboLib.Location = (Pt 70 62); $cboLib.Size = (Sz 352 24); $cboLib.Anchor = 'Top, Left, Right'
$Form.Controls.Add($cboLib)
$btnList = New-Button 'Show list...' (Pt 430 61) 98
$btnList.Anchor = 'Top, Right'
$Form.Controls.Add($btnList)
$lblLibInfo = New-Label '' (Pt 70 90) (Sz 458 18)
$lblLibInfo.ForeColor = $Muted; $lblLibInfo.Anchor = 'Top, Left, Right'
$Form.Controls.Add($lblLibInfo)

# -- options
$chkAuto = New-Object System.Windows.Forms.CheckBox
$chkAuto.Text = 'Add new citation files to this library without asking'
$chkAuto.Location = (Pt 12 116); $chkAuto.AutoSize = $true
$chkAuto.Checked = [bool]$Settings.auto
$Form.Controls.Add($chkAuto)
$chkPause = New-Object System.Windows.Forms.CheckBox
$chkPause.Text = 'Pause (ignore new downloads for now)'
$chkPause.Location = (Pt 12 140); $chkPause.AutoSize = $true
$Form.Controls.Add($chkPause)

# -- activity
$lblAct = New-Label 'Activity' (Pt 12 172) $null
$lblAct.Font = $Bold; $lblAct.ForeColor = $Navy
$Form.Controls.Add($lblAct)
$lnkLog = New-Object System.Windows.Forms.LinkLabel
$lnkLog.Text = 'Open the full log'; $lnkLog.AutoSize = $true
$lnkLog.Location = (Pt 425 172); $lnkLog.Anchor = 'Top, Right'
$Form.Controls.Add($lnkLog)
$Log = New-Object System.Windows.Forms.ListBox
$Log.Location = (Pt 12 192); $Log.Size = (Sz 516 230)
$Log.Anchor = 'Top, Bottom, Left, Right'; $Log.HorizontalScrollbar = $true; $Log.IntegralHeight = $false
$Form.Controls.Add($Log)

# -- bottom
$btnAddFiles = New-Button 'Add files...' (Pt 12 432) 100
$btnAddFiles.Anchor = 'Bottom, Left'
$Form.Controls.Add($btnAddFiles)
$btnClose = New-Button 'Close' (Pt 438 432) 90
$btnClose.Anchor = 'Bottom, Right'
$btnClose.Add_Click({ $Form.Close() })
$Form.Controls.Add($btnClose)
$tip = New-Object System.Windows.Forms.ToolTip
$tip.SetToolTip($btnAddFiles, 'Add citation files that were already on your computer')
$tip.SetToolTip($btnClose, 'Stop watching and close RefSmith')

# -- icon next to the clock: shows notices, and brings the window back
$Tray = New-Object System.Windows.Forms.NotifyIcon
try { $Tray.Icon = New-Object System.Drawing.Icon($IconPath, [System.Windows.Forms.SystemInformation]::SmallIconSize) } catch { $Tray.Icon = [System.Drawing.SystemIcons]::Application }
$Tray.Text = 'RefSmith - watching for citation files'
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
$miPause.Add_Click({ $chkPause.Checked = -not $chkPause.Checked })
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

# ---------------------------------------------------------------- library list in the main window
$Script:Filling = $false
function Fill-LibraryBox {
  $Script:Filling = $true
  try {
    $cboLib.Items.Clear()
    $recent = @(Get-RecentLibraries)
    foreach ($p in $recent) { [void]$cboLib.Items.Add((Get-LibraryName $p)) }
    [void]$cboLib.Items.Add($ChooseOther); [void]$cboLib.Items.Add($CreateNew)
    $cboLib.SelectedIndex = if ($recent.Count) { 0 } else { -1 }
    $btnList.Enabled = $recent.Count -gt 0
    if ($recent.Count) {
      $n = -1; try { $n = [int](Invoke-Reader 'rsCount' @((Read-TextFile $recent[0]))) } catch { }
      $count = if ($n -ge 0) { "$n reference" + $(if ($n -eq 1) { '' } else { 's' }) + ' - ' } else { '' }
      $lblLibInfo.Text = $count + (Split-Path -Parent $recent[0])
    } else { $lblLibInfo.Text = 'No library yet: choose one, or create a new one.' }
  } finally { $Script:Filling = $false }
}

$cboLib.Add_SelectedIndexChanged({
  if ($Script:Filling) { return }
  $recent = @(Get-RecentLibraries)
  $i = $cboLib.SelectedIndex
  $path = $null
  if ($i -ge 0 -and $i -lt $recent.Count) { $path = $recent[$i] }
  elseif ($cboLib.SelectedItem -eq $ChooseOther) { $path = Choose-ExistingLibrary $Form }
  elseif ($cboLib.SelectedItem -eq $CreateNew) { $path = Create-NewLibrary $Form }
  if ($path) { Set-RecentLibrary $path }
  Fill-LibraryBox
})

$chkAuto.Add_CheckedChanged({
  $Settings.auto = $chkAuto.Checked; Save-Settings
  Add-Log $(if ($chkAuto.Checked) { 'New citation files are now added without asking.' } else { 'RefSmith will ask before adding.' })
})
$chkPause.Add_CheckedChanged({
  $miPause.Text = if ($chkPause.Checked) { 'Resume' } else { 'Pause' }
  $Tray.Text = if ($chkPause.Checked) { 'RefSmith - paused' } else { 'RefSmith - watching for citation files' }
  if ($chkPause.Checked) { Add-Log 'Paused. New downloads are left alone.' }
  else { Mark-ExistingAsSeen; Add-Log 'Watching again (files downloaded while paused are left alone).' }
})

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
  if ($chkAuto.Checked -and $recent.Count) { $lib = $recent[0]; $asked = $false }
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
  if ($Script:Busy -or $chkPause.Checked) { return }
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

$lnkFolder.Add_LinkClicked({
  $b = New-Object System.Windows.Forms.FolderBrowserDialog
  $b.Description = 'Choose the folder your browser saves downloads to'
  $b.SelectedPath = $WatchFolder
  if ($b.ShowDialog($Form) -ne 'OK') { return }
  $Script:WatchFolder = $b.SelectedPath; $lblFolder.Text = $b.SelectedPath
  $Settings.watch = $b.SelectedPath; Save-Settings
  Mark-ExistingAsSeen
  Add-Log ('Now watching ' + $b.SelectedPath)
})

$Form.Add_Load({ $Reader.DocumentText = $ReaderPage })
$Form.Add_Shown({
  $Tray.Visible = $true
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
